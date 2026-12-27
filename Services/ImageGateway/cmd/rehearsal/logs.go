package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"time"

	"delight/imagegateway/internal/wire"
)

// required lists what each line has to hold. Totals also hold a count for each outcome that happened.
var required = map[string][]string{
	"started": {"time", "level", "msg", "address", "keys", "origins"},
	"totals":  {"time", "level", "msg", "hour", "final"},
	"stopped": {"time", "level", "msg"},
}

// counters lists every outcome and reply size a gateway counts. The outcomes are repeated here on purpose. A
// new one fails the rehearsal until someone decides that it belongs in a log.
var counters = func() []string {
	names := []string{
		"misdirected", "unreadable", "busy", "stopped", "cover", "image", "malformed", "repeated", "stale", "full",
		"exhausted", "storeError", "unlisted", "fetchError", "abandoned",
	}
	for _, size := range wire.SealedReplyBytes() {
		names = append(names, "reply"+strconv.Itoa(size))
	}
	return names
}()

// checkFinishedLog allows the three lines a gateway writes and only the fields each one needs. It has to
// see the end of the log, because the last totals come out during shutdown. A killed copy leaves no totals,
// so a start can follow any line. The run after the last start has to end with totals that counted something.
// An error names a field and never quotes its value.
func checkFinishedLog(log string) error {
	var last string
	var counted, final bool
	for line := range strings.Lines(log) {
		var entry map[string]any
		if err := json.Unmarshal([]byte(line), &entry); err != nil {
			return errors.New("a log line isn't JSON")
		}
		message, _ := entry["msg"].(string)
		if err := checkFields(message, entry); err != nil {
			return err
		}
		switch message {
		case "started":
			counted, final = false, false
		case "totals":
			if final || last != "started" && last != "totals" {
				return errors.New("the log has totals outside a run")
			}
			final = entry["final"] == true
			counted = counted || len(entry) > len(required["totals"])
		case "stopped":
			if last != "totals" || !final {
				return errors.New("the gateway stopped without final totals")
			}
			if !counted {
				return errors.New("the last run's totals count nothing")
			}
		}
		last = message
	}
	if last != "stopped" {
		return errors.New("the log ends before the gateway stopped")
	}
	return nil
}

func checkFields(message string, entry map[string]any) error {
	for name, value := range entry {
		if !expectedField(message, name, value) {
			return fmt.Errorf("the log has an unexpected %q", name)
		}
	}
	for _, name := range required[message] {
		if _, present := entry[name]; !present {
			return fmt.Errorf("a %s line has no %q", message, name)
		}
	}
	if required[message] == nil {
		return errors.New(`a log line has no "msg"`)
	}
	return nil
}

func expectedField(message, name string, value any) bool {
	text, _ := value.(string)
	switch name {
	case "time":
		return isTime(time.RFC3339Nano, text)
	case "level":
		return text == "INFO"
	case "msg":
		return required[message] != nil
	}
	switch message {
	case "started":
		return name == "address" && isLocal(text) || (name == "keys" || name == "origins") && isCount(value)
	case "totals":
		if name == "final" {
			_, ok := value.(bool)
			return ok
		}
		return name == "hour" && isTime("2006-01-02T15", text) || slices.Contains(counters, name) && isCount(value)
	}
	return false
}

func isTime(layout, value string) bool {
	_, err := time.Parse(layout, value)
	return err == nil
}

// isLocal accepts the addresses a rehearsed gateway listens on, which are loopback or a container's own.
func isLocal(value string) bool {
	address, err := netip.ParseAddrPort(value)
	return err == nil && (address.Addr().IsLoopback() || address.Addr().IsUnspecified())
}

// isCount accepts whole numbers from one. A gateway leaves out whatever it never counted.
func isCount(value any) bool {
	number, numeric := value.(float64)
	return numeric && number >= 1 && number == math.Trunc(number)
}
