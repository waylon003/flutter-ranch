package auth_system

import (
	"net/http"
	"testing"
)

func TestGuardRanchAccess(t *testing.T) {
	principal := &Principal{UserID: "user-1", RanchRoles: map[string]Role{"ranch-1": RoleAdmin, "ranch-2": RoleViewer}}
	for _, test := range []struct {
		name, requestedRanch, resourceRanch string
		principal                           *Principal
		allowed                             []Role
		wantStatus                          int
	}{
		{"authorized admin", "ranch-1", "ranch-1", principal, []Role{RoleOwner, RoleAdmin}, 0},
		{"owner permission is not inherited", "ranch-1", "ranch-1", principal, []Role{RoleOwner}, http.StatusForbidden},
		{"in-ranch denied role", "ranch-2", "ranch-2", principal, []Role{RoleOwner, RoleAdmin}, http.StatusForbidden},
		{"different tenant resource", "ranch-1", "ranch-2", principal, []Role{RoleViewer}, http.StatusNotFound},
		{"no ranch membership", "ranch-3", "ranch-3", principal, []Role{RoleOwner}, http.StatusNotFound},
		{"no principal", "ranch-1", "ranch-1", nil, []Role{RoleViewer}, http.StatusUnauthorized},
		{"no permitted roles", "ranch-1", "ranch-1", principal, nil, http.StatusForbidden},
		{"invalid role", "ranch-1", "ranch-1", &Principal{RanchRoles: map[string]Role{"ranch-1": "superuser"}}, []Role{RoleOwner}, http.StatusForbidden},
	} {
		t.Run(test.name, func(t *testing.T) {
			err := GuardRanchAccess(test.principal, test.requestedRanch, test.resourceRanch, test.allowed...)
			if test.wantStatus == 0 && err != nil || test.wantStatus != 0 && (err == nil || err.Status != test.wantStatus) {
				t.Fatalf("got error %v, want status %d", err, test.wantStatus)
			}
		})
	}
}

func TestPhaseOneRolePolicy(t *testing.T) {
	for _, test := range []struct {
		name       string
		check      func(*Principal, string, string) *APIError
		role       Role
		wantStatus int
	}{
		{"all roles can read", RequireRead, RoleViewer, 0},
		{"operator can upload", RequireImportAndUpload, RoleOperator, 0},
		{"viewer cannot upload", RequireImportAndUpload, RoleViewer, http.StatusForbidden},
		{"admin can maintain", RequireMaintainZoneFlockDevice, RoleAdmin, 0},
		{"operator cannot maintain", RequireMaintainZoneFlockDevice, RoleOperator, http.StatusForbidden},
		{"only owner edits ranch settings", RequireEditRanchAndAdminRoles, RoleAdmin, http.StatusForbidden},
		{"owner edits ranch settings", RequireEditRanchAndAdminRoles, RoleOwner, 0},
	} {
		t.Run(test.name, func(t *testing.T) {
			member := &Principal{UserID: "user-1", RanchRoles: map[string]Role{"ranch-1": test.role}}
			err := test.check(member, "ranch-1", "ranch-1")
			if test.wantStatus == 0 && err != nil || test.wantStatus != 0 && (err == nil || err.Status != test.wantStatus) {
				t.Fatalf("got error %v, want status %d", err, test.wantStatus)
			}
		})
	}
}

func TestInviteMemberPolicy(t *testing.T) {
	for _, test := range []struct {
		name        string
		memberRole  Role
		invitedRole Role
		wantStatus  int
	}{
		{"owner invites admin", RoleOwner, RoleAdmin, 0},
		{"admin invites admin", RoleAdmin, RoleAdmin, http.StatusForbidden},
		{"admin invites operator", RoleAdmin, RoleOperator, 0},
		{"admin invites viewer", RoleAdmin, RoleViewer, 0},
		{"operator cannot invite", RoleOperator, RoleViewer, http.StatusForbidden},
		{"viewer cannot invite", RoleViewer, RoleOperator, http.StatusForbidden},
		{"cannot invite owner", RoleOwner, RoleOwner, http.StatusForbidden},
	} {
		t.Run(test.name, func(t *testing.T) {
			member := &Principal{UserID: "user-1", RanchRoles: map[string]Role{"ranch-1": test.memberRole}}
			err := RequireInviteMember(member, "ranch-1", "ranch-1", test.invitedRole)
			if test.wantStatus == 0 && err != nil || test.wantStatus != 0 && (err == nil || err.Status != test.wantStatus) {
				t.Fatalf("got error %v, want status %d", err, test.wantStatus)
			}
		})
	}
}
