package device_wool

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"strings"
	"time"

	p "moxton-ranch/backend/internal/platform"
)

type ClaimContext struct{ DeviceSN, RanchID, UserID string }
type DeviceClaimVerifier interface {
	Verify(context.Context, ClaimContext, string) error
}

// ClaimPayload 是本后端的绑定信封。量产固件适配仍须对照真实 provisioning 材料。
type ClaimPayload struct {
	Version     int    `json:"version"`
	ProductType string `json:"product_type,omitempty"`
	DeviceSN    string `json:"device_sn"`
	RanchID     string `json:"ranch_id"`
	UserID      string `json:"user_id"`
	Nonce       string `json:"nonce"`
	IssuedAt    int64  `json:"issued_at"`
	ExpiresAt   int64  `json:"expires_at"`
}
type Ed25519ClaimVerifier struct {
	PublicKeys map[string]ed25519.PublicKey
	State      *p.ExpiringState
	Now        func() time.Time
}

func (v *Ed25519ClaimVerifier) Verify(ctx context.Context, want ClaimContext, proof string) error {
	return v.VerifyProduct(ctx, want, proof, "wool_analyzer")
}
func (v *Ed25519ClaimVerifier) VerifyProduct(ctx context.Context, want ClaimContext, proof, product string) error {
	reject := p.Conflict("DEVICE_CLAIM_CONFLICT")
	parts := strings.Split(proof, ".")
	if len(parts) != 2 {
		return reject
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return reject
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return reject
	}
	key, ok := v.PublicKeys[want.DeviceSN]
	if !ok || len(key) != ed25519.PublicKeySize || !ed25519.Verify(key, []byte(parts[0]), sig) {
		return reject
	}
	var payload ClaimPayload
	d := json.NewDecoder(strings.NewReader(string(raw)))
	d.DisallowUnknownFields()
	if d.Decode(&payload) != nil {
		return reject
	}
	if payload.ProductType == "" {
		payload.ProductType = "wool_analyzer"
	}
	if payload.ProductType != product {
		return reject
	}
	now := v.Now().Unix()
	if payload.Version != 1 || payload.DeviceSN != want.DeviceSN || payload.RanchID != want.RanchID || payload.UserID != want.UserID || len(payload.Nonce) < 32 || len(payload.Nonce) > 128 || payload.IssuedAt > now+30 || payload.IssuedAt < now-300 || payload.ExpiresAt <= now || payload.ExpiresAt <= payload.IssuedAt || payload.ExpiresAt-payload.IssuedAt > 300 {
		return reject
	}
	return v.State.Once("device:"+strings.ToUpper(want.DeviceSN)+":"+payload.Nonce, time.Unix(payload.ExpiresAt, 0))
}
