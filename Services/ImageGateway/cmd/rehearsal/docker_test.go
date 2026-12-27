package main

import (
	"bytes"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

// bench holds stand-ins for docker, go and swift. Each writes down how it was called and reaches nothing.
type bench struct{ folder string }

const (
	inspecting = "docker context inspect --format {{.Endpoints.docker.Host}}"
	refusal    = "a socket on this computer"
	// hostAddress has to be the operator's own, so newBench clears whatever this shell holds.
	hostAddress = "IMAGE_GATEWAY_HOST_ADDRESS"
)

func must(t *testing.T, problems ...error) {
	t.Helper()
	if err := errors.Join(problems...); err != nil {
		t.Fatal(err)
	}
}

// newBench puts the stand-ins first in PATH. The stand-in docker reports endpoint as the current context's. What
// the stand-in go builds writes down its arguments too.
func newBench(t *testing.T, endpoint string) bench {
	t.Helper()
	b := bench{folder: t.TempDir()}
	tools := map[string]string{
		"docker": `echo "docker $*" >>"$calls"
case "$1 $2" in
"context inspect") echo '` + endpoint + `' ;;
"version "*) echo arm64 ;;
"run "* | "start "*) cat "$calls.started" >>"$calls.log" ;;
"logs "*) cat "$calls.log" ;;
"port "*) cat "$calls.port" ;;
"build "*)
    echo "host=$DOCKER_HOST context=${DOCKER_CONTEXT-unset} builder=${BUILDX_BUILDER-unset}" >>"$calls"
    for folder; do :; done
    (cd "$folder" && find . | sort | tr '\n' ' ') >"$calls.sent" ;;
esac`,
		"go": `echo "go $*" >>"$calls"
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then
        mkdir -p "$(dirname "$2")"
        printf '#!/bin/sh\necho "built $*" >>"%s"\n' "$calls" >"$2"
        chmod +x "$2"
    fi
    shift
done`,
		"swift": `echo "swift $*" >>"$calls"`,
	}
	for name, body := range tools {
		script := fmt.Sprintf("#!/bin/sh\ncalls='%s'\n%s\n", filepath.Join(b.folder, "calls"), body)
		must(t, os.WriteFile(filepath.Join(b.folder, name), []byte(script), 0o755))
	}
	t.Setenv("PATH", b.folder+string(os.PathListSeparator)+os.Getenv("PATH"))
	for _, name := range []string{"DOCKER_HOST", "DOCKER_CONTEXT", "BUILDX_BUILDER", hostAddress} {
		t.Setenv(name, "") // Restores this shell's own value afterwards.
		must(t, os.Unsetenv(name))
	}
	return b
}

func (b bench) calls(t *testing.T) []string {
	t.Helper()
	written, err := os.ReadFile(filepath.Join(b.folder, "calls"))
	if err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	return strings.FieldsFunc(string(written), func(r rune) bool { return r == '\n' })
}

func (b bench) sent(t *testing.T) string {
	t.Helper()
	listed, err := os.ReadFile(filepath.Join(b.folder, "calls.sent"))
	must(t, err)
	return strings.TrimSpace(string(listed))
}

// localSocket listens at a path short enough for a Unix socket's limit.
func localSocket(t *testing.T) string {
	t.Helper()
	folder, err := os.MkdirTemp("", "dock")
	must(t, err)
	listener, err := net.Listen("unix", filepath.Join(folder, "s"))
	must(t, err)
	t.Cleanup(func() { must(t, listener.Close(), os.RemoveAll(folder)) })
	return "unix://" + listener.Addr().String()
}

// project is a copy of the script in an empty repository, so a test can't touch the real build folder.
func project(t *testing.T) (root, script string) {
	t.Helper()
	root = t.TempDir()
	script = filepath.Join(root, "scripts", "image-gateway.sh")
	// The script is outside this module, so Go would reuse an old result after it changes. The check command
	// passes its checksum here. Add -count=1 when you run these tests by hand.
	_ = os.Getenv("IMAGE_GATEWAY_SCRIPT")
	content, err := os.ReadFile(filepath.Join("..", "..", "..", "..", "scripts", "image-gateway.sh"))
	must(t, err, os.Mkdir(filepath.Dir(script), 0o755), os.WriteFile(script, content, 0o755))
	for _, folder := range []string{"testdata", "deploy"} {
		must(t, os.MkdirAll(filepath.Join(root, "Services", "ImageGateway", folder), 0o755))
	}
	return root, script
}

func TestOnlyALocalDockerIsUsed(t *testing.T) {
	local := localSocket(t)
	plain := filepath.Join(t.TempDir(), "file")
	must(t, os.WriteFile(plain, nil, 0o600))
	for name, test := range map[string]struct {
		context     string
		environment map[string]string
		inspects    bool
	}{
		"context over ssh":            {"ssh://builder.example", nil, true},
		"context over tcp":            {"tcp://192.0.2.1:2376", nil, true},
		"context over a tcp tunnel":   {"tcp://127.0.0.1:2375", nil, true},
		"context from DOCKER_CONTEXT": {"ssh://builder.example", map[string]string{"DOCKER_CONTEXT": "builder"}, true},
		"no endpoint":                 {"", nil, true},
		"DOCKER_HOST over a context":  {local, map[string]string{"DOCKER_HOST": "tcp://192.0.2.1:2376"}, false},
		"DOCKER_HOST without scheme":  {local, map[string]string{"DOCKER_HOST": strings.TrimPrefix(local, "unix://")}, false},
		"missing socket":              {"unix:///nowhere/docker.sock", nil, true},
		"relative socket":             {"unix://docker.sock", nil, true},
		"ordinary file":               {"unix://" + plain, nil, true},
	} {
		expected := []string(nil)
		if test.inspects {
			expected = []string{inspecting}
		}
		// A stand-in is a new program each time, and macOS inspects those slowly. One bench serves both.
		t.Run(name, func(t *testing.T) {
			b := newBench(t, test.context)
			for name, value := range test.environment {
				t.Setenv(name, value)
			}
			if _, err := newContainers(t.Context(), nil, "/no-binary", "/no-dockerfile", t.TempDir(), "test"); err == nil ||
				!strings.Contains(err.Error(), refusal) {
				t.Errorf("the rehearsal said %v", err)
			}
			if calls := b.calls(t); !slices.Equal(calls, expected) {
				t.Errorf("the rehearsal ran %q", calls)
			}
			runRefusedScript(t, b, []string{"linux-test"}, refusal, append(expected, expected...))
		})
	}
	for _, command := range []string{"rehearse --linux", "rehearse --go --linux", "image amd64 local/test"} {
		t.Run(command, func(t *testing.T) {
			b := newBench(t, "ssh://builder.example")
			t.Setenv(hostAddress, "10.0.0.5") // A confirmed address doesn't make a remote Docker acceptable.
			runRefusedScript(t, b, strings.Fields(command), refusal, []string{inspecting})
		})
	}
}

// runRefusedScript expects a refusal, and no more calls than the bench should have seen by then.
func runRefusedScript(t *testing.T, b bench, command []string, refusal string, expected []string) {
	t.Helper()
	_, script := project(t)
	printed, err := exec.CommandContext(t.Context(), "/bin/bash", append([]string{script}, command...)...).CombinedOutput()
	if err == nil || !bytes.Contains(printed, []byte(refusal)) {
		t.Errorf("the script said %q and %v", printed, err)
	}
	if calls := b.calls(t); !slices.Equal(calls, expected) {
		t.Errorf("the script ran %q", calls)
	}
}

func TestContainersNeedAConfirmedHostAddress(t *testing.T) {
	local := localSocket(t)
	for _, command := range []string{"rehearse --linux", "rehearse --linux --go", "rehearse --go --linux"} {
		t.Run(command, func(t *testing.T) {
			b := newBench(t, local)
			runRefusedScript(t, b, strings.Fields(command), hostAddress, []string{inspecting})
			t.Setenv(hostAddress, "")
			runRefusedScript(t, b, strings.Fields(command), hostAddress, []string{inspecting, inspecting})
		})
	}
}

func TestTheScriptPassesOnOnlyTheConfirmedAddress(t *testing.T) {
	for command, expected := range map[string]string{
		"rehearse --linux --go": "-origin-address 10.0.0.5 ",
		"rehearse --go":         "",
	} {
		t.Run(command, func(t *testing.T) {
			b := newBench(t, localSocket(t))
			t.Setenv(hostAddress, "10.0.0.5")
			_, script := project(t)
			arguments := append([]string{script}, strings.Fields(command)...)
			if printed, err := exec.CommandContext(t.Context(), "/bin/bash", arguments...).CombinedOutput(); err != nil {
				t.Fatalf("%v: %s", err, printed)
			}
			calls := b.calls(t)
			last := calls[len(calls)-1]
			if !strings.HasPrefix(last, "built ") || !strings.Contains(last, expected) ||
				expected == "" && strings.Contains(last, "-origin-address") {
				t.Errorf("the script ended with %q", last)
			}
		})
	}
}

func TestARehearsalRefusesAnUnconfirmedAddress(t *testing.T) {
	b := newBench(t, localSocket(t))
	host, linux := options{binary: "/no-binary"}, options{linuxBinary: "/no-binary"}
	for _, test := range []struct {
		options
		addresses []string
	}{
		{host, []string{"", "192.168.5.2", "127.0.0.2", "0.0.0.0", "::1", "localhost", "127.0.0.1:80"}},
		{linux, []string{
			"", "127.0.0.1", "0.0.0.0", "192.0.2.9", "198.51.100.9", "172.15.0.1", "172.32.0.1", "100.64.0.1",
			"169.254.169.254", "224.0.0.1", "255.255.255.255", "fd00::1", "fe80::1%en0", "::ffff:192.168.5.2",
			"192.168.5.2:80", "192.168.5.2/24", "192.168.5.02", " 192.168.5.2", "192.168.5", "host.docker.internal",
		}},
	} {
		for _, address := range test.addresses {
			chosen := test.options
			chosen.originAddress, chosen.evidence = address, filepath.Join(t.TempDir(), "evidence")
			if err := rehearse(t.Context(), chosen); err == nil || !strings.Contains(err.Error(), "-origin-address") {
				t.Errorf("%q got %v", address, err)
			}
			if _, err := os.Stat(chosen.evidence); !os.IsNotExist(err) {
				t.Errorf("%q left evidence: %v", address, err)
			}
		}
	}
	if calls := b.calls(t); len(calls) > 0 {
		t.Errorf("the rehearsal ran %q", calls)
	}
	host.originAddress = loopback
	must(t, host.checkOriginAddress())
	for _, address := range []string{"10.0.0.5", "172.16.0.1", "172.31.255.254", "192.168.5.2"} {
		linux.originAddress = address
		must(t, linux.checkOriginAddress())
	}
}

// A key and a store left beside the binary must stay out of the image, and stay where they are.
func leaveState(t *testing.T, folder string) string {
	t.Helper()
	left := filepath.Join(folder, "state", "key-1.json")
	must(t, os.MkdirAll(filepath.Dir(left), 0o755), os.WriteFile(left, []byte("planted"), 0o600))
	return left
}

const onlyTheGateway = ". ./image-gateway ./state"

func TestARehearsalBuildsFromAnEmptyState(t *testing.T) {
	local := localSocket(t)
	b, built := newBench(t, local), t.TempDir()
	left := leaveState(t, built)
	gateway := filepath.Join(built, "image-gateway")
	must(t, os.WriteFile(gateway, []byte("built"), 0o755))
	folder := t.TempDir()
	must(t, os.Mkdir(filepath.Join(folder, "config"), 0o700))
	t.Setenv("DOCKER_CONTEXT", "another")
	site, err := newContainers(t.Context(), nil, gateway, "/no-dockerfile", folder, "test")
	must(t, err)
	must(t, site.close())
	if sent := b.sent(t); sent != onlyTheGateway {
		t.Errorf("the image was built from %q", sent)
	}
	calls := b.calls(t)
	if calls[0] != inspecting || !slices.Contains(calls, "host="+local+" context=unset builder=unset") {
		t.Errorf("the build wasn't pinned to the local socket: %q", calls)
	}
	if _, err := os.Stat(left); err != nil {
		t.Error(err)
	}
}

func TestTheScriptBuildsFromAnEmptyState(t *testing.T) {
	local := localSocket(t)
	b := newBench(t, local)
	root, script := project(t)
	products := filepath.Join(root, ".build", "image-gateway")
	left := leaveState(t, filepath.Join(products, "linux-amd64"))
	t.Setenv("DOCKER_CONTEXT", "another")
	t.Setenv("BUILDX_BUILDER", "remote")
	printed, err := exec.CommandContext(t.Context(), "/bin/bash", script, "image", "amd64", "local/test").CombinedOutput()
	if err != nil {
		t.Fatalf("%v: %s", err, printed)
	}
	if sent := b.sent(t); sent != onlyTheGateway {
		t.Errorf("the image was built from %q", sent)
	}
	calls := b.calls(t)
	if calls[0] != inspecting || !slices.Contains(calls, "host="+local+" context=unset builder=default") {
		t.Errorf("the build wasn't pinned to the local socket: %q", calls)
	}
	for _, call := range calls {
		if strings.HasPrefix(call, "docker push") || strings.Contains(call, "--push") {
			t.Errorf("the script pushed: %q", call)
		}
	}
	if _, err := os.Stat(left); err != nil {
		t.Error(err)
	}
	if entries, err := os.ReadDir(products); err != nil || len(entries) != 1 {
		t.Errorf("the build left %v and %v", entries, err)
	}
}
