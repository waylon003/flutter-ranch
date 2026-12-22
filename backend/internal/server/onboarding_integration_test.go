package server

import (
	"context"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

const signupPassword = "signup-test-2026"

func (h *harness) signupBody(email string) gin.H {
	h.t.Helper()
	ch := h.challenge(email, "login")
	return gin.H{"method": "register", "client_id": p.ID(), "accepted_legal_version": "2026-12-10", "challenge_id": ch["challenge_id"], "code": h.sender.code(email), "password": signupPassword}
}

func TestFirstRegistrationOnly(t *testing.T) {
	h := newHarness(t)
	email := "new@example.test"
	body := h.signupBody(email)
	body["time_zone"] = "Australia/Perth"
	result := h.call("POST", "/auth/sessions", "", body, 200)
	token := p.S(result, "access_token")
	id := p.S(result["user"].(map[string]any), "active_ranch_id")
	list := h.array("/ranches", token, "RanchMembership")
	if id == "" || len(list) != 1 || list[0].(map[string]any)["role"] != "owner" {
		t.Fatal("新账号应直接成为唯一默认牧场的所有者")
	}
	ranch := h.call("GET", root(id), token, nil, 200)
	if ranch["name"] != "我的牧场" || ranch["time_zone"] != "Australia/Perth" {
		t.Fatal(ranch)
	}
	for _, key := range []string{"state_code", "locality", "longitude", "latitude", "address"} {
		if ranch[key] != nil {
			t.Fatal("自动创建不能推测位置", key)
		}
	}
	h.call("POST", "/ranches", token, gin.H{"name": "空", "time_zone": "Australia/Sydney"}, 400)
	if len(h.array(root(id)+"/zones", token, "")) != 0 {
		t.Fatal("意外创建分区")
	}
	if n := len(h.array("/ranches", h.passwordLogin(email, signupPassword).token, "RanchMembership")); n != 1 {
		t.Fatal("重登重复创建")
	}
	h.call("DELETE", root(id), token, nil, 204)
	if n := len(h.array("/ranches", h.passwordLogin(email, signupPassword).token, "RanchMembership")); n != 0 {
		t.Fatal("删除后不应补建")
	}
	en := "legacy@example.test"
	ch := h.call("POST", "/auth/challenges", "", gin.H{"identifier": gin.H{"kind": "email", "value": en}, "purpose": "login", "locale": "en-AU"}, 202)
	legacy := h.call("POST", "/auth/sessions", "", gin.H{"client_id": p.ID(), "accepted_legal_version": "2026-12-10", "method": "code", "challenge_id": ch["challenge_id"], "code": h.sender.code(en), "time_zone": "Asia/Shanghai"}, 200)
	r := h.call("GET", root(p.S(legacy["user"].(map[string]any), "active_ranch_id")), p.S(legacy, "access_token"), nil, 200)
	if r["name"] != "My Ranch" || r["time_zone"] != "Australia/Sydney" {
		t.Fatal(r)
	}
}

func TestRegistrationInvitations(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@invite.test")
	a, b := h.ranch(owner), h.ranch(owner)
	invite := func(ranch, email string) map[string]any {
		t.Helper()
		m := h.call("POST", root(ranch)+"/members", owner.token, gin.H{"identifier": gin.H{"kind": "email", "value": email}, "role": "viewer"}, 201)
		if m["user_id"] != nil || m["identifier_hint"] == "staff@example.test" || len(p.S(m, "invitation_code")) != 8 {
			t.Fatal(m)
		}
		return m
	}
	email := "staff@example.test"
	first := invite(a, strings.ToUpper(email))
	second := invite(b, email)
	h.call("DELETE", root(a), owner.token, nil, 409)
	unrelated := h.signupBody("someone@example.test")
	unrelated["invitation_code"] = first["invitation_code"]
	invalid := func(body gin.H) {
		t.Helper()
		if h.call("POST", "/auth/sessions", "", body, 409)["code"] != "INVITATION_INVALID" {
			t.Fatal("错误邀请码应统一拒绝")
		}
	}
	invalid(unrelated)
	body := h.signupBody(email)
	body["invitation_code"] = strings.ToLower(p.S(second, "invitation_code"))
	session := h.call("POST", "/auth/sessions", "", body, 200)
	token := p.S(session, "access_token")
	if p.S(session["user"].(map[string]any), "active_ranch_id") != b {
		t.Fatal("未选中指定牧场")
	}
	list := h.array("/ranches", token, "RanchMembership")
	if len(list) != 1 || list[0].(map[string]any)["role"] != "viewer" || len(h.array("/me/ranch-invitations", token, "Invitation")) != 1 {
		t.Fatal("应仅加入选中牧场并保留其他邀请")
	}
	h.call("DELETE", root(b)+"/members/"+p.S(second, "id"), owner.token, nil, 204)
	if len(h.array("/ranches", h.passwordLogin(email, signupPassword).token, "RanchMembership")) != 0 {
		t.Fatal("被移除后不补建")
	}
	pending := "pending@example.test"
	target := invite(a, pending)
	result := h.call("POST", "/auth/sessions", "", h.signupBody(pending), 200)
	token = p.S(result, "access_token")
	if len(h.array("/ranches", token, "RanchMembership")) != 0 || len(h.array("/me/ranch-invitations", token, "Invitation")) != 1 {
		t.Fatal("未填码时需本人确认")
	}
	h.call("POST", "/me/ranch-invitations/"+p.S(target, "id")+"/accept", token, nil, 200)
	if h.call("GET", "/me", token, nil, 200)["active_ranch_id"] != a {
		t.Fatal("接受后未选中")
	}
	expired := "expired@example.test"
	old := invite(a, expired)
	if _, err := h.pool.Exec(context.Background(), "UPDATE ranch_members SET invitation_expires_at=now()-interval '1 day' WHERE id=$1", old["id"]); err != nil {
		t.Fatal(err)
	}
	retry := h.signupBody(expired)
	retry["invitation_code"] = old["invitation_code"]
	invalid(retry)
	renewed := invite(a, expired)
	h.call("DELETE", root(a)+"/members/"+p.S(renewed, "id"), owner.token, nil, 204)
	retry["invitation_code"] = renewed["invitation_code"]
	invalid(retry)
	delete(retry, "invitation_code")
	if h.call("POST", "/auth/sessions", "", retry, 200)["user"].(map[string]any)["active_ranch_id"] == nil {
		t.Fatal("过期或取消的邀请不能阻止正常注册")
	}
}

func TestExistingAccountAcceptsInvitationByCode(t *testing.T) {
	h := newHarness(t)
	owner := h.login("owner@claim.test")
	target := h.login("worker@claim.test")
	ranch := h.ranch(owner)
	invitation := h.call("POST", root(ranch)+"/members", owner.token, gin.H{
		"identifier": gin.H{"kind": "email", "value": target.email}, "role": "operator",
	}, 201)
	code := p.S(invitation, "invitation_code")
	wrongCode := "FFFFFFFF"
	if strings.EqualFold(code, wrongCode) {
		wrongCode = "00000000"
	}
	h.call("POST", "/me/ranch-invitations/accept-code", target.token, gin.H{"invitation_code": wrongCode}, 409)
	accepted := h.call("POST", "/me/ranch-invitations/accept-code", target.token, gin.H{"invitation_code": code}, 200)
	h.check("RanchMembership", accepted)
	if p.S(accepted["ranch"].(map[string]any), "id") != ranch || accepted["role"] != "operator" {
		t.Fatal("邀请码应加入目标牧场并继承邀请角色", accepted)
	}
	if h.call("GET", "/me", target.token, nil, 200)["active_ranch_id"] != ranch {
		t.Fatal("接受邀请码后未切换到目标牧场")
	}
	if len(h.array("/me/ranch-invitations", target.token, "Invitation")) != 0 {
		t.Fatal("接受后邀请仍待处理")
	}
}
