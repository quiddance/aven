//go:build unix

package transport

import (
	"net"
	"testing"

	"golang.org/x/sys/unix"
)

func configureDirectPeer(t *testing.T, peer *net.UDPConn, ipv4 bool) byte {
	t.Helper()
	level, option := unix.IPPROTO_IPV6, unix.IPV6_TCLASS
	if ipv4 {
		level, option = unix.IPPROTO_IP, unix.IP_TOS
	}
	raw, err := peer.SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var optionErr error
	if err := raw.Control(func(fd uintptr) { optionErr = unix.SetsockoptInt(int(fd), level, option, 0x28) }); err != nil || optionErr != nil {
		t.Fatalf("TOS: %v %v", err, optionErr)
	}
	return 0x28
}
