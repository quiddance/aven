// Package broker serves Space transport operations over an inherited Unix
// socket. The browser gives sandboxed clients data descriptors, never control.
package broker

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"sync"
	"time"
	"unicode/utf8"

	"golang.org/x/sys/unix"
	"quiddance.com/aven/vpn/transport"
)

const (
	Version     = 2
	maxRequest  = 4096
	maxDatagram = 65535
	maxFlows    = 1024
)

// Each request starts with one version byte and one SCM_RIGHTS stream descriptor,
// followed by a 4-byte JSON length and that many bytes. Read the marker with
// recvmsg before reading the frame: Darwin has no Unix SOCK_SEQPACKET support.
// One helper serves one Space/generation; profile selection is not a route key.
type Request struct {
	Version    int    `json:"version"`
	Generation uint64 `json:"generation"`
	Operation  string `json:"operation"`
	Endpoint   string `json:"endpoint,omitempty"`
	Host       string `json:"host,omitempty"`
}

type Response struct {
	Error     string       `json:"error,omitempty"`
	Local     string       `json:"local,omitempty"`
	Addresses []netip.Addr `json:"addresses,omitempty"`
}

// Serve owns control and tunnel. Parent exit, cancellation, or control-channel
// failure revokes all flows. Only the authenticated transport policy selects routes.
func Serve(ctx context.Context, control *net.UnixConn, tunnel *transport.Stack, generation uint64) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { control.Close(); tunnel.Close() })
	defer stop()
	defer control.Close()
	defer tunnel.Close()
	var flows sync.WaitGroup
	defer flows.Wait()
	defer cancel()
	if generation == 0 {
		return errors.New("invalid VPN generation")
	}
	limit := make(chan struct{}, maxFlows)
	marker := make([]byte, 1)
	oob := make([]byte, unix.CmsgSpace(16*4))
	for {
		n, oobn, flags, _, err := control.ReadMsgUnix(marker, oob)
		if err != nil {
			return err
		}
		files, rightsErr := receivedFiles(oob[:oobn])
		data, frameErr := readFrame(control, maxRequest)
		if frameErr != nil || n != 1 || marker[0] != Version || rightsErr != nil || flags&(unix.MSG_TRUNC|unix.MSG_CTRUNC) != 0 || len(files) != 1 {
			for _, file := range files {
				file.Close()
			}
			if frameErr != nil {
				return frameErr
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
		var request Request
		decoder := json.NewDecoder(bytes.NewReader(data))
		decoder.DisallowUnknownFields()
		if !utf8.Valid(data) || decoder.Decode(&request) != nil || decoder.Decode(new(any)) != io.EOF ||
			request.Version != Version || request.Generation != generation {
			writeResponse(stream, Response{Error: "invalid or retired VPN request"})
			stream.Close()
			continue
		}
		select {
		case limit <- struct{}{}:
			flows.Add(1)
			go func(stream *net.UnixConn, request Request) {
				defer flows.Done()
				defer func() { <-limit }()
				defer stream.Close()
				stop := context.AfterFunc(ctx, func() { stream.Close() })
				defer stop()
				serveFlow(ctx, stream, tunnel, request)
			}(stream, request)
		default:
			writeResponse(stream, Response{Error: "VPN flow limit reached"})
			stream.Close()
		}
	}
}

func readFrame(conn io.Reader, maximum uint32) ([]byte, error) {
	var length [4]byte
	if _, err := io.ReadFull(conn, length[:]); err != nil {
		return nil, err
	}
	n := binary.BigEndian.Uint32(length[:])
	if n == 0 || n > maximum {
		return nil, errors.New("invalid VPN frame length")
	}
	data := make([]byte, n)
	_, err := io.ReadFull(conn, data)
	return data, err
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

func writeResponse(conn net.Conn, response Response) error {
	data, err := json.Marshal(response)
	if err != nil {
		return err
	}
	conn.SetWriteDeadline(time.Now().Add(10 * time.Second))
	defer conn.SetWriteDeadline(time.Time{})
	var length [4]byte
	binary.BigEndian.PutUint32(length[:], uint32(len(data)))
	_, err = io.Copy(conn, bytes.NewReader(append(length[:], data...)))
	return err
}

func serveFlow(ctx context.Context, client *net.UnixConn, tunnel *transport.Stack, request Request) {
	if request.Operation == "resolve" {
		if request.Endpoint != "" || len(request.Host) == 0 || len(request.Host) > 254 {
			writeResponse(client, Response{Error: "invalid DNS request"})
			return
		}
		ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
		defer cancel()
		addresses, err := tunnel.Lookup(ctx, request.Host)
		if err != nil {
			writeResponse(client, Response{Error: "VPN DNS unavailable"})
			return
		}
		writeResponse(client, Response{Addresses: addresses})
		return
	}
	endpoint, err := netip.ParseAddrPort(request.Endpoint)
	if err != nil || request.Host != "" {
		writeResponse(client, Response{Error: "invalid VPN endpoint"})
		return
	}
	switch request.Operation {
	case "tcp":
		dialCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
		remote, err := tunnel.DialTCP(dialCtx, endpoint)
		cancel()
		if err != nil {
			writeResponse(client, Response{Error: "VPN TCP connection failed"})
			return
		}
		defer remote.Close()
		if writeResponse(client, Response{Local: remote.LocalAddr().String()}) != nil {
			return
		}
		done := make(chan struct{})
		go func() {
			_, err := io.Copy(remote, client)
			if err != nil {
				client.Close()
				remote.Close()
			}
			if half, ok := remote.(interface{ CloseWrite() error }); ok {
				half.CloseWrite()
			}
			close(done)
		}()
		_, copyErr := io.Copy(client, remote)
		client.CloseWrite()
		if copyErr != nil {
			client.Close()
			remote.Close()
		}
		<-done
	case "udp":
		remote, err := tunnel.ListenUDP(endpoint)
		if err != nil {
			writeResponse(client, Response{Error: "VPN UDP bind failed"})
			return
		}
		defer remote.Close()
		if writeResponse(client, Response{Local: remote.LocalAddr().String()}) != nil {
			return
		}
		udpFlow(client, remote)
	default:
		writeResponse(client, Response{Error: "unsupported VPN operation"})
	}
}

// UDP records contain a 4-byte length, 2-byte address length, one TOS byte,
// ASCII IP:port, and payload. SOCK_STREAM is intentional: every UDP flow has its own inherited
// capability, including unconnected WebRTC sockets with several remote peers.
func readDatagram(conn io.Reader) ([]byte, netip.AddrPort, byte, error) {
	var length [4]byte
	if _, err := io.ReadFull(conn, length[:]); err != nil {
		return nil, netip.AddrPort{}, 0, err
	}
	n := binary.BigEndian.Uint32(length[:])
	if n < 4 || n > maxDatagram+67 {
		return nil, netip.AddrPort{}, 0, errors.New("invalid UDP record length")
	}
	data := make([]byte, n)
	if _, err := io.ReadFull(conn, data); err != nil {
		return nil, netip.AddrPort{}, 0, err
	}
	addressLength := int(binary.BigEndian.Uint16(data))
	if addressLength == 0 || addressLength > 64 || 3+addressLength > len(data) || len(data)-3-addressLength > maxDatagram {
		return nil, netip.AddrPort{}, 0, errors.New("invalid UDP endpoint length")
	}
	address, err := netip.ParseAddrPort(string(data[3 : 3+addressLength]))
	if err != nil || address.Port() == 0 || !address.Addr().IsValid() || address.Addr().Zone() != "" || address.Addr().Is4In6() || address.Addr().IsMulticast() || address.Addr().IsUnspecified() {
		return nil, netip.AddrPort{}, 0, errors.New("invalid UDP endpoint")
	}
	return data[3+addressLength:], address, data[2], nil
}

func writeDatagram(conn io.Writer, payload []byte, address netip.AddrPort, tos byte) error {
	host := address.String()
	if len(payload) > maxDatagram || len(host) > 64 {
		return errors.New("UDP record too large")
	}
	data := make([]byte, 7+len(host)+len(payload))
	binary.BigEndian.PutUint32(data, uint32(len(data)-4))
	binary.BigEndian.PutUint16(data[4:], uint16(len(host)))
	data[6] = tos
	copy(data[7:], host)
	copy(data[7+len(host):], payload)
	_, err := io.Copy(conn, bytes.NewReader(data))
	return err
}

func udpFlow(client *net.UnixConn, remote *transport.UDPConn) {
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer remote.Close()
		for {
			payload, endpoint, tos, err := readDatagram(client)
			if err != nil {
				return
			}
			if _, err := remote.WriteDatagram(payload, net.UDPAddrFromAddrPort(endpoint), tos); err != nil {
				return
			}
		}
	}()
	buffer := make([]byte, maxDatagram)
	for {
		n, address, tos, err := remote.ReadDatagram(buffer)
		if err != nil {
			break
		}
		peer, ok := address.(*net.UDPAddr)
		if !ok || writeDatagram(client, buffer[:n], peer.AddrPort(), tos) != nil {
			break
		}
	}
	client.Close()
	<-done
}
