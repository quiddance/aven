package transport

import (
	"net"
	"net/netip"
	"testing"
)

// Direct Windows UDP currently supports unmarked datagrams only.
func configureDirectPeer(*testing.T, *net.UDPConn, bool) byte { return 0 }

func TestUnsupportedMarkingDoesNotAdmitDirectPeer(t *testing.T) {
	routes, err := ParseRoutes(nil, []string{"127.0.0.0/8"})
	if err != nil {
		t.Fatal(err)
	}
	client, _, _ := pairRouted(t, false, routes)
	local, err := client.ListenUDP(netip.MustParseAddrPort("0.0.0.0:0"))
	if err != nil {
		t.Fatal(err)
	}
	defer local.Close()
	peer := netip.MustParseAddrPort("127.0.0.1:8123")
	if _, err := local.WriteDatagram([]byte("marked"), net.UDPAddrFromAddrPort(peer), 0x28); err == nil {
		t.Fatal("unsupported marking ignored")
	}
	if local.peers[peer] {
		t.Fatal("rejected destination admitted as a reply source")
	}
}
