package finance

import (
	"encoding/json"
	"testing"
)

func TestGSTCents(t *testing.T) {
	for _, tc := range []struct {
		input      string
		inclusive  bool
		tax        string
		override   string
		gross, gst int64
	}{
		{"0.05", true, "GST_10", "", 5, 0},
		{"0.06", true, "GST_10", "", 6, 1},
		{"0.04", false, "GST_10", "", 4, 0},
		{"0.05", false, "GST_10", "", 6, 1},
		{"100.05", false, "GST_10", "", 11006, 1001},
		{"110", true, "GST_10", "", 11000, 1000},
		{"100", false, "GST_10", "9.99", 10999, 999},
		{"110", true, "GST_10", "10.01", 11000, 1001},
		{"110", false, "GST_FREE", "", 11000, 0},
		{"110", true, "BAS_EXCLUDED", "", 11000, 0},
		{"999999999999.99", true, "GST_10", "", 99999999999999, 9090909090909},
	} {
		b := map[string]any{"amount": json.Number(tc.input), "tax_inclusive": tc.inclusive}
		if tc.override != "" {
			b["gst_amount"] = json.Number(tc.override)
		}
		a, err := calculateTax(b, tc.tax)
		if err != nil || a.gross != tc.gross || a.gst != tc.gst {
			t.Errorf("%+v: %+v %v", tc, a, err)
		}
	}
	for _, b := range []map[string]any{
		{"amount": json.Number("-1")},
		{"amount": json.Number("0.04"), "gst_amount": json.Number("0.05")},
		{"amount": json.Number("999999999999.99"), "tax_inclusive": false},
		{"amount": json.Number("1"), "tax_code": "OTHER"},
	} {
		if _, err := calculateTax(b, "GST_10"); err == nil {
			t.Errorf("accepted %v", b)
		}
	}
}

func TestExportTextAndTaxTypes(t *testing.T) {
	for _, prefix := range []string{"=", "+", "-", "@", "\t", "\r", "\n"} {
		if safeText(prefix+"test") != "'"+prefix+"test" {
			t.Fatal(prefix)
		}
	}
	if safeText("羊毛, A") != "羊毛, A" {
		t.Fatal("ordinary text changed")
	}
	for _, row := range [][3]string{
		{"IN", "GST_10", "GST on Income"}, {"OUT", "GST_10", "GST on Expenses"},
		{"IN", "GST_FREE", "GST Free Income"}, {"OUT", "GST_FREE", "GST Free Expenses"},
		{"IN", "BAS_EXCLUDED", "BAS Excluded"}, {"OUT", "BAS_EXCLUDED", "BAS Excluded"},
	} {
		if got := xeroTax(row[0], row[1]); got != row[2] {
			t.Fatalf("%v: %s", row, got)
		}
	}
}
