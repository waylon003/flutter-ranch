package contract

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"unicode"

	"github.com/santhosh-tekuri/jsonschema/v5"
)

// schemas.json 由 generate.py 从 docs/03-backend-openapi-and-sync.yaml 提取，运行时不依赖工作区文档。
//
//go:embed schemas.json
var source []byte

type Route struct {
	HasBody                 bool     `json:"has_body"`
	AdminRoles              []string `json:"admin_roles"`
	Method, Path, Operation string
	Responses               map[string]string
}
type Validator struct {
	schemas      map[string]*jsonschema.Schema
	Routes       []Route
	SourceSHA256 string
}

func New() (*Validator, error) {
	c := jsonschema.NewCompiler()
	c.AssertFormat = true
	c.LoadURL = func(string) (io.ReadCloser, error) { return nil, fmt.Errorf("external schemas are disabled") }
	// JSON Schema 的 ECMA-262 Unicode 转义适配 Go RE2，语义保持不变。
	var adapted any
	if err := json.Unmarshal(source, &adapted); err != nil {
		return nil, err
	}
	unicodeEscape := regexp.MustCompile(`\\u([0-9a-fA-F]{4})`)
	var adapt func(any)
	adapt = func(v any) {
		switch x := v.(type) {
		case map[string]any:
			for key, value := range x {
				if key == "pattern" {
					if pattern, ok := value.(string); ok {
						pattern = unicodeEscape.ReplaceAllString(pattern, `\x{$1}`)
						x[key] = strings.ReplaceAll(pattern, `\s`, `\s\x{00A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}`)
					}
				} else {
					adapt(value)
				}
			}
		case []any:
			for _, value := range x {
				adapt(value)
			}
		}
	}
	adapt(adapted)
	compiledSource, err := json.Marshal(adapted)
	if err != nil {
		return nil, err
	}
	if err := c.AddResource("https://contract.moxton.invalid/schema.json", bytes.NewReader(compiledSource)); err != nil {
		return nil, err
	}
	var doc struct {
		Operations   map[string]any `json:"operations"`
		Responses    map[string]any `json:"responses"`
		Routes       []Route        `json:"routes"`
		SourceSHA256 string         `json:"source_sha256"`
		Components   struct {
			Schemas map[string]any `json:"schemas"`
		} `json:"components"`
	}
	if err := json.Unmarshal(source, &doc); err != nil {
		return nil, err
	}
	v := &Validator{schemas: map[string]*jsonschema.Schema{}, Routes: doc.Routes, SourceSHA256: doc.SourceSHA256}
	for group, items := range map[string]map[string]any{"operations": doc.Operations, "components/schemas": doc.Components.Schemas, "responses": doc.Responses} {
		for name := range items {
			s, err := c.Compile("https://contract.moxton.invalid/schema.json#/" + group + "/" + name)
			if err != nil {
				return nil, err
			}
			v.schemas[name] = s
		}
	}
	return v, nil
}
func (v *Validator) ValidateResponse(method, path string, status int, body any) error {
	for _, route := range v.Routes {
		routePath := strings.TrimPrefix(route.Path, "/api/v1")
		if route.Method != method || (!matches(route.Path, path) && !matches(routePath, path)) {
			continue
		}
		name, ok := route.Responses[strconv.Itoa(status)]
		if !ok {
			if status >= 400 {
				return v.Validate("ApiError", body)
			}
			return fmt.Errorf("undocumented response status %d for %s", status, route.Operation)
		}
		if name == "" {
			if body != nil {
				return fmt.Errorf("unexpected response body")
			}
			return nil
		}
		return v.Validate(name, body)
	}
	return fmt.Errorf("unknown contract route %s %s", method, path)
}
func matches(pattern, path string) bool {
	a, b := strings.Split(pattern, "/"), strings.Split(path, "/")
	if len(a) != len(b) {
		return false
	}
	for i, s := range a {
		if strings.HasPrefix(s, "{") && strings.HasSuffix(s, "}") && b[i] != "" {
			continue
		}
		if s != b[i] {
			return false
		}
	}
	return true
}
func (v *Validator) Validate(name string, value any) error {
	s, ok := v.schemas[name]
	if !ok {
		return fmt.Errorf("unknown schema %s", name)
	}
	if err := s.Validate(value); err != nil {
		return err
	}
	if name == "AnimalId" {
		for _, r := range value.(string) {
			if unicode.IsSpace(r) || unicode.IsControl(r) {
				return fmt.Errorf("animal_id contains whitespace or control characters")
			}
		}
	}
	return nil
}
func Decode(r io.Reader) (map[string]any, error) {
	d := json.NewDecoder(r)
	d.UseNumber()
	var b map[string]any
	if err := d.Decode(&b); err != nil {
		return nil, err
	}
	if b == nil {
		return nil, fmt.Errorf("expected object")
	}
	var extra any
	if err := d.Decode(&extra); err != io.EOF {
		return nil, fmt.Errorf("expected one JSON object")
	}
	return b, nil
}
