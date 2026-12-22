package auth_system

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"time"
)

// DevelopmentSender 仅用于显式启用的本地测试收件箱，不向日志写入通知。
type DevelopmentSender struct{ Directory string }

func (d DevelopmentSender) SendCode(_ context.Context, kind, value, code, locale, purpose string) error {
	if err := os.MkdirAll(d.Directory, 0700); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(d.Directory, fmt.Sprintf("%x.otp", sha256.Sum256([]byte(value)))), []byte(code), 0600)
}
func (d DevelopmentSender) SendInvitation(context.Context, string, string, string, string) error {
	return nil
}

// WebhookSender 只向配置的 HTTPS 邮件网关投递，拒绝重定向。
type WebhookSender struct {
	URL, Bearer string
	Client      *http.Client
	ResendFrom  string
}

func (d WebhookSender) send(ctx context.Context, payload map[string]string) error {
	if d.ResendFrom != "" {
		d.URL = "https://api.resend.com/emails"
		payload = map[string]string{"from": d.ResendFrom, "to": payload["identifier"], "subject": payload["subject"], "text": payload["text"]}
	}
	endpoint, err := url.ParseRequestURI(d.URL)
	if err != nil || endpoint.Scheme != "https" || endpoint.Hostname() == "" || endpoint.User != nil || d.Bearer == "" {
		return errors.New("invalid delivery configuration")
	}
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	raw, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, "POST", d.URL, bytes.NewReader(raw))
	if err != nil {
		return errors.New("invalid delivery endpoint")
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("User-Agent", "Moxton-Ranch/1")
	req.Header.Set("Authorization", "Bearer "+d.Bearer)
	client := http.Client{}
	if d.Client != nil {
		client = *d.Client
	}
	client.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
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
func (d WebhookSender) SendCode(ctx context.Context, kind, value, code, locale, purpose string) error {
	if kind != "email" {
		return errors.New("unsupported channel")
	}
	subjects := map[string][2]string{
		"login":             {"Sign in or create an account", "登录或创建账号"},
		"reset_password":    {"Reset your password", "重置密码"},
		"change_identifier": {"Verify your new email", "验证新邮箱"},
		"admin_recovery":    {"Recover your operations authenticator", "恢复运营后台验证器"},
		"manage_identity":   {"Change linked sign-in methods", "变更第三方登录方式"},
	}
	labels, ok := subjects[purpose]
	if !ok {
		return errors.New("unsupported message")
	}
	subject := "Moxton Ranch | " + labels[0]
	body := fmt.Sprintf("%s\n\nYour verification code is %s. It expires in 5 minutes. Never share it. If you did not request this, ignore this email.", subject, code)
	if locale == "zh-CN" {
		subject = "Moxton Ranch | " + labels[1]
		body = fmt.Sprintf("%s\n\n验证码为 %s，5 分钟内有效。请勿向任何人透露验证码。如非本人操作，请忽略此邮件。", subject, code)
	}
	return d.send(ctx, map[string]string{"event": "verification_code", "purpose": purpose, "kind": kind, "identifier": value, "locale": locale, "subject": subject, "text": body})
}
func (d WebhookSender) SendInvitation(ctx context.Context, kind, value, id, locale string) error {
	if kind != "email" {
		return errors.New("unsupported channel")
	}
	subject := "Moxton Ranch | Ranch invitation"
	body := "You have been invited to a ranch. Sign in to Moxton Ranch with this email within 7 days to review the invitation. Only accept invitations you recognise. We will never ask for your password."
	if locale == "zh-CN" {
		subject = "Moxton Ranch | 牧场邀请"
		body = "您收到一份牧场邀请。请在 7 天内使用本邮箱登录 Moxton Ranch 查看邀请。仅接受您认识的牧场发来的邀请，请勿透露密码。"
	}
	if locale == "zh-CN" {
		body += "\n\n首次注册时可填写邀请码 " + invitationCode(id) + " 直接加入。"
	} else {
		body += "\n\nTo join directly when signing up, enter invitation code " + invitationCode(id) + "."
	}
	return d.send(ctx, map[string]string{"event": "ranch_invitation", "kind": kind, "identifier": value, "locale": locale, "invitation_id": id, "subject": subject, "text": body})
}
