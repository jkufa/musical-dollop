package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
)

// The test binary becomes the command itself when this is set, so tests see its real output.
const asCommand = "RUN_IMAGE_GATEWAY"

func TestMain(m *testing.M) {
	if os.Getenv(asCommand) != "" {
		main()
		return
	}
	os.Exit(m.Run())
}

func command(t *testing.T, arguments ...string) (stdout, stderr string, err error) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 20*time.Second)
	defer cancel()
	process := exec.CommandContext(ctx, os.Args[0], arguments...)
	process.Env = append(os.Environ(), asCommand+"=1")
	var output, problems bytes.Buffer
	process.Stdout, process.Stderr = &output, &problems
	err = process.Run()
	if ctx.Err() != nil {
		t.Errorf("%q didn't stop", arguments)
	}
	return output.String(), problems.String(), err
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

// arrange makes a working setup in which every name an operator could choose is planted.
func arrange(t *testing.T) (stage *rehearsal.Stage, config string) {
	t.Helper()
	if os.Geteuid() == 0 {
		t.Skip("the command refuses to run as root")
	}
	folder := filepath.Join(t.TempDir(), "planted-folder")
	must(t, os.Mkdir(folder, 0o700))
	stage, err := rehearsal.NewStage(folder)
	must(t, err)
	t.Cleanup(func() { _ = stage.Close() })
	config, err = stage.Write("planted-config.json", stage.Config())
	must(t, err)
	for _, arguments := range [][]string{
		{"init", "-config", config}, {"keygen", "-config", config, "-id", "1", "-out", filepath.Join(folder, "key-1.json")},
	} {
		if _, stderr, err := command(t, arguments...); err != nil || stderr != "" {
			t.Fatalf("%s failed: %v, %s", arguments[0], err, stderr)
		}
	}
	if stdout, stderr, err := command(t, "check", "-config", config); err != nil || stderr != "" || !strings.HasPrefix(stdout, "ok: ") {
		t.Fatalf("the working setup was refused: %v, %s", err, stderr)
	}
	return stage, config
}

// expectPrivate checks that a failure says what to fix and repeats nothing it was given.
func expectPrivate(t *testing.T, want string, private []string, arguments ...string) {
	t.Helper()
	stdout, stderr, err := command(t, arguments...)
	if err == nil {
		t.Errorf("%s succeeded", arguments[0])
	}
	if !strings.Contains(stderr, want) {
		t.Errorf("%s didn't say %q: %s", arguments[0], want, stderr)
	}
	if stdout != "" {
		t.Errorf("%s failed and still printed %q", arguments[0], stdout)
	}
	for _, value := range append(private, "planted") {
		if strings.Contains(strings.ToLower(stdout+stderr), strings.ToLower(value)) {
			t.Errorf("%s repeated %q: %s%s", arguments[0], value, stdout, stderr)
		}
	}
}

func TestStartupErrorsNameFieldsAndNeverValues(t *testing.T) {
	stage, _ := arrange(t)
	write := func(name, content string) string {
		path := filepath.Join(stage.Folder, name)
		must(t, os.WriteFile(path, []byte(content), 0o600))
		return path
	}
	write("planted.pem", "-----BEGIN PLANTED-----\nAAAA\n-----END PLANTED-----\n")
	write("planted-noise.json", `{"planted": `)
	write("planted-unbound.json", `{"id": 2, "private": "cGxhbnRlZA=="}`)
	write("planted-short.json", `{"id": 2, "store": "00112233445566778899aabbccddeeff", "private": "cGxhbnRlZA=="}`)
	write("planted-noise.db", strings.Repeat("planted", 4_000))
	open := write("planted-open.key", "planted")
	must(t, os.Chmod(open, 0o644))
	taken, err := net.Listen("tcp", "127.0.0.1:0")
	must(t, err)
	defer taken.Close()

	image := func(path, token string) func(*gateway.File) {
		return func(file *gateway.File) {
			file.Origins[0].Images[1] = gateway.ImageFile{Path: path, Token: token}
		}
	}
	for want, test := range map[string]struct {
		change  func(*gateway.File)
		private []string
	}{
		"listen: use an IP address":     {change: func(file *gateway.File) { file.Listen = "planted.example:8443" }},
		"path: use an absolute":         {change: func(file *gateway.File) { file.Path = "/gateway?planted=1" }},
		"tls.certificate: no such":      {change: func(file *gateway.File) { file.TLS.Certificate = "planted-missing.pem" }},
		"tls.certificate: is a":         {change: func(file *gateway.File) { file.TLS.Certificate = "." }},
		"tls: use a PEM":                {change: func(file *gateway.File) { file.TLS.Certificate = "planted.pem" }},
		"tls.key: no such":              {change: func(file *gateway.File) { file.TLS.Key = "planted-missing.key" }},
		"tls.key: other accounts":       {change: func(file *gateway.File) { file.TLS.Key = "planted-open.key" }},
		"relay.authority: no such":      {change: func(file *gateway.File) { file.Relay.Authority = "planted-missing.pem" }},
		"relay.authority: the file":     {change: func(file *gateway.File) { file.Relay.Authority = "planted.pem" }},
		"relay.keys[1]: use":            {change: func(file *gateway.File) { file.Relay.Keys = append(file.Relay.Keys, "sha256/planted") }},
		"keys[1]: no such":              {change: func(file *gateway.File) { file.Keys = append(file.Keys, "planted-missing.json") }},
		"keys[1]: other accounts":       {change: func(file *gateway.File) { file.Keys = append(file.Keys, "planted-open.key") }},
		"keys[1]: the file isn't":       {change: func(file *gateway.File) { file.Keys = append(file.Keys, "planted-noise.json") }},
		"keys[1]: the key doesn't":      {change: func(file *gateway.File) { file.Keys = append(file.Keys, "planted-unbound.json") }},
		"keys[1]: the file doesn't":     {change: func(file *gateway.File) { file.Keys = append(file.Keys, "planted-short.json") }},
		"open the claim store: no such": {change: func(file *gateway.File) { file.Store = "planted-missing.db" }},
		"open the claim store: read":    {change: func(file *gateway.File) { file.Store = "planted-noise.db" }},
		"origins[1].host: use":          {change: func(file *gateway.File) { file.Origins[1].Host = "Planted.example" }},
		"origins[1].host: each": {
			change:  func(file *gateway.File) { file.Origins[1].Host = file.Origins[0].Host },
			private: []string{"fieldnotes"},
		},
		"origins[1].address: use an IP": {change: func(file *gateway.File) { file.Origins[1].Address = "planted.example:443" }},
		"origins[1].address: a rehearsal": {
			change:  func(file *gateway.File) { file.Origins[1].Address = "9.9.9.9:443" },
			private: []string{"9.9.9.9", "postbox"},
		},
		"origins[1].authority: no such": {change: func(file *gateway.File) { file.Origins[1].Authority = "planted-missing.pem" }},
		"origins[1].images: list":       {change: func(file *gateway.File) { file.Origins[1].Images = nil }, private: []string{"postbox"}},
		"origins[0].images[1].path: use": {
			change: image("/planted path/reader.png?planted=reader@home.example", ""), private: []string{"fieldnotes", "reader"},
		},
		"origins[0].images[1].token: use": {change: image("/photo/planted.png", "planted&token"), private: []string{"fieldnotes"}},
		"limits.daily: use a number": {
			change: func(file *gateway.File) { file.Limits.Daily = -31_337 }, private: []string{"31337"},
		},
	} {
		t.Run(want, func(t *testing.T) {
			file := stage.Config()
			test.change(&file)
			path, err := stage.Write("planted-changed.json", file)
			must(t, err)
			for _, name := range []string{"check", "serve"} {
				expectPrivate(t, want, test.private, name, "-config", path)
			}
		})
	}

	file := stage.Config()
	file.Listen = taken.Addr().String()
	path, err := stage.Write("planted-changed.json", file)
	must(t, err)
	expectPrivate(t, "listen: address already in use", []string{file.Listen, "127.0.0.1"}, "serve", "-config", path)
}

func TestUnreadableConfigurationsStayPrivate(t *testing.T) {
	stage, config := arrange(t)
	working, err := json.MarshalIndent(stage.Config(), "", "  ")
	must(t, err)
	edit := func(old, new string) string { return strings.Replace(string(working), old, new, 1) }
	for name, test := range map[string]struct {
		content, want string
		private       []string
	}{
		"unknown field":  {edit(`"listen"`, `"planted": "planted", "listen"`), "a field name this version doesn't know", nil},
		"wrong type":     {edit(`"path": "/gateway"`, `"path": ["planted"]`), "path on line 4 has the wrong type", nil},
		"wrong number":   {edit(`"limits": {`, `"limits": {"daily": 31337.5`), "limits.daily on line", []string{"31337"}},
		"not an object":  {`["planted"]`, "the value on line 1 has the wrong type", nil},
		"syntax":         {edit(`"/gateway"`, `planted`), "line 4 isn't valid JSON", nil},
		"cut short":      {`{"path": "/planted`, "empty or cut short", nil},
		"empty":          {"", "empty or cut short", nil},
		"trailing":       {string(working) + `{"planted": 1}`, "unexpected content after it ends", nil},
		"trailing noise": {string(working) + `planted`, "unexpected content after it ends", nil},
	} {
		t.Run(name, func(t *testing.T) {
			path := filepath.Join(stage.Folder, "planted-changed.json")
			must(t, os.WriteFile(path, []byte(test.content), 0o600))
			expectPrivate(t, test.want, test.private, "check", "-config", path)
		})
	}

	// SQLite's own message would name the table.
	db, err := sql.Open("sqlite", filepath.Join(stage.Folder, "claims.db"))
	must(t, err)
	_, err = db.Exec(`CREATE TABLE planted (planted); PRAGMA writable_schema = ON;
		UPDATE sqlite_schema SET sql = 'CREATE TABLE planted (planted' WHERE name = 'planted'`)
	must(t, err)
	must(t, db.Close())
	for _, name := range []string{"check", "serve", "pause"} {
		expectPrivate(t, "open the claim store: read the store: ", nil, name, "-config", config)
	}
}

func TestBadArgumentsStayPrivate(t *testing.T) {
	stage, config := arrange(t)
	missing := filepath.Join(stage.Folder, "missing.json")
	for name, test := range map[string]struct {
		want      string
		arguments []string
	}{
		"no command":          {"usage:", []string{""}},
		"unknown command":     {"usage:", []string{"planted", "-config", config}},
		"unknown option":      {"an option is unknown", []string{"check", "-planted=planted"}},
		"option without text": {"has no value", []string{"check", "-config"}},
		"extra argument":      {"usage:", []string{"check", "-config", config, "planted"}},
		"help":                {"usage:", []string{"check", "-help", "planted"}},
		"missing file":        {"read the configuration: no such file", []string{"check", "-config", missing}},
		"folder":              {"read the configuration: is a directory", []string{"check", "-config", stage.Folder}},
		"identifier":          {"one of the wrong kind", []string{"keygen", "-config", config, "-id", "planted"}},
		"identifier range":    {"-id from 1 to 255", []string{"keygen", "-config", config, "-id", "999", "-out", missing}},
		"existing key": {"create the private key: file exists",
			[]string{"keygen", "-config", config, "-id", "2", "-out", filepath.Join(stage.Folder, "key-1.json")}},
		"key in no folder": {"create the private key: no such file",
			[]string{"keygen", "-config", config, "-id", "2", "-out", filepath.Join(stage.Folder, "missing", "key.json")}},
		"existing store": {"create the claim store: file exists", []string{"init", "-config", config}},
		"relay":          {"export needs -relay", []string{"export", "-config", config, "-relay", "://planted\x7f"}},
		"no relay":       {"export needs -relay", []string{"export", "-config", config}},
	} {
		t.Run(name, func(t *testing.T) { expectPrivate(t, test.want, nil, test.arguments...) })
	}
}

func TestExportPrintsOnlyWhatThePreviewLoads(t *testing.T) {
	stage, config := arrange(t)
	for _, relay := range []string{"https://relay.example/a%20b?c=%2F&d", "http://[::1]:8080/relay"} {
		first, stderr, err := command(t, "export", "-config", config, "-relay", relay)
		second, _, _ := command(t, "export", "-config", config, "-relay", relay)
		var export gateway.Export
		if err != nil || stderr != "" || first != second || json.Unmarshal([]byte(first), &export) != nil || export.Relay != relay {
			t.Errorf("%s gave %q, then %q: %v, %s", relay, first, second, err, stderr)
		}
	}
	for _, relay := range []string{
		"http://planted.example/", "https://planted:secret@relay.example/", "https://planted@relay.example/", "https://@planted.example/",
		"https://planted.example/#", "https://planted.example/#secret", "https://planted%2Eexample/", "https://planted.example:99999/",
		"https://planted.example/%zz", "https://planted.example/?secret=%zz", "https://planted.example/a secret", "https:///planted",
	} {
		expectPrivate(t, "export needs -relay", []string{"relay.example", "secret", "99999", "zz"}, "export", "-config", config, "-relay", relay)
	}

	export := []string{"export", "-config", config, "-relay", "https://planted.example/"}
	store := filepath.Join(stage.Folder, "claims.db")
	must(t, os.Rename(store, store+".old"))
	expectPrivate(t, "open the claim store: no such file", nil, export...)
	if _, stderr, err := command(t, "init", "-config", config); err != nil {
		t.Fatalf("init failed: %v, %s", err, stderr)
	}
	expectPrivate(t, "another claim store", nil, export...)
}
