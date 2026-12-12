package transport

import (
	"net/netip"
	"testing"
	"time"
)

func TestUDPMetadataUsesTunnelForIPv4AndIPv6(t *testing.T) {
	for _, host := range []string{"10.98.0.1", "fd77::1"} {
		t.Run(host, func(t *testing.T) {
			client, server, _ := pair(t, true)
			endpoint := netip.AddrPortFrom(netip.MustParseAddr(host), 8124)
			remote, err := server.ListenUDP(endpoint)
			if err != nil {
				t.Fatal(err)
			}
			defer remote.Close()
			any := netip.IPv4Unspecified()
			if endpoint.Addr().Is6() {
				any = netip.IPv6Unspecified()
			}
			local, err := client.ListenUDP(netip.AddrPortFrom(any, 0))
			if err != nil {
				t.Fatal(err)
			}
			defer local.Close()
			timer := time.AfterFunc(3*time.Second, func() { local.Close(); remote.Close() })
			defer timer.Stop()
			payload := []byte("QUIC and WebRTC")
			if _, err := local.WriteDatagram(payload, remote.LocalAddr(), 0xab); err != nil {
				t.Fatal(err)
			}
			buffer := make([]byte, 128)
			n, peer, tos, err := remote.ReadDatagram(buffer)
			if err != nil || tos != 0xab || string(buffer[:n]) != string(payload) {
				t.Fatalf("metadata received %x, payload %q, failure %v", tos, buffer[:n], err)
			}
			if _, err := remote.WriteDatagram(buffer[:n], peer, 0x02); err != nil {
				t.Fatal(err)
			}
			n, _, tos, err = local.ReadDatagram(buffer)
			if err != nil || tos != 0x02 || string(buffer[:n]) != string(payload) {
				t.Fatalf("reply metadata %x, payload %q, failure %v", tos, buffer[:n], err)
			}
		})
	}
}
