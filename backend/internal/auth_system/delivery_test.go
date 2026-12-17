package auth_system

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type deliveryTransport func(*http.Request) (*http.Response, error)

func (f deliveryTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestResend(t *testing.T) {
	s := WebhookSender{ResendFrom: "Moxton <sender@example.test>", Bearer: "test-key"}
	s.Client = &http.Client{Transport: deliveryTransport(func(r *http.Request) (*http.Response, error) {
		var msg map[string]string
		if r.URL.String() != "https://api.resend.com/emails" || r.Header.Get("Authorization") != "Bearer test-key" || json.NewDecoder(r.Body).Decode(&msg) != nil || msg["from"] != s.ResendFrom || msg["to"] != "owner@example.test" || msg["subject"] == "" || msg["text"] == "" || len(msg) != 4 {
			t.Error("invalid Resend request")
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader("{}"))}, nil
	})}
	for _, purpose := range []string{"login", "reset_password", "change_identifier", "admin_recovery"} {
		if err := s.SendCode(t.Context(), "email", "owner@example.test", "012345", "en-AU", purpose); err != nil {
			t.Fatal(err)
		}
	}
}

func TestWebhookSenderBuildsLocalizedEmailTemplatesWithoutLoggingSecrets(t *testing.T) {
	for _, tc := range []struct{ locale, subject, body string }{{"zh-CN", "登录或创建账号", "请勿向任何人透露验证码"}, {"en-AU", "Sign in or create an account", "Never share it"}} {
		t.Run(tc.locale, func(t *testing.T) {
			var payload map[string]string
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Header.Get("Authorization") != "Bearer delivery-secret" || r.URL.Path != "/mail" {
					t.Error("request authentication or route missing")
				}
				if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
					t.Error(err)
				}
				w.WriteHeader(http.StatusAccepted)
			}))
			defer server.Close()
			sender := WebhookSender{URL: server.URL + "/mail", Bearer: "delivery-secret", Client: server.Client()}
			if err := sender.SendCode(context.Background(), "email", "owner@example.test", "037142", tc.locale, "login"); err != nil {
				t.Fatal(err)
			}
			if payload["subject"] == "" || !strings.Contains(payload["subject"], tc.subject) || !strings.Contains(payload["text"], "037142") || !strings.Contains(payload["text"], tc.body) || payload["locale"] != tc.locale {
				t.Fatalf("incomplete bilingual template: %#v", payload)
			}
			if err := sender.SendInvitation(context.Background(), "email", "owner@example.test", "challenge-id", tc.locale); err != nil {
				t.Fatal(err)
			}
			if payload["event"] != "ranch_invitation" || payload["invitation_id"] != "challenge-id" || payload["subject"] == "" || !strings.Contains(payload["text"], "Moxton") {
				t.Fatalf("incomplete invitation template: %#v", payload)
			}
		})
	}
}

func TestWebhookSenderRejectsInsecureRedirectTimeoutAndProviderFailure(t *testing.T) {
	ctx := context.Background()
	for _, tc := range []struct {
		name   string
		server func(http.Handler) *httptest.Server
		want   string
	}{
		{"redirect", func(h http.Handler) *httptest.Server {
			return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				http.Redirect(w, r, "https://example.test/leak", http.StatusTemporaryRedirect)
			}))
		}, "notification delivery rejected"},
		{"provider", func(h http.Handler) *httptest.Server {
			return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(503)
				_, _ = w.Write([]byte("private response body"))
			}))
		}, "notification delivery rejected"},
		{"timeout", func(h http.Handler) *httptest.Server {
			return httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { time.Sleep(80 * time.Millisecond); w.WriteHeader(202) }))
		}, "notification delivery failed"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := tc.server(nil)
			defer server.Close()
			client := server.Client()
			if tc.name == "timeout" {
				client.Timeout = 25 * time.Millisecond
			}
			sender := WebhookSender{URL: server.URL, Bearer: "secret", Client: client}
			err := sender.SendCode(ctx, "email", "owner@example.test", "123456", "en-AU", "login")
			if err == nil || !strings.Contains(err.Error(), tc.want) || strings.Contains(err.Error(), "secret") || strings.Contains(err.Error(), "private") {
				t.Fatalf("unsafe delivery error: %v", err)
			}
		})
	}
	if err := (WebhookSender{URL: "http://localhost", Bearer: "secret"}).SendCode(ctx, "email", "a@b.c", "000001", "en-AU", "login"); err == nil || errors.Is(err, context.DeadlineExceeded) {
		t.Fatal("HTTP delivery endpoint accepted")
	}
}
