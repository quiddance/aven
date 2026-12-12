package transport

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"

	"golang.org/x/sys/unix"
)

func (c *UDPConn) socketOption(level, option, value int) error {
	raw, err := c.direct.SyscallConn()
	if err != nil {
		return err
	}
	var failure error
	err = raw.Control(func(fd uintptr) { failure = unix.SetsockoptInt(int(fd), level, option, value) })
	if err != nil {
		return err
	}
	return failure
}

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
	level, option := unix.IPPROTO_IPV6, unix.IPV6_RECVTCLASS
	if c.ipv4 {
		level, option = unix.IPPROTO_IP, unix.IP_RECVTOS
	}
	if err := c.socketOption(level, option, 1); err != nil {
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
	c.peers[peer] = true
	c.mu.Unlock()
	level, option := unix.IPPROTO_IPV6, unix.IPV6_TCLASS
	if c.ipv4 {
		level, option = unix.IPPROTO_IP, unix.IP_TOS
	}
	if err := c.socketOption(level, option, int(tos)); err != nil {
		return 0, err
	}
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
		if flags&(unix.MSG_TRUNC|unix.MSG_CTRUNC) != 0 {
			return 0, nil, 0, io.ErrShortBuffer
		}
		messages, err := unix.ParseSocketControlMessage(control[:count])
		if err != nil {
			return 0, nil, 0, err
		}
		var tos byte
		for _, message := range messages {
			if message.Header.Level == unix.IPPROTO_IP && (message.Header.Type == unix.IP_TOS || message.Header.Type == unix.IP_RECVTOS) && len(message.Data) > 0 {
				tos = message.Data[0]
			}
			if message.Header.Level == unix.IPPROTO_IPV6 && message.Header.Type == unix.IPV6_TCLASS && len(message.Data) >= 4 {
				tos = byte(binary.NativeEndian.Uint32(message.Data))
			}
		}
		return n, net.UDPAddrFromAddrPort(peer), tos, nil
	}
}
