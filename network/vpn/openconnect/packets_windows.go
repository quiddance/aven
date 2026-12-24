package openconnect

import (
	"os"

	"golang.org/x/sys/windows"
	"quiddance.com/aven/vpn/internal/winpipe"
	"quiddance.com/aven/vpn/transport"
)

// The provider takes an overlapped handle. Each message is one IP packet,
// without the address-family prefix used on Darwin. Never forward a partial
// message or treat its tail as a second packet.
type packetPipe struct{ *os.File }

func (p packetPipe) ReadPacketInto(buffer []byte) (int, bool, error) {
	n, err := p.Read(buffer)
	if err != nil {
		return 0, false, err
	}
	return n, false, nil
}

// NewPacketPipe leaves ownership of the native end with the caller until
// a provider accepts it. The shared packet pump owns the Go end.
func NewPacketPipe() (transport.PacketChannel, windows.Handle, error) {
	file, handle, err := winpipe.Pair(true)
	if err != nil {
		return nil, 0, err
	}
	return packetPipe{file}, handle, nil
}
