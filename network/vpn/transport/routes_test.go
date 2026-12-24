package transport

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"sync/atomic"
	"testing"
	"time"
)

func TestServerRoutesAreValidatedAndUseMostSpecificNetwork(t *testing.T) {
	routes, err := ParseRoutes([]string{"10.0.0.0/255.0.0.0", "10.2.3.0/24", "fd77::/64"}, []string{"10.2.0.0/16", "10.2.3.0/24"})
	if err != nil {
		t.Fatal(err)
	}
	s, err := NewRouted([]netip.Addr{netip.MustParseAddr("10.9.0.2"), netip.MustParseAddr("fd77::2")}, []netip.Addr{netip.MustParseAddr("192.0.2.53")}, 1400, routes)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	for host, tunnel := range map[string]bool{"10.1.0.1": true, "10.2.0.1": false, "10.2.3.1": true, "192.0.2.1": false, "192.0.2.53": true, "fd77::1": true, "2001:db8::1": false} {
		if s.viaTunnel(netip.MustParseAddr(host)) != tunnel {
			t.Errorf("route %s", host)
		}
	}
	for _, value := range []string{"", "10.0.0.0", "10.0.0.0/255.0.255.0", "10.0.0.0/33", "::ffff:10.0.0.0/120", "fe80::1%en0/64", "fe80::1%en0/ffff:ffff::", "fe80::1/ffff:ffff::%en0", "10.0.0.0/8 extra"} {
		if _, err := ParseRoutes([]string{value}, nil); err == nil {
			t.Errorf("accepted %q", value)
		}
	}
	if _, err := ParseRoutes(make([]string, 4097), nil); err == nil {
		t.Fatal("unbounded routes")
	}
	full, _, _ := pair(t, true)
	if !full.viaTunnel(netip.MustParseAddr("192.0.2.1")) {
		t.Fatal("missing routes allowed direct traffic")
	}
	excluded, err := ParseRoutes(nil, []string{"192.0.2.0/24"})
	if err != nil {
		t.Fatal(err)
	}
	full.routes = excluded
	if full.viaTunnel(netip.MustParseAddr("192.0.2.1")) || !full.viaTunnel(netip.MustParseAddr("203.0.113.1")) {
		t.Fatal("exclude-only policy")
	}
}

func TestSplitTCPUsesDirectOnlyForAllowedDestinationsAndRetiresConnections(t *testing.T) {
	var requests atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		w.Write([]byte("public"))
	}))
	defer server.Close()
	remote := server.Listener.Addr().(*net.TCPAddr).AddrPort()
	routes, _ := ParseRoutes([]string{"10.0.0.0/8"}, nil)
	client, peer, _ := pairRouted(t, false, routes)
	listener, err := peer.ListenTCP(netip.MustParseAddrPort("10.98.0.1:8123"))
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		c, err := listener.Accept()
		if err == nil {
			defer c.Close()
			io.Copy(c, c)
		}
	}()
	private, err := client.DialTCP(testContext(t), netip.MustParseAddrPort("10.98.0.1:8123"))
	if err != nil {
		t.Fatal(err)
	}
	defer private.Close()
	private.SetDeadline(time.Now().Add(time.Second))
	private.Write([]byte("private"))
	buffer := make([]byte, 7)
	if _, err := io.ReadFull(private, buffer); err != nil || string(buffer) != "private" {
		t.Fatalf("private route: %q %v", buffer, err)
	}
	public, err := client.DialTCP(testContext(t), remote)
	if err != nil {
		t.Fatal(err)
	}
	defer public.Close()
	public.Write([]byte("GET / HTTP/1.1\r\nHost: public.aven.test\r\n\r\n"))
	public.SetReadDeadline(time.Now().Add(time.Second))
	buffer = make([]byte, 1024)
	if _, err := public.Read(buffer); err != nil || requests.Load() != 1 {
		t.Fatalf("public route: %v requests=%d", err, requests.Load())
	}
	client.Close()
	if _, err := public.Write([]byte("after retirement")); err == nil {
		t.Fatal("direct connection survived retirement")
	}
	if _, err := client.DialTCP(testContext(t), remote); !errors.Is(err, ErrClosed) {
		t.Fatal("retired generation dialed directly")
	}
	full, _, _ := pair(t, false)
	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	if c, err := full.DialTCP(ctx, remote); err == nil {
		c.Close()
		t.Fatal("full tunnel bypassed failed route")
	}
	if requests.Load() != 1 {
		t.Fatal("tunnel failure retried outside VPN")
	}
	if _, err := client.DialUDP(netip.MustParseAddrPort("[::1]:443")); !errors.Is(err, ErrAddressFamily) {
		t.Fatal("IPv6 escaped IPv4 VPN")
	}
}

func TestSplitUDPSelectsRoutePerDatagramAndRetiresBothSockets(t *testing.T) {
	for _, ipv4 := range []bool{true, false} {
		t.Run(map[bool]string{true: "IPv4", false: "IPv6"}[ipv4], func(t *testing.T) { testSplitUDP(t, ipv4) })
	}
}

func testSplitUDP(t *testing.T, ipv4 bool) {
	routes, _ := ParseRoutes([]string{"10.0.0.0/8", "fd77::/64"}, nil)
	client, peer, _ := pairRouted(t, true, routes)
	privateAddress, publicAddress, localAddress, network := "[fd77::1]:8123", "::1", "[::]:0", "udp6"
	if ipv4 {
		privateAddress, publicAddress, localAddress, network = "10.98.0.1:8123", "127.0.0.1", "0.0.0.0:0", "udp4"
	}
	private, err := peer.ListenUDP(netip.MustParseAddrPort(privateAddress))
	if err != nil {
		t.Fatal(err)
	}
	defer private.Close()
	public, err := net.ListenUDP(network, &net.UDPAddr{IP: net.ParseIP(publicAddress)})
	if err != nil {
		t.Fatal(err)
	}
	defer public.Close()
	directClass := configureDirectPeer(t, public, ipv4)
	local, err := client.ListenUDP(netip.MustParseAddrPort(localAddress))
	if err != nil {
		t.Fatal(err)
	}
	defer local.Close()
	timer := time.AfterFunc(3*time.Second, func() { local.Close(); private.Close(); public.Close() })
	defer timer.Stop()
	for _, direct := range []bool{false, true, false} {
		address := private.LocalAddr()
		class := byte(0x28)
		if direct {
			address = public.LocalAddr()
			class = directClass
		}
		if _, err := local.WriteDatagram([]byte("request"), address, class); err != nil {
			t.Fatal(err)
		}
		buffer := make([]byte, 100)
		if direct {
			n, from, err := public.ReadFromUDP(buffer)
			if err != nil {
				t.Fatal(err)
			}
			if _, err = public.WriteToUDP(buffer[:n], from); err != nil {
				t.Fatal(err)
			}
		} else {
			n, from, tos, err := private.ReadDatagram(buffer)
			if err != nil || tos != 0x28 {
				t.Fatalf("private metadata: %x %v", tos, err)
			}
			if _, err = private.WriteDatagram(buffer[:n], from, tos); err != nil {
				t.Fatal(err)
			}
		}
		n, _, tos, err := local.ReadDatagram(buffer)
		if err != nil || tos != class || string(buffer[:n]) != "request" {
			t.Fatalf("direct=%v reply=%q tos=%x error=%v", direct, buffer[:n], tos, err)
		}
	}
	client.Close()
	if _, err := local.WriteDatagram([]byte("retired"), public.LocalAddr(), 0); err == nil {
		t.Fatal("UDP survived retirement")
	}
	if _, _, _, err := local.ReadDatagram(make([]byte, 10)); err == nil {
		t.Fatal("retired UDP read succeeded")
	}
}

// A host listener makes a direct retry observable even if no HTTP request is sent.
func TestProtectedAddressNeverRetriesDirect(t *testing.T) {
	host, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer host.Close()
	endpoint := host.Addr().(*net.TCPAddr).AddrPort()
	for name, exclude := range map[string]string{"more-specific-include": "127.0.0.0/8", "equal-prefix": "127.0.0.1/32"} {
		t.Run(name, func(t *testing.T) {
			routes, err := ParseRoutes([]string{"127.0.0.1/32"}, []string{exclude})
			if err != nil {
				t.Fatal(err)
			}
			s, _, _ := pairRouted(t, false, routes)
			ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
			defer cancel()
			if conn, err := s.DialTCP(ctx, endpoint); err == nil {
				conn.Close()
				t.Fatal("unexpected protected connection")
			}
			if err := host.SetDeadline(time.Now().Add(75 * time.Millisecond)); err != nil {
				t.Fatal(err)
			}
			conn, err := host.Accept()
			if err == nil {
				conn.Close()
				t.Fatal("protected connection reached the direct host")
			}
			if !errors.Is(err, os.ErrDeadlineExceeded) {
				t.Fatal(err)
			}
		})
	}
}
