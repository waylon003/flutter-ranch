package server

import (
	"net/http"
	"net/http/httptest"
	testing "testing"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

func TestM0HandlePermKeepsFinanceLevelAndSensitivityIndependent(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m0-perm-owner@example.com")
	readSensitive := h.login("m0-perm-read-sensitive@example.com")
	operatePrivate := h.login("m0-perm-operate-private@example.com")
	ranch := h.ranch(owner)
	readMember := h.join(owner, readSensitive, ranch, "viewer")
	operateMember := h.join(owner, operatePrivate, ranch, "admin")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, readMember,
		`{"finance":{"level":"read","sensitive":true}}`); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, operateMember,
		`{"finance":{"level":"operate","sensitive":false}}`); err != nil {
		t.Fatal(err)
	}
	app := &p.App{DB: h.pool, Contract: h.validator}
	router := gin.New()
	router.Use(apierror.Middleware())
	router.GET("/api/v1/ranches/:ranchId/test-members/:userId/finance-write", func(c *gin.Context) {
		c.Set("identity", p.Identity{UserID: c.Param("userId")})
		c.Next()
	}, app.HandlePerm("", http.StatusOK, p.PermReq{Module: "finance", MinLevel: "operate"}, func(*p.Request) (any, error) {
		return gin.H{"allowed": true}, nil
	}))
	router.GET("/api/v1/ranches/:ranchId/test-members/:userId/finance-sensitive", func(c *gin.Context) {
		c.Set("identity", p.Identity{UserID: c.Param("userId")})
		c.Next()
	}, app.HandlePerm("", http.StatusOK, p.PermReq{Module: "finance", MinLevel: "read", RequireSensitive: true}, func(*p.Request) (any, error) {
		return gin.H{"allowed": true}, nil
	}))

	request := func(path string) *httptest.ResponseRecorder {
		t.Helper()
		response := httptest.NewRecorder()
		router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, path, nil))
		return response
	}
	for _, path := range []string{
		"/api/v1/ranches/" + ranch + "/test-members/" + readSensitive.id + "/finance-write",
		"/api/v1/ranches/" + ranch + "/test-members/" + operatePrivate.id + "/finance-sensitive",
	} {
		if response := request(path); response.Code != http.StatusForbidden {
			t.Errorf("GET %s returned %d %s, want 403", path, response.Code, response.Body)
		}
	}
}

func TestM0MemberPermissionsRoundTripWithOwnerAndAdminGuards(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m0-member-owner@example.com")
	admin := h.login("m0-member-admin@example.com")
	viewer := h.login("m0-member-viewer@example.com")
	ranch := h.ranch(owner)
	adminMember := h.join(owner, admin, ranch, "admin")
	viewerMember := h.join(owner, viewer, ranch, "viewer")

	custom := gin.H{
		"iot": gin.H{"level": "none"}, "asset": gin.H{"level": "read"},
		"task":    gin.H{"level": "read", "scope": "all"},
		"finance": gin.H{"level": "read", "sensitive": true},
	}
	updated := h.call("PATCH", root(ranch)+"/members/"+viewerMember, owner.token, gin.H{"module_perms": custom}, 200)
	if updated["module_perms"] == nil || updated["effective_perms"] == nil {
		t.Fatalf("member response omitted raw or effective permissions: %#v", updated)
	}
	rows := h.array(root(ranch)+"/members", owner.token, "Member")
	found := false
	for _, raw := range rows {
		member := raw.(map[string]any)
		if member["id"] == viewerMember {
			found = true
			effective := member["effective_perms"].(map[string]any)
			finance := effective["finance"].(map[string]any)
			if finance["level"] != "read" || finance["sensitive"] != true {
				t.Fatalf("member list returned wrong effective permissions: %#v", effective)
			}
		}
	}
	if !found {
		t.Fatal("updated member was missing from member list")
	}
	h.call("PATCH", root(ranch)+"/members/"+adminMember, admin.token, gin.H{"module_perms": custom}, 403)
	for _, raw := range rows {
		member := raw.(map[string]any)
		if member["role"] == "owner" {
			h.call("PATCH", root(ranch)+"/members/"+p.S(member, "id"), owner.token, gin.H{"module_perms": custom}, 403)
		}
	}
	h.call("PATCH", root(ranch)+"/members/"+viewerMember, owner.token, gin.H{"module_perms": gin.H{"finance": gin.H{"level": "root", "sensitive": true}}}, 400)
}

func TestM0EnterpriseRoutesUseTenantScopeAndEitherAdministratorPermission(t *testing.T) {
	h := newHarness(t)
	owner := h.login("m0-enterprise-owner@example.com")
	financeAdmin := h.login("m0-enterprise-finance@example.com")
	operator := h.login("m0-enterprise-operator@example.com")
	ranch := h.ranch(owner)
	financeMember := h.join(owner, financeAdmin, ranch, "viewer")
	h.join(owner, operator, ranch, "operator")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=$2::jsonb WHERE id=$1`, financeMember,
		`{"iot":{"level":"none"},"asset":{"level":"none"},"task":{"level":"none","scope":"assigned_only"},"finance":{"level":"admin","sensitive":true}}`); err != nil {
		t.Fatal(err)
	}

	path := "/api/v1/ranches/" + ranch + "/enterprises"
	created := h.call("POST", path, owner.token, gin.H{"name": "Merino Breeding", "category": "SHEEP", "unit_basis": "HEAD"}, 201)
	id := p.S(created, "id")
	h.array(path, financeAdmin.token, "Enterprise")
	otherRanch := h.ranch(owner)
	otherEnterprise := h.call("POST", "/api/v1/ranches/"+otherRanch+"/enterprises", owner.token, gin.H{"name": "Other Ranch", "category": "CATTLE", "unit_basis": "HEAD"}, 201)
	h.call("PATCH", path+"/"+p.S(otherEnterprise, "id"), owner.token, gin.H{"name": "Cross ranch"}, 404)
	updated := h.call("PATCH", path+"/"+id, financeAdmin.token, gin.H{"name": "Merino Ewes", "is_active": false}, 200)
	if updated["name"] != "Merino Ewes" || updated["is_active"] != false {
		t.Fatalf("enterprise patch returned %#v", updated)
	}
	h.call("POST", path, operator.token, gin.H{"name": "Unauthorized", "category": "SHEEP", "unit_basis": "HEAD"}, 403)
	h.call("PATCH", path+"/"+p.ID(), financeAdmin.token, gin.H{"is_active": true}, 404)
	h.call("POST", path, owner.token, gin.H{"name": "Merino Ewes", "category": "SHEEP", "unit_basis": "HEAD"}, 409)
	deletion := h.call("DELETE", root(otherRanch), owner.token, nil, 409)
	if deletion["code"] != "RANCH_NOT_EMPTY" {
		t.Fatalf("ranch with enterprises returned error %#v, want RANCH_NOT_EMPTY", deletion)
	}
}

func TestM0HandlePermRejectsRoutesWithoutRanchScope(t *testing.T) {
	h := newHarness(t)
	app := &p.App{DB: h.pool, Contract: h.validator}
	router := gin.New()
	router.Use(apierror.Middleware())
	called := false
	router.GET("/api/v1/enterprises", app.HandlePerm("", http.StatusOK, p.PermReq{Module: "asset", MinLevel: "read"}, func(*p.Request) (any, error) {
		called = true
		return gin.H{"allowed": true}, nil
	}))
	response := httptest.NewRecorder()
	router.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/api/v1/enterprises", nil))
	if response.Code != http.StatusBadRequest || called {
		t.Fatalf("unscoped permission route returned %d and handlerCalled=%v, want 400 and no handler call", response.Code, called)
	}
}
