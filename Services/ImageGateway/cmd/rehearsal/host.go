package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// site runs gateways somewhere. Copies share one configuration and one store.
type site interface {
	// admin runs one command to completion and returns what it printed.
	admin(ctx context.Context, arguments ...string) (string, error)
	// start returns the address a copy listens on.
	start(ctx context.Context, number int) (string, error)
	// stop signals a copy, waits for it and returns its exit status, or -1 if the signal killed it.
	stop(ctx context.Context, number int, signal syscall.Signal) (int, error)
	// logs returns everything a copy has written, across restarts.
	logs(ctx context.Context, number int) (string, error)
	// memory returns a copy's current use in bytes.
	memory(ctx context.Context, number int) (int, error)
	// stored returns the store's files, without the private keys beside them.
	stored(ctx context.Context) (map[string][]byte, error)
	// close removes everything and reports anything left behind.
	close() error
}

const (
	configName = "/config/gateway.json"
	startLimit = 15 * time.Second
)

// startedAddress finds the last address a gateway announced.
func startedAddress(logs string) string {
	var address string
	for line := range strings.Lines(logs) {
		var entry struct{ Msg, Address string }
		if json.Unmarshal([]byte(line), &entry) == nil && entry.Msg == "started" {
			address = entry.Address
		}
	}
	return address
}

func poll(ctx context.Context, limit time.Duration, ready func() (bool, error)) error {
	ctx, cancel := context.WithTimeout(ctx, limit)
	defer cancel()
	for {
		if done, err := ready(); done || err != nil {
			return err
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(20 * time.Millisecond):
		}
	}
}

// processes runs the gateway straight on this host, as this account.
type processes struct {
	binary, folder string
	running        map[int]*process
}

type process struct {
	command *exec.Cmd
	log     *os.File
	done    chan struct{}
}

func newProcesses(binary, folder string) (*processes, error) {
	absolute, err := filepath.Abs(binary)
	return &processes{binary: absolute, folder: folder, running: map[int]*process{}}, err
}

func (p *processes) command(ctx context.Context, arguments []string) *exec.Cmd {
	local := make([]string, len(arguments))
	for index, argument := range arguments {
		local[index] = argument
		if strings.HasPrefix(argument, "/config/") || strings.HasPrefix(argument, "/state/") {
			local[index] = p.folder + argument
		}
	}
	command := exec.CommandContext(ctx, p.binary, local...)
	command.Env = []string{}
	command.Dir = p.folder
	return command
}

func (p *processes) admin(ctx context.Context, arguments ...string) (string, error) {
	return output(p.command(ctx, arguments))
}

func output(command *exec.Cmd) (string, error) {
	var stderr bytes.Buffer
	command.Stderr = &stderr
	printed, err := command.Output()
	if err != nil {
		return string(printed), fmt.Errorf("%w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return string(printed), nil
}

func (p *processes) logName(number int) string {
	return filepath.Join(p.folder, "gateway-"+strconv.Itoa(number)+".log")
}

func (p *processes) start(ctx context.Context, number int) (string, error) {
	log, err := os.OpenFile(p.logName(number), os.O_CREATE|os.O_APPEND|os.O_RDWR, 0o600)
	if err != nil {
		return "", err
	}
	info, err := log.Stat()
	if err != nil {
		return "", err
	}
	command := p.command(context.WithoutCancel(ctx), []string{"serve", "-config", configName})
	command.Stdout, command.Stderr = log, log
	if err := command.Start(); err != nil {
		return "", errors.Join(err, log.Close())
	}
	started := &process{command: command, log: log, done: make(chan struct{})}
	p.running[number] = started
	go func() {
		_ = command.Wait() // The exit status is read from ProcessState.
		close(started.done)
	}()
	var address string
	err = poll(ctx, startLimit, func() (bool, error) {
		written, err := p.logs(ctx, number)
		if err != nil {
			return false, err
		}
		address = startedAddress(written[info.Size():])
		select {
		case <-started.done:
			return false, fmt.Errorf("copy %d exited: %s", number, written[info.Size():])
		default:
			return address != "", nil
		}
	})
	return address, err
}

func (p *processes) stop(ctx context.Context, number int, signal syscall.Signal) (int, error) {
	running := p.running[number]
	if running == nil {
		return 0, fmt.Errorf("copy %d isn't running", number)
	}
	if err := running.command.Process.Signal(signal); err != nil {
		return 0, err
	}
	select {
	case <-running.done:
	case <-ctx.Done():
		return 0, ctx.Err()
	}
	delete(p.running, number)
	return running.command.ProcessState.ExitCode(), running.log.Close()
}

func (p *processes) logs(_ context.Context, number int) (string, error) {
	content, err := os.ReadFile(p.logName(number))
	return string(content), err
}

func (p *processes) memory(ctx context.Context, number int) (int, error) {
	printed, err := output(exec.CommandContext(
		ctx, "ps", "-o", "rss=", "-p", strconv.Itoa(p.running[number].command.Process.Pid)))
	if err != nil {
		return 0, err
	}
	kilobytes, err := strconv.Atoi(strings.TrimSpace(printed))
	return kilobytes << 10, err
}

func (p *processes) stored(context.Context) (map[string][]byte, error) {
	names, err := filepath.Glob(filepath.Join(p.folder, "state", "claims.db*"))
	files := make(map[string][]byte, len(names))
	for _, name := range names {
		content, readErr := os.ReadFile(name)
		err = errors.Join(err, readErr)
		files[filepath.Base(name)] = content
	}
	return files, err
}

// close ends copies that an interrupted rehearsal left running.
func (p *processes) close() error {
	var problems []error
	for _, running := range p.running {
		if err := running.command.Process.Kill(); !errors.Is(err, os.ErrProcessDone) {
			problems = append(problems, err)
		}
		<-running.done
		problems = append(problems, running.log.Close())
	}
	return errors.Join(problems...)
}
