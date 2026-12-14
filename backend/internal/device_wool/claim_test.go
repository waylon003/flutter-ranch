package device_wool

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"testing"
	"time"

	p "moxton-ranch/backend/internal/platform"
)

func TestEd25519ProofChecksTrustContextExpiryNonceAndReplay(t *testing.T) {
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Date(2026, 12, 14, 0, 0, 0, 0, time.UTC)
	verifier := &Ed25519ClaimVerifier{PublicKeys: map[string]ed25519.PublicKey{"WOOL-001": public}, Now: func() time.Time { return now }, State: p.NewState(func() time.Time { return now })}
	want := ClaimContext{"WOOL-001", p.ID(), p.ID()}
	makeProof := func(change func(*ClaimPayload)) string {
		b := ClaimPayload{Version: 1, DeviceSN: want.DeviceSN, RanchID: want.RanchID, UserID: want.UserID, Nonce: p.Secret(), IssuedAt: now.Unix(), ExpiresAt: now.Add(time.Minute).Unix()}
		if change != nil {
			change(&b)
		}
		payload := base64.RawURLEncoding.EncodeToString(p.JSON(b))
		return payload + "." + base64.RawURLEncoding.EncodeToString(ed25519.Sign(private, []byte(payload)))
	}
	proof := makeProof(nil)
	if err := verifier.Verify(context.Background(), want, proof); err != nil {
		t.Fatal(err)
	}
	if err := verifier.Verify(context.Background(), want, proof); err == nil {
		t.Fatal("nonce replay accepted")
	}
	for _, change := range []func(*ClaimPayload){func(b *ClaimPayload) { b.ExpiresAt = now.Unix() }, func(b *ClaimPayload) { b.ExpiresAt = now.Add(10 * time.Minute).Unix() }, func(b *ClaimPayload) { b.IssuedAt = now.Add(time.Minute).Unix() }, func(b *ClaimPayload) { b.UserID = p.ID() }, func(b *ClaimPayload) { b.RanchID = p.ID() }, func(b *ClaimPayload) { b.Nonce = "short" }, func(b *ClaimPayload) { b.DeviceSN = "unknown" }} {
		if err := verifier.Verify(context.Background(), want, makeProof(change)); err == nil {
			t.Fatal("invalid signed context accepted")
		}
	}
	forged := makeProof(nil)
	raw, _ := base64.RawURLEncoding.DecodeString(forged[len(forged)-86:])
	if len(raw) != 64 {
		t.Fatal("bad fixture")
	}
	raw[0] ^= 1
	forged = forged[:len(forged)-86] + base64.RawURLEncoding.EncodeToString(raw)
	if err := verifier.Verify(context.Background(), want, forged); err == nil {
		t.Fatal("forged signature accepted")
	}
	unknown := want
	unknown.DeviceSN = "UNTRUSTED"
	if err := verifier.Verify(context.Background(), unknown, makeProof(nil)); err == nil {
		t.Fatal("untrusted public key accepted")
	}
}
