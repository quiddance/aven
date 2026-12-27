package transport

import (
	"errors"
	"io"
	"net"
	"net/netip"
	"sync"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

// UDPConn retains ECN/DSCP metadata for QUIC and WebRTC. Its metadata methods
// are single-reader/single-writer and live only for the current VPN generation.
type UDPConn struct {
	*gonet.UDPConn
	endpoint        tcpip.Endpoint
	queue           *waiter.Queue
	tunnel          *Stack
	ipv4            bool
	direct          *net.UDPConn
	stopDirect      func() bool
	mu              sync.Mutex
	peers           map[netip.AddrPort]bool
	reading, closed bool
	done            chan struct{}
	received        chan receivedDatagram
	readers         sync.WaitGroup
}

type receivedDatagram struct {
	payload []byte
	address net.Addr
	tos     byte
	err     error
}

const UDPBufferSize = 2 * 1024 * 1024

func newUDP(s *Stack, address tcpip.FullAddress, protocol tcpip.NetworkProtocolNumber) (*UDPConn, error) {
	queue := new(waiter.Queue)
	endpoint, failure := s.net.NewEndpoint(udp.ProtocolNumber, protocol, queue)
	if failure != nil {
		return nil, errors.New(failure.String())
	}
	if failure := endpoint.Bind(address); failure != nil {
		endpoint.Close()
		return nil, errors.New(failure.String())
	}
	options := endpoint.SocketOptions()
	options.SetReceiveTOS(true)
	options.SetReceiveTClass(true)
	options.SetReceiveBufferSize(UDPBufferSize, true)
	options.SetSendBufferSize(UDPBufferSize, true)
	c := &UDPConn{UDPConn: gonet.NewUDPConn(queue, endpoint), endpoint: endpoint, queue: queue, tunnel: s,
		ipv4: address.Addr.Len() == 4, done: make(chan struct{})}
	if s.routes.allowsDirect(c.ipv4) {
		if err := c.openDirect(); err != nil {
			c.UDPConn.Close()
			return nil, err
		}
	}
	return c, nil
}

// ReadDatagram is used instead of ReadFrom by the descriptor broker. Tunnel
// cancellation and Close wake it; it does not use gonet's per-call deadlines.
func (c *UDPConn) ReadDatagram(payload []byte) (int, net.Addr, byte, error) {
	if c.tunnel.ctx.Err() != nil {
		return 0, nil, 0, ErrClosed
	}
	if c.direct == nil {
		return c.readTunnel(payload)
	}
	if !c.startReaders() {
		return 0, nil, 0, ErrClosed
	}
	select {
	case <-c.done:
		return 0, nil, 0, ErrClosed
	case <-c.tunnel.ctx.Done():
		return 0, nil, 0, ErrClosed
	case packet := <-c.received:
		if c.tunnel.ctx.Err() != nil {
			return 0, nil, 0, ErrClosed
		}
		if len(packet.payload) > len(payload) {
			return 0, nil, 0, io.ErrShortBuffer
		}
		return copy(payload, packet.payload), packet.address, packet.tos, packet.err
	}
}

// Register both workers under the same lock Close takes before waiting.
func (c *UDPConn) startReaders() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return false
	}
	if !c.reading {
		c.reading = true
		c.readers.Add(2)
		go c.forwardDatagrams(c.readTunnel)
		go c.forwardDatagrams(c.readDirect)
	}
	return true
}

func (c *UDPConn) forwardDatagrams(read func([]byte) (int, net.Addr, byte, error)) {
	defer c.readers.Done()
	for {
		buffer := make([]byte, 65535)
		n, address, tos, err := read(buffer)
		select {
		case c.received <- receivedDatagram{buffer[:n], address, tos, err}:
		case <-c.done:
			return
		case <-c.tunnel.ctx.Done():
			return
		}
		if err != nil {
			return
		}
	}
}

func (c *UDPConn) readTunnel(payload []byte) (int, net.Addr, byte, error) {
	entry, ready := waiter.NewChannelEntry(waiter.ReadableEvents)
	c.queue.EventRegister(&entry)
	defer c.queue.EventUnregister(&entry)
	for {
		writer := tcpip.SliceWriter(payload)
		result, failure := c.endpoint.Read(&writer, tcpip.ReadOptions{NeedRemoteAddr: true})
		if _, pending := failure.(*tcpip.ErrWouldBlock); pending {
			select {
			case <-ready:
				continue
			case <-c.tunnel.ctx.Done():
				return 0, nil, 0, ErrClosed
			}
		}
		if failure != nil {
			return 0, nil, 0, errors.New(failure.String())
		}
		if result.Total != result.Count {
			return 0, nil, 0, io.ErrShortBuffer
		}
		tos := byte(0)
		if result.ControlMessages.HasTOS {
			tos = result.ControlMessages.TOS
		} else if result.ControlMessages.HasTClass {
			tos = byte(result.ControlMessages.TClass)
		}
		return result.Count, &net.UDPAddr{IP: net.IP(result.RemoteAddr.Addr.AsSlice()), Port: int(result.RemoteAddr.Port)}, tos, nil
	}
}

func (c *UDPConn) WriteDatagram(payload []byte, address net.Addr, tos byte) (int, error) {
	peer, ok := address.(*net.UDPAddr)
	if !ok {
		return 0, errors.New("invalid UDP destination")
	}
	endpoint := peer.AddrPort()
	if _, _, err := c.tunnel.endpoint(endpoint); err != nil {
		return 0, err
	}
	if c.ipv4 != endpoint.Addr().Is4() {
		return 0, ErrAddressFamily
	}
	if c.tunnel.ctx.Err() != nil {
		return 0, ErrClosed
	}
	if !c.tunnel.viaTunnel(endpoint.Addr()) {
		return c.writeDirect(payload, endpoint, tos)
	}
	option := tcpip.IPv6TrafficClassOption
	if c.ipv4 {
		option = tcpip.IPv4TOSOption
	}
	if failure := c.endpoint.SetSockOptInt(option, int(tos)); failure != nil {
		return 0, errors.New(failure.String())
	}
	return c.UDPConn.WriteTo(payload, address)
}

func (c *UDPConn) Close() error {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.closed = true
	close(c.done)
	if c.direct != nil {
		c.stopDirect()
		c.direct.Close()
	}
	err := c.UDPConn.Close()
	c.mu.Unlock()
	c.readers.Wait()
	return err
}
