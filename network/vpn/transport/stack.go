// Package transport connects application sockets to an isolated userspace IP stack.
// Host sockets are used only for destinations excluded by authenticated split
// routing. It never changes system routes or DNS.
package transport

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/icmp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

var (
	ErrClosed        = errors.New("VPN transport closed")
	ErrNoDNS         = errors.New("VPN supplied no DNS servers")
	ErrAddressFamily = errors.New("VPN does not carry this address family")
)

const maxPacketSize = 65575

// Stack belongs to one Space and one connection generation. Never reuse it
// across Spaces, including when their VPN-assigned addresses are identical.
type Stack struct {
	net       *stack.Stack
	link      *channel.Endpoint
	ctx       context.Context
	cancel    context.CancelFunc
	mu        sync.RWMutex
	closed    bool
	v4, v6    bool
	addresses []netip.Addr
	dns       []netip.Addr
	routes    Routes
	nextDNS   atomic.Uint64
}

func New(addresses, dns []netip.Addr, mtu int) (*Stack, error) {
	return NewRouted(addresses, dns, mtu, Routes{})
}

func NewRouted(addresses, dns []netip.Addr, mtu int, routes Routes) (*Stack, error) {
	if err := routes.validate(); err != nil {
		return nil, err
	}
	if len(addresses) == 0 || len(addresses) > 16 || len(dns) > 16 || mtu < 576 || mtu > 65535 {
		return nil, errors.New("invalid VPN interface configuration")
	}
	seen := make(map[netip.Addr]bool)
	v4, v6 := false, false
	for _, address := range addresses {
		if !validUnicast(address) || seen[address] {
			return nil, errors.New("invalid VPN interface address")
		}
		seen[address] = true
		v4, v6 = v4 || address.Is4(), v6 || address.Is6()
	}
	if v6 && mtu < 1280 {
		return nil, errors.New("IPv6 VPN MTU must be at least 1280")
	}
	for _, server := range dns {
		if !validUnicast(server) || (server.Is4() && !v4) || (server.Is6() && !v6) {
			return nil, errors.New("VPN DNS server has no tunnel route")
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	s := &Stack{
		net: stack.New(stack.Options{
			NetworkProtocols: []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
			TransportProtocols: []stack.TransportProtocolFactory{
				tcp.NewProtocol, udp.NewProtocol, icmp.NewProtocol4, icmp.NewProtocol6,
			},
		}),
		link: channel.New(256, uint32(mtu), ""),
		ctx:  ctx, cancel: cancel, v4: v4, v6: v6,
		dns: append([]netip.Addr(nil), dns...), addresses: append([]netip.Addr(nil), addresses...),
		routes: Routes{Include: append([]netip.Prefix(nil), routes.Include...), Exclude: append([]netip.Prefix(nil), routes.Exclude...)},
	}
	if err := s.net.CreateNIC(1, s.link); err != nil {
		s.Close()
		return nil, fmt.Errorf("create VPN interface: %s", err)
	}
	for _, address := range addresses {
		protocol := ipv4.ProtocolNumber
		if address.Is6() {
			protocol = ipv6.ProtocolNumber
		}
		if err := s.net.AddProtocolAddress(1, tcpip.ProtocolAddress{
			Protocol:          protocol,
			AddressWithPrefix: tcpip.AddrFromSlice(address.AsSlice()).WithPrefix(),
		}, stack.AddressProperties{}); err != nil {
			s.Close()
			return nil, fmt.Errorf("set VPN interface address: %s", err)
		}
	}
	if v4 {
		s.net.AddRoute(tcpip.Route{Destination: header.IPv4EmptySubnet, NIC: 1})
	}
	if v6 {
		s.net.AddRoute(tcpip.Route{Destination: header.IPv6EmptySubnet, NIC: 1})
	}
	return s, nil
}

// Addresses supplies only the current tunnel's WebRTC/interface candidates.
func (s *Stack) Addresses() []netip.Addr {
	if s.ctx.Err() != nil {
		return nil
	}
	return append([]netip.Addr(nil), s.addresses...)
}

func validUnicast(address netip.Addr) bool {
	return address.IsValid() && address.Zone() == "" && !address.Is4In6() &&
		!address.IsUnspecified() && !address.IsMulticast()
}

func (s *Stack) endpoint(address netip.AddrPort) (tcpip.FullAddress, tcpip.NetworkProtocolNumber, error) {
	if !validUnicast(address.Addr()) || address.Port() == 0 {
		return tcpip.FullAddress{}, 0, errors.New("invalid VPN destination")
	}
	if (address.Addr().Is4() && !s.v4) || (address.Addr().Is6() && !s.v6) {
		return tcpip.FullAddress{}, 0, ErrAddressFamily
	}
	protocol := ipv4.ProtocolNumber
	if address.Addr().Is6() {
		protocol = ipv6.ProtocolNumber
	}
	return tcpip.FullAddress{NIC: 1, Addr: tcpip.AddrFromSlice(address.Addr().AsSlice()), Port: address.Port()}, protocol, nil
}

func (s *Stack) DialTCP(ctx context.Context, remote netip.AddrPort) (net.Conn, error) {
	address, protocol, err := s.endpoint(remote)
	if err != nil {
		return nil, err
	}
	if !s.viaTunnel(remote.Addr()) {
		return s.dialDirect(ctx, "tcp", remote)
	}
	ctx, cancel := context.WithCancel(ctx)
	stop := context.AfterFunc(s.ctx, cancel)
	defer stop()
	defer cancel()
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed || s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	conn, err := gonet.DialContextTCP(ctx, s.net, address, protocol)
	if err == nil && s.ctx.Err() != nil {
		conn.Close()
		return nil, ErrClosed
	}
	return conn, err
}

func (s *Stack) DialUDP(remote netip.AddrPort) (net.Conn, error) {
	address, protocol, err := s.endpoint(remote)
	if err != nil {
		return nil, err
	}
	if !s.viaTunnel(remote.Addr()) {
		return s.dialDirect(s.ctx, "udp", remote)
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed || s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	return gonet.DialUDP(s.net, nil, &address, protocol)
}

func (s *Stack) ListenTCP(local netip.AddrPort) (net.Listener, error) {
	address, protocol, err := s.endpoint(netip.AddrPortFrom(local.Addr(), 1))
	if err != nil {
		return nil, err
	}
	address.Port = local.Port()
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed || s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	return gonet.ListenTCP(s.net, address, protocol)
}

// ListenUDP exposes a tunnel address, never a host-interface candidate.
func (s *Stack) ListenUDP(local netip.AddrPort) (*UDPConn, error) {
	if local.Addr().IsUnspecified() {
		for _, address := range s.addresses {
			if address.Is4() == local.Addr().Is4() {
				local = netip.AddrPortFrom(address, local.Port())
				break
			}
		}
	}
	address, protocol, err := s.endpoint(netip.AddrPortFrom(local.Addr(), 1))
	if err != nil {
		return nil, err
	}
	address.Port = local.Port()
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed || s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	return newUDP(s, address, protocol)
}

// Lookup uses only VPN-supplied resolvers, including TCP retry for truncated DNS.
func (s *Stack) Lookup(ctx context.Context, host string) ([]netip.Addr, error) {
	ips, _, err := s.LookupHost(ctx, host, false)
	return ips, err
}

// LookupHost optionally reports the CNAME chain from the same UDP response.
// Truncation, TCP fallback and ambiguous answers retain ordinary resolution.
func (s *Stack) LookupHost(ctx context.Context, host string, aliases bool) ([]netip.Addr, []string, error) {
	if s.ctx.Err() != nil {
		return nil, nil, ErrClosed
	}
	if len(s.dns) == 0 {
		return nil, nil, ErrNoDNS
	}
	var answer aliasAnswer
	resolver := net.Resolver{PreferGo: true, StrictErrors: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
		server := s.dns[(s.nextDNS.Add(1)-1)%uint64(len(s.dns))]
		remote := netip.AddrPortFrom(server, 53)
		if network == "tcp" || network == "tcp4" || network == "tcp6" {
			return s.DialTCP(ctx, remote)
		}
		conn, err := s.DialUDP(remote)
		if packet, ok := conn.(packetConn); aliases && ok && err == nil {
			return &observedDNS{packetConn: packet, host: host, answer: &answer}, nil
		}
		return conn, err
	}}
	ips, err := resolver.LookupNetIP(ctx, "ip", host)
	if err != nil || !aliases {
		return ips, nil, err
	}
	return ips, answer.forAddresses(ips), nil
}

// ReadPacket returns an owned IP packet to send through OpenConnect.
func (s *Stack) ReadPacket(ctx context.Context) ([]byte, error) {
	if s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	packet := s.link.ReadContext(ctx)
	if packet == nil {
		if s.ctx.Err() != nil {
			return nil, ErrClosed
		}
		return nil, ctx.Err()
	}
	defer packet.DecRef()
	view := packet.ToView()
	defer view.Release()
	if s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	return view.ToSlice(), nil
}

// InjectPacket accepts an untrusted IP packet from the authenticated VPN peer.
func (s *Stack) InjectPacket(packet []byte) error {
	if len(packet) == 0 || len(packet) > maxPacketSize {
		return errors.New("invalid VPN packet length")
	}
	var protocol tcpip.NetworkProtocolNumber
	switch packet[0] >> 4 {
	case 4:
		if !s.v4 || len(packet) < header.IPv4MinimumSize {
			return ErrAddressFamily
		}
		protocol = ipv4.ProtocolNumber
	case 6:
		if !s.v6 || len(packet) < header.IPv6MinimumSize {
			return ErrAddressFamily
		}
		protocol = ipv6.ProtocolNumber
	default:
		return errors.New("invalid VPN packet version")
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.closed {
		return ErrClosed
	}
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
	defer pkt.DecRef()
	s.link.InjectInbound(protocol, pkt)
	return nil
}

// Close revokes the entire generation, waking pending dials and socket reads.
func (s *Stack) Close() error {
	s.cancel()
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.closed {
		s.closed = true
		s.link.Close()
		s.net.Destroy()
	}
	return nil
}
