package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
	"delight/imagegateway/internal/wire"
)

const (
	smallReply = 65_536 + 32
	burst      = 16
)

type act struct {
	name string
	run  func(context.Context) (string, error)
}

func splitPort(address string) (string, string, error) { return net.SplitHostPort(address) }

func (s *show) run(ctx context.Context, client []string) error {
	acts := []act{
		{"setup creates one store and one protected key", s.setUp},
		{"two copies start from the same files", s.startCopies},
	}
	if len(client) > 0 {
		acts = append(acts, act{"the Swift preview shows photos through the gateway", s.swift(client)})
	}
	acts = append(acts, []act{
		{"every reply size, refusal and cover opens", s.answers},
		{"the relay sees only sealed bytes", s.relayView},
		{"the image hosts see only the gateway", s.originView},
		{"no captured request works again", s.replays},
		{"simultaneous copies of a request fetch once", s.stampede},
		{"a killed copy never repeats a fetch", s.crash},
		{"strangers can't connect", s.strangers},
		{"one command pauses and resumes both copies", s.pause},
		{"the largest images fit in memory", s.memory},
	}...)
	acts = append(append(acts, s.ending()...), act{"a key won't run with another store", s.otherStore})
	for _, act := range acts {
		if err := s.check(ctx, act.name, act.run); err != nil {
			return errors.Join(err, s.keepLogs(context.WithoutCancel(ctx)))
		}
	}
	return nil
}

// ending searches twice. A running copy has a write-ahead log that a clean stop removes, and a stopped
// one has its last totals.
func (s *show) ending() []act {
	return []act{
		{"the running logs and store describe no request", s.privacy},
		{"copies stop cleanly", s.stopCopies},
		{"the finished logs and store describe no request", s.privacy},
	}
}

func (s *show) setUp(ctx context.Context) (string, error) {
	key := []string{"keygen", "-config", configName, "-id", "1", "-out", "/state/key-1.json"}
	for _, command := range [][]string{{"init", "-config", configName}, key} {
		if _, err := s.site.admin(ctx, command...); err != nil {
			return "", err
		}
		if _, err := s.site.admin(ctx, command...); err == nil {
			return "", fmt.Errorf("a second %s replaced the first", command[0])
		}
	}
	if site, packaged := s.site.(*containers); packaged {
		if err := site.refusesRoot(ctx); err != nil {
			return "", err
		}
	}
	summary, err := s.site.admin(ctx, "check", "-config", configName)
	return strings.TrimSpace(summary), err
}

func (s *show) startCopies(ctx context.Context) (string, error) {
	for index := range s.addresses {
		address, err := s.site.start(ctx, index+1)
		if err != nil {
			return "", err
		}
		s.addresses[index] = address
	}
	relay, err := rehearsal.StartRelay(s.stage.Relay, s.stage.Gateway.Pool(), "/gateway", s.addresses[:]...)
	if err != nil {
		return "", err
	}
	s.relay = relay
	exported, err := s.site.admin(ctx, "export", "-config", configName, "-relay", relay.URL)
	if err != nil {
		return "", err
	}
	var public gateway.Export
	if err := json.Unmarshal([]byte(exported), &public); err != nil {
		return "", err
	}
	if s.reader, err = rehearsal.NewReader(public.KeyConfiguration); err != nil {
		return "", err
	}
	return strings.Join(s.addresses[:], " and "), os.WriteFile(s.relayFile(), []byte(exported), 0o600)
}

func (s *show) relayFile() string { return filepath.Join(s.folder, "relay.json") }

// swift runs the lab's own tests against this gateway. They drive the preview's window and client.
func (s *show) swift(client []string) func(context.Context) (string, error) {
	return func(ctx context.Context) (string, error) {
		log, err := os.Create(filepath.Join(s.evidence, "swift.log"))
		if err != nil {
			return "", err
		}
		defer log.Close()
		ctx, cancel := context.WithTimeout(ctx, 2*time.Minute)
		defer cancel()
		command := exec.CommandContext(ctx, client[0], client[1:]...)
		command.Env = append(os.Environ(), "DELIGHT_GATEWAY_RELAY="+s.relayFile(), "DELIGHT_GATEWAY_EVIDENCE="+s.evidence)
		command.Stdout, command.Stderr = log, log
		// The test runner starts helpers, so stopping it has to stop its whole group.
		command.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		command.Cancel = func() error { return syscall.Kill(-command.Process.Pid, syscall.SIGKILL) }
		if err := command.Run(); err != nil {
			return "", fmt.Errorf("%w, see %s", err, log.Name())
		}
		written, err := os.ReadFile(log.Name())
		if err != nil {
			return "", err
		}
		// A test process can exit with status zero before its tests finish.
		if !bytes.Contains(written, []byte("Suite GatewayRehearsal passed")) {
			return "", fmt.Errorf("the suite didn't finish, see %s", log.Name())
		}
		visits, _ := s.stage.Origin.Seen()
		// Three photos, four sizes, one more of the largest, and a photo to repeat.
		if expected := 9 + len(rehearsal.NameEdges)*len(rehearsal.ReplyEdges); len(visits) < expected {
			return "", fmt.Errorf("the image hosts saw only %d of %d requests", len(visits), expected)
		}
		return fmt.Sprintf("%d sealed requests, %d images", len(s.relay.Seen()), len(visits)), nil
	}
}

// send posts through the relay, as a reader would, and opens the answer.
func (s *show) send(ctx context.Context, sealed rehearsal.Sealed) (int, []byte, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, s.relay.URL, bytes.NewReader(sealed.Body))
	if err != nil {
		return 0, nil, err
	}
	request.Header.Set("Content-Type", wire.RequestType)
	request.Header.Set("User-Agent", "Delight")
	request.Header.Set("X-Forwarded-For", "[::1]")
	transport := &http.Transport{DisableKeepAlives: true}
	response, err := transport.RoundTrip(request)
	if err != nil {
		return 0, nil, err
	}
	defer response.Body.Close()
	var body bytes.Buffer
	if _, err := body.ReadFrom(response.Body); err != nil {
		return 0, nil, err
	}
	if response.StatusCode != http.StatusOK {
		return 0, nil, replyStatus{code: response.StatusCode}
	}
	return sealed.Open(body.Bytes())
}

func (s *show) seal(host, path string) (rehearsal.Sealed, error) {
	return s.reader.Seal(host, path, time.Now())
}

func (s *show) answers(ctx context.Context) (string, error) {
	listed, unlisted := rehearsal.Hosts[0], "images.stranger.example"
	for _, test := range []struct {
		host, path string
		status     int
	}{
		{listed, "/photo/ridge.png", http.StatusOK}, {rehearsal.Hosts[1], "/photo/van.png", http.StatusOK},
		{listed, "/size/small.png", http.StatusOK}, {listed, "/size/medium.png", http.StatusOK},
		{listed, "/size/large.png", http.StatusOK}, {listed, "/size/huge.png", http.StatusOK},
		{wire.CoverAuthority, wire.CoverPath, http.StatusNoContent},
		{listed, "/photo/unlisted.png", http.StatusForbidden}, {unlisted, "/photo/ridge.png", http.StatusForbidden},
		{"169.254.169.254", "/latest/meta-data", http.StatusForbidden},
	} {
		sealed, err := s.seal(test.host, test.path)
		if err != nil {
			return "", err
		}
		status, body, err := s.send(ctx, sealed)
		if err != nil || status != test.status {
			return "", fmt.Errorf("%s%s: got %d and %w", test.host, test.path, status, err)
		}
		if status == http.StatusOK {
			if picture, err := rehearsal.Picture(test.path); err != nil || !bytes.Equal(picture, body) {
				return "", fmt.Errorf("%s arrived changed, %w", test.path, err)
			}
		}
	}
	sizes := map[int]bool{}
	for _, forwarded := range s.relay.Seen() {
		sizes[forwarded.Reply] = true
	}
	for _, size := range wire.SealedReplyBytes() {
		if !sizes[size] {
			return "", fmt.Errorf("no reply had %d bytes", size)
		}
	}
	return "", nil
}

// names lists what must stay out of the relay's sight, the logs and the store.
func (s *show) names() []string {
	names := append([]string{wire.CoverAuthority, "/photo/", "/size/", "/edge/", "stranger", "169.254"}, rehearsal.AllHosts()...)
	visits, _ := s.stage.Origin.Seen()
	for _, visit := range visits {
		if target, err := url.Parse(visit.Target); err == nil && target.Query().Has("c") {
			names = append(names, target.Query().Get("c"))
		}
	}
	slices.Sort(names)
	return slices.Compact(names)
}

func (s *show) relayView(context.Context) (string, error) {
	seen, names := s.relay.Seen(), s.names()
	for _, forwarded := range seen {
		if forwarded.Bytes != wire.SealedRequestBytes || forwarded.Status != http.StatusOK ||
			forwarded.ReplyType != wire.ResponseType || !slices.Contains(wire.SealedReplyBytes(), forwarded.Reply) {
			return "", fmt.Errorf(
				"the relay saw %d bytes answered by %d with %d bytes", forwarded.Bytes, forwarded.Status, forwarded.Reply)
		}
		if err := forwarded.Sent.Check("/gateway", wire.SealedRequestBytes); err != nil {
			return "", err
		}
		if forwarded.Took < 250*time.Millisecond {
			return "", fmt.Errorf("the relay got an answer in %s", forwarded.Took)
		}
		view := fmt.Sprint(forwarded.Received) + string(forwarded.Body)
		for _, name := range names {
			if strings.Contains(view, name) {
				return "", fmt.Errorf("the relay could read %q", name)
			}
		}
	}
	if len(seen) == 0 {
		return "", errors.New("the relay saw nothing, so this proved nothing")
	}
	return fmt.Sprintf(
		"%d requests of %d bytes, each sent on with %d plain headers", len(seen), wire.SealedRequestBytes, len(seen[0].Sent.Header)), nil
}

func (s *show) originView(context.Context) (string, error) {
	visits, connections := s.stage.Origin.Seen()
	readers := map[string]bool{}
	for _, forwarded := range s.relay.Seen() {
		readers[forwarded.Peer] = true
	}
	allowed, hosts := []string{"Accept", "Accept-Encoding", "Connection", "User-Agent"}, rehearsal.AllHosts()
	for _, visit := range visits {
		target, _, _ := strings.Cut(visit.Target, "?")
		if picture, err := rehearsal.Picture(target); err != nil || picture == nil || !slices.Contains(hosts, visit.Host) {
			return "", fmt.Errorf("the gateway fetched %s%s", visit.Host, visit.Target)
		}
		for name := range visit.Headers {
			if !slices.Contains(allowed, name) {
				return "", fmt.Errorf("an image host saw the header %s", name)
			}
		}
		if visit.Headers.Get("User-Agent") != "DelightImageGateway/1" || readers[visit.Peer] || strings.HasPrefix(visit.Peer, "[::1]") {
			return "", fmt.Errorf("an image host saw %+v", visit)
		}
	}
	if connections != len(visits) {
		return "", fmt.Errorf("%d requests used %d connections", len(visits), connections)
	}
	return fmt.Sprintf("%d requests, one connection each", len(visits)), nil
}

// together runs a few at a time and returns every problem.
func together[Item any](items []Item, run func(int, Item) error) error {
	turns, problems := make(chan struct{}, burst), make([]error, len(items))
	var group sync.WaitGroup
	for index, item := range items {
		group.Go(func() {
			turns <- struct{}{}
			defer func() { <-turns }()
			problems[index] = run(index, item)
		})
	}
	group.Wait()
	return errors.Join(problems...)
}

// repeatEverywhere posts bodies straight to both copies as the relay. None may cause a fetch.
func (s *show) repeatEverywhere(ctx context.Context, bodies [][]byte) error {
	before, _ := s.stage.Origin.Seen()
	if err := together(bodies, func(_ int, body []byte) error {
		for _, address := range s.addresses {
			reply, err := s.post(ctx, address, body, s.stage.Relay)
			if err != nil || reply.Status != http.StatusOK || len(reply.Body) != smallReply {
				return fmt.Errorf("a repeat got %d with %d bytes and %w", reply.Status, len(reply.Body), err)
			}
		}
		return nil
	}); err != nil {
		return err
	}
	if after, _ := s.stage.Origin.Seen(); len(after) != len(before) {
		return fmt.Errorf("repeats caused %d fetches", len(after)-len(before))
	}
	return nil
}

func (s *show) post(ctx context.Context, address string, body []byte, identity rehearsal.Identity) (rehearsal.Reply, error) {
	return rehearsal.Post(ctx, address, "/gateway", body, identity, s.stage.Gateway.Pool())
}

func (s *show) captured() [][]byte {
	seen := s.relay.Seen()
	bodies := make([][]byte, len(seen))
	for index, forwarded := range seen {
		bodies[index] = forwarded.Body
	}
	return bodies
}

func (s *show) replays(ctx context.Context) (string, error) {
	bodies := s.captured()
	return fmt.Sprintf("%d requests, twice each", len(bodies)), s.repeatEverywhere(ctx, bodies)
}

func (s *show) visitsTo(token string) int {
	visits, _ := s.stage.Origin.Seen()
	count := 0
	for _, visit := range visits {
		if strings.HasSuffix(visit.Target, "?c="+token) {
			count++
		}
	}
	return count
}

func (s *show) stampede(ctx context.Context) (string, error) {
	const senders = 100
	sealed, err := s.seal(rehearsal.Hosts[0], "/photo/meadow.png?c=stampede")
	if err != nil {
		return "", err
	}
	statuses := make([]int, senders)
	var group sync.WaitGroup
	for index := range senders {
		group.Go(func() {
			reply, err := s.post(ctx, s.addresses[index%2], sealed.Body, s.stage.Relay)
			if err != nil || reply.Status != http.StatusOK {
				statuses[index] = -reply.Status
				return
			}
			statuses[index], _, _ = sealed.Open(reply.Body)
		})
	}
	group.Wait()
	counts := map[int]int{}
	for _, status := range statuses {
		counts[status]++
	}
	busy := counts[-http.StatusServiceUnavailable]
	if counts[http.StatusOK] != 1 || counts[http.StatusOK]+counts[http.StatusBadRequest]+busy != senders || s.visitsTo("stampede") != 1 {
		return "", fmt.Errorf("the answers were %v with %d fetches", counts, s.visitsTo("stampede"))
	}
	return fmt.Sprintf("%d senders, 1 image, %d refused, %d turned away as busy", senders, counts[http.StatusBadRequest], busy), nil
}

// crash kills one copy while requests are in flight, restarts it, then repeats every request.
func (s *show) crash(ctx context.Context) (string, error) {
	const requests = 60
	sealed := make([]rehearsal.Sealed, requests)
	token := func(index int) string { return fmt.Sprintf("crash-%d", index) }
	for index := range sealed {
		var err error
		if sealed[index], err = s.seal(rehearsal.Hosts[0], "/photo/meadow.png?c="+token(index)); err != nil {
			return "", err
		}
	}
	answered := make([]bool, requests)
	killed := make(chan error, 1)
	var group sync.WaitGroup
	for index, request := range sealed {
		if index == requests/3 {
			go func() {
				status, err := s.site.stop(ctx, 1, syscall.SIGKILL)
				if err == nil && status != -1 {
					err = fmt.Errorf("a killed copy exited with %d", status)
				}
				killed <- err
			}()
		}
		group.Go(func() {
			status, _, err := s.send(ctx, request)
			answered[index] = err == nil && status == http.StatusOK
		})
		time.Sleep(20 * time.Millisecond)
	}
	group.Wait()
	if err := <-killed; err != nil {
		return "", err
	}
	lost, unanswered := 0, 0
	for index := range sealed {
		visits := s.visitsTo(token(index))
		if visits > 1 || answered[index] && visits != 1 {
			return "", fmt.Errorf("request %d was fetched %d times", index, visits)
		}
		if !answered[index] {
			unanswered++
			lost += visits
		}
	}
	if unanswered == 0 {
		return "", errors.New("the kill interrupted nothing, so this proved nothing")
	}
	address, err := s.site.start(ctx, 1)
	if err != nil {
		return "", err
	}
	s.addresses[0] = address
	s.relay.Route(s.addresses[:]...)
	// The first repeat may accept a request that never reached a copy. After that, nothing may.
	for round := range 2 {
		if err := together(sealed, func(index int, request rehearsal.Sealed) error {
			status, _, err := s.send(ctx, request)
			if err != nil || status != http.StatusBadRequest && (answered[index] || round > 0 || status != http.StatusOK) {
				return fmt.Errorf("repeating request %d in round %d got %d and %w", index, round, status, err)
			}
			if visits := s.visitsTo(token(index)); visits > 1 {
				return fmt.Errorf("request %d was fetched %d times after the restart", index, visits)
			}
			return nil
		}); err != nil {
			return "", err
		}
	}
	return fmt.Sprintf("%d of %d requests cut off, %d of those already fetched", unanswered, requests, lost), nil
}

func (s *show) strangers(ctx context.Context) (string, error) {
	sealed, err := s.seal(rehearsal.Hosts[0], "/photo/ridge.png")
	if err != nil {
		return "", err
	}
	before, _ := s.stage.Origin.Seen()
	for name, identity := range map[string]rehearsal.Identity{
		"no certificate": {}, "another customer of the same authority": s.stage.Neighbor, "an expired certificate": s.stage.Expired,
	} {
		for _, address := range s.addresses {
			if reply, err := s.post(ctx, address, sealed.Body, identity); err == nil {
				return "", fmt.Errorf("%s got status %d", name, reply.Status)
			}
		}
	}
	if after, _ := s.stage.Origin.Seen(); len(after) != len(before) {
		return "", errors.New("a stranger caused a fetch")
	}
	status, _, err := s.send(ctx, sealed)
	if err != nil || status != http.StatusOK {
		return "", fmt.Errorf("the relay then got %d and %w", status, err)
	}
	return "", nil
}

func (s *show) pause(ctx context.Context) (string, error) {
	sealed, err := s.seal(rehearsal.Hosts[0], "/photo/ridge.png")
	if err != nil {
		return "", err
	}
	if _, err := s.site.admin(ctx, "pause", "-config", configName); err != nil {
		return "", err
	}
	for _, address := range s.addresses {
		if reply, err := s.post(ctx, address, sealed.Body, s.stage.Relay); err != nil || reply.Status != http.StatusServiceUnavailable {
			return "", fmt.Errorf("a paused copy answered %d and %w", reply.Status, err)
		}
	}
	if _, err := s.site.admin(ctx, "resume", "-config", configName); err != nil {
		return "", err
	}
	status, _, err := s.send(ctx, sealed)
	if err != nil || status != http.StatusOK {
		return "", fmt.Errorf("after resuming, the relay got %d and %w", status, err)
	}
	return "", nil
}

// trip is how one request ended. Its time covers everything from sending to opening the reply, with the relay
// and any wait at the gateway, so it can't say which part was slow.
type trip struct {
	took time.Duration
	err  error
}

func seconds(took time.Duration) string { return fmt.Sprintf("%.1fs", took.Seconds()) }

// A plain HTTP status came from the relay. Only an opened reply carries the gateway's status.
type replyStatus struct {
	code    int
	gateway bool
}

func (r replyStatus) Error() string {
	sender := "relay"
	if r.gateway {
		sender = "gateway"
	}
	return fmt.Sprintf("the %s answered %d", sender, r.code)
}

// Use a fixed vocabulary. Even a nested network error can contain an address or request path.
func missReason(err error) string {
	if status, ok := errors.AsType[replyStatus](err); ok {
		switch status.code {
		case http.StatusBadRequest, http.StatusForbidden, http.StatusTooManyRequests,
			http.StatusBadGateway, http.StatusServiceUnavailable:
			return status.Error()
		default:
			return "unexpected HTTP status"
		}
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return "request timed out"
	}
	if errors.Is(err, context.Canceled) {
		return "request canceled"
	}
	if _, ok := errors.AsType[*net.OpError](err); ok {
		return "connection failed"
	}
	return "request failed"
}

// misses groups failed trips by reason, with each group's shortest and longest time.
func misses(failed []trip) string {
	times := map[string][]time.Duration{}
	for _, trip := range failed {
		reason := missReason(trip.err)
		times[reason] = append(times[reason], trip.took)
	}
	var groups []string
	for _, reason := range slices.Sorted(maps.Keys(times)) {
		took := times[reason]
		if len(took) == 1 {
			groups = append(groups, fmt.Sprintf("%s (1 miss after %s)", reason, seconds(took[0])))
		} else {
			groups = append(groups, fmt.Sprintf("%s (%d misses after %s to %s)",
				reason, len(took), seconds(slices.Min(took)), seconds(slices.Max(took))))
		}
	}
	return strings.Join(groups, ", ")
}

// memory fills every place with the largest image while sampling each copy.
func (s *show) memory(ctx context.Context) (string, error) {
	const rounds, atOnce = 3, 60
	sampling, stop := context.WithCancel(ctx)
	defer stop()
	peaks := make(chan int, len(s.addresses))
	for index := range s.addresses {
		go func() {
			peak := 0
			for sampling.Err() == nil {
				if used, err := s.site.memory(ctx, index+1); err == nil {
					peak = max(peak, used)
				}
				time.Sleep(20 * time.Millisecond)
			}
			peaks <- peak
		}()
	}
	delivered := 0
	var missed []trip
	var paces []string
	for range rounds {
		started, results := time.Now(), make(chan trip, atOnce)
		for range atOnce {
			sealed, err := s.seal(rehearsal.Hosts[0], "/size/huge.png")
			if err != nil {
				return "", err
			}
			go func() {
				sent := time.Now()
				status, _, err := s.send(ctx, sealed)
				if err == nil && status != http.StatusOK {
					err = replyStatus{code: status, gateway: true}
				}
				results <- trip{took: time.Since(sent), err: err}
			}()
		}
		for range atOnce {
			if result := <-results; result.err != nil {
				missed = append(missed, result)
			} else {
				delivered++
			}
		}
		paces = append(paces, seconds(time.Since(started)))
	}
	pace := "rounds took " + strings.Join(paces, ", ")
	stop()
	for range s.addresses {
		s.report.PeakBytes = max(s.report.PeakBytes, <-peaks)
	}
	if delivered != rounds*atOnce {
		return "", fmt.Errorf("only %d of %d images arrived, %s, %s", delivered, rounds*atOnce, pace, misses(missed))
	}
	seen := "memory not measured"
	if s.report.PeakBytes > 0 {
		seen = fmt.Sprintf("sampled up to %d MB in one copy", s.report.PeakBytes>>20)
	}
	return fmt.Sprintf("%d images of 4 MB, %d at once, %s, %s", delivered, atOnce, seen, pace), nil
}

func (s *show) privacy(ctx context.Context) (string, error) {
	files, err := s.site.stored(ctx)
	if err != nil {
		return "", err
	}
	if len(files["claims.db"]) == 0 {
		return "", errors.New("the store wasn't found")
	}
	for number := range s.addresses {
		logs, err := s.site.logs(ctx, number+1)
		if err != nil {
			return "", err
		}
		files[fmt.Sprintf("log %d", number+1)] = []byte(logs)
	}
	names := append(s.names(), s.stage.Origin.Address, "::1", "private")
	for file, content := range files {
		for _, name := range names {
			if !strings.HasPrefix(file, "log") && name == "::1" {
				continue // Three bytes turn up by chance in a file of random keys.
			}
			if bytes.Contains(content, []byte(name)) {
				return "", fmt.Errorf("%s holds %q", file, name)
			}
		}
	}
	return fmt.Sprintf("%d planted values, %d files", len(names), len(files)), nil
}

func (s *show) stopCopies(ctx context.Context) (string, error) {
	for number := range s.addresses {
		status, err := s.site.stop(ctx, number+1, syscall.SIGTERM)
		if err != nil || status != 0 {
			return "", fmt.Errorf("copy %d stopped with %d and %w", number+1, status, err)
		}
	}
	if err := s.keepLogs(ctx); err != nil {
		return "", err
	}
	visits, _ := s.stage.Origin.Seen()
	s.report.Relayed, s.report.Fetched = len(s.relay.Seen()), len(visits)
	for number := range s.addresses {
		logs, err := s.site.logs(ctx, number+1)
		if err != nil {
			return "", err
		}
		if err := checkFinishedLog(logs); err != nil {
			return "", fmt.Errorf("copy %d: %w", number+1, err)
		}
	}
	return "", nil
}

func (s *show) keepLogs(ctx context.Context) error {
	var problems []error
	for number := range s.addresses {
		if logs, err := s.site.logs(ctx, number+1); err == nil {
			name := filepath.Join(s.evidence, fmt.Sprintf("gateway-%d.log", number+1))
			problems = append(problems, os.WriteFile(name, []byte(logs), 0o600))
		}
	}
	return errors.Join(problems...)
}

func (s *show) otherStore(ctx context.Context) (string, error) {
	const other = "/config/other-store.json"
	if _, err := s.site.admin(ctx, "serve", "-config", other); err == nil {
		return "", errors.New("the gateway ran without a store")
	}
	if _, err := s.site.admin(ctx, "init", "-config", other); err != nil {
		return "", err
	}
	_, err := s.site.admin(ctx, "serve", "-config", other)
	if err == nil || !strings.Contains(err.Error(), "another claim store") {
		return "", fmt.Errorf("an empty store got %w", err)
	}
	return "", nil
}
