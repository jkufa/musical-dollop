package gateway

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"testing"
	"time"
)

func TestShutdownOnTheHourMarksOnlyTheFinalTotals(t *testing.T) {
	var log bytes.Buffer
	hour := time.Date(2026, 12, 26, 17, 0, 0, 0, time.UTC)
	tally := newTally(slog.New(slog.NewJSONHandler(&log, nil)), hour.Add(-time.Second))
	tally.add(outcomeImage, 0)
	tally.flush(hour, false)
	tally.flush(hour, true)

	decoder := json.NewDecoder(&log)
	for _, final := range []bool{false, true} {
		var line map[string]any
		if err := decoder.Decode(&line); err != nil {
			t.Fatal(err)
		}
		if line["msg"] != "totals" || line["final"] != final {
			t.Fatalf("expected final=%t, got %v", final, line)
		}
		if final && line["image"] != nil || !final && line["image"] != 1.0 {
			t.Fatalf("the earlier hour must count the image exactly once, got %v", line)
		}
	}
}
