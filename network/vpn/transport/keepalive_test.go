package transport

import (
	"context"
	"errors"
	"net/netip"
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip/header"
)

func TestKeepAliveUsesOnlyTunnelPacketsAndStopsWithItsGeneration(t *testing.T) {
	for _, remote := range []string{"10.98.0.1", "fd77::1"} {
		t.Run(remote, func(t *testing.T) {
			address := netip.MustParseAddr(remote)
			local := netip.MustParseAddr("10.98.0.2")
			if address.Is6() {
				local = netip.MustParseAddr("fd77::2")
			}
			// Even an explicitly excluded probe must never open a host socket.
			s, err := NewRouted([]netip.Addr{local}, nil, 1280, Routes{Exclude: []netip.Prefix{netip.PrefixFrom(address, address.BitLen())}})
			if err != nil {
				t.Fatal(err)
			}
			defer s.Close()
			ctx, cancel := context.WithTimeout(context.Background(), time.Second)
			defer cancel()
			done := make(chan struct{})
			go func() { defer close(done); s.keepAlive(ctx, address, 20*time.Millisecond) }()
			defer func() { cancel(); <-done }()
			for i := 0; i < 3; i++ {
				packet, err := s.ReadPacket(ctx)
				if err != nil {
					t.Fatal(err)
				}
				if address.Is4() {
					ip := header.IPv4(packet)
					if ip.DestinationAddress().String() != remote || ip.Protocol() != 1 || header.ICMPv4(ip.Payload()).Type() != header.ICMPv4Echo {
						t.Fatalf("unexpected IPv4 probe: %x", packet)
					}
				} else {
					ip := header.IPv6(packet)
					if ip.DestinationAddress().String() != remote || ip.TransportProtocol() != 58 || header.ICMPv6(ip.Payload()).Type() != header.ICMPv6EchoRequest {
						t.Fatalf("unexpected IPv6 probe: %x", packet)
					}
				}
			}
			s.Close()
			select {
			case <-done:
			case <-ctx.Done():
				t.Fatal("keep-alive outlived its stack")
			}
			if !errors.Is(s.ping(address), ErrClosed) {
				t.Fatal("retired stack accepted a ping")
			}
		})
	}
}

func TestKeepAlivePrefersVPNDNSAndCancelsWithoutWaitingForTheNextPing(t *testing.T) {
	for _, dns := range [][]netip.Addr{nil, {netip.MustParseAddr("10.98.0.1")}} {
		s, err := New([]netip.Addr{netip.MustParseAddr("10.98.0.2")}, dns, 1400)
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		done := make(chan struct{})
		go func() { defer close(done); s.KeepAlive(ctx, netip.MustParseAddr("192.0.2.1")) }()
		packet, err := s.ReadPacket(ctx)
		cancel()
		select {
		case <-done:
		case <-time.After(time.Second):
			t.Fatal("keep-alive did not cancel")
		}
		s.Close()
		if err != nil {
			t.Fatal(err)
		}
		expected := "192.0.2.1"
		if len(dns) != 0 {
			expected = dns[0].String()
		}
		if header.IPv4(packet).DestinationAddress().String() != expected {
			t.Fatal("wrong probe target")
		}
	}
}
