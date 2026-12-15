//go:build unix

package transport

import (
	"context"
	"net"
	"syscall"
)

type unixPackets struct{ *net.UnixConn }

func (c unixPackets) ReadPacketInto(buffer []byte) (int, bool, error) {
	n, _, flags, _, err := c.ReadMsgUnix(buffer, nil)
	return n, flags&syscall.MSG_TRUNC != 0, err
}

func (s *Stack) Pump(ctx context.Context, conn *net.UnixConn, framing PacketFraming) error {
	return s.PumpPackets(ctx, unixPackets{conn}, framing)
}
