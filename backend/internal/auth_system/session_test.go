package auth_system

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	p "moxton-ranch/backend/internal/platform"
)

// 用和 users.auth_sessions 一致的 JSON 往返测试实际签发路径。
type sessionStore struct {
	p.DB
	states map[string]session
}

func (db *sessionStore) QueryRow(context.Context, string, ...any) pgx.Row { return db }
func (db *sessionStore) Scan(dest ...any) error {
	*dest[0].(*[]byte) = []byte("{}")
	*dest[2].(*[]byte) = p.JSON(db.states)
	return nil
}
func (db *sessionStore) Exec(_ context.Context, _ string, args ...any) (pgconn.CommandTag, error) {
	db.states = nil
	return pgconn.CommandTag{}, json.Unmarshal(args[1].([]byte), &db.states)
}

func TestNewSession(t *testing.T) {
	now := time.Unix(1700000000, 0)
	service := Service{App: &p.App{Now: func() time.Time { return now }}}
	login := func(t *testing.T, db *sessionStore, client string) {
		t.Helper()
		r := &p.Request{C: &gin.Context{Request: httptest.NewRequest("POST", "/", nil)}, DB: db, Body: map[string]any{"client_id": client}}
		result, err := service.newSession(r, "user")
		if err != nil || result.(gin.H)["access_token"] == "" {
			t.Fatalf("login %q: %v", client, err)
		}
	}
	t.Run("expiry and anonymous clients", func(t *testing.T) {
		db := &sessionStore{states: map[string]session{
			"past":     {RefreshExpires: now.Add(-time.Second)},
			"boundary": {RefreshExpires: now},
			"valid":    {RefreshExpires: now.Add(time.Second)},
		}}
		login(t, db, "")
		if len(db.states) != 2 || db.states["valid"].RefreshExpires.IsZero() {
			t.Fatal("expected only existing valid and new anonymous sessions")
		}
	})
	t.Run("replace all matching clients before eviction", func(t *testing.T) {
		db := &sessionStore{states: make(map[string]session)}
		for i := range 20 {
			client := fmt.Sprint(i)
			if i >= 18 {
				client = "browser"
			}
			db.states[fmt.Sprint(i)] = session{ClientID: client, RefreshExpires: now.Add(time.Duration(i+1) * time.Hour)}
		}
		login(t, db, "browser")
		if len(db.states) != 19 || db.states["0"].ClientID != "0" || db.states["18"].ClientID != "" || db.states["19"].ClientID != "" {
			t.Fatal("unexpected replacement or eviction")
		}
		login(t, db, "browser")
		if len(db.states) != 19 {
			t.Fatal("repeat login consumed a slot")
		}
	})
	t.Run("twenty first login evicts earliest expiry", func(t *testing.T) {
		db := &sessionStore{states: make(map[string]session)}
		for i := range 21 {
			now = now.Add(time.Minute)
			login(t, db, fmt.Sprint(i))
		}
		clients := map[string]bool{}
		for _, state := range db.states {
			clients[state.ClientID] = true
		}
		if len(db.states) != 20 || clients["0"] {
			t.Fatal("expected exactly 20 sessions without the oldest")
		}
		for i := 1; i <= 20; i++ {
			if !clients[fmt.Sprint(i)] {
				t.Fatalf("missing client %d", i)
			}
		}
	})
}
