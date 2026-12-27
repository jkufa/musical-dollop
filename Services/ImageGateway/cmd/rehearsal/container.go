package main

import (
	"archive/tar"
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"delight/imagegateway/internal/rehearsal"
)

const (
	gatewayUser   = 65_532
	containerPort = "8443"
	label         = "delight.image-gateway.rehearsal"
	// handshakeLimit ends one attempt that a forwarder accepted and then left hanging.
	handshakeLimit = 2 * time.Second
)

// containers runs the packaged gateway in Docker. Every object carries this run's own label, and
// close removes those objects and nothing else.
type containers struct {
	name        string
	environment []string
	started     map[int]bool
	stage       *rehearsal.Stage
}

func newContainers(
	ctx context.Context, stage *rehearsal.Stage, gateway, dockerfile, folder, run string,
) (*containers, error) {
	host, err := localDocker(ctx)
	if err != nil {
		return nil, err
	}
	buildContext, err := newBuildContext(gateway, folder)
	if err != nil {
		return nil, err
	}
	// An empty Docker configuration keeps this account's registry credentials out of the build.
	settings := filepath.Join(folder, "docker")
	if err := os.Mkdir(settings, 0o700); err != nil {
		return nil, err
	}
	c := &containers{
		name: "delight-image-gateway-" + run, started: map[int]bool{}, stage: stage,
		environment: []string{
			"PATH=" + os.Getenv("PATH"), "HOME=" + settings, "DOCKER_CONFIG=" + settings,
			"DOCKER_HOST=" + host,
			"DOCKER_BUILDKIT=0", // The classic builder leaves no build cache behind.
		},
	}
	if _, err := c.docker(
		ctx, "build", "--quiet", "--network", "none", "--label", c.label(), "--tag", c.name, "--file", dockerfile, buildContext,
	); err != nil {
		return nil, errors.Join(err, c.close())
	}
	return c, c.load(ctx, folder)
}

// localDocker returns the socket that every later command is pinned to. It reads Docker's settings and
// contacts no daemon, so a remote one never hears from a rehearsal. If DOCKER_HOST is set, a rehearsal uses
// it and ignores every context. That's a rule of its own, and later commands get no other Docker setting.
func localDocker(ctx context.Context) (string, error) {
	host := os.Getenv("DOCKER_HOST")
	if host == "" {
		inspected, err := output(exec.CommandContext(ctx, "docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}"))
		if err != nil {
			return "", err
		}
		host = strings.TrimSpace(inspected)
	}
	path, isSocket := strings.CutPrefix(host, "unix://")
	info, err := os.Stat(path)
	if !isSocket || !filepath.IsAbs(path) || err != nil || info.Mode()&os.ModeSocket == 0 {
		return "", errors.New("Docker has to use a socket on this computer. Start a local Docker, then choose it with docker context use or DOCKER_HOST")
	}
	return host, nil
}

// newBuildContext makes the folder that becomes the image: the gateway and a state folder that's empty
// because it's new. Nothing beside the given binary can get in.
func newBuildContext(gateway, folder string) (string, error) {
	built := filepath.Join(folder, "image")
	if err := errors.Join(os.Mkdir(built, 0o755), os.Mkdir(filepath.Join(built, "state"), 0o755)); err != nil {
		return "", err
	}
	binary, err := os.ReadFile(gateway)
	if err != nil {
		return "", err
	}
	return built, os.WriteFile(filepath.Join(built, "image-gateway"), binary, 0o755)
}

func (c *containers) label() string { return label + "=" + c.name }

func (c *containers) docker(ctx context.Context, arguments ...string) (string, error) {
	command := exec.CommandContext(ctx, "docker", arguments...)
	command.Env = c.environment
	return output(command)
}

// load copies the configuration into a volume that the gateway's account owns.
func (c *containers) load(ctx context.Context, folder string) error {
	for _, volume := range []string{"config", "state"} {
		if _, err := c.docker(ctx, "volume", "create", "--label", c.label(), c.name+"-"+volume); err != nil {
			return errors.Join(err, c.close())
		}
	}
	archive, err := packed(filepath.Join(folder, "config"))
	if err != nil {
		return errors.Join(err, c.close())
	}
	loader := c.name + "-loader"
	_, err = c.docker(ctx, "create", "--name", loader, "--label", c.label(), "--network", "none",
		"--volume", c.name+"-config:/config", "--volume", c.name+"-state:/state", c.name)
	if err == nil {
		command := exec.CommandContext(ctx, "docker", "cp", "-", loader+":/config")
		command.Env, command.Stdin = c.environment, archive
		_, err = output(command)
	}
	if err == nil {
		_, err = c.docker(ctx, "rm", loader)
	}
	if err != nil {
		return errors.Join(err, c.close())
	}
	return nil
}

func packed(folder string) (io.Reader, error) {
	entries, err := os.ReadDir(folder)
	if err != nil {
		return nil, err
	}
	var buffer bytes.Buffer
	writer := tar.NewWriter(&buffer)
	for _, entry := range entries {
		content, err := os.ReadFile(filepath.Join(folder, entry.Name()))
		if err != nil {
			return nil, err
		}
		if err := writer.WriteHeader(&tar.Header{
			Name: entry.Name(), Mode: 0o600, Uid: gatewayUser, Gid: gatewayUser, Size: int64(len(content)),
			ModTime: time.Now(),
		}); err != nil {
			return nil, err
		}
		if _, err := writer.Write(content); err != nil {
			return nil, err
		}
	}
	return &buffer, writer.Close()
}

// hardening matches deploy/compose.sample.yaml.
func (c *containers) hardening() []string {
	user := strconv.Itoa(gatewayUser)
	return []string{
		"--label", c.label(), "--user", user + ":" + user, "--read-only", "--cap-drop", "ALL",
		"--security-opt", "no-new-privileges:true", "--memory", "512m", "--memory-swap", "512m", "--pids-limit", "128",
		"--cpus", "1", "--pull", "never",
		"--volume", c.name + "-config:/config:ro", "--volume", c.name + "-state:/state",
	}
}

func (c *containers) admin(ctx context.Context, arguments ...string) (string, error) {
	command := append([]string{"run", "--rm", "--network", "none"}, c.hardening()...)
	return c.docker(ctx, append(append(command, c.name), arguments...)...)
}

// refusesRoot checks that overriding the image's account doesn't work.
func (c *containers) refusesRoot(ctx context.Context) error {
	_, err := c.docker(ctx, "run", "--rm", "--label", c.label(), "--network", "none", "--pull", "never", "--user", "0:0", c.name)
	if err == nil || !strings.Contains(err.Error(), "without root access") {
		return fmt.Errorf("running as root got %w", err)
	}
	return nil
}

func (c *containers) container(number int) string { return c.name + "-" + strconv.Itoa(number) }

func (c *containers) start(ctx context.Context, number int) (string, error) {
	name := c.container(number)
	before := ""
	var err error
	if c.started[number] {
		if before, err = c.logs(ctx, number); err != nil {
			return "", err
		}
		_, err = c.docker(ctx, "start", name)
	} else {
		command := append([]string{"run", "--detach", "--name", name}, c.hardening()...)
		_, err = c.docker(ctx, append(command, "--publish", loopback+"::"+containerPort, c.name)...)
	}
	if err != nil {
		return "", err
	}
	c.started[number] = true
	ctx, cancel := context.WithTimeout(ctx, startLimit) // Covers the log and the port together.
	defer cancel()
	if err := poll(ctx, startLimit, func() (bool, error) {
		written, err := c.logs(ctx, number)
		if err != nil {
			return false, err
		}
		if startedAddress(strings.TrimPrefix(written, before)) != "" {
			return true, nil
		}
		state, err := c.docker(ctx, "inspect", "--format", "{{.State.Running}}", name)
		if err == nil && strings.TrimSpace(state) != "true" {
			err = fmt.Errorf("copy %d exited: %s", number, strings.TrimPrefix(written, before))
		}
		return false, err
	}); err != nil {
		return "", err
	}
	printed, err := c.docker(ctx, "port", name, containerPort+"/tcp")
	if err != nil {
		return "", err
	}
	address, err := publishedAddress(printed)
	if err != nil {
		return "", err
	}
	return address, awaitPort(ctx, startLimit, address, c.stage)
}

// publishedAddress accepts the one kind of address start asks Docker for, so nothing else is ever dialed.
func publishedAddress(printed string) (string, error) {
	address, err := netip.ParseAddrPort(strings.TrimSpace(printed))
	if err != nil || address.Addr().String() != loopback || address.Port() == 0 {
		return "", fmt.Errorf("Docker published %q instead of one port on %s", printed, loopback)
	}
	return address.String(), nil
}

// awaitPort waits until the gateway answers at a published address. Docker in a virtual machine publishes a
// port there first, and another program forwards it to this host a moment later.
func awaitPort(ctx context.Context, limit time.Duration, address string, stage *rehearsal.Stage) error {
	var last error
	if err := poll(ctx, limit, func() (bool, error) {
		last = shakeHands(ctx, address, stage)
		return last == nil, nil
	}); err != nil {
		return fmt.Errorf("the published port wasn't ready: %w, and the last handshake got %w", err, last)
	}
	return nil
}

// shakeHands connects as the relay and hangs up without a request, so the gateway has nothing to claim, count
// or log. With TLS 1.3 a client finishes first, and only the gateway's goodbye shows that it took the certificate.
func shakeHands(ctx context.Context, address string, stage *rehearsal.Stage) error {
	ctx, cancel := context.WithTimeout(ctx, handshakeLimit)
	defer cancel()
	dialed, err := (&net.Dialer{}).DialContext(ctx, "tcp", address)
	if err != nil {
		return err
	}
	defer dialed.Close()
	// Every step from here ends at the deadline, or sooner if ctx is canceled.
	defer context.AfterFunc(ctx, func() { _ = dialed.Close() })()
	deadline, _ := ctx.Deadline()
	if err := dialed.SetDeadline(deadline); err != nil {
		return err
	}
	connection := tls.Client(dialed, &tls.Config{
		MinVersion: tls.VersionTLS13, RootCAs: stage.Gateway.Pool(), ServerName: rehearsal.GatewayName,
		Certificates: []tls.Certificate{stage.Relay.TLS},
	})
	if err := connection.HandshakeContext(ctx); err != nil {
		return err
	}
	if err := connection.CloseWrite(); err != nil {
		return err
	}
	if _, err := connection.Read(make([]byte, 1)); !errors.Is(err, io.EOF) {
		return fmt.Errorf("the gateway didn't say goodbye: %w", err)
	}
	return nil
}

func (c *containers) stop(ctx context.Context, number int, signal syscall.Signal) (int, error) {
	name := c.container(number)
	if _, err := c.docker(ctx, "kill", "--signal", strconv.Itoa(int(signal)), name); err != nil {
		return 0, err
	}
	printed, err := c.docker(ctx, "wait", name)
	if err != nil {
		return 0, err
	}
	status, err := strconv.Atoi(strings.TrimSpace(printed))
	if status > 128 {
		status = -1
	}
	return status, err
}

func (c *containers) logs(ctx context.Context, number int) (string, error) {
	command := exec.CommandContext(ctx, "docker", "logs", c.container(number))
	command.Env = c.environment
	combined, err := command.CombinedOutput()
	return string(combined), err
}

func (c *containers) memory(ctx context.Context, number int) (int, error) {
	printed, err := c.docker(ctx, "stats", "--no-stream", "--format", "{{.MemUsage}}", c.container(number))
	if err != nil {
		return 0, err
	}
	used, _, _ := strings.Cut(printed, " ")
	for unit, size := range map[string]float64{"GiB": 1 << 30, "MiB": 1 << 20, "KiB": 1 << 10} {
		if number, matched := strings.CutSuffix(used, unit); matched {
			value, err := strconv.ParseFloat(number, 64)
			return int(value * size), err
		}
	}
	return 0, fmt.Errorf("Docker reported %q", printed)
}

func (c *containers) stored(ctx context.Context) (map[string][]byte, error) {
	command := exec.CommandContext(ctx, "docker", "cp", c.container(1)+":/state", "-")
	command.Env = c.environment
	archive, err := command.Output()
	if err != nil {
		return nil, err
	}
	files := map[string][]byte{}
	reader := tar.NewReader(bytes.NewReader(archive))
	for {
		header, err := reader.Next()
		if errors.Is(err, io.EOF) {
			return files, nil
		}
		if err != nil {
			return nil, err
		}
		if name := filepath.Base(header.Name); strings.HasPrefix(name, "claims.db") {
			if files[name], err = io.ReadAll(reader); err != nil {
				return nil, err
			}
		}
	}
}

func (c *containers) close() error {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	var problems []error
	filter := "label=" + c.label()
	for _, kind := range []struct{ list, remove []string }{
		{[]string{"ps", "--all", "--quiet", "--filter", filter}, []string{"rm", "--force", "--volumes"}},
		{[]string{"volume", "ls", "--quiet", "--filter", filter}, []string{"volume", "rm"}},
		{[]string{"images", "--quiet", "--filter", filter}, []string{"rmi", "--force"}},
	} {
		found, err := c.docker(ctx, kind.list...)
		problems = append(problems, err)
		if names := strings.Fields(found); len(names) > 0 {
			_, err := c.docker(ctx, append(kind.remove, names...)...)
			problems = append(problems, err)
		}
		if left, err := c.docker(ctx, kind.list...); err != nil || strings.TrimSpace(left) != "" {
			problems = append(problems, err, fmt.Errorf("Docker still lists %q", left))
		}
	}
	return errors.Join(problems...)
}
