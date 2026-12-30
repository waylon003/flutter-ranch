package platform

import (
	"context"
	"io"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
)

type originalOnlyStorage struct {
	ObjectStorage
}

func (originalOnlyStorage) Open(context.Context, string) (io.ReadCloser, ObjectInfo, error) {
	return io.NopCloser(strings.NewReader("photo")), ObjectInfo{}, nil
}

func (originalOnlyStorage) PresignGet(_ context.Context, key string, ttl time.Duration) (string, error) {
	return key + "?ttl=" + ttl.String(), nil
}

func TestPhotoDownloadWithoutImageProcessing(t *testing.T) {
	now := time.Now().UTC()
	app := App{Storage: originalOnlyStorage{}, Now: func() time.Time { return now }}
	for _, query := range []string{"", "?variant=original", "?variant=thumb"} {
		c, _ := gin.CreateTestContext(httptest.NewRecorder())
		c.Request = httptest.NewRequest("GET", "/download"+query, nil)
		result, err := app.SignPhotoDownload(&Request{C: c}, "verified/photo")
		if err != nil {
			t.Fatal(err)
		}
		link := result.(gin.H)
		if link["download_url"] != "verified/photo?ttl=5m0s" || link["expires_at"] != now.Add(5*time.Minute) {
			t.Fatalf("原图回退或有效期错误：%v", link)
		}
	}
}

func TestThumbnailSignedQuery(t *testing.T) {
	for _, host := range []string{"oss-ap-southeast-2.aliyuncs.com", "localhost:9000"} {
		s, err := NewS3(S3Config{Endpoint: host, Bucket: "private-photos", AccessKey: "test-key", SecretKey: "test-secret", Region: "ap-southeast-2", Secure: true})
		if err != nil {
			t.Fatal(err)
		}
		for _, thumb := range []bool{false, true} {
			sign := s.PresignGet
			if thumb {
				sign = s.PresignThumbnail
			}
			raw, err := sign(t.Context(), "verified/fixed-assets/asset/photo", 5*time.Minute)
			if err != nil {
				t.Fatal(err)
			}
			u, err := url.Parse(raw)
			if err != nil {
				t.Fatal(err)
			}
			q := u.Query()
			want := ""
			if thumb && host != "localhost:9000" {
				want = "image/resize,m_fill,w_168,h_168/quality,q_80"
			}
			if q.Get("x-oss-process") != want || q.Get("X-Amz-Expires") != "300" || q.Get("X-Amz-Signature") == "" {
				t.Fatalf("签名参数错误：host=%s thumb=%v", host, thumb)
			}
		}
	}
}
