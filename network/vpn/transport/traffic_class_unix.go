//go:build unix

package transport

import (
	"encoding/binary"
	"golang.org/x/sys/unix"
	"io"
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

func (c *UDPConn) listenTrafficClass() error {
	level, option := unix.IPPROTO_IPV6, unix.IPV6_RECVTCLASS
	if c.ipv4 {
		level, option = unix.IPPROTO_IP, unix.IP_RECVTOS
	}
	return c.socketOption(level, option, 1)
}
func (c *UDPConn) sendTrafficClass(tos byte) error {
	level, option := unix.IPPROTO_IPV6, unix.IPV6_TCLASS
	if c.ipv4 {
		level, option = unix.IPPROTO_IP, unix.IP_TOS
	}
	return c.socketOption(level, option, int(tos))
}
func readTrafficClass(flags int, control []byte) (byte, error) {
	if flags&(unix.MSG_TRUNC|unix.MSG_CTRUNC) != 0 {
		return 0, io.ErrShortBuffer
	}
	messages, err := unix.ParseSocketControlMessage(control)
	if err != nil {
		return 0, err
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
	return tos, nil
}
