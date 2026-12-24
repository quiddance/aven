package helper

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"time"

	"golang.org/x/sys/windows"
	"quiddance.com/aven/vpn/broker"
	"quiddance.com/aven/vpn/transport"
)

// Windows inherits connected, overlapped pipe clients, never a pipe name.
// Only the parent owns the server ends and the right to issue flow requests.
func adoptPipe(handle windows.Handle, parent uint32) (*os.File, error) {
	var peer, flags uint32
	if parent == 0 || handle == 0 || handle == windows.InvalidHandle ||
		windows.GetNamedPipeInfo(handle, &flags, nil, nil, nil) != nil ||
		flags&(windows.PIPE_SERVER_END|windows.PIPE_TYPE_MESSAGE) != 0 ||
		windows.GetNamedPipeServerProcessId(handle, &peer) != nil || peer != parent {
		return nil, errors.New("invalid browser VPN pipe")
	}
	if err := windows.SetHandleInformation(handle, windows.HANDLE_FLAG_INHERIT, 0); err != nil {
		windows.CloseHandle(handle)
		return nil, err
	}
	f := os.NewFile(uintptr(handle), "aven-vpn")
	if err := f.SetDeadline(time.Time{}); err != nil {
		f.Close()
		return nil, errors.New("VPN pipe must support cancellation")
	}
	return f, nil
}

// Separate data directions preserve TCP half-close. These handles belong to the
// helper process and are transferred once by the trusted parent via DuplicateHandle.
type pipeStream struct{ reader, writer *os.File }

func (s pipeStream) Read(b []byte) (int, error)         { return s.reader.Read(b) }
func (s pipeStream) Write(b []byte) (int, error)        { return s.writer.Write(b) }
func (s pipeStream) CloseWrite() error                  { return s.writer.Close() }
func (s pipeStream) Close() error                       { return errors.Join(s.reader.Close(), s.writer.Close()) }
func (s pipeStream) SetWriteDeadline(t time.Time) error { return s.writer.SetWriteDeadline(t) }

// RunWindows takes the two inherited clients. A malformed handle transfer
// terminates this generation, so partially transferred handles cannot be reused.
func RunWindows(controlHandle, flowHandle windows.Handle, provider Provider) error {
	parent := uint32(os.Getppid())
	if controlHandle == flowHandle {
		return errors.New("aliased VPN channels")
	}
	control, err := adoptPipe(controlHandle, parent)
	if err != nil {
		return err
	}
	flows, err := adoptPipe(flowHandle, parent)
	if err != nil {
		control.Close()
		return err
	}
	return Run(control, flows, provider, func(ctx context.Context, tunnel *transport.Stack, space string, generation uint64) error {
		return broker.ServeFlows(ctx, flows, tunnel, generation, func() (broker.Stream, []byte, error) {
			// Space UUID (the exact setup spelling), two big-endian 64-bit handles,
			// then the same bounded JSON request as the Unix descriptor adapter.
			var header [36 + 16]byte
			if _, err := io.ReadFull(flows, header[:]); err != nil {
				return nil, nil, err
			}
			r := windows.Handle(binary.BigEndian.Uint64(header[36:44]))
			w := windows.Handle(binary.BigEndian.Uint64(header[44:]))
			if string(header[:36]) != space || r == w || r == controlHandle || r == flowHandle || w == controlHandle || w == flowHandle {
				return nil, nil, errors.New("wrong VPN flow owner or handle")
			}
			reader, err := adoptPipe(r, parent)
			if err != nil {
				return nil, nil, err
			}
			writer, err := adoptPipe(w, parent)
			if err != nil {
				reader.Close()
				return nil, nil, err
			}
			stream := pipeStream{reader, writer}
			request, err := broker.ReadRequest(flows)
			if err != nil {
				stream.Close()
				return nil, nil, err
			}
			return stream, request, nil
		})
	})
}
