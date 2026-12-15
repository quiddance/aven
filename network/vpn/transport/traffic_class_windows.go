package transport

import (
	"errors"
	"io"
)

// Only unmarked datagrams are supported until the Windows socket adapter
// negotiates traffic-class metadata. Never silently drop a requested marking.
func (c *UDPConn) listenTrafficClass() error { return nil }
func (c *UDPConn) sendTrafficClass(tos byte) error {
	if tos != 0 {
		return errors.New("UDP traffic class is unavailable on Windows")
	}
	return nil
}
func readTrafficClass(flags int, _ []byte) (byte, error) {
	if flags != 0 {
		return 0, io.ErrShortBuffer
	}
	return 0, nil
}
