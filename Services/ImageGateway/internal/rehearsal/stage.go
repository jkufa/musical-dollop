package rehearsal

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"

	"delight/imagegateway/internal/gateway"
)

// Stage is a folder of throwaway certificates plus running test hosts.
type Stage struct {
	Folder string
	Origin *Origin
	// Relay is the configured client. Neighbor holds a valid certificate from the same authority.
	Relay, Neighbor, Expired Identity
	Gateway, Clients         *Authority
}

// NewStage writes certificates into folder and starts the test hosts.
func NewStage(folder string) (*Stage, error) {
	stage := &Stage{Folder: folder}
	var hosts *Authority
	for name, authority := range map[string]**Authority{
		"gateway": &stage.Gateway, "relay": &stage.Clients, "origin": &hosts,
	} {
		created, err := NewAuthority("rehearsal " + name)
		if err != nil {
			return nil, err
		}
		*authority = created
		if err := os.WriteFile(filepath.Join(folder, name+"-ca.pem"), created.encoded, 0o600); err != nil {
			return nil, err
		}
	}
	var server, host Identity
	var problems []error
	issue := func(authority *Authority, purpose Purpose, identity *Identity) {
		issued, err := authority.Issue(purpose)
		*identity, problems = issued, append(problems, err)
	}
	issue(stage.Gateway, Purpose{Names: []string{GatewayName}}, &server)
	issue(hosts, Purpose{Names: AllHosts()}, &host)
	issue(stage.Clients, Purpose{Client: true}, &stage.Relay)
	issue(stage.Clients, Purpose{Client: true}, &stage.Neighbor)
	issue(stage.Clients, Purpose{Client: true, Expired: true}, &stage.Expired)
	problems = append(problems, server.write(filepath.Join(folder, "gateway.pem"), filepath.Join(folder, "gateway.key")))
	if err := errors.Join(problems...); err != nil {
		return nil, err
	}
	var err error
	stage.Origin, err = StartOrigin(host)
	return stage, err
}

// Close stops the test hosts.
func (s *Stage) Close() error { return s.Origin.Close() }

// Config lists the images in the preview's mail and one image for each reply length.
func (s *Stage) Config() gateway.File {
	sizes := []gateway.ImageFile{
		{Path: "/size/small.png"}, {Path: "/size/medium.png"}, {Path: "/size/large.png"}, {Path: "/size/huge.png"},
	}
	photos := []gateway.ImageFile{
		{Path: "/photo/ridge.png"}, {Path: "/photo/harbor.png"}, {Path: "/photo/meadow.png", Token: "c"},
	}
	return gateway.File{
		Rehearsal: true,
		Listen:    "127.0.0.1:0",
		Path:      "/gateway",
		TLS:       gateway.Certificate{Certificate: "gateway.pem", Key: "gateway.key"},
		Relay:     gateway.Relay{Authority: "relay-ca.pem", Keys: []string{s.Relay.Pin}},
		Keys:      []string{"key-1.json"},
		Store:     "claims.db",
		Origins: []gateway.OriginFile{
			{Host: Hosts[0], Address: s.Origin.Address, Authority: "origin-ca.pem", Images: append(photos, sizes...)},
			{
				Host: Hosts[1], Address: s.Origin.Address, Authority: "origin-ca.pem",
				Images: []gateway.ImageFile{{Path: "/photo/van.png"}},
			},
		},
	}
}

// Edges lists hosts and images whose names and sizes sit where a length needs another byte.
func (s *Stage) Edges() []gateway.OriginFile {
	origins := make([]gateway.OriginFile, len(NameEdges))
	for index, length := range NameEdges {
		images := make([]gateway.ImageFile, len(ReplyEdges))
		for index, size := range ReplyEdges {
			images[index] = gateway.ImageFile{Path: EdgePath(length, size)}
		}
		origins[index] = gateway.OriginFile{
			Host: EdgeHost(length), Address: s.Origin.Address, Authority: "origin-ca.pem", Images: images,
		}
	}
	return origins
}

func edgeHosts() []string {
	hosts := make([]string, len(NameEdges))
	for index, length := range NameEdges {
		hosts[index] = EdgeHost(length)
	}
	return hosts
}

// AllHosts names every image host on a stage.
func AllHosts() []string { return append(edgeHosts(), Hosts...) }

// Write saves a configuration and returns its path.
func (s *Stage) Write(name string, config gateway.File) (string, error) {
	encoded, err := json.MarshalIndent(config, "", "  ")
	if err != nil {
		return "", err
	}
	path := filepath.Join(s.Folder, name)
	return path, os.WriteFile(path, append(encoded, '\n'), 0o600)
}
