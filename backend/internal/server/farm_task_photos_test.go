package server

import (
	"bytes"
	"io"
	"net/http"
	"testing"

	"github.com/gin-gonic/gin"
	p "moxton-ranch/backend/internal/platform"
)

func TestFarmTaskPrivatePhotos(t *testing.T) {
	h := newHarness(t)
	owner, worker, viewer := h.login("photos-owner@example.com"), h.login("photos-worker@example.com"), h.login("photos-viewer@example.com")
	ranch, other := h.ranch(owner), h.ranch(owner)
	member := h.join(owner, worker, ranch, "operator")
	h.join(owner, viewer, ranch, "viewer")
	base := taskRoot(ranch)
	task := h.call("POST", base, owner.token, gin.H{"title": "Fence", "assignee_user_id": worker.id}, 201)
	id := p.S(task, "id")
	path := base + "/" + id
	unassigned := base + "/" + p.S(h.call("POST", base, owner.token, gin.H{"title": "Another"}, 201), "id")
	data := []byte("field photo")
	input := gin.H{"content_type": "image/jpeg", "byte_size": len(data), "sha256": p.Digest(string(data))}
	sign := path + "/photo-uploads"
	h.call("POST", taskRoot(other)+"/"+id+"/photo-uploads", owner.token, input, 404)
	h.call("POST", unassigned+"/photo-uploads", worker.token, input, 404)
	h.call("POST", sign, viewer.token, input, 403)
	h.call("POST", sign, worker.token, gin.H{"content_type": "image/jpeg", "byte_size": 1, "sha256": "bad"}, 400)
	upload := h.call("POST", sign, worker.token, input, 201)
	photo := p.S(upload, "upload_id")
	complete := "/photo-uploads/" + photo + "/complete"
	token := gin.H{"completion_token": upload["completion_token"]}
	download := "/photos/" + photo + "/download"
	h.call("GET", path+download, worker.token, nil, 404)
	h.call("POST", path+complete, owner.token, token, 404)
	h.call("POST", path+complete, worker.token, gin.H{"completion_token": p.Digest("invalid")}, 404)
	if err := h.storage.Put(t.Context(), "staging/"+photo, bytes.NewReader(bytes.Repeat([]byte("x"), len(data))), int64(len(data)), "image/jpeg"); err != nil {
		t.Fatal(err)
	}
	h.call("POST", path+complete, worker.token, token, 409)
	h.call("GET", path+download, worker.token, nil, 404)
	// 即便旧同步接口传入格式正确的对象路径，未校验的照片也不能下载或跳过完成校验。
	h.call("POST", base+"/sync-batch", worker.token, gin.H{"items": []any{gin.H{"id": id, "photos": []string{"verified/tasks/" + id + "/" + photo}}}}, 200)
	h.call("GET", path+download, worker.token, nil, 404)
	h.call("POST", path+complete, worker.token, token, 409)
	h.call("POST", base+"/sync-batch", worker.token, gin.H{"items": []any{gin.H{"id": id, "photos": []string{}}}}, 200)
	h.put(upload, data)
	if _, err := h.pool.Exec(t.Context(), "UPDATE farm_tasks SET assignee_user_id=NULL WHERE id=$1", id); err != nil {
		t.Fatal(err)
	}
	h.call("POST", path+complete, worker.token, token, 404)
	if _, err := h.pool.Exec(t.Context(), "UPDATE farm_tasks SET assignee_user_id=$2 WHERE id=$1", id, worker.id); err != nil {
		t.Fatal(err)
	}
	result := h.call("POST", path+complete, worker.token, token, 200)
	if result["photo_id"] != photo || result["object_key"] != "verified/tasks/"+id+"/"+photo {
		t.Fatal(result)
	}
	if retry := h.call("POST", sign, worker.token, input, 201); retry["upload_id"] != photo {
		t.Fatal("重签改变了照片 ID")
	}
	h.call("POST", path+complete, worker.token, token, 200)
	h.call("GET", unassigned+download, worker.token, nil, 404)
	h.call("GET", taskRoot(other)+"/"+id+download, owner.token, nil, 404)
	h.call("POST", base+"/sync-batch", worker.token, gin.H{"items": []any{gin.H{"id": id, "client_uuid": p.ID(), "status": "DONE"}}}, 200)
	got := h.array(base, worker.token, "FarmTask")
	if len(got) != 1 || len(got[0].(map[string]any)["photos"].([]any)) != 1 {
		t.Fatal(got)
	}
	h.call("POST", sign, worker.token, input, 409)
	h.call("POST", path+complete, worker.token, token, 200)
	signed := h.call("GET", path+download, viewer.token, nil, 200)
	h.download(path+download+"?variant=thumb", viewer.token, data)
	h.call("GET", path+download+"?variant=invalid", viewer.token, nil, 400)
	response, err := http.Get(p.S(signed, "download_url"))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	raw, err := io.ReadAll(response.Body)
	if err != nil || !bytes.Equal(raw, data) {
		t.Fatal("下载内容不一致", err)
	}
	if _, err := h.pool.Exec(t.Context(), "UPDATE farm_tasks SET assignee_user_id=NULL WHERE id=$1", id); err != nil {
		t.Fatal(err)
	}
	h.call("GET", path+download, worker.token, nil, 404)
	h.call("DELETE", root(ranch)+"/members/"+member, owner.token, nil, 204)
	h.call("POST", path+complete, worker.token, token, 404)
}
