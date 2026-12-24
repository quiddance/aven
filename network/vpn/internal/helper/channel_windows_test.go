//go:build vpnfixtures

package helper

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"strconv"
	"syscall"
	"testing"
	"time"

	"golang.org/x/sys/windows"
	"quiddance.com/aven/vpn/broker"
	"quiddance.com/aven/vpn/internal/vpntest"
	"quiddance.com/aven/vpn/internal/winpipe"
	"quiddance.com/aven/vpn/openconnect"
	"quiddance.com/aven/vpn/transport"
)

// Each synthetic provider owns independent interfaces with identical addresses.
// The broker cannot choose policy or request a direct retry.
func syntheticProvider(ctx context.Context, config openconnect.Config, auth openconnect.Authentication, ready func(*transport.Stack) error) error {
	values, err := auth.Fill(ctx, openconnect.Form{Gateway: config.Gateway, Fields: []openconnect.Field{{Name: "challenge"}}})
	if err != nil || values["challenge"] != "test-only" {
		return errors.New("fixture authentication refused")
	}
	var routes transport.Routes
	label := byte('F')
	if config.Gateway == "https://split.invalid" {
		routes, err = transport.ParseRoutes([]string{"0.0.0.0/0"}, []string{"127.0.0.0/8", "10.98.0.53/32"})
		if err != nil {
			return err
		}
		label = 'S'
	}
	local := netip.MustParseAddr("10.98.0.2")
	remote := netip.MustParseAddr("10.98.0.1")
	dns := netip.MustParseAddr("10.98.0.53")
	client, err := transport.NewRouted([]netip.Addr{local}, []netip.Addr{dns}, 1280, routes)
	if err != nil {
		return err
	}
	defer client.Close()
	server, err := transport.New([]netip.Addr{remote, dns}, nil, 1280)
	if err != nil {
		return err
	}
	defer server.Close()
	packets, native, err := openconnect.NewPacketPipe()
	if err != nil {
		return err
	}
	peer := os.NewFile(uintptr(native), "vpn-fixture-peer")
	defer peer.Close()
	pumpCtx, stop := context.WithCancel(ctx)
	finished := make(chan struct{})
	var pumpErr error
	go func() {
		defer close(finished)
		defer stop()
		pumpErr = client.PumpPackets(pumpCtx, packets, transport.PacketFraming{})
	}()
	defer func() { stop(); <-finished }()
	go func() {
		defer stop()
		for {
			packet, err := server.ReadPacket(pumpCtx)
			if err != nil {
				return
			}
			if _, err := peer.Write(packet); err != nil {
				return
			}
		}
	}()
	go func() {
		defer stop()
		buffer := make([]byte, 65536)
		for {
			n, err := peer.Read(buffer)
			if err != nil || server.InjectPacket(buffer[:n]) != nil {
				return
			}
		}
	}()
	for _, address := range []netip.AddrPort{netip.AddrPortFrom(remote, 8123), netip.AddrPortFrom(dns, 53)} {
		socket, err := server.ListenUDP(address)
		if err != nil {
			return err
		}
		defer socket.Close()
		go func() {
			buf := make([]byte, 4096)
			for {
				n, from, err := socket.ReadFrom(buf)
				if err != nil {
					return
				}
				result := buf[:n]
				if address.Addr() == dns {
					result = vpntest.DNSReply(result, label == 'S')
				}
				if _, err = socket.WriteTo(result, from); err != nil {
					return
				}
			}
		}()
	}
	listener, err := server.ListenTCP(netip.AddrPortFrom(remote, 8123))
	if err != nil {
		return err
	}
	defer listener.Close()
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer conn.Close()
				conn.Write([]byte{label})
				io.Copy(conn, conn)
			}()
		}
	}()
	if err := ready(client); err != nil {
		return err
	}
	<-finished
	// The broker closes the stack before returning from a lost flow channel.
	if ctx.Err() == nil && !errors.Is(pumpErr, transport.ErrClosed) {
		return fmt.Errorf("unexpected packet channel failure: %w", pumpErr)
	}
	return nil
}

func TestWindowsHelperProcess(t *testing.T) {
	if os.Getenv("AVEN_TEST_VPN_CHILD") != "1" {
		return
	}
	inherited := func(name string) windows.Handle {
		h, err := strconv.ParseUint(os.Getenv(name), 10, 64)
		if err != nil {
			t.Fatal(err)
		}
		return windows.Handle(h)
	}
	if err := RunWindows(inherited("AVEN_TEST_SETUP"), inherited("AVEN_TEST_FLOWS"), syntheticProvider); err != nil {
		t.Fatal(err)
	}
}

func pipePair(t *testing.T) (*os.File, windows.Handle) {
	t.Helper()
	file, client, err := winpipe.Pair(false)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { file.Close() })
	if err := file.SetDeadline(time.Now().Add(12 * time.Second)); err != nil {
		t.Fatal(err)
	}
	return file, client
}

type worker struct {
	control, flows *os.File
	process        windows.Handle
	space          string
	done           chan struct{}
	err            error
	output         bytes.Buffer
}

func startWorker(t *testing.T, space, gateway string) *worker {
	t.Helper()
	control, c := pipePair(t)
	defer windows.CloseHandle(c)
	flows, f := pipePair(t)
	defer windows.CloseHandle(f)
	w := &worker{control: control, flows: flows, space: space, done: make(chan struct{})}
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	t.Cleanup(cancel)
	cmd := exec.CommandContext(ctx, exe, "-test.run=^TestWindowsHelperProcess$")
	for _, handle := range []windows.Handle{c, f} {
		if err := windows.SetHandleInformation(handle, windows.HANDLE_FLAG_INHERIT, windows.HANDLE_FLAG_INHERIT); err != nil {
			t.Fatal(err)
		}
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{AdditionalInheritedHandles: []syscall.Handle{syscall.Handle(c), syscall.Handle(f)}}
	cmd.Env = append(os.Environ(), "AVEN_TEST_VPN_CHILD=1", fmt.Sprintf("AVEN_TEST_SETUP=%d", c), fmt.Sprintf("AVEN_TEST_FLOWS=%d", f))
	cmd.Stdout, cmd.Stderr = &w.output, &w.output
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	go func() { w.err = cmd.Wait(); close(w.done) }()
	t.Cleanup(func() {
		control.Close()
		flows.Close()
		select {
		case <-w.done:
		case <-time.After(3 * time.Second):
			cancel()
			<-w.done
			t.Error("helper did not retire")
		}
		if w.err != nil {
			t.Errorf("worker: %v %s", w.err, w.output.String())
		}
	})
	w.process, err = windows.OpenProcess(windows.PROCESS_DUP_HANDLE, false, uint32(cmd.Process.Pid))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { windows.CloseHandle(w.process) })
	config := setup{Version: broker.Version, Space: space, Generation: 19, VPN: openconnect.Config{Gateway: gateway, Protocol: "anyconnect"}}
	if err := writeJSON(control, config); err != nil {
		t.Fatal(err)
	}
	var prompt event
	if err := readJSON(control, &prompt); err != nil || prompt.Kind != "authenticate" || prompt.Generation != 19 || prompt.Form == nil || prompt.Form.Gateway != gateway {
		t.Fatal("authentication challenge", err)
	}
	if err := writeJSON(control, reply{ID: prompt.ID, Accepted: true, Values: map[string]string{"challenge": "test-only"}}); err != nil {
		t.Fatal(err)
	}
	var ready event
	if err := readJSON(control, &ready); err != nil || ready.Kind != "transport-ready" || ready.Generation != 19 {
		t.Fatal("transport readiness", err)
	}
	return w
}

func (w *worker) flow(t *testing.T, owner string, generation uint64, endpoint string) pipeStream {
	t.Helper()
	return w.request(t, owner, broker.Request{Version: broker.Version, Generation: generation, Operation: "tcp", Endpoint: endpoint})
}

func (w *worker) request(t *testing.T, owner string, request broker.Request) pipeStream {
	t.Helper()
	var header [52]byte
	copy(header[:], owner)
	transfer := func(dst []byte) *os.File {
		server, client := pipePair(t)
		defer windows.CloseHandle(client)
		var h windows.Handle
		if err := windows.DuplicateHandle(windows.CurrentProcess(), client, w.process, &h, 0, false, windows.DUPLICATE_SAME_ACCESS); err != nil {
			t.Fatal(err)
		}
		binary.BigEndian.PutUint64(dst, uint64(h))
		return server
	}
	write := transfer(header[36:44])
	read := transfer(header[44:])
	if _, err := w.flows.Write(header[:]); err != nil {
		t.Fatal(err)
	}
	if err := writeJSON(w.flows, request); err != nil {
		t.Fatal(err)
	}
	return pipeStream{read, write}
}

func (w *worker) echo(t *testing.T, endpoint string, label byte) pipeStream {
	t.Helper()
	conn := w.flow(t, w.space, 19, endpoint)
	var reply broker.Response
	if err := readJSON(conn, &reply); err != nil || reply.Error != "" || reply.Local == "" {
		t.Fatal("flow failed", err, reply.Error)
	}
	if _, err := conn.Write([]byte("abc")); err != nil {
		t.Fatal(err)
	}
	var got [4]byte
	if _, err := io.ReadFull(conn, got[:]); err != nil || got != [4]byte{label, 'a', 'b', 'c'} {
		t.Fatalf("misrouted %q %v", got, err)
	}
	return conn
}

func (w *worker) wait(t *testing.T) {
	t.Helper()
	select {
	case <-w.done:
	case <-time.After(4 * time.Second):
		t.Fatal("worker survived loss of its control channel")
	}
}

func TestWindowsSpaceRouteIsolation(t *testing.T) {
	const private = "10.98.0.1:8123"
	full := startWorker(t, "4a258d64-c4b5-46ec-b0de-a18452b0d994", "https://full.invalid")
	split := startWorker(t, "a4a2dc60-1288-43ac-881c-699fb46b4011", "https://split.invalid")
	host, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer host.Close()
	accepted := make(chan bool, 2)
	go func() {
		for {
			c, err := host.Accept()
			if err != nil {
				return
			}
			accepted <- true
			go func() { defer c.Close(); c.Write([]byte("D")); io.Copy(c, c) }()
		}
	}()
	stale := split.flow(t, split.space, 18, host.Addr().String())
	var denial broker.Response
	if err := readJSON(stale, &denial); err != nil || denial.Error == "" {
		t.Fatal("stale generation admitted", err)
	}
	stale.Close()
	protected := split.echo(t, private, 'S')
	other := full.echo(t, private, 'F')
	direct := split.echo(t, host.Addr().String(), 'D')
	<-accepted
	// The other Space has no exclusion. The same listener must see no connection.
	blocked := full.flow(t, full.space, 19, host.Addr().String())
	select {
	case <-accepted:
		t.Fatal("full tunnel reached direct listener")
	case <-time.After(350 * time.Millisecond):
	}
	split.control.Close()
	split.wait(t)
	for _, c := range []pipeStream{protected, direct} {
		var b [1]byte
		if n, err := c.Read(b[:]); n != 0 || err == nil || errors.Is(err, os.ErrDeadlineExceeded) {
			t.Fatal("flow survived retirement", n, err)
		}
	}
	if _, err := other.Write([]byte("x")); err != nil {
		t.Fatal(err)
	}
	var b [1]byte
	if _, err := io.ReadFull(other, b[:]); err != nil || b[0] != 'x' {
		t.Fatal("other Space affected", err)
	}
	if err := other.CloseWrite(); err != nil {
		t.Fatal(err)
	}
	if _, err := other.Read(b[:]); !errors.Is(err, io.EOF) {
		t.Fatalf("expected half-close EOF: %v", err)
	}
	full.flow(t, split.space, 19, private)
	full.wait(t)
	blocked.Close()
}

func TestWindowsSplitDNSAndUDP(t *testing.T) {
	const space = "f5958c4b-2b19-450d-a1d2-68217c3d7fda"
	w := startWorker(t, space, "https://split.invalid")
	for name, want := range map[string]string{"private.aven.test.": "10.98.0.1", "public.aven.test.": "127.0.0.1"} {
		conn := w.request(t, space, broker.Request{Version: broker.Version, Generation: 19, Operation: "resolve", Host: name})
		var result broker.Response
		if err := readJSON(conn, &result); err != nil || len(result.Addresses) != 1 || result.Addresses[0].String() != want {
			t.Fatalf("VPN DNS for %s: %v %v", name, result, err)
		}
		conn.Close()
	}
	public, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer public.Close()
	conn := w.request(t, space, broker.Request{Version: broker.Version, Generation: 19, Operation: "udp", Endpoint: "0.0.0.0:0"})
	var result broker.Response
	if err := readJSON(conn, &result); err != nil || result.Local == "" {
		t.Fatalf("UDP bind: %v %v", result, err)
	}
	const remote = "10.98.0.1:8123"
	// One unconnected browser socket alternates paths without changing its binding.
	for i, addr := range []string{remote, public.LocalAddr().String(), remote} {
		packet := make([]byte, 7)
		packet = binary.BigEndian.AppendUint16(append(packet, addr...), uint16(i+1))
		binary.BigEndian.PutUint32(packet, uint32(len(packet)-4))
		binary.BigEndian.PutUint16(packet[4:], uint16(len(addr)))
		if _, err := conn.Write(packet); err != nil {
			t.Fatal(err)
		}
		if addr != remote {
			public.SetDeadline(time.Now().Add(2 * time.Second))
			var buf [8]byte
			n, from, err := public.ReadFromUDP(buf[:])
			if err != nil || !bytes.Equal(buf[:n], packet[len(packet)-2:]) {
				t.Fatalf("direct UDP: %d %v", n, err)
			}
			if _, err := public.WriteToUDP(buf[:n], from); err != nil {
				t.Fatal(err)
			}
		}
		reply := make([]byte, len(packet))
		if _, err := io.ReadFull(conn, reply); err != nil || !bytes.Equal(packet, reply) {
			t.Fatalf("UDP reply from %s: %x %v", addr, reply, err)
		}
	}
	w.flows.Close()
	w.wait(t)
}

func TestRejectUnexpectedPipePeerAndMode(t *testing.T) {
	file, client := pipePair(t)
	defer windows.CloseHandle(client)
	if f, err := adoptPipe(client, uint32(os.Getpid())+1); err == nil {
		f.Close()
		t.Fatal("unrelated owner accepted")
	}
	if _, err := adoptPipe(windows.Handle(file.Fd()), uint32(os.Getpid())); err == nil {
		t.Fatal("server end accepted")
	}
	packet, handle, err := winpipe.Pair(true)
	if err != nil {
		t.Fatal(err)
	}
	defer packet.Close()
	defer windows.CloseHandle(handle)
	if f, err := adoptPipe(handle, uint32(os.Getpid())); err == nil {
		f.Close()
		t.Fatal("packet pipe accepted as control")
	}
}
