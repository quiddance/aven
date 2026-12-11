package broker

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"quiddance.com/aven/vpn/transport"
)

func sockets(t *testing.T, kind int) (*net.UnixConn, *net.UnixConn) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, kind, 0)
	if err != nil {
		t.Fatal(err)
	}
	var conns [2]*net.UnixConn
	for i, fd := range fds {
		file := os.NewFile(uintptr(fd), "vpn-fixture")
		conn, err := net.FileConn(file)
		file.Close()
		if err != nil {
			t.Fatal(err)
		}
		conns[i] = conn.(*net.UnixConn)
		t.Cleanup(func() { conn.Close() })
	}
	return conns[0], conns[1]
}

func fixture(t *testing.T) (*net.UnixConn, *transport.Stack, <-chan error) {
	t.Helper()
	remote, err := transport.New([]netip.Addr{netip.MustParseAddr("10.98.0.1")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	control, server := sockets(t, unix.SOCK_STREAM)
	packet, childPacket := sockets(t, unix.SOCK_DGRAM)
	controlFile, err := server.File()
	if err != nil {
		t.Fatal(err)
	}
	packetFile, err := childPacket.File()
	if err != nil {
		controlFile.Close()
		t.Fatal(err)
	}
	executable, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(ctx, executable, "-test.run=^TestBrokerChildProcess$")
	cmd.Env = []string{"PATH=/usr/bin:/bin", "AVEN_VPN_BROKER_FIXTURE=1", "GORACE=atexit_sleep_ms=0"}
	cmd.ExtraFiles = []*os.File{controlFile, packetFile}
	var output bytes.Buffer
	cmd.Stdout, cmd.Stderr = &output, &output
	if err := cmd.Start(); err != nil {
		controlFile.Close()
		packetFile.Close()
		cancel()
		t.Fatal(err)
	}
	controlFile.Close()
	packetFile.Close()
	server.Close()
	childPacket.Close()
	done := make(chan error, 1)
	exited := make(chan struct{})
	go func() { done <- cmd.Wait(); close(exited) }()
	pumpDone := make(chan error, 1)
	go func() { pumpDone <- remote.Pump(ctx, packet, transport.PacketFraming{}) }()
	t.Cleanup(func() {
		control.Close()
		cancel()
		remote.Close()
		<-pumpDone
		<-exited
		if t.Failed() {
			t.Log(output.String())
		}
	})
	return control, remote, done
}

func TestBrokerChildProcess(t *testing.T) {
	if os.Getenv("AVEN_VPN_BROKER_FIXTURE") != "1" {
		return
	}
	var inherited [2]*net.UnixConn
	for i := range inherited {
		file := os.NewFile(uintptr(3+i), "vpn-child-fixture")
		conn, err := net.FileConn(file)
		file.Close()
		if err != nil {
			t.Fatal(err)
		}
		inherited[i] = conn.(*net.UnixConn)
	}
	tunnel, err := transport.New([]netip.Addr{netip.MustParseAddr("10.98.0.2")}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() { tunnel.Pump(ctx, inherited[1], transport.PacketFraming{}); cancel() }()
	Serve(ctx, inherited[0], tunnel, 19)
}

func sendRequest(t *testing.T, control *net.UnixConn, request Request) *net.UnixConn {
	t.Helper()
	client, fd := sockets(t, unix.SOCK_STREAM)
	file, err := fd.File()
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	if _, _, err := control.WriteMsgUnix([]byte{Version}, unix.UnixRights(int(file.Fd())), nil); err != nil {
		t.Fatal(err)
	}
	data, err := json.Marshal(request)
	if err != nil {
		t.Fatal(err)
	}
	var size [4]byte
	binary.BigEndian.PutUint32(size[:], uint32(len(data)))
	if _, err := control.Write(append(size[:], data...)); err != nil {
		t.Fatal(err)
	}
	fd.Close()
	client.SetDeadline(time.Now().Add(3 * time.Second))
	return client
}

func response(t *testing.T, conn net.Conn) Response {
	t.Helper()
	data, err := readFrame(conn, maxRequest)
	if err != nil {
		t.Fatal(err)
	}
	var response Response
	if err := json.Unmarshal(data, &response); err != nil {
		t.Fatal(err)
	}
	return response
}

func TestDescriptorBrokerTCPAndGenerationValidation(t *testing.T) {
	control, remote, _ := fixture(t)
	endpoint := netip.MustParseAddrPort("10.98.0.1:8123")
	listener, err := remote.ListenTCP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		conn, err := listener.Accept()
		if err == nil {
			defer conn.Close()
			io.Copy(conn, conn)
		}
	}()
	stale := sendRequest(t, control, Request{Version: Version, Generation: 18, Operation: "tcp", Endpoint: endpoint.String()})
	if response(t, stale).Error == "" {
		t.Fatal("retired generation accepted")
	}
	stale.Close()
	client := sendRequest(t, control, Request{Version: Version, Generation: 19, Operation: "tcp", Endpoint: endpoint.String()})
	defer client.Close()
	if r := response(t, client); r.Error != "" || r.Local == "" {
		t.Fatalf("TCP setup: %+v", r)
	}
	if _, err := client.Write([]byte("extension background fetch")); err != nil {
		t.Fatal(err)
	}
	payload := make([]byte, len("extension background fetch"))
	if _, err := io.ReadFull(client, payload); err != nil || string(payload) != "extension background fetch" {
		t.Fatalf("TCP tunnel: %q %v", payload, err)
	}
}

func TestDescriptorBrokerUDPAllowsSeveralPeers(t *testing.T) {
	control, remote, _ := fixture(t)
	peers := []netip.AddrPort{netip.MustParseAddrPort("10.98.0.1:3478"), netip.MustParseAddrPort("10.98.0.1:443")}
	for _, endpoint := range peers {
		conn, err := remote.ListenUDP(endpoint)
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		go func() {
			buffer := make([]byte, 512)
			if n, peer, err := conn.ReadFrom(buffer); err == nil {
				conn.WriteTo(buffer[:n], peer)
			}
		}()
	}
	client := sendRequest(t, control, Request{Version: Version, Generation: 19, Operation: "udp", Endpoint: "10.98.0.2:0"})
	defer client.Close()
	if r := response(t, client); r.Error != "" || r.Local == "" {
		t.Fatalf("UDP bind: %+v", r)
	}
	for _, endpoint := range peers {
		if err := writeDatagram(client, []byte(endpoint.String()), endpoint, 0x03); err != nil {
			t.Fatal(err)
		}
		payload, peer, _, err := readDatagram(client)
		if err != nil || peer != endpoint || string(payload) != endpoint.String() {
			t.Fatalf("UDP tunnel: %q %v %v", payload, peer, err)
		}
	}
}

func TestParentExitRevokesExistingFlows(t *testing.T) {
	control, _, done := fixture(t)
	client := sendRequest(t, control, Request{Version: Version, Generation: 19, Operation: "udp", Endpoint: "10.98.0.2:0"})
	if r := response(t, client); r.Error != "" {
		t.Fatal(r.Error)
	}
	control.Close()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("helper survived control-channel exit")
	}
	if _, err := client.Read(make([]byte, 1)); err == nil {
		t.Fatal("flow survived parent exit")
	}
}

func TestMalformedAndUnsupportedRequestsFailClosed(t *testing.T) {
	control, _, _ := fixture(t)
	for _, request := range []Request{
		{Version: 9, Generation: 19, Operation: "udp", Endpoint: "10.98.0.2:0"},
		{Version: Version, Generation: 19, Operation: "raw", Endpoint: "10.98.0.2:0"},
		{Version: Version, Generation: 19, Operation: "tcp", Endpoint: "example.com:443"},
		{Version: Version, Generation: 19, Operation: "resolve", Host: "fixture.invalid"},
	} {
		client := sendRequest(t, control, request)
		if response(t, client).Error == "" {
			t.Fatalf("accepted invalid request: %+v", request)
		}
		client.Close()
	}
	for _, data := range [][]byte{{0, 0, 0, 0}, {255, 255, 255, 255}, {0, 0, 0, 3, 0, 255, 0}} {
		if _, _, _, err := readDatagram(bytes.NewReader(data)); err == nil {
			t.Fatal("accepted malformed UDP record")
		}
	}
}

func TestDescriptorTransferKeepsPeerConnected(t *testing.T) {
	control, receiver := sockets(t, unix.SOCK_STREAM)
	client := sendRequest(t, control, Request{Version: Version, Generation: 19, Operation: "tcp"})
	defer client.Close()
	marker, oob := make([]byte, 1), make([]byte, unix.CmsgSpace(4))
	_, oobn, _, _, err := receiver.ReadMsgUnix(marker, oob)
	if err != nil {
		t.Fatal(err)
	}
	files, err := receivedFiles(oob[:oobn])
	if err != nil || len(files) != 1 {
		t.Fatal("rights", err)
	}
	conn, err := net.FileConn(files[0])
	files[0].Close()
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if _, err := readFrame(receiver, maxRequest); err != nil {
		t.Fatal(err)
	}
	client.Write([]byte("hello"))
	buffer := make([]byte, 5)
	if _, err := io.ReadFull(conn, buffer); err != nil || string(buffer) != "hello" {
		t.Fatalf("received %q: %v", buffer, err)
	}
}

func TestConcurrentDescriptorTransferKeepsPeerConnected(t *testing.T) {
	control, receiver := sockets(t, unix.SOCK_STREAM)
	done := make(chan error, 1)
	go func() {
		marker, oob := make([]byte, 1), make([]byte, unix.CmsgSpace(4))
		_, oobn, _, _, err := receiver.ReadMsgUnix(marker, oob)
		if err != nil {
			done <- err
			return
		}
		files, err := receivedFiles(oob[:oobn])
		if err != nil || len(files) != 1 {
			done <- io.ErrUnexpectedEOF
			return
		}
		conn, err := net.FileConn(files[0])
		files[0].Close()
		if err != nil {
			done <- err
			return
		}
		defer conn.Close()
		if _, err := readFrame(receiver, maxRequest); err != nil {
			done <- err
			return
		}
		writeResponse(conn, Response{})
		buffer := make([]byte, 5)
		_, err = io.ReadFull(conn, buffer)
		if err == nil && string(buffer) != "hello" {
			err = io.ErrUnexpectedEOF
		}
		done <- err
	}()
	client := sendRequest(t, control, Request{Version: Version, Generation: 19, Operation: "tcp"})
	defer client.Close()
	response(t, client)
	client.Write([]byte("hello"))
	if err := <-done; err != nil {
		t.Fatal(err)
	}
}

func FuzzUDPRecords(f *testing.F) {
	f.Add([]byte{0, 0, 0, 0})
	var valid bytes.Buffer
	if err := writeDatagram(&valid, []byte("fixture"), netip.MustParseAddrPort("10.98.0.1:443"), 3); err != nil {
		f.Fatal(err)
	}
	f.Add(valid.Bytes())
	f.Fuzz(func(t *testing.T, data []byte) {
		payload, peer, tos, err := readDatagram(bytes.NewReader(data))
		if err != nil {
			return
		}
		if len(payload) > maxDatagram || !peer.IsValid() || peer.Port() == 0 {
			t.Fatal("invalid accepted datagram")
		}
		var encoded bytes.Buffer
		if err := writeDatagram(&encoded, payload, peer, tos); err != nil {
			t.Fatal(err)
		}
		roundTrip, destination, marking, err := readDatagram(&encoded)
		if err != nil || destination != peer || marking != tos || !bytes.Equal(roundTrip, payload) {
			t.Fatal("datagram round trip changed data or destination")
		}
	})
}
