package platform

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/minio/minio-go/v7"
	"github.com/minio/minio-go/v7/pkg/credentials"
)

type ObjectInfo struct {
	Size        int64
	ContentType string
}

// ObjectStorage 使用服务端配置的私有桶；调用者只能使用服务端生成的 key。
type ObjectStorage interface {
	PresignPut(context.Context, string, string, int64, string, time.Duration) (string, map[string]string, error)
	Open(context.Context, string) (io.ReadCloser, ObjectInfo, error)
	Put(context.Context, string, io.Reader, int64, string) error
	PresignGet(context.Context, string, time.Duration) (string, error)
}

// 可选能力。普通对象存储无需实现图片处理。
type ThumbnailStorage interface {
	PresignThumbnail(context.Context, string, time.Duration) (string, error)
}

type S3Config struct {
	Endpoint, AccessKey, SecretKey, SessionToken, Region, Bucket string
	Secure, PathStyle                                            bool
}
type S3Storage struct {
	client *minio.Client
	bucket string
	oss    bool
}

func NewS3(cfg S3Config) (*S3Storage, error) {
	if cfg.Endpoint == "" || cfg.Bucket == "" || cfg.AccessKey == "" || cfg.SecretKey == "" {
		return nil, errors.New("S3 endpoint, bucket and credentials are required")
	}
	lookup := minio.BucketLookupAuto
	if cfg.PathStyle {
		lookup = minio.BucketLookupPath
	}
	client, err := minio.New(cfg.Endpoint, &minio.Options{Creds: credentials.NewStaticV4(cfg.AccessKey, cfg.SecretKey, cfg.SessionToken), Secure: cfg.Secure, Region: cfg.Region, BucketLookup: lookup, MaxRetries: 2})
	if err != nil {
		return nil, errors.New("invalid S3 configuration")
	}
	host := strings.ToLower(client.EndpointURL().Hostname())
	oss := strings.HasPrefix(host, "oss-") && strings.HasSuffix(host, ".aliyuncs.com")
	return &S3Storage{client: client, bucket: cfg.Bucket, oss: oss}, nil
}
func (s *S3Storage) PresignPut(ctx context.Context, key, contentType string, size int64, hash string, ttl time.Duration) (string, map[string]string, error) {
	raw, err := hex.DecodeString(hash)
	if err != nil || len(raw) != 32 {
		return "", nil, Validation()
	}
	headers := map[string]string{"Content-Type": contentType, "Content-Length": strconv.FormatInt(size, 10), "X-Amz-Checksum-Sha256": base64.StdEncoding.EncodeToString(raw)}
	extra := http.Header{}
	for k, v := range headers {
		extra.Set(k, v)
	}
	u, err := s.client.PresignHeader(ctx, http.MethodPut, s.bucket, key, ttl, url.Values{}, extra)
	if err != nil {
		return "", nil, err
	}
	return u.String(), headers, nil
}
func (s *S3Storage) Open(ctx context.Context, key string) (io.ReadCloser, ObjectInfo, error) {
	obj, err := s.client.GetObject(ctx, s.bucket, key, minio.GetObjectOptions{})
	if err != nil {
		return nil, ObjectInfo{}, err
	}
	info, err := obj.Stat()
	if err != nil {
		_ = obj.Close()
		return nil, ObjectInfo{}, err
	}
	return obj, ObjectInfo{info.Size, info.ContentType}, nil
}
func (s *S3Storage) Put(ctx context.Context, key string, r io.Reader, size int64, ctype string) error {
	_, err := s.client.PutObject(ctx, s.bucket, key, r, size, minio.PutObjectOptions{ContentType: ctype, DisableMultipart: true})
	return err
}
func (s *S3Storage) PresignGet(ctx context.Context, key string, ttl time.Duration) (string, error) {
	return s.presign(ctx, key, ttl, nil)
}

func (s *S3Storage) PresignThumbnail(ctx context.Context, key string, ttl time.Duration) (string, error) {
	if !s.oss {
		return s.PresignGet(ctx, key, ttl)
	}
	// 处理参数必须在签名前传入，不能追加到已签发的 URL。
	return s.presign(ctx, key, ttl, url.Values{"x-oss-process": {"image/resize,m_fill,w_168,h_168/quality,q_80"}})
}

func (s *S3Storage) presign(ctx context.Context, key string, ttl time.Duration, params url.Values) (string, error) {
	u, err := s.client.PresignedGetObject(ctx, s.bucket, key, ttl, params)
	if err != nil {
		return "", err
	}
	return u.String(), nil
}

// ValidateObject 对实际读取的字节计算摘要，然后将同一份已校验数据写到无直传权限的 key。
// 不使用客户端元数据、ETag 或对象复制代替实际摘要，避免检查与使用之间被重传替换。
func ValidateObject(ctx context.Context, s ObjectStorage, source, dest, ctype string, size int64, expected string) error {
	if s == nil {
		return errors.New("object storage unavailable")
	}
	body, info, err := s.Open(ctx, source)
	if err != nil {
		return Conflict("PHOTO_UPLOAD_MISMATCH")
	}
	defer body.Close()
	if info.Size != size || info.ContentType != ctype {
		return Conflict("PHOTO_UPLOAD_MISMATCH")
	}
	f, err := os.CreateTemp("", "moxton-object-*")
	if err != nil {
		return err
	}
	defer func() { _ = f.Close(); _ = os.Remove(f.Name()) }()
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(f, h), io.LimitReader(body, size+1))
	if err != nil {
		return err
	}
	if n != size || hex.EncodeToString(h.Sum(nil)) != expected {
		return Conflict("PHOTO_UPLOAD_MISMATCH")
	}
	if _, err := f.Seek(0, io.SeekStart); err != nil {
		return err
	}
	return s.Put(ctx, dest, f, size, ctype)
}
