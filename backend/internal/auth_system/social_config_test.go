package auth_system

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"strings"
	"testing"
	"time"
)

func TestAppleClientSecretHasValidES256Signature(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	p := provider{id: "com.moxton.ranch.web", appleTeam: "TEAM123456", appleKeyID: "KEY1234567", appleKey: key}
	token, err := p.clientSecret()
	if err != nil {
		t.Fatal(err)
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		t.Fatal("invalid client secret JWT")
	}
	decode := base64.RawURLEncoding.DecodeString
	headerBytes, _ := decode(parts[0])
	claimsBytes, _ := decode(parts[1])
	sig, _ := decode(parts[2])
	var header, claims map[string]any
	if json.Unmarshal(headerBytes, &header) != nil || header["alg"] != "ES256" || header["kid"] != p.appleKeyID {
		t.Fatal("invalid JWT header")
	}
	if json.Unmarshal(claimsBytes, &claims) != nil || claims["iss"] != p.appleTeam || claims["sub"] != p.id || claims["aud"] != "https://appleid.apple.com" || claims["exp"].(float64)-claims["iat"].(float64) > 86400 {
		t.Fatal("invalid JWT claims")
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if len(sig) != 64 || !ecdsa.Verify(key.Public().(*ecdsa.PublicKey), digest[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:])) {
		t.Fatal("invalid ES256 signature")
	}
	if claims["iat"].(float64) > float64(time.Now().Unix()) {
		t.Fatal("JWT issue time is in the future")
	}
}
