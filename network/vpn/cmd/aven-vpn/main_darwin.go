// aven-vpn accepts only the two inherited browser channels.
package main

import (
	"context"
	"errors"
	"net"
	"os"
	"runtime"

	"golang.org/x/sys/unix"
	"quiddance.com/aven/vpn/broker"
	"quiddance.com/aven/vpn/internal/helper"
	"quiddance.com/aven/vpn/openconnect"
	"quiddance.com/aven/vpn/transport"
)

var connectVPN = openconnect.Run

func main() {
	runtime.GOMAXPROCS(min(runtime.GOMAXPROCS(0), 4))
	if run() != nil {
		os.Exit(1)
	}
}

func inherited(fd int) (*net.UnixConn, error) {
	unix.CloseOnExec(fd)
	file := os.NewFile(uintptr(fd), "aven-vpn-control")
	if file == nil {
		return nil, errors.New("VPN control descriptor missing")
	}
	conn, err := net.FileConn(file)
	file.Close()
	if err != nil {
		return nil, err
	}
	stream, ok := conn.(*net.UnixConn)
	if !ok || stream.LocalAddr().Network() != "unix" {
		conn.Close()
		return nil, errors.New("VPN control requires a Unix stream")
	}
	return stream, nil
}

func run() error {
	control, err := inherited(3)
	if err != nil {
		return err
	}
	flows, err := inherited(4)
	if err != nil {
		control.Close()
		return err
	}
	return helper.Run(control, flows, connectVPN, func(ctx context.Context, tunnel *transport.Stack, _ string, generation uint64) error {
		return broker.Serve(ctx, flows, tunnel, generation)
	})
}
