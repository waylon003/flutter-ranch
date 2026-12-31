package farm_task

import "testing"

func TestTransferDelta(t *testing.T) {
	base, zero, negative, more := int64(10), int64(0), int64(-1), int64(13)
	for _, tc := range []struct {
		base, actual *int64
		want         int64
		invalid      bool
	}{
		{&base, nil, 0, false}, {&base, &zero, -10, false}, {&base, &more, 3, false}, {nil, &more, 0, true}, {&base, &negative, 0, true},
	} {
		got, err := transferDelta(tc.base, tc.actual)
		if got != tc.want || (err != nil) != tc.invalid {
			t.Fatalf("delta=%d err=%v", got, err)
		}
	}
}
