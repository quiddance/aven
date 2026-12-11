package transport

import (
	"bytes"
	"context"
	"fmt"
	"net/netip"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/transport/icmp"
	"gvisor.dev/gvisor/pkg/waiter"
)

// KeepAlive sends user traffic inside this tunnel; protocol DPD alone may not reset idle timers.
func (s *Stack) KeepAlive(ctx context.Context, gateway netip.Addr) {
	remote := gateway
	if len(s.dns) != 0 {
		remote = s.dns[0]
	}
	// shortcut: some servers filter ICMP; add a configurable probe only if a supported server needs it.
	s.keepAlive(ctx, remote, 30*time.Second)
}

func (s *Stack) keepAlive(ctx context.Context, remote netip.Addr, interval time.Duration) {
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for ctx.Err() == nil && s.ctx.Err() == nil {
		// A lost probe must not tear down an otherwise usable VPN or trigger a direct retry.
		_ = s.ping(remote)
		select {
		case <-ctx.Done():
			return
		case <-s.ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (s *Stack) ping(remote netip.Addr) error {
	address, protocol, err := s.endpoint(netip.AddrPortFrom(remote, 1))
	if err != nil {
		return err
	}
	address.Port = 0
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed || s.ctx.Err() != nil {
		return ErrClosed
	}
	transport, kind := icmp.ProtocolNumber4, uint8(header.ICMPv4Echo)
	if remote.Is6() {
		transport, kind = icmp.ProtocolNumber6, uint8(header.ICMPv6EchoRequest)
	}
	endpoint, failure := s.net.NewEndpoint(transport, protocol, new(waiter.Queue))
	if failure != nil {
		return fmt.Errorf("VPN keep-alive: %s", failure)
	}
	defer endpoint.Close()
	// This endpoint belongs only to the virtual stack, even when split routes exclude the gateway.
	_, failure = endpoint.Write(bytes.NewReader([]byte{kind, 0, 0, 0, 0, 0, 0, 0}), tcpip.WriteOptions{To: &address})
	if failure != nil {
		return fmt.Errorf("VPN keep-alive: %s", failure)
	}
	return nil
}
