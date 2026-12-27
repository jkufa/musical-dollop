package gateway

import (
	"context"
	"log/slog"
	"maps"
	"strconv"
	"sync"
	"time"
)

// Tally counts outcomes and logs only their hourly totals. Nothing in it describes one request.
type Tally struct {
	log    *slog.Logger
	mutex  sync.Mutex
	counts map[string]int
	hour   time.Time
}

func newTally(log *slog.Logger, now time.Time) *Tally {
	return &Tally{log: log, counts: map[string]int{}, hour: now.UTC().Truncate(time.Hour)}
}

func (t *Tally) add(outcome string, replyBytes int) {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	t.counts[outcome]++
	if replyBytes > 0 {
		t.counts["reply"+strconv.Itoa(replyBytes)]++
	}
}

func (t *Tally) counted() map[string]int {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	return maps.Clone(t.counts)
}

// flush logs the current hour's totals once the hour ends, or right away when the gateway stops.
func (t *Tally) flush(now time.Time, stopping bool) {
	t.mutex.Lock()
	defer t.mutex.Unlock()
	hour := now.UTC().Truncate(time.Hour)
	if !stopping && !hour.After(t.hour) {
		return
	}
	attributes := []slog.Attr{slog.String("hour", t.hour.Format("2006-01-02T15")), slog.Bool("final", stopping)}
	for _, outcome := range outcomes {
		if count := t.counts[outcome]; count > 0 {
			attributes = append(attributes, slog.Int(outcome, count))
		}
	}
	t.log.LogAttrs(context.Background(), slog.LevelInfo, "totals", attributes...)
	t.counts, t.hour = map[string]int{}, hour
}
