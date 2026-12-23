package server

import (
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestMemberGrantLimits(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@grant.test")
	admin := h.login("admin@grant.test")
	ranch := h.ranch(owner)
	members := root(ranch) + "/members"
	adminID := h.join(owner, admin, ranch, "admin")
	forbidden := func(method, path string, body gin.H) {
		t.Helper()
		if got := h.call(method, path, admin.token, body, 403); got["code"] != "FORBIDDEN" {
			t.Fatalf("越权应返回 FORBIDDEN，收到 %v", got)
		}
	}
	email := gin.H{"kind": "email", "value": "pending@grant.test"}
	for _, role := range []string{"viewer", "operator"} {
		id := h.join(owner, h.login(role+"@grant.test"), ranch, role)
		for _, finance := range []gin.H{
			{"level": "read", "sensitive": true},
			{"level": "none", "sensitive": true},
			{"level": "admin", "sensitive": false},
		} {
			perms := gin.H{"finance": finance}
			forbidden("PATCH", members+"/"+id, gin.H{"module_perms": perms})
			forbidden("POST", members, gin.H{"identifier": email, "role": role, "module_perms": perms})
		}
	}
	h.call("POST", members, owner.token, gin.H{"identifier": email, "role": "viewer",
		"module_perms": gin.H{"finance": gin.H{"level": "read"}}}, 400)

	// 限制管理员自身范围后，即使未传 task，角色默认值也不能突破上限。
	limited := gin.H{"task": gin.H{"level": "operate", "scope": "assigned_only"}}
	h.call("PATCH", members+"/"+adminID, owner.token, gin.H{"module_perms": limited}, 200)
	forbidden("POST", members, gin.H{"identifier": email, "role": "viewer"})
	invited := h.call("POST", members, admin.token, gin.H{"identifier": email, "role": "viewer", "module_perms": limited}, 201)
	path := members + "/" + p.S(invited, "id")
	forbidden("PATCH", path, gin.H{"module_perms": nil})
	forbidden("PATCH", path, gin.H{"module_perms": gin.H{"iot": gin.H{"level": "read"}}})
	h.call("PATCH", path, admin.token, gin.H{"role": "operator", "module_perms": nil}, 200)
	forbidden("PATCH", path, gin.H{"role": "viewer"})

	// 只改角色时仍需检查保留的覆盖项。
	privileged := gin.H{"finance": gin.H{"level": "admin", "sensitive": true}}
	h.call("PATCH", path, owner.token, gin.H{"module_perms": privileged}, 200)
	forbidden("PATCH", path, gin.H{"role": "operator"})
	h.call("PATCH", path, admin.token, gin.H{"module_perms": nil}, 200)
}

func TestUnregisteredMemberAcceptsInvitationByCode(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@new-member.test")
	ranch := h.ranch(owner)
	members := root(ranch) + "/members"
	email := "new@new-member.test"
	custom := gin.H{"finance": gin.H{"level": "read", "sensitive": true}}
	invite := h.call("POST", members, owner.token, gin.H{
		"identifier": gin.H{"kind": "email", "value": strings.ToUpper(email)},
		"role":       "operator", "module_perms": custom,
	}, 201)
	if invite["user_id"] != nil || string(p.JSON(invite["module_perms"])) != string(p.JSON(custom)) {
		t.Fatalf("邀请应保留原始覆盖项并等待注册：%v", invite)
	}
	session := h.call("POST", "/auth/sessions", "", h.signupBody(email), 200)
	token := p.S(session, "access_token")
	uid := session["user"].(map[string]any)["id"]
	checkMember := func(status string) {
		t.Helper()
		for _, row := range h.array(members, owner.token, "Member") {
			m := row.(map[string]any)
			if m["id"] == invite["id"] && m["user_id"] == uid && m["status"] == status {
				return
			}
		}
		t.Fatalf("未找到回绑到注册账号的 %s 成员", status)
	}
	checkMember("invited")
	code := gin.H{"invitation_code": strings.ToLower(p.S(invite, "invitation_code"))}
	accepted := h.call("POST", "/me/ranch-invitations/accept-code", token, code, 200)
	checkMember("active")
	perms := accepted["effective_perms"].(map[string]any)
	if accepted["ranch"].(map[string]any)["id"] != ranch || accepted["role"] != "operator" ||
		string(p.JSON(perms["finance"])) != string(p.JSON(custom["finance"])) ||
		perms["task"].(map[string]any)["scope"] != "assigned_only" {
		t.Fatalf("接受后未保留邀请角色和权限：%v", accepted)
	}
}

func TestInvitationCodeClaimsOnlyMatchingUnboundEmail(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@unbound.test")
	ranch := h.ranch(owner)
	email := "worker@unbound.test"
	body := gin.H{"identifier": gin.H{"kind": "email", "value": email}, "role": "viewer"}
	invite := h.call("POST", root(ranch)+"/members", owner.token, body, 201)
	expired := h.call("POST", root(h.ranch(owner))+"/members", owner.token, body, 201)
	if _, err := h.pool.Exec(t.Context(), "UPDATE ranch_members SET invitation_expires_at=now()-interval '1 day' WHERE id=$1", expired["id"]); err != nil {
		t.Fatal(err)
	}
	code := gin.H{"invitation_code": invite["invitation_code"]}
	const path = "/me/ranch-invitations/accept-code"
	h.call("POST", path, owner.token, code, 409)
	// login 夹具直接插入已有账号，模拟未经过注册自动回绑的历史邀请。
	target := h.login(email)
	expiredCode := gin.H{"invitation_code": expired["invitation_code"]}
	if got := h.call("POST", path, target.token, expiredCode, 409); got["code"] != "INVITATION_EXPIRED" {
		t.Fatalf("已过期邀请应拒绝认领：%v", got)
	}
	var unbound bool
	if err := h.pool.QueryRow(t.Context(), "SELECT user_id IS NULL AND invitation_hint IS NOT NULL FROM ranch_members WHERE id=$1", expired["id"]).Scan(&unbound); err != nil || !unbound {
		t.Fatalf("过期邀请不应回绑：%v", err)
	}
	h.call("POST", path, target.token, code, 200)
	h.call("POST", path, target.token, code, 409)
	var bound bool
	if err := h.pool.QueryRow(t.Context(), `SELECT user_id=$2 AND status='active' AND invitation_hint IS NULL
		AND invitation_digest IS NULL FROM ranch_members WHERE id=$1`, invite["id"], target.id).Scan(&bound); err != nil || !bound {
		t.Fatalf("邀请码未正确认领：%v", err)
	}
}
