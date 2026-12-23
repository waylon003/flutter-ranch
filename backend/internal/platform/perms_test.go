package platform

import (
	"encoding/json"
	"testing"
)

func TestResolvePermsUsesLeastPrivilegeDefaultsForLegacyRoles(t *testing.T) {
	tests := []struct {
		role         string
		wantTask     TaskPerm
		wantFinance  FinancePerm
		wantIoTLevel string
	}{
		{"owner", TaskPerm{Level: "admin", Scope: "all"}, FinancePerm{Level: "admin", Sensitive: true}, "admin"},
		{"admin", TaskPerm{Level: "admin", Scope: "all"}, FinancePerm{Level: "operate", Sensitive: false}, "admin"},
		{"operator", TaskPerm{Level: "operate", Scope: "assigned_only"}, FinancePerm{Level: "none", Sensitive: false}, "operate"},
		{"viewer", TaskPerm{Level: "read", Scope: "all"}, FinancePerm{Level: "none", Sensitive: false}, "read"},
	}
	for _, test := range tests {
		t.Run(test.role, func(t *testing.T) {
			got, err := ResolvePerms(test.role, nil)
			if err != nil {
				t.Fatal(err)
			}
			if got.Task != test.wantTask || got.Finance != test.wantFinance || got.IoT.Level != test.wantIoTLevel {
				t.Fatalf("legacy defaults = %+v, want task=%+v finance=%+v iot=%s", got, test.wantTask, test.wantFinance, test.wantIoTLevel)
			}
		})
	}
}

func TestResolvePermsRejectsUnknownValuesAndFields(t *testing.T) {
	for _, raw := range []string{
		`{"finance":{"level":"root","sensitive":true}}`,
		`{"task":{"level":"operate","scope":"team"}}`,
		`{"finance":{"level":"read","sensitive":true,"extra":true}}`,
		`{"unknown":{"level":"admin"}}`,
	} {
		if _, err := ResolvePerms("admin", json.RawMessage(raw)); err == nil {
			t.Errorf("ResolvePerms accepted invalid permissions %s", raw)
		}
	}
}

func TestFinanceLevelAndSensitiveVisibilityAreIndependent(t *testing.T) {
	readSensitive, err := ResolvePerms("viewer", json.RawMessage(`{"finance":{"level":"read","sensitive":true}}`))
	if err != nil {
		t.Fatal(err)
	}
	if !readSensitive.Allows(PermReq{Module: "finance", MinLevel: "read", RequireSensitive: true}) {
		t.Fatal("read+sensitive member could not read sensitive finance")
	}
	if readSensitive.Allows(PermReq{Module: "finance", MinLevel: "operate"}) {
		t.Fatal("read+sensitive member could write finance")
	}

	operatePrivate, err := ResolvePerms("admin", json.RawMessage(`{"finance":{"level":"operate","sensitive":false}}`))
	if err != nil {
		t.Fatal(err)
	}
	if !operatePrivate.Allows(PermReq{Module: "finance", MinLevel: "operate"}) {
		t.Fatal("operate member could not use non-sensitive finance")
	}
	if operatePrivate.Allows(PermReq{Module: "finance", MinLevel: "read", RequireSensitive: true}) || operatePrivate.CanSeeFinanceSensitive() {
		t.Fatal("operate+not-sensitive member could see sensitive finance")
	}
}

func TestTaskLevelAndScopeAreIndependent(t *testing.T) {
	readAll, err := ResolvePerms("viewer", json.RawMessage(`{"task":{"level":"read","scope":"all"}}`))
	if err != nil {
		t.Fatal(err)
	}
	if !readAll.Allows(PermReq{Module: "task", MinLevel: "read"}) || readAll.Allows(PermReq{Module: "task", MinLevel: "operate"}) {
		t.Fatal("task read access did not remain read-only")
	}
	assigned, err := ResolvePerms("operator", json.RawMessage(`{"task":{"level":"operate","scope":"assigned_only"}}`))
	if err != nil {
		t.Fatal(err)
	}
	if !assigned.Allows(PermReq{Module: "task", MinLevel: "operate"}) || assigned.Task.Scope != "assigned_only" {
		t.Fatal("task operation level and assigned scope were not preserved independently")
	}
}

func TestCanGrantChecksEveryEffectivePermission(t *testing.T) {
	caller := DefaultPermsForRole("operator")
	caller.Finance.Level = "operate"
	if !caller.CanGrant(caller) || !caller.CanGrant(DefaultPermsForRole("operator")) {
		t.Fatal("应允许授予相同或更低的权限")
	}
	for _, raw := range []string{
		`{"iot":{"level":"admin"}}`,
		`{"asset":{"level":"admin"}}`,
		`{"task":{"level":"admin","scope":"assigned_only"}}`,
		`{"task":{"level":"read","scope":"all"}}`,
		`{"finance":{"level":"admin","sensitive":false}}`,
		`{"finance":{"level":"none","sensitive":true}}`,
	} {
		target, err := ResolvePerms("operator", []byte(raw))
		if err != nil {
			t.Fatal(err)
		}
		if caller.CanGrant(target) {
			t.Errorf("不应允许越权授予 %s", raw)
		}
		if !DefaultPermsForRole("owner").CanGrant(target) {
			t.Errorf("完整权限应可授予 %s", raw)
		}
	}
}

func TestPermReqAllowsExplicitAlternativeModules(t *testing.T) {
	financeAdmin, err := ResolvePerms("viewer", json.RawMessage(`{"finance":{"level":"admin","sensitive":true}}`))
	if err != nil {
		t.Fatal(err)
	}
	req := PermReq{AnyOf: []PermReq{{Module: "asset", MinLevel: "admin"}, {Module: "finance", MinLevel: "admin"}}}
	if !financeAdmin.Allows(req) {
		t.Fatal("finance admin was denied an enterprise write allowed by either admin module")
	}
	operator, err := ResolvePerms("operator", nil)
	if err != nil {
		t.Fatal(err)
	}
	if operator.Allows(req) {
		t.Fatal("operator unexpectedly satisfied enterprise write alternatives")
	}
}

func TestOwnerCannotBeDowngradedByStoredPermissions(t *testing.T) {
	owner, err := ResolvePerms("owner", json.RawMessage(`{"iot":{"level":"none"},"asset":{"level":"none"},"task":{"level":"none","scope":"assigned_only"},"finance":{"level":"none","sensitive":false}}`))
	if err != nil {
		t.Fatal(err)
	}
	if !owner.Allows(PermReq{Module: "finance", MinLevel: "admin", RequireSensitive: true}) || owner.Task.Scope != "all" {
		t.Fatal("stored permissions downgraded owner access")
	}
}

func TestAllowsFailsClosedForEmptyPermissionRequest(t *testing.T) {
	member, err := ResolvePerms("admin", nil)
	if err != nil {
		t.Fatal(err)
	}
	if member.Allows(PermReq{}) {
		t.Fatal("empty permission requirement unexpectedly granted access")
	}
}

func TestNormalizeReferencesLowercasesEnterpriseUUID(t *testing.T) {
	const enterpriseID = "A1B2C3D4-E5F6-47A8-9ABC-0123456789AB"
	body := map[string]any{"enterprise_id": enterpriseID}
	NormalizeReferences(body)
	if body["enterprise_id"] != "a1b2c3d4-e5f6-47a8-9abc-0123456789ab" {
		t.Fatalf("enterprise reference = %v, want lowercase UUID", body["enterprise_id"])
	}
}
