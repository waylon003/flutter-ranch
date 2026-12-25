package platform

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
)

// ModulePerms holds the effective operation and data permissions for a ranch member.
// Omitted modules inherit the role preset.
type ModulePerms struct {
	IoT     ModulePerm  `json:"iot"`
	Asset   ModulePerm  `json:"asset"`
	Task    TaskPerm    `json:"task"`
	Finance FinancePerm `json:"finance"`
}

type ModulePerm struct {
	Level string `json:"level"`
}

type TaskPerm struct {
	Level string `json:"level"`
	Scope string `json:"scope"`
}

type FinancePerm struct {
	Level     string `json:"level"`
	Sensitive bool   `json:"sensitive"`
}

// PermReq can express a single capability or an explicit OR of capabilities.
// AnyOf is used for business lines, which can be managed by either an asset
// administrator or a finance administrator.
type PermReq struct {
	Module           string    `json:"-"`
	MinLevel         string    `json:"-"`
	RequireSensitive bool      `json:"-"`
	AnyOf            []PermReq `json:"-"`
}

var permissionLevels = map[string][]string{
	"iot":     {"none", "read", "operate", "admin"},
	"asset":   {"none", "read", "operate", "admin"},
	"task":    {"none", "read", "operate", "admin"},
	"finance": {"none", "read", "operate", "admin"},
}

// DefaultPermsForRole resolves the default module permissions for a ranch role.
func DefaultPermsForRole(role string) ModulePerms {
	switch role {
	case "owner":
		return ModulePerms{
			IoT: ModulePerm{Level: "admin"}, Asset: ModulePerm{Level: "admin"},
			Task: TaskPerm{Level: "admin", Scope: "all"}, Finance: FinancePerm{Level: "admin", Sensitive: true},
		}
	case "admin":
		return ModulePerms{
			IoT: ModulePerm{Level: "admin"}, Asset: ModulePerm{Level: "admin"},
			Task: TaskPerm{Level: "admin", Scope: "all"}, Finance: FinancePerm{Level: "operate"},
		}
	case "operator":
		return ModulePerms{
			IoT: ModulePerm{Level: "operate"}, Asset: ModulePerm{Level: "operate"},
			Task: TaskPerm{Level: "operate", Scope: "assigned_only"}, Finance: FinancePerm{Level: "none"},
		}
	case "viewer":
		return ModulePerms{
			IoT: ModulePerm{Level: "read"}, Asset: ModulePerm{Level: "read"},
			Task: TaskPerm{Level: "read", Scope: "all"}, Finance: FinancePerm{Level: "none"},
		}
	default:
		return ModulePerms{
			IoT: ModulePerm{Level: "none"}, Asset: ModulePerm{Level: "none"},
			Task: TaskPerm{Level: "none", Scope: "assigned_only"}, Finance: FinancePerm{Level: "none"},
		}
	}
}

// ResolvePerms parses a stored JSONB permission object. A nil value keeps the
// V1 role mapping. Explicit JSON is strict so unknown fields or levels cannot
// silently change the meaning of an authorization decision.
func ResolvePerms(role string, rawJSON []byte) (ModulePerms, error) {
	defaults := DefaultPermsForRole(role)
	if !knownRole(role) {
		return ModulePerms{}, fmt.Errorf("unknown ranch role %q", role)
	}
	if role == "owner" || len(bytes.TrimSpace(rawJSON)) == 0 {
		return defaults, nil
	}

	rawJSON = bytes.TrimSpace(rawJSON)
	if len(rawJSON) == 0 || rawJSON[0] != '{' {
		return ModulePerms{}, fmt.Errorf("module permissions must be a JSON object")
	}
	var supplied map[string]map[string]json.RawMessage
	if err := json.Unmarshal(rawJSON, &supplied); err != nil || supplied == nil {
		return ModulePerms{}, fmt.Errorf("module permissions must be a JSON object")
	}
	for module, fields := range supplied {
		if _, ok := permissionLevels[module]; !ok || fields == nil {
			return ModulePerms{}, fmt.Errorf("unknown or invalid permission module %q", module)
		}
		if _, ok := fields["level"]; !ok {
			return ModulePerms{}, fmt.Errorf("permission module %q requires level", module)
		}
		if module == "task" {
			if _, ok := fields["scope"]; !ok {
				return ModulePerms{}, fmt.Errorf("task permissions require scope")
			}
		} else if module == "finance" {
			if _, ok := fields["sensitive"]; !ok {
				return ModulePerms{}, fmt.Errorf("finance permissions require sensitive")
			}
		}
	}

	resolved := defaults
	decoder := json.NewDecoder(bytes.NewReader(rawJSON))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&resolved); err != nil {
		return ModulePerms{}, fmt.Errorf("invalid module permissions: %w", err)
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		return ModulePerms{}, fmt.Errorf("module permissions must contain one JSON object")
	}
	if err := resolved.validate(); err != nil {
		return ModulePerms{}, err
	}
	return resolved, nil
}

func knownRole(role string) bool {
	switch role {
	case "owner", "admin", "operator", "viewer":
		return true
	default:
		return false
	}
}

func (p ModulePerms) validate() error {
	for module, level := range map[string]string{
		"iot": p.IoT.Level, "asset": p.Asset.Level, "task": p.Task.Level, "finance": p.Finance.Level,
	} {
		if _, ok := permissionRank(module, level); !ok {
			return fmt.Errorf("invalid %s permission level %q", module, level)
		}
	}
	if p.Task.Scope != "all" && p.Task.Scope != "assigned_only" {
		return fmt.Errorf("invalid task permission scope %q", p.Task.Scope)
	}
	return nil
}

func permissionRank(module, level string) (int, bool) {
	levels, ok := permissionLevels[module]
	if !ok {
		return 0, false
	}
	for rank, candidate := range levels {
		if candidate == level {
			return rank, true
		}
	}
	return 0, false
}

// Allows checks an operation-level permission. Data scopes such as task scope
// remain separate and must be applied by the query or target handler.
func (p ModulePerms) Allows(req PermReq) bool {
	if req.Module != "" {
		level := ""
		switch req.Module {
		case "iot":
			level = p.IoT.Level
		case "asset":
			level = p.Asset.Level
		case "task":
			level = p.Task.Level
		case "finance":
			level = p.Finance.Level
		default:
			return false
		}
		current, currentOK := permissionRank(req.Module, level)
		minimum, minimumOK := permissionRank(req.Module, req.MinLevel)
		if currentOK && minimumOK && current >= minimum {
			if !req.RequireSensitive || (req.Module == "finance" && p.CanSeeFinanceSensitive()) {
				return true
			}
		}
	}
	for _, alternative := range req.AnyOf {
		if p.Allows(alternative) {
			return true
		}
	}
	return false
}

// CanGrant compares resolved permissions, including flags even at level none.
func (p ModulePerms) CanGrant(target ModulePerms) bool {
	return p.Allows(PermReq{Module: "iot", MinLevel: target.IoT.Level}) &&
		p.Allows(PermReq{Module: "asset", MinLevel: target.Asset.Level}) &&
		p.Allows(PermReq{Module: "task", MinLevel: target.Task.Level}) &&
		p.Allows(PermReq{Module: "finance", MinLevel: target.Finance.Level}) &&
		(!target.Finance.Sensitive || p.Finance.Sensitive) &&
		(target.Task.Scope == "assigned_only" || p.Task.Scope == "all")
}

// CanSeeFinanceSensitive is independent of operation level, but a member with
// finance access set to none never receives sensitive finance data.
func (p ModulePerms) CanSeeFinanceSensitive() bool {
	rank, valid := permissionRank("finance", p.Finance.Level)
	return valid && rank > 0 && p.Finance.Sensitive
}
