package server

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestFinanceReceiptUploadCompleteReplayAndPrivateDownload(t *testing.T) {
	h := newHarness(t)
	owner, operator, viewer := h.login("finance-receipts-owner@example.com"), h.login("finance-receipts-operator@example.com"), h.login("finance-receipts-viewer@example.com")
	ranch := h.ranch(owner)
	operatorMember := h.join(owner, operator, ranch, "operator")
	viewerMember := h.join(owner, viewer, ranch, "viewer")
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=jsonb_set(coalesce(module_perms,'{}'::jsonb),'{finance}','{"level":"operate","sensitive":false}') WHERE ranch_id=$1 AND id=$2`, ranch, operatorMember); err != nil {
		t.Fatal(err)
	}
	if _, err := h.pool.Exec(t.Context(), `UPDATE ranch_members SET module_perms=jsonb_set(coalesce(module_perms,'{}'::jsonb),'{finance}','{"level":"read","sensitive":true}') WHERE ranch_id=$1 AND id=$2`, ranch, viewerMember); err != nil {
		t.Fatal(err)
	}
	base := assetRoot(ranch) + "/finance"
	h.call("POST", base+"/templates/apply", owner.token, gin.H{"template": "AU_LIVESTOCK_ONLY"}, 201)
	accounts := h.array(base+"/accounts", owner.token, "")
	if len(accounts) == 0 {
		t.Fatal("finance template did not create accounts")
	}
	account := accounts[0].(map[string]any)
	photo := []byte("private invoice")
	input := gin.H{"content_type": "image/jpeg", "byte_size": len(photo), "sha256": p.Digest(string(photo))}
	h.call("POST", base+"/receipts/sign-upload", viewer.token, input, 403)
	h.call("POST", base+"/receipts/sign-upload", operator.token, gin.H{"content_type": "image/jpeg", "byte_size": len(photo), "sha256": "bad"}, 400)
	up := h.call("POST", base+"/receipts/sign-upload", operator.token, input, 201)
	for _, key := range []string{"upload_id", "upload_url", "method", "headers", "expires_at", "completion_token"} {
		if up[key] == nil {
			t.Fatalf("upload response missing %s: %#v", key, up)
		}
	}
	if up["method"] != "PUT" {
		t.Fatalf("unexpected method: %#v", up)
	}
	h.put(up, photo)
	completePath := base + "/receipts/" + p.S(up, "upload_id") + "/complete"
	verified := h.call("POST", completePath, operator.token, gin.H{"completion_token": up["completion_token"]}, 200)
	if verified["object_key"] != "verified/finance/"+ranch+"/"+p.S(up, "upload_id") {
		t.Fatal(verified)
	}
	clientUUID := p.ID()
	txBody := gin.H{"client_uuid": clientUUID, "tx_date": "2026-12-24", "direction": "OUT", "amount": 12.5, "account_id": account["id"], "receipt_photos": []string{p.S(verified, "object_key")}}
	tx := h.call("POST", base+"/transactions", operator.token, txBody, 201)
	replayed := h.call("POST", base+"/transactions", operator.token, txBody, 201)
	if tx["id"] != replayed["id"] {
		t.Fatalf("client UUID replay created duplicate: %v / %v", tx, replayed)
	}
	photoID := p.S(up, "upload_id")
	downPath := base + "/transactions/" + p.S(tx, "id") + "/receipts/" + photoID + "/download"
	h.call("GET", base+"/transactions/"+p.ID()+"/receipts/"+photoID+"/download", viewer.token, nil, 404)
	downloadResponse := h.request("GET", downPath, viewer.token, nil, nil)
	h.download(downPath+"?variant=thumb", viewer.token, photo)
	h.call("GET", downPath+"?variant=invalid", viewer.token, nil, 400)
	if downloadResponse.Code != 200 {
		t.Fatalf("download rejected: %s", downloadResponse.Body.String())
	}
	var signed map[string]any
	if err := json.NewDecoder(downloadResponse.Body).Decode(&signed); err != nil {
		t.Fatal(err)
	}
	response, err := http.Get(p.S(signed, "download_url"))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	got, err := io.ReadAll(response.Body)
	if err != nil || !bytes.Equal(got, photo) {
		t.Fatalf("private receipt differs: %q %v", got, err)
	}
	txPath := base + "/transactions/" + p.S(tx, "id")
	h.call("PATCH", txPath, viewer.token, gin.H{"receipt_photos": []string{}}, 403)
	h.call("PATCH", txPath, operator.token, gin.H{"receipt_photos": []string{}}, 200)
	h.call("GET", downPath, viewer.token, nil, 404)
	h.call("PATCH", txPath, operator.token, gin.H{"receipt_photos": txBody["receipt_photos"]}, 200)
	h.call("PATCH", txPath, operator.token, gin.H{"description": "保留凭证"}, 200)
	h.call("GET", downPath, viewer.token, nil, 200)
	h.call("POST", completePath, owner.token, gin.H{"completion_token": up["completion_token"]}, 404)
}
