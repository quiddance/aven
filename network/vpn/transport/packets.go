package transport

import (
	"context"
	"encoding/binary"
	"errors"
	"net"
	"syscall"
)

// PacketFraming describes libopenconnect's caller-supplied TUN descriptor.
// Darwin uses a network-order address-family prefix; script mode has no prefix.
type PacketFraming struct {
	IPv4Family uint32
	IPv6Family uint32
}

// PacketChannel preserves datagram boundaries. Close must interrupt blocked I/O.
type PacketChannel interface {
	ReadPacketInto([]byte) (int, bool, error)
	Write([]byte) (int, error)
	Close() error
}

// PumpPackets owns the descriptor and revokes the stack if either packet direction
// fails. It uses no kernel TUN device, route script, or system DNS configuration.
func (s *Stack) PumpPackets(ctx context.Context, conn PacketChannel, framing PacketFraming) error {
	defer conn.Close()
	defer s.Close()
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	results := make(chan error, 2)
	go func() {
		for {
			packet, err := s.ReadPacket(ctx)
			if err != nil {
				results <- err
				return
			}
			if framing.IPv4Family != 0 {
				family := framing.IPv4Family
				if packet[0]>>4 == 6 {
					family = framing.IPv6Family
				}
				framed := make([]byte, len(packet)+4)
				binary.BigEndian.PutUint32(framed, family)
				copy(framed[4:], packet)
				packet = framed
			}
			if _, err := conn.Write(packet); err != nil {
				// Local datagram congestion is packet loss, not a failed VPN transport.
				if errors.Is(err, syscall.ENOBUFS) {
					continue
				}
				results <- err
				return
			}
		}
	}()
	go func() {
		buffer := make([]byte, maxPacketSize+4)
		for {
			n, truncated, err := conn.ReadPacketInto(buffer)
			if err != nil {
				results <- err
				return
			}
			if truncated || n < 1 || n > len(buffer) {
				continue
			}
			packet := buffer[:n]
			if framing.IPv4Family != 0 {
				if n < 5 {
					continue
				}
				family := binary.BigEndian.Uint32(packet)
				packet = packet[4:]
				if !((family == framing.IPv4Family && packet[0]>>4 == 4) ||
					(family == framing.IPv6Family && packet[0]>>4 == 6)) {
					continue
				}
			}
			if err := s.InjectPacket(packet); errors.Is(err, ErrClosed) {
				results <- err
				return
			}
		}
	}()
	err := <-results
	cancel()
	s.Close()
	<-results
	if ctx.Err() != nil && errors.Is(err, net.ErrClosed) {
		return ctx.Err()
	}
	return err
}
