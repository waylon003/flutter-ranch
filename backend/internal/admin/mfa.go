package admin

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base32"
	"encoding/binary"
	"fmt"
	"math/big"
	"net/url"
	"time"

	"github.com/gin-gonic/gin"
	"moxton-ranch/backend/internal/apierror"
	p "moxton-ranch/backend/internal/platform"
)

type pendingMFA struct {
	ID, Email, EmailDigest string
	Version                int64
	Seed                   []byte
	Attempts               int
}

// 使用独立用途密钥并将密文绑定到管理员 ID，防止不同账号间交换种子。
func factorCipher(r *p.Request) (cipher.AEAD, error) {
	h := hmac.New(sha256.New, r.App.SigningKey)
	h.Write([]byte("moxton/admin/totp/v1"))
	block, err := aes.NewCipher(h.Sum(nil))
	if err != nil {
		return nil, err
	}
	return cipher.NewGCMWithRandomNonce(block)
}

func (s *service) beginMFA(r *p.Request, rebind bool) (any, error) {
	v := pendingMFA{ID: r.Identity.UserID}
	var enrolled bool
	if err := r.DB.QueryRow(r.Context(), "SELECT email,mfa_version,totp_secret IS NOT NULL FROM admin_users WHERE id=$1 AND status='active'", v.ID).Scan(&v.Email, &v.Version, &enrolled); err != nil {
		return nil, err
	}
	id := p.ID()
	out := gin.H{"challenge_id": id, "step": "verify", "expires_in": 300}
	if rebind || !enrolled {
		v.Seed = make([]byte, 20)
		if _, err := rand.Read(v.Seed); err != nil {
			return nil, err
		}
		out["step"] = "enrol"
		out["otpauth_uri"] = "otpauth://totp/Moxton:" + url.PathEscape(v.Email) + "?issuer=Moxton&algorithm=SHA1&digits=6&period=30&secret=" + base32.StdEncoding.EncodeToString(v.Seed)
	}
	return out, s.state.Update("admin.mfa:"+id, func(*p.Entry) (*p.Entry, error) {
		return &p.Entry{Value: v, Expires: r.App.Now().Add(5 * time.Minute)}, nil
	})
}

// 在状态锁外执行数据库和网络操作。验证先原子取走挑战，失败才按原有效期退回。
func (s *service) pending(r *p.Request, take bool) (pendingMFA, time.Time, error) {
	var v pendingMFA
	var until time.Time
	err := s.state.Update("admin.mfa:"+p.S(r.Body, "challenge_id"), func(e *p.Entry) (*p.Entry, error) {
		if e == nil {
			return nil, p.Unauthorized()
		}
		v = e.Value.(pendingMFA)
		until = e.Expires
		if take {
			return nil, nil
		}
		return e, nil
	})
	r.Identity.UserID = v.ID
	return v, until, err
}
func mailDigest(r *p.Request, code string) string {
	h := hmac.New(sha256.New, r.App.SigningKey)
	h.Write([]byte("admin.recovery:" + p.S(r.Body, "challenge_id") + ":" + code))
	return string(h.Sum(nil))
}
func (s *service) email(r *p.Request) (any, error) {
	v, _, err := s.pending(r, false)
	if err != nil || len(v.Seed) > 0 {
		return nil, p.Unauthorized()
	}
	if err = s.state.Rate("admin.email:"+v.ID, 1, time.Minute); err != nil {
		return nil, err
	}
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return nil, err
	}
	code := fmt.Sprintf("%06d", n)
	locale := p.S(r.Body, "locale")
	if locale == "" {
		locale = "en-AU"
	}
	if s.sender == nil || s.sender.SendCode(r.Context(), "email", v.Email, code, locale, "admin_recovery") != nil {
		return nil, apierror.New(503, "CHALLENGE_DELIVERY_UNAVAILABLE", "邮件暂不可用，请使用恢复码。")
	}
	err = s.state.Update("admin.mfa:"+p.S(r.Body, "challenge_id"), func(e *p.Entry) (*p.Entry, error) {
		if e == nil {
			return nil, p.Unauthorized()
		}
		current := e.Value.(pendingMFA)
		current.EmailDigest = mailDigest(r, code)
		e.Value = current
		return e, nil
	})
	return gin.H{"retry_after": 60}, err
}

// RFC 6238，SHA-1、30 秒步长、六位十进制。
func totp(seed []byte, step int64) string {
	h := hmac.New(sha1.New, seed)
	h.Write(binary.BigEndian.AppendUint64(nil, uint64(step)))
	raw := h.Sum(nil)
	val := binary.BigEndian.Uint32(raw[raw[len(raw)-1]&15:]) & 0x7fffffff
	return fmt.Sprintf("%06d", val%1000000)
}

func (s *service) verify(r *p.Request) (any, error) {
	v, until, err := s.pending(r, true)
	if err != nil {
		return nil, err
	}
	if err = s.state.Rate("admin.verify:"+v.ID, 20, 5*time.Minute); err != nil {
		return nil, err
	}
	var encrypted []byte
	var last int64
	var digests []string
	err = r.DB.QueryRow(r.Context(), "SELECT totp_secret,totp_step,recovery_digests FROM admin_users WHERE id=$1 AND status='active' AND mfa_version=$2 FOR UPDATE", v.ID, v.Version).Scan(&encrypted, &last, &digests)
	if err != nil {
		return nil, p.Unauthorized()
	}
	fail := func() (any, error) {
		v.Attempts++
		if v.Attempts < 5 {
			_ = s.state.Update("admin.mfa:"+p.S(r.Body, "challenge_id"), func(*p.Entry) (*p.Entry, error) { return &p.Entry{Value: v, Expires: until}, nil })
		}
		return nil, p.Unauthorized()
	}
	method, code := p.S(r.Body, "method"), p.S(r.Body, "code")
	if method != "totp" {
		if len(v.Seed) > 0 {
			return fail()
		}
		if method == "email" {
			if !hmac.Equal([]byte(v.EmailDigest), []byte(mailDigest(r, code))) {
				return fail()
			}
		} else {
			digest := p.Digest(code)
			ok := false
			for _, d := range digests {
				if hmac.Equal([]byte(d), []byte(digest)) {
					ok = true
				}
			}
			if !ok {
				return fail()
			}
		}
		_, err = r.DB.Exec(r.Context(), "UPDATE admin_users SET recovery_digests=array_remove(recovery_digests,$2),mfa_version=mfa_version+1,auth_sessions='{}' WHERE id=$1", v.ID, p.Digest(code))
		if err != nil {
			return nil, err
		}
		return s.beginMFA(r, true)
	}
	aead, err := factorCipher(r)
	if err != nil {
		return nil, err
	}
	seed := v.Seed
	if seed == nil {
		seed, err = aead.Open(nil, nil, encrypted, []byte(v.ID))
		if err != nil {
			return nil, p.Unauthorized()
		}
	} else {
		last = -1
	}
	now := r.App.Now().Unix() / 30
	matched := int64(-1)
	for step := now - 1; step <= now+1; step++ {
		if step > last && hmac.Equal([]byte(code), []byte(totp(seed, step))) {
			matched = step
		}
	}
	if matched < 0 {
		return fail()
	}
	var codes []string
	if v.Seed != nil {
		encrypted = aead.Seal(nil, nil, seed, []byte(v.ID))
		digests = nil
		for range 8 {
			b := make([]byte, 10)
			if _, err = rand.Read(b); err != nil {
				return nil, err
			}
			recovery := base32.StdEncoding.EncodeToString(b)
			codes = append(codes, recovery)
			digests = append(digests, p.Digest(recovery))
		}
	}
	_, err = r.DB.Exec(r.Context(), "UPDATE admin_users SET totp_step=$2,totp_secret=$3,recovery_digests=$4,mfa_version=mfa_version+$5 WHERE id=$1", v.ID, matched, encrypted, digests, min(1, len(codes)))
	if err != nil {
		return nil, err
	}
	r.Identity.SessionID = p.ID()
	result, err := rotate(r, true)
	if err == nil && codes != nil {
		result.(gin.H)["recovery_codes"] = codes
	}
	return result, err
}
