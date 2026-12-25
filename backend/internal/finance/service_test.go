package finance

import (
	"encoding/json"
	"testing"

	"github.com/shopspring/decimal"
)

func TestLalLalV2GoldenDrivers(t *testing.T) {
	cases := []struct {
		name, driver string
		params       map[string]any
		want         string
	}{
		{"PER_HEAD_TREATMENT", "PER_HEAD_TREATMENT", map[string]any{"headcount": json.Number("4965"), "times": json.Number("1"), "ratio": json.Number("1"), "unit_price": json.Number("11")}, "54615.00"},
		{"PER_HA_INPUT", "PER_HA_INPUT", map[string]any{"area_ha": json.Number("15"), "rate_per_ha": json.Number("0.2411"), "unit_price": json.Number("900"), "freight_per_unit": json.Number("0"), "application_cost_per_ha": json.Number("0")}, "3254.85"},
		{"LABOUR_HOURS", "LABOUR_HOURS", map[string]any{"hours": json.Number("100"), "hourly_rate": json.Number("30"), "on_cost_rate": json.Number("0.12")}, "3360.00"},
		{"PERCENT_OF_BASE", "PERCENT_OF_BASE", map[string]any{"base_amount": json.Number("1000"), "rate": json.Number("0.1")}, "100.00"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if !validDriver(tc.driver, tc.params) {
				t.Fatal("driver rejected valid input")
			}
			got, err := calculate(tc.driver, tc.params)
			if err != nil {
				t.Fatal(err)
			}
			got = got.Round(2)
			want, _ := decimal.NewFromString(tc.want)
			if !got.Equal(want) {
				t.Fatalf("got %s want %s", got, want)
			}
		})
	}
}

func TestFinanceDriverRejectsBadParameters(t *testing.T) {
	bad := []struct {
		driver string
		params map[string]any
	}{
		{"PER_HEAD_TREATMENT", map[string]any{"headcount": json.Number("-1"), "unit_price": json.Number("4")}},
		{"PER_HEAD_TREATMENT", map[string]any{"headcount": json.Number("1"), "unit_price": json.Number("4"), "ratio": json.Number("1.01")}},
		{"PER_HA_INPUT", map[string]any{"area_ha": json.Number("1"), "rate_per_ha": json.Number("2")}},
		{"UNKNOWN", map[string]any{}},
	}
	for _, tc := range bad {
		if validDriver(tc.driver, tc.params) {
			t.Errorf("accepted invalid %s parameters", tc.driver)
		}
	}
}

func TestBudgetCurrency(t *testing.T) {
	for _, tc := range []struct {
		input any
		want  string
		ok    bool
	}{{nil, "AUD", true}, {"", "AUD", true}, {"AUD", "AUD", true}, {"aud", "AUD", true}, {"NZD", "NZD", true}, {"nzd", "NZD", true}, {"USD", "USD", false}, {"CNY", "CNY", false}, {42, "", false}} {
		got, ok := budgetCurrency(map[string]any{"currency": tc.input})
		if got != tc.want || ok != tc.ok {
			t.Errorf("budgetCurrency(%v) = (%q,%v), want (%q,%v)", tc.input, got, ok, tc.want, tc.ok)
		}
	}
}
