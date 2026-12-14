package platform

import (
	"sync"
	"time"

	"moxton-ranch/backend/internal/apierror"
)

// ExpiringState 不含验证码/nonce 原文；容量与到期清理均受控。
type ExpiringState struct {
	mu       sync.Mutex
	values   map[string]Entry
	now      func() time.Time
	capacity int
}
type Entry struct {
	Value   any
	Expires time.Time
}

func NewState(now func() time.Time) *ExpiringState {
	return &ExpiringState{values: map[string]Entry{}, now: now, capacity: 10000}
}
func (s *ExpiringState) Update(key string, fn func(*Entry) (*Entry, error)) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for k, v := range s.values {
		if !v.Expires.After(now) {
			delete(s.values, k)
		}
	}
	var old *Entry
	if e, ok := s.values[key]; ok {
		old = &e
	}
	next, err := fn(old)
	if next == nil {
		delete(s.values, key)
	} else {
		if old == nil && len(s.values) >= s.capacity {
			return apierror.New(429, "RATE_LIMITED", "短时状态容量已满，请稍后重试。")
		}
		s.values[key] = *next
	}
	return err
}
func (s *ExpiringState) Rate(key string, limit int, window time.Duration) error {
	return s.Update("rate:"+Digest(key), func(old *Entry) (*Entry, error) {
		e := Entry{Value: 1, Expires: s.now().Add(window)}
		if old != nil {
			e = *old
			e.Value = old.Value.(int) + 1
		}
		if e.Value.(int) > limit {
			return &e, apierror.New(429, "RATE_LIMITED", "请求过于频繁，请稍后重试。")
		}
		return &e, nil
	})
}
func (s *ExpiringState) Once(key string, expires time.Time) error {
	return s.Update("once:"+Digest(key), func(old *Entry) (*Entry, error) {
		if old != nil {
			return old, Conflict("DEVICE_CLAIM_CONFLICT")
		}
		return &Entry{Value: true, Expires: expires}, nil
	})
}
