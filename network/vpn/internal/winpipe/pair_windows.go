// Package winpipe creates connected local channels before either end is
// transferred. Peer processes receive handles and never open pipes by name.
package winpipe

import (
	"crypto/rand"
	"errors"
	"fmt"
	"os"
	"time"

	"golang.org/x/sys/windows"
)

// Pair returns a cancellable Go endpoint and a native overlapped handle.
// The caller owns both ends. Only packet traffic uses message mode.
func Pair(packets bool) (*os.File, windows.Handle, error) {
	var nonce [16]byte
	rand.Read(nonce[:])
	name, err := windows.UTF16PtrFromString(fmt.Sprintf(`\\.\pipe\aven-vpn-%x`, nonce))
	if err != nil {
		return nil, 0, err
	}
	mode := uint32(windows.PIPE_REJECT_REMOTE_CLIENTS)
	if packets {
		mode |= windows.PIPE_TYPE_MESSAGE | windows.PIPE_READMODE_MESSAGE
	}
	flags := uint32(windows.FILE_FLAG_OVERLAPPED | windows.FILE_FLAG_FIRST_PIPE_INSTANCE | windows.PIPE_ACCESS_DUPLEX)
	server, err := windows.CreateNamedPipe(name, flags, mode, 1, 65536, 65536, 0, nil)
	if err != nil {
		return nil, 0, err
	}
	client, err := windows.CreateFile(name, windows.GENERIC_READ|windows.GENERIC_WRITE, 0, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OVERLAPPED|windows.SECURITY_SQOS_PRESENT|windows.SECURITY_ANONYMOUS, 0)
	if err != nil {
		windows.CloseHandle(server)
		return nil, 0, err
	}
	var pid uint32
	if err = windows.GetNamedPipeClientProcessId(server, &pid); err == nil && pid != uint32(os.Getpid()) {
		err = errors.New("unexpected VPN pipe client")
	}
	if err == nil && packets {
		readMode := uint32(windows.PIPE_READMODE_MESSAGE)
		err = windows.SetNamedPipeHandleState(client, &readMode, nil, nil)
	}
	if err != nil {
		windows.CloseHandle(client)
		windows.CloseHandle(server)
		return nil, 0, err
	}
	file := os.NewFile(uintptr(server), "aven-vpn")
	if err := file.SetDeadline(time.Time{}); err != nil {
		file.Close()
		windows.CloseHandle(client)
		return nil, 0, err
	}
	return file, client, nil
}
