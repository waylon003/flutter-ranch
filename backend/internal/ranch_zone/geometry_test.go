package ranch_zone

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestPolygonRejectsInvalidGeometry(t *testing.T) {
	for _, tc := range []struct {
		ring  string
		valid bool
	}{
		{`[[150,-30],[151,-30],[151,-29],[150,-30]]`, true},
		{`[[150,-30],[151,-30],[151,-29],[150,-29]]`, false},
		{`[[150,-30],[151,-29],[150,-29],[151,-30],[150,-30]]`, false},
		{`[[150,-30],[151,-30],[150.5,-30],[150,-29],[150,-30]]`, false},
		{`[[181,-30],[151,-30],[151,-29],[181,-30]]`, false},
	} {
		var v any
		d := json.NewDecoder(strings.NewReader(`{"type":"Polygon","coordinates":[` + tc.ring + `]}`))
		d.UseNumber()
		if err := d.Decode(&v); err != nil {
			t.Fatal(err)
		}
		if err := ValidateBoundary(v); (err == nil) != tc.valid {
			t.Errorf("%s valid=%v: %v", tc.ring, tc.valid, err)
		}
	}
}
