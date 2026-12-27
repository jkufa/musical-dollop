package rehearsal

import (
	"testing"

	"delight/imagegateway/internal/origin"
)

// net/http applies this limit to the TLS handshake as well as the headers.
func TestTheImageHostsOutlastAFetch(t *testing.T) {
	hosts, err := StartOrigin(Identity{})
	if err != nil {
		t.Fatal(err)
	}
	defer hosts.Close()
	if limit := hosts.server.ReadHeaderTimeout; limit <= origin.Timeout {
		t.Errorf("the image hosts give up after %s, within the gateway's %s", limit, origin.Timeout)
	}
}
