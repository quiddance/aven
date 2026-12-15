//go:build unix

package broker

import (
	"context"
	"net"
	"os"

	"golang.org/x/sys/unix"
	"quiddance.com/aven/vpn/transport"
)

// Serve owns control and tunnel. Parent exit, cancellation, or control-channel
// failure revokes all flows. Only the authenticated transport policy selects routes.
func Serve(ctx context.Context, control *net.UnixConn, tunnel *transport.Stack, generation uint64) error {
	marker := make([]byte, 1)
	oob := make([]byte, unix.CmsgSpace(16*4))
	return ServeFlows(ctx, control, tunnel, generation, func() (Stream, []byte, error) {
		for {
			n, oobn, flags, _, err := control.ReadMsgUnix(marker, oob)
			if err != nil {
				return nil, nil, err
			}
			files, rightsErr := receivedFiles(oob[:oobn])
			data, frameErr := readFrame(control, maxRequest)
			if frameErr != nil || n != 1 || marker[0] != Version || rightsErr != nil || flags&(unix.MSG_TRUNC|unix.MSG_CTRUNC) != 0 || len(files) != 1 {
				for _, file := range files {
					file.Close()
				}
				if frameErr != nil {
					return nil, nil, frameErr
				}
				continue
			}
			conn, err := net.FileConn(files[0])
			files[0].Close()
			if err != nil {
				continue
			}
			stream, ok := conn.(*net.UnixConn)
			if !ok || stream.LocalAddr().Network() != "unix" {
				conn.Close()
				continue
			}
			return stream, data, nil
		}
	})
}

func receivedFiles(oob []byte) ([]*os.File, error) {
	messages, err := unix.ParseSocketControlMessage(oob)
	if err != nil {
		return nil, err
	}
	var files []*os.File
	for _, message := range messages {
		if message.Header.Level != unix.SOL_SOCKET || message.Header.Type != unix.SCM_RIGHTS {
			continue
		}
		rights, err := unix.ParseUnixRights(&message)
		if err != nil {
			return files, err
		}
		for _, fd := range rights {
			unix.CloseOnExec(fd)
			files = append(files, os.NewFile(uintptr(fd), "aven-vpn-flow"))
		}
	}
	return files, nil
}
