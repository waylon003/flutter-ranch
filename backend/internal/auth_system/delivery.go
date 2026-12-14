package auth_system

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"time"
)

// DevelopmentSender 仅供显式启用的本地开发；验证码写入本地终端。
type DevelopmentSender struct{ Logger *log.Logger }

func (d DevelopmentSender) SendCode(_ context.Context, kind, value, code, locale string) error {
	d.Logger.Printf("开发验证码 kind=%s identifier=%s code=%s locale=%s", kind, value, code, locale)
	return nil
}
func (d DevelopmentSender) SendInvitation(_ context.Context, kind, value, id string) error {
	d.Logger.Printf("开发邀请通知 kind=%s identifier=%s invitation_id=%s", kind, value, id)
	return nil
}

// WebhookSender 将邮箱/SMS 通知交给受控发送网关，不将验证码写普通日志。
type WebhookSender struct {
	URL, Bearer string
	Client      *http.Client
}

func (d WebhookSender) send(ctx context.Context, payload any) error {
	raw, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, "POST", d.URL, bytes.NewReader(raw))
	if err != nil {
		return errors.New("invalid delivery endpoint")
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+d.Bearer)
	client := d.Client
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	}
	res, err := client.Do(req)
	if err != nil {
		return errors.New("notification delivery failed")
	}
	defer res.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return errors.New("notification delivery rejected")
	}
	return nil
}
func (d WebhookSender) SendCode(ctx context.Context, kind, value, code, locale string) error {
	return d.send(ctx, map[string]string{"event": "verification_code", "kind": kind, "identifier": value, "code": code, "locale": locale})
}
func (d WebhookSender) SendInvitation(ctx context.Context, kind, value, id string) error {
	return d.send(ctx, map[string]string{"event": "ranch_invitation", "kind": kind, "identifier": value, "invitation_id": id})
}
