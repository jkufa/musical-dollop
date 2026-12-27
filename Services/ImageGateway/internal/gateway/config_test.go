package gateway_test

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/wire"
)

func TestOnlyACompleteConfigurationStarts(t *testing.T) {
	scene := arrange(t, nil)
	if _, err := gateway.Check(t.Context(), scene.config); err != nil {
		t.Fatalf("the working configuration was refused: %v", err)
	}
	address := func(value string) func(*gateway.File) {
		return func(file *gateway.File) { file.Origins[0].Address = value }
	}
	host := func(value string) func(*gateway.File) {
		return func(file *gateway.File) { file.Origins[0].Host = value }
	}
	image := func(path, token string) func(*gateway.File) {
		return func(file *gateway.File) { file.Origins[0].Images[0] = gateway.ImageFile{Path: path, Token: token} }
	}
	public := func(value string) func(*gateway.File) {
		return func(file *gateway.File) {
			file.Rehearsal = false
			file.Origins = file.Origins[:1]
			file.Origins[0].Address = value
		}
	}
	for name, change := range map[string]func(*gateway.File){
		"listen on a name":           func(file *gateway.File) { file.Listen = "localhost:8443" },
		"no path":                    func(file *gateway.File) { file.Path = "" },
		"path with a query":          func(file *gateway.File) { file.Path = "/gateway?key=1" },
		"no certificate":             func(file *gateway.File) { file.TLS.Certificate = "" },
		"another key's certificate":  func(file *gateway.File) { file.TLS.Certificate = "relay-ca.pem" },
		"no relay authority":         func(file *gateway.File) { file.Relay.Authority = "" },
		"relay authority isn't PEM":  func(file *gateway.File) { file.Relay.Authority = "gateway.json" },
		"no relay key":               func(file *gateway.File) { file.Relay.Keys = nil },
		"relay key without a prefix": func(file *gateway.File) { file.Relay.Keys[0] = file.Relay.Keys[0][7:] },
		"short relay key":            func(file *gateway.File) { file.Relay.Keys[0] = "sha256/AAAA" },
		"too many relay keys": func(file *gateway.File) {
			file.Relay.Keys = append(file.Relay.Keys, make([]string, 4)...)
		},
		"no gateway key":           func(file *gateway.File) { file.Keys = nil },
		"the same gateway key":     func(file *gateway.File) { file.Keys = append(file.Keys, file.Keys[0]) },
		"missing gateway key":      func(file *gateway.File) { file.Keys = []string{"key-9.json"} },
		"not a gateway key":        func(file *gateway.File) { file.Keys = []string{"gateway.key"} },
		"missing store":            func(file *gateway.File) { file.Store = "missing.db" },
		"no store":                 func(file *gateway.File) { file.Store = "" },
		"no origins":               func(file *gateway.File) { file.Origins = nil },
		"repeated origin":          func(file *gateway.File) { file.Origins[1] = file.Origins[0] },
		"origin named by address":  host("127.0.0.1"),
		"origin with a wildcard":   host("*.fieldnotes.example"),
		"origin in capitals":       host("Images.fieldnotes.example"),
		"origin with a port":       host("images.fieldnotes.example:443"),
		"origin with no dot":       host("localhost"),
		"origin named as a cover":  host(wire.CoverAuthority),
		"address is a name":        address("images.fieldnotes.example:443"),
		"public in a rehearsal":    address("9.9.9.9:443"),
		"metadata in a rehearsal":  address("169.254.169.254:80"),
		"wildcard path":            image("/photo/*", ""),
		"path with a query, image": image("/photo/a.png?c=1", ""),
		"path that climbs":         image("/photo/../secret.png", ""),
		"escaped path":             image("/photo/%2e%2e/a.png", ""),
		"relative path":            image("photo/a.png", ""),
		"odd parameter name":       image("/photo/a.png", "c&d"),
		"no images":                func(file *gateway.File) { file.Origins[0].Images = nil },
		"negative limit":           func(file *gateway.File) { file.Limits.Fetches = -1 },
		"limit over its ceiling":   func(file *gateway.File) { file.Limits.Requests = 129 },
		"loopback":                 public("127.0.0.1:443"),
		"loopback, IPv6":           public("[::1]:443"),
		"loopback, mapped":         public("[::ffff:127.0.0.1]:443"),
		"private":                  public("10.0.0.5:443"),
		"private, IPv6":            public("[fd00::5]:443"),
		"unspecified":              public("0.0.0.0:443"),
		"metadata":                 public("169.254.169.254:443"),
		"metadata, Azure":          public("168.63.129.16:443"),
		"carrier NAT":              public("100.100.100.200:443"),
		"documentation":            public("192.0.2.10:443"),
		"benchmarking":             public("198.18.0.1:443"),
		"multicast":                public("224.0.0.1:443"),
		"broadcast":                public("255.255.255.255:443"),
		"translated, NAT64":        public("[64:ff9b::a00:5]:443"),
		"translated, 6to4":         public("[2002:a00:5::1]:443"),
		"zoned":                    public("[2606:4700::1%en0]:443"),
	} {
		t.Run(name, func(t *testing.T) {
			file := scene.Config()
			change(&file)
			path, err := scene.Write("changed.json", file)
			check(t, err)
			if summary, err := gateway.Check(t.Context(), path); err == nil {
				t.Errorf("accepted: %s", summary)
			}
			if err := gateway.Serve(t.Context(), path, &logs{}); err == nil {
				t.Error("the gateway ran")
			}
		})
	}
	for _, address := range []string{"9.9.9.9:443", "[2620:fe::fe]:443"} {
		file := scene.Config()
		public(address)(&file)
		path, err := scene.Write("changed.json", file)
		check(t, err)
		if _, err := gateway.Check(t.Context(), path); err != nil {
			t.Errorf("%s was refused: %v", address, err)
		}
	}
	scene.expectVisits(t, 0)
}

func TestConfigurationJSONIsStrict(t *testing.T) {
	scene := arrange(t, nil)
	working, err := os.ReadFile(scene.config)
	check(t, err)
	for name, content := range map[string]string{
		"unknown field":    strings.Replace(string(working), `"listen"`, `"fallback": "https://images.example", "listen"`, 1),
		"trailing content": string(working) + "{}",
		"cut short":        string(working[:len(working)/2]),
	} {
		path := filepath.Join(scene.Folder, "changed.json")
		check(t, os.WriteFile(path, []byte(content), 0o600))
		if _, err := gateway.Check(t.Context(), path); err == nil {
			t.Errorf("%s was accepted", name)
		}
	}
}

func TestSecretsMustBePrivateFiles(t *testing.T) {
	for _, name := range []string{"key-1.json", "gateway.key", "claims.db"} {
		scene := arrange(t, nil)
		secret := filepath.Join(scene.Folder, name)
		check(t, os.Chmod(secret, 0o640))
		if _, err := gateway.Check(t.Context(), scene.config); err == nil {
			t.Errorf("%s was used while its group could read it", name)
		}
		check(t, os.Chmod(secret, 0o600))
		if name == "claims.db" {
			continue // SQLite follows a link to the real store, so its claims still count.
		}
		check(t, os.Rename(secret, secret+".real"))
		check(t, os.Symlink(secret+".real", secret))
		if _, err := gateway.Check(t.Context(), scene.config); err == nil {
			t.Errorf("%s was used through a link", name)
		}
	}
}

func TestKeysBelongToOneStore(t *testing.T) {
	scene := arrange(t, nil)
	key := filepath.Join(scene.Folder, "key-1.json")
	if err := gateway.NewKey(scene.config, key, 2); err == nil {
		t.Error("keygen replaced a key")
	}
	if err := gateway.Init(scene.config); err == nil {
		t.Error("init replaced a store")
	}
	info, err := os.Stat(key)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Errorf("the key's mode is %v, %v", info.Mode(), err)
	}

	file := scene.Config()
	file.Store = "fresh.db"
	fresh, err := scene.Write("fresh.json", file)
	check(t, err)
	check(t, gateway.Init(fresh))
	if _, err := gateway.Check(t.Context(), fresh); err == nil || !strings.Contains(err.Error(), "another claim store") {
		t.Errorf("an old key worked with a fresh store: %v", err)
	}
	check(t, gateway.NewKey(fresh, filepath.Join(scene.Folder, "key-2.json"), 2))
	file.Keys = []string{"key-2.json", "key-1.json"}
	mixed, err := scene.Write("mixed.json", file)
	check(t, err)
	if _, err := gateway.Check(t.Context(), mixed); err == nil {
		t.Error("keys from two stores worked together")
	}
}

// A key without a store could have been used anywhere, whatever the key listed beside it says.
func TestEveryListedKeyNamesItsStore(t *testing.T) {
	scene := arrange(t, nil)
	path := filepath.Join(scene.Folder, "key-2.json")
	check(t, gateway.NewKey(scene.config, path, 2))
	encoded, err := os.ReadFile(path)
	check(t, err)
	for name, change := range map[string]func(map[string]any){
		"intact":     nil,
		"missing":    func(key map[string]any) { delete(key, "store") },
		"null":       func(key map[string]any) { key["store"] = nil },
		"empty":      func(key map[string]any) { key["store"] = "" },
		"blank":      func(key map[string]any) { key["store"] = " " },
		"incomplete": func(key map[string]any) { key["store"] = "00" },
	} {
		var key map[string]any
		check(t, json.Unmarshal(encoded, &key))
		if change != nil {
			change(key)
		}
		changed, err := json.Marshal(key)
		check(t, err)
		check(t, os.WriteFile(path, changed, 0o600))
		for keys, field := range map[[2]string]string{
			{"key-2.json", "key-1.json"}: "keys[0]: ", {"key-1.json", "key-2.json"}: "keys[1]: ", {"key-2.json"}: "keys[0]: ",
		} {
			file := scene.Config()
			file.Keys = slices.DeleteFunc(keys[:], func(name string) bool { return name == "" })
			config, err := scene.Write("rotated.json", file)
			check(t, err)
			_, checked := gateway.Check(t.Context(), config)
			_, exported := gateway.ExportKey(config, "https://relay.example/path")
			for command, err := range map[string]error{"check": checked, "export": exported} {
				if change == nil && err != nil {
					t.Errorf("%s refused %v: %v", command, file.Keys, err)
				}
				if change != nil && (err == nil || !strings.HasPrefix(err.Error(), field+"the key doesn't name its claim store")) {
					t.Errorf("%s with the store %s in %v: %v", command, name, file.Keys, err)
				}
			}
		}
	}
}

func TestRotationKeepsTheOldKeyUntilItsRemoved(t *testing.T) {
	scene := arrange(t, nil)
	old := scene.reader
	check(t, gateway.NewKey(scene.config, filepath.Join(scene.Folder, "key-2.json"), 2))
	file := scene.Config()
	file.Keys = []string{"key-2.json", "key-1.json"}
	_, err := scene.Write("gateway.json", file)
	check(t, err)
	both := scene.serve(t)
	scene.expect(t, both.address, wire.CoverAuthority, wire.CoverPath, 204)
	scene.reader = scene.exportedReader(t)
	scene.expect(t, both.address, wire.CoverAuthority, wire.CoverPath, 204)
	check(t, both.stop())

	file.Keys = []string{"key-2.json"}
	_, err = scene.Write("gateway.json", file)
	check(t, err)
	last := scene.serve(t)
	scene.expect(t, last.address, wire.CoverAuthority, wire.CoverPath, 204)
	scene.reader = old
	if reply := scene.post(t, last.address, scene.seal(t, wire.CoverAuthority, wire.CoverPath).Body); reply.Status != 422 {
		t.Errorf("a retired key got %d", reply.Status)
	}
}

func TestTheExportIsStableAndPublic(t *testing.T) {
	scene := arrange(t, nil)
	first, err := gateway.ExportKey(scene.config, "https://relay.example/a&b")
	check(t, err)
	second, err := gateway.ExportKey(scene.config, "https://relay.example/a&b")
	check(t, err)
	if !bytes.Equal(first, second) || !bytes.Contains(first, []byte("a&b")) {
		t.Errorf("the export changed or was escaped: %s", first)
	}
	var fields map[string]string
	check(t, json.Unmarshal(first, &fields))
	configuration, err := base64.StdEncoding.DecodeString(fields["keyConfiguration"])
	if err != nil || len(configuration) != 41 || len(fields) != 2 || fields["relay"] != "https://relay.example/a&b" {
		t.Errorf("the export holds %v", fields)
	}
	var key struct {
		Private []byte `json:"private"`
	}
	encoded, err := os.ReadFile(filepath.Join(scene.Folder, "key-1.json"))
	check(t, err)
	check(t, json.Unmarshal(encoded, &key))
	if len(key.Private) != 32 || bytes.Contains(configuration, key.Private) {
		t.Error("the export holds the private key")
	}
}

// The lists follow validatesRelayBeforeStarting in the lab's ConfigurationTests.swift, then cover what Go's
// parser would let through.
func TestExportsNeedAnAddressThePreviewLoads(t *testing.T) {
	scene := arrange(t, nil)
	for _, relay := range []string{
		"https://relay.example/path", "http://[::1]:8080/relay", "http://127.0.0.1/relay",
		"https://relay.example", "https://relay.example:/", "https://relay.example:65535/", "HTTPS://relay.example/",
		"https://relay.example/a%20b/%C3%A9%2F%5B?key=%23%25&b=c;d/?:@", "https://relay.example?key=1",
		"https://[::1]/relay", "https://[2001:db8::1]:8443/relay", "https://127.0.0.1:8443/", "http://127.0.0.1:8080/?a=b",
	} {
		encoded, err := gateway.ExportKey(scene.config, relay)
		var export gateway.Export
		if err != nil || json.Unmarshal(encoded, &export) != nil || export.Relay != relay {
			t.Errorf("%q gave %q, %v", relay, encoded, err)
		}
	}
	for _, relay := range []string{
		"file:///etc", "http://localhost/", "http://127.1/", "http://127.0.0.1.example/", "http://127.0.0.1@relay.example",
		"https://username:pass@relay.example", "https:///no-host", "https://relay.example:99999",
		"https://relay.example/#fragment", "http://[::2]/", "http://2130706433/",
		"", "relay.example", "/relay", "//relay.example/", "https:relay.example", "https://", "https://:443/", "ws://127.0.0.1/",
		"http://relay.example/", "http://127.0.0.1./", "http://0x7f.0.0.1/", "http://[0:0:0:0:0:0:0:1]/", "http://[::ffff:127.0.0.1]/",
		"https://@relay.example/", "https://:@relay.example/", "https://%ff@relay.example/",
		"https://relay.example#", "https://relay.example/#", "https://relay.example/?a#", "https://relay.example/#%ff",
		"https://relay%2Eexample/", "https://%72elay.example/", "https://relay%25.example/", "https://%C3%A9.example/",
		"https://[::1%25en0]/", "http://[::1%25lo0]/", "https://[::1/", "https://::1/", "https://[relay]/", "https://relay]/",
		"https://relay.example:0/", "https://relay.example:65536/", "https://relay.example:99999999999999999999/",
		"https://relay.example:-1/", "https://relay.example:port/", "http://[::1]:0/",
		"https://relay.example/%", "https://relay.example/%zz", "https://relay.example/?a=%", "https://relay.example/?a=%2x",
		" https://relay.example/", "https://relay.example/ ", "https://relay.example/a b", "https://relay.example/?a b",
		"https://relay.example/\n", "https://relay.example/?\t", "https://relay.example/\x00", "https://relay.example/\xff",
		"https://relay.example/\u00e9", "https://relay.example/?\u00e9", "https://\u00e9.example/", "https://relay .example/",
		`https://relay.example/\`, `https://relay.example\@other.example/`, `https://relay.example/"`, `https://relay".example/`,
		"https://relay.example/<a>", "https://relay.example/{a}", "https://relay.example/a|b", "https://relay.example/a^b",
		"https://relay.example/`", "https://relay.example/[a]", "https://relay.example/?[a]",
	} {
		encoded, err := gateway.ExportKey(scene.config, relay)
		if encoded != nil || err == nil || !strings.HasPrefix(err.Error(), "export needs -relay") {
			t.Errorf("%q gave %q, %v", relay, encoded, err)
		}
	}
}

// A replaced store retires its keys, so a reader mustn't get one that the gateway would refuse to run with.
func TestExportsNeedTheKeysOwnStore(t *testing.T) {
	scene := arrange(t, nil)
	const relay = "https://relay.example/path"
	live := scene.serve(t)
	scene.expect(t, live.address, wire.CoverAuthority, wire.CoverPath, 204)
	check(t, live.stop())
	before, err := gateway.Check(t.Context(), scene.config)
	check(t, err)
	exports := func(id byte, keys ...string) {
		t.Helper()
		file := scene.Config()
		file.Keys = keys
		_, err := scene.Write("gateway.json", file)
		check(t, err)
		encoded, err := gateway.ExportKey(scene.config, relay)
		check(t, err)
		var export gateway.Export
		check(t, json.Unmarshal(encoded, &export))
		if export.KeyConfiguration[0] != id {
			t.Errorf("%v exported key %d, want %d", keys, export.KeyConfiguration[0], id)
		}
	}
	refuses := func(want string) {
		t.Helper()
		_, checked := gateway.Check(t.Context(), scene.config)
		encoded, exported := gateway.ExportKey(scene.config, relay)
		if encoded != nil || exported == nil || !strings.Contains(exported.Error(), want) {
			t.Errorf("export gave %q, %v, want %q", encoded, exported, want)
		}
		if checked == nil || exported == nil || checked.Error() != exported.Error() {
			t.Errorf("check said %v and export said %v", checked, exported)
		}
	}
	exports(1, "key-1.json")
	if after, err := gateway.Check(t.Context(), scene.config); err != nil || after != before || !strings.Contains(after, "running, 1 of") {
		t.Errorf("an export changed the store from %q to %q, %v", before, after, err)
	}
	check(t, gateway.NewKey(scene.config, filepath.Join(scene.Folder, "key-2.json"), 2))
	exports(2, "key-2.json", "key-1.json")
	exports(1, "key-1.json", "key-2.json")

	store := filepath.Join(scene.Folder, "claims.db")
	check(t, os.Rename(store, store+".old"))
	refuses("open the claim store: no such file")
	check(t, gateway.Init(scene.config))
	refuses("another claim store")
	check(t, os.Chmod(store, 0o640))
	refuses("open the claim store: other accounts")
	check(t, os.Chmod(store, 0o600))
	check(t, gateway.NewKey(scene.config, filepath.Join(scene.Folder, "key-3.json"), 3))
	exports(3, "key-3.json")
	file := scene.Config()
	file.Keys = []string{"key-3.json", "key-1.json"}
	_, err = scene.Write("gateway.json", file)
	check(t, err)
	refuses("keys: the keys belong to different claim stores")
}

func TestTheSampleCannotRun(t *testing.T) {
	const sample = "../../deploy/gateway.sample.json"
	content, err := os.ReadFile(sample)
	check(t, err)
	decoder := json.NewDecoder(bytes.NewReader(content))
	decoder.DisallowUnknownFields()
	var file gateway.File
	if err := decoder.Decode(&file); err != nil || file.Rehearsal {
		t.Errorf("the sample doesn't match the schema: %v", err)
	}
	_, err = gateway.Check(t.Context(), sample)
	if err == nil {
		t.Fatal("the sample was accepted")
	}
	for _, field := range []string{"tls.certificate:", "relay.authority:", "relay.keys[0]:", "origins[0].address:"} {
		if !strings.Contains(err.Error(), field) {
			t.Errorf("the sample's %s placeholder went unreported", field)
		}
	}
}
