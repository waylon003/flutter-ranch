package server

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"github.com/gin-gonic/gin"
	"io"
	"moxton-ranch/backend/internal/device_wool"
	p "moxton-ranch/backend/internal/platform"
	"net/http"
	"testing"
)

func TestCameraLocalSessionsAndVerifiedBackup(t *testing.T) {
	h := newHarness(t)
	a := h.login("counter-owner@example.com")
	ranch := h.ranch(a)
	viewer := h.login("counter-view@example.com")
	h.join(a, viewer, ranch, "viewer")
	other := h.ranch(a)
	sn := "WOOL-002"
	now := h.clock.Load() / 1000000000
	claim := gin.H{"device_sn": sn, "name": "测试数羊仪", "product_type": "ai_camera", "claim_proof": h.proof(a, ranch, sn)}
	h.call("POST", root(ranch)+"/devices", a.token, claim, 409)
	body := device_wool.ClaimPayload{Version: 1, ProductType: "ai_camera", DeviceSN: sn, RanchID: ranch, UserID: a.id, Nonce: p.Secret(), IssuedAt: now, ExpiresAt: now + 60}
	raw := base64.RawURLEncoding.EncodeToString(p.JSON(body))
	claim["claim_proof"] = raw + "." + base64.RawURLEncoding.EncodeToString(ed25519.Sign(h.key, []byte(raw)))
	device := h.call("POST", root(ranch)+"/devices", a.token, claim, 201)
	if device["product_type"] != "ai_camera" {
		t.Fatal(device)
	}
	id := p.S(device, "id")
	h.call("POST", root(ranch)+"/wool-batches", a.token, gin.H{"device_id": id, "source_batch_id": 1, "name": "拒绝混用"}, 400)
	path := "/devices/" + id + "/camera-sessions"
	h.call("GET", root(other)+path, a.token, nil, 404)
	path = root(ranch) + path
	session := gin.H{"session_id": 17, "started_at_ms": 1710000000000, "ended_at_ms": 1710000005000, "total": 35}
	h.call("POST", path, viewer.token, session, 403)
	out := h.call("POST", path, a.token, session, 200)
	h.call("POST", path, a.token, session, 200)
	session["total"] = 36
	h.call("POST", path, a.token, session, 409)
	session["session_id"] = 18
	h.call("POST", path, a.token, session, 200)
	h.call("POST", path, a.token, gin.H{"session_id": 40, "started_at_ms": 0, "ended_at_ms": 0, "total": nil}, 200)
	h.call("POST", path, a.token, gin.H{"session_id": 41, "started_at_ms": 0, "ended_at_ms": 0, "total": 0}, 400)
	page := h.call("GET", path+"?limit=1", viewer.token, nil, 200)
	if p.S(page, "next_cursor") == "" {
		t.Fatal(page)
	}
	h.call("GET", path+"?cursor="+p.S(page, "next_cursor"), viewer.token, nil, 200)
	data := []byte("camera-video-fixture")
	sum := sha256.Sum256(data)
	media := gin.H{"source_video_id": 1, "duration_ms": 5000, "count_total": 35, "byte_size": len(data), "sha256": hex.EncodeToString(sum[:])}
	base := path + "/" + p.S(out, "id")
	u := h.call("POST", base+"/video-uploads", a.token, media, 200)
	done := base + "/video-uploads/" + p.S(u, "upload_id") + "/complete"
	token := gin.H{"completion_token": u["completion_token"]}
	h.call("POST", done, a.token, token, 409)
	h.put(u, data)
	v := h.call("POST", done, a.token, token, 200)
	h.call("POST", done, a.token, token, 200)
	link := base + "/videos/" + p.S(v, "id") + "/download"
	h.call("GET", link, viewer.token, nil, 403)
	dl := h.call("GET", link, a.token, nil, 200)
	response, err := http.Get(p.S(dl, "download_url"))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(response.Body)
	if err != nil || string(payload) != string(data) {
		t.Fatal("video download mismatch")
	}
}
