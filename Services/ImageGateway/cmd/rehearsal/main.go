// Command rehearsal checks delivery, replay protection and recovery with a local gateway, relay and
// synthetic image hosts. It can include the Mac preview and writes a report for each run.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net/netip"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"syscall"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
)

type options struct {
	binary, linuxBinary, dockerfile, originAddress, evidence string
	client                                                   []string
}

// loopback is where the stand-in image hosts listen and where Docker publishes each copy.
const loopback = "127.0.0.1"

// checkOriginAddress runs before anything is built, saved or dialed. A private address can still belong to
// another device, so for containers the operator has to confirm it. Nothing here guesses or tries one.
func (o options) checkOriginAddress() error {
	if o.linuxBinary == "" {
		if o.originAddress != loopback {
			return errors.New("-origin-address has to be " + loopback + " when the gateway runs on this host")
		}
		return nil
	}
	address, err := netip.ParseAddr(o.originAddress)
	if err != nil || !address.Is4() || !address.IsPrivate() {
		return errors.New("-origin-address has to be the private IPv4 address where containers reach this host's loopback")
	}
	return nil
}

// Report is the evidence a run leaves behind.
type Report struct {
	Started   time.Time `json:"started"`
	Seconds   float64   `json:"seconds"`
	Platform  string    `json:"platform"`
	Client    string    `json:"client"`
	Passed    bool      `json:"passed"`
	Checks    []Check   `json:"checks"`
	Relayed   int       `json:"relayed"`
	Fetched   int       `json:"fetched"`
	PeakBytes int       `json:"peakBytes"`
}

// Check is one assertion and what it measured.
type Check struct {
	Name    string  `json:"name"`
	Passed  bool    `json:"passed"`
	Detail  string  `json:"detail,omitempty"`
	Seconds float64 `json:"seconds"`
}

func main() {
	var chosen options
	flag.StringVar(&chosen.binary, "gateway", "", "gateway binary to run on this host")
	flag.StringVar(&chosen.linuxBinary, "linux-gateway", "", "Linux gateway binary to run in local containers instead")
	flag.StringVar(&chosen.dockerfile, "dockerfile", "deploy/Dockerfile", "Dockerfile for those containers")
	flag.StringVar(&chosen.originAddress, "origin-address", loopback, "for -linux-gateway, the verified private IPv4 mapping to this host's loopback")
	flag.StringVar(&chosen.evidence, "evidence", "", "folder for the report and logs")
	flag.Parse()
	chosen.client = flag.Args()
	if (chosen.binary == "") == (chosen.linuxBinary == "") || chosen.evidence == "" {
		fmt.Fprintln(os.Stderr, "usage: rehearsal (-gateway FILE | -linux-gateway FILE -origin-address IPv4) -evidence DIR [-- CLIENT...]")
		os.Exit(2)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if err := rehearse(ctx, chosen); err != nil {
		fmt.Fprintln(os.Stderr, err)
		stop()
		os.Exit(1)
	}
}

func rehearse(ctx context.Context, chosen options) (err error) {
	if err := chosen.checkOriginAddress(); err != nil {
		return err
	}
	report := &Report{Started: time.Now().UTC(), Platform: runtime.GOOS + "/" + runtime.GOARCH + " process", Client: "Go"}
	if chosen.linuxBinary != "" {
		report.Platform = "linux/" + runtime.GOARCH + " container"
	}
	if len(chosen.client) > 0 {
		report.Client = "Swift preview"
	}
	if err := os.MkdirAll(chosen.evidence, 0o700); err != nil {
		return err
	}
	evidence, err := filepath.Abs(chosen.evidence)
	if err != nil {
		return err
	}
	folder, err := os.MkdirTemp("", "image-gateway-")
	if err != nil {
		return err
	}
	fmt.Printf("Image gateway rehearsal · %s · %s client\n", report.Platform, report.Client)
	show := &show{report: report, evidence: evidence, folder: folder}
	defer func() {
		err = errors.Join(err, show.check(context.WithoutCancel(ctx), "teardown leaves nothing behind", func(context.Context) (string, error) {
			return "", errors.Join(show.close(), os.RemoveAll(folder))
		}))
		report.Passed, report.Seconds = err == nil, time.Since(report.Started).Seconds()
		encoded, encodeErr := json.MarshalIndent(report, "", "  ")
		err = errors.Join(err, encodeErr, os.WriteFile(filepath.Join(evidence, "report.json"), append(encoded, '\n'), 0o600))
		if err == nil {
			fmt.Printf("%d checks passed. Evidence in %s\n", len(report.Checks), evidence)
		}
	}()
	if err := show.prepare(ctx, chosen); err != nil {
		return err
	}
	return show.run(ctx, chosen.client)
}

// show holds one rehearsal's moving parts.
type show struct {
	report           *Report
	evidence, folder string
	stage            *rehearsal.Stage
	site             site
	relay            *rehearsal.Relay
	reader           *rehearsal.Reader
	addresses        [2]string
}

// prepare lays out the same two folders a server would have: read-only configuration and writable state.
func (s *show) prepare(ctx context.Context, chosen options) error {
	config, state := filepath.Join(s.folder, "config"), filepath.Join(s.folder, "state")
	if err := errors.Join(os.Mkdir(config, 0o700), os.Mkdir(state, 0o700)); err != nil {
		return err
	}
	stage, err := rehearsal.NewStage(config)
	if err != nil {
		return err
	}
	s.stage = stage
	file := stage.Config()
	file.Keys, file.Store = []string{"../state/key-1.json"}, "../state/claims.db"
	// Attacks need more room than a real reader. The Go tests cover the standard rates.
	file.Limits = gateway.Limits{PerSecond: 200, Burst: 400}
	if chosen.linuxBinary != "" {
		file.Listen = "0.0.0.0:" + containerPort
	}
	_, port, err := splitPort(stage.Origin.Address)
	if err != nil {
		return err
	}
	file.Origins = append(file.Origins, stage.Edges()...)
	for index := range file.Origins {
		file.Origins[index].Address = chosen.originAddress + ":" + port
	}
	if _, err := stage.Write("gateway.json", file); err != nil {
		return err
	}
	file.Store = "../state/other.db"
	if _, err := stage.Write("other-store.json", file); err != nil {
		return err
	}
	if chosen.linuxBinary == "" {
		s.site, err = newProcesses(chosen.binary, s.folder)
		return err
	}
	run := strconv.FormatInt(time.Now().UnixNano(), 36)
	containers, err := newContainers(ctx, stage, chosen.linuxBinary, chosen.dockerfile, s.folder, run)
	if err != nil {
		return err
	}
	s.site = containers
	return nil
}

func (s *show) close() error {
	var problems []error
	if s.relay != nil {
		problems = append(problems, s.relay.Close())
	}
	if s.site != nil {
		problems = append(problems, s.site.close())
	}
	if s.stage != nil {
		problems = append(problems, s.stage.Close())
	}
	return errors.Join(problems...)
}

func (s *show) check(ctx context.Context, name string, run func(context.Context) (string, error)) error {
	started := time.Now()
	detail, err := run(ctx)
	check := Check{Name: name, Passed: err == nil, Detail: detail, Seconds: time.Since(started).Seconds()}
	mark := "ok   "
	if err != nil {
		mark, check.Detail = "FAIL ", err.Error()
		err = fmt.Errorf("%s: %w", name, err)
	}
	s.report.Checks = append(s.report.Checks, check)
	if detail != "" {
		detail = " · " + detail
	}
	fmt.Printf("%s %s%s (%.1fs)\n", mark, name, detail, check.Seconds)
	return err
}
