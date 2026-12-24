package transport

import (
	"context"
	"errors"
	"net"
	"net/netip"
)

func (c *UDPConn) openDirect() error {
	network := "udp6"
	if c.ipv4 {
		network = "udp4"
	}
	conn, err := net.ListenUDP(network, nil)
	if err != nil {
		return err
	}
	c.direct = conn
	if err := c.listenTrafficClass(); err != nil {
		conn.Close()
		return err
	}
	if err := conn.SetReadBuffer(UDPBufferSize); err != nil {
		conn.Close()
		return err
	}
	if err := conn.SetWriteBuffer(UDPBufferSize); err != nil {
		conn.Close()
		return err
	}
	c.stopDirect = context.AfterFunc(c.tunnel.ctx, func() { conn.Close() })
	c.peers = make(map[netip.AddrPort]bool)
	c.received = make(chan receivedDatagram, 16)
	return nil
}

func (c *UDPConn) writeDirect(payload []byte, peer netip.AddrPort, tos byte) (int, error) {
	c.mu.Lock()
	if c.closed || c.direct == nil || c.tunnel.ctx.Err() != nil {
		c.mu.Unlock()
		return 0, ErrClosed
	}
	if !c.peers[peer] && len(c.peers) >= 1024 {
		c.mu.Unlock()
		return 0, errors.New("too many UDP peers")
	}
	if err := c.sendTrafficClass(tos); err != nil {
		c.mu.Unlock()
		return 0, err
	}
	c.peers[peer] = true
	c.mu.Unlock()
	return c.direct.WriteToUDPAddrPort(payload, peer)
}

func (c *UDPConn) readDirect(payload []byte) (int, net.Addr, byte, error) {
	control := make([]byte, 128)
	for {
		n, count, flags, peer, err := c.direct.ReadMsgUDPAddrPort(payload, control)
		if err != nil {
			return 0, nil, 0, err
		}
		peer = netip.AddrPortFrom(peer.Addr().Unmap(), peer.Port())
		c.mu.Lock()
		allowed := c.peers[peer]
		c.mu.Unlock()
		if !allowed || c.tunnel.viaTunnel(peer.Addr()) {
			continue
		}
		tos, err := readTrafficClass(flags, control[:count])
		if err != nil {
			return 0, nil, 0, err
		}
		return n, net.UDPAddrFromAddrPort(peer), tos, nil
	}
}
