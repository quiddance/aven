package transport

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/sys/unix"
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
	for _, value := range []string{"", "10.0.0.0", "10.0.0.0/255.0.255.0", "10.0.0.0/33", "::ffff:10.0.0.0/120", "fe80::1%en0/64", "10.0.0.0/8 extra"} {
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
	if _, err := client.DialTCP(testContext(t), remote); err == nil {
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
	level, option := unix.IPPROTO_IPV6, unix.IPV6_TCLASS
	if ipv4 {
		privateAddress, publicAddress, localAddress, network = "10.98.0.1:8123", "127.0.0.1", "0.0.0.0:0", "udp4"
		level, option = unix.IPPROTO_IP, unix.IP_TOS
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
	raw, _ := public.SyscallConn()
	var optionErr error
	if err := raw.Control(func(fd uintptr) { optionErr = unix.SetsockoptInt(int(fd), level, option, 0x28) }); err != nil || optionErr != nil {
		t.Fatalf("TOS: %v %v", err, optionErr)
	}
	local, err := client.ListenUDP(netip.MustParseAddrPort(localAddress))
	if err != nil {
		t.Fatal(err)
	}
	defer local.Close()
	timer := time.AfterFunc(3*time.Second, func() { local.Close(); private.Close(); public.Close() })
	defer timer.Stop()
	for _, direct := range []bool{false, true, false} {
		address := private.LocalAddr()
		if direct {
			address = public.LocalAddr()
		}
		if _, err := local.WriteDatagram([]byte("request"), address, 0x28); err != nil {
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
		if err != nil || tos != 0x28 || string(buffer[:n]) != "request" {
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
