//go:build unix

package transport

import (
	"bytes"
	"context"
	"encoding/binary"
	"net"
	"net/netip"
	"os"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

func TestPacketPumpSurvivesPressureWithDarwinFramingAndClosesOnCancel(t *testing.T) {
	s, err := New([]netip.Addr{netip.MustParseAddr("10.98.0.2"), netip.MustParseAddr("fd77::2")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	var connections [2]*net.UnixConn
	for i, fd := range fds {
		file := os.NewFile(uintptr(fd), "vpn-packet-fixture")
		conn, err := net.FileConn(file)
		file.Close()
		if err != nil {
			t.Fatal(err)
		}
		connections[i] = conn.(*net.UnixConn)
		defer conn.Close()
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- s.Pump(ctx, connections[0], PacketFraming{IPv4Family: 2, IPv6Family: 30}) }()
	peer := connections[1]
	peer.SetReadDeadline(time.Now().Add(time.Second))
	for _, entry := range []struct {
		address string
		family  uint32
		version byte
	}{
		{"10.98.0.1:8123", 2, 4}, {"[fd77::1]:8123", 30, 6},
	} {
		conn, err := s.DialUDP(netip.MustParseAddrPort(entry.address))
		if err != nil {
			t.Fatal(err)
		}
		if _, err := conn.Write([]byte("framing fixture")); err != nil {
			t.Fatal(err)
		}
		conn.Close()
		buffer := make([]byte, 2048)
		n, err := peer.Read(buffer)
		if err != nil || n < 5 || binary.BigEndian.Uint32(buffer) != entry.family || buffer[4]>>4 != entry.version {
			t.Fatalf("packet prefix for %s: bytes=%x error=%v", entry.address, buffer[:n], err)
		}
	}
	// A page can fill the local packet socket before OpenConnect drains it.
	burst, err := s.DialUDP(netip.MustParseAddrPort("10.98.0.1:8123"))
	if err != nil {
		t.Fatal(err)
	}
	defer burst.Close()
	for range 64 {
		if _, err := burst.Write(make([]byte, 1200)); err != nil {
			t.Fatalf("packet burst retired transport: %v; pump: %v", err, <-done)
		}
	}
	select {
	case err := <-done:
		t.Fatalf("local packet pressure retired transport: %v", err)
	case <-time.After(100 * time.Millisecond):
	}
	peer.SetReadDeadline(time.Now().Add(50 * time.Millisecond))
	buffer := make([]byte, 2048)
	for {
		if _, err := peer.Read(buffer); err != nil {
			break
		}
	}
	payload := []byte("after packet pressure")
	if _, err := burst.Write(payload); err != nil {
		t.Fatal(err)
	}
	peer.SetReadDeadline(time.Now().Add(time.Second))
	n, err := peer.Read(buffer)
	if err != nil || !bytes.HasSuffix(buffer[:n], payload) {
		t.Fatalf("packet pump did not recover: %v", err)
	}
	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("packet pump did not stop")
	}
	if _, err := s.DialUDP(netip.MustParseAddrPort("10.98.0.1:53")); err == nil {
		t.Fatal("pump exit left transport usable")
	}
}
