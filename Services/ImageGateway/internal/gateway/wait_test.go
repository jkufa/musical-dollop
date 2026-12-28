package gateway

import (
	"context"
	"testing"
	"testing/synctest"
	"time"
)

func TestRepliesLeaveOnlyOnTheGrid(t *testing.T) {
	for took, want := range map[time.Duration]time.Duration{
		0:                        250 * time.Millisecond,
		time.Millisecond:         250 * time.Millisecond,
		249 * time.Millisecond:   250 * time.Millisecond,
		250 * time.Millisecond:   500 * time.Millisecond,
		251 * time.Millisecond:   500 * time.Millisecond,
		7_999 * time.Millisecond: 8 * time.Second,
	} {
		synctest.Test(t, func(t *testing.T) {
			arrival := time.Now()
			time.Sleep(took)
			if !wait(t.Context(), arrival) {
				t.Error("the reply was abandoned")
			}
			if left := time.Since(arrival); left != want {
				t.Errorf("work of %s left at %s, want %s", took, left, want)
			}
		})
	}
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithTimeout(t.Context(), 100*time.Millisecond)
		defer cancel()
		if wait(ctx, time.Now()) {
			t.Error("a reply went to a relay that had left")
		}
	})
}
