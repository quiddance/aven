package transport

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"errors"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// No host sockets: two virtual interfaces exchange real IP packets in memory.
func pair(t *testing.T, dual bool) (*Stack, *Stack, *atomic.Uint64) {
	return pairRouted(t, dual, Routes{})
}

func pairRouted(t *testing.T, dual bool, routes Routes) (*Stack, *Stack, *atomic.Uint64) {
	t.Helper()
	client := []netip.Addr{netip.MustParseAddr("10.98.0.2")}
	server := []netip.Addr{netip.MustParseAddr("10.98.0.1")}
	if dual {
		client = append(client, netip.MustParseAddr("fd77::2"))
		server = append(server, netip.MustParseAddr("fd77::1"))
	}
	a, err := NewRouted(client, server, 1280, routes)
	if err != nil {
		t.Fatal(err)
	}
	b, err := New(server, nil, 1280)
	if err != nil {
		a.Close()
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	var wg sync.WaitGroup
	count := new(atomic.Uint64)
	for _, direction := range [][2]*Stack{{a, b}, {b, a}} {
		wg.Add(1)
		go func(from, to *Stack) {
			defer wg.Done()
			for {
				packet, err := from.ReadPacket(ctx)
				if err != nil {
					return
				}
				count.Add(1)
				if err := to.InjectPacket(packet); err != nil {
					return
				}
			}
		}(direction[0], direction[1])
	}
	t.Cleanup(func() {
		cancel()
		a.Close()
		b.Close()
		wg.Wait()
	})
	return a, b, count
}

func testContext(t *testing.T) context.Context {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	t.Cleanup(cancel)
	return ctx
}

func TestTCPAndUDPUsePacketsForBothAddressFamilies(t *testing.T) {
	for _, host := range []string{"10.98.0.1", "fd77::1"} {
		t.Run(host, func(t *testing.T) {
			client, server, packets := pair(t, true)
			endpoint := netip.AddrPortFrom(netip.MustParseAddr(host), 8123)
			listener, err := server.ListenTCP(endpoint)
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
			dialCtx, dialCancel := context.WithCancel(testContext(t))
			conn, err := client.DialTCP(dialCtx, endpoint)
			dialCancel()
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			conn.SetDeadline(time.Now().Add(2 * time.Second))
			payload := bytes.Repeat([]byte("Space VPN TCP payload; "), 900)
			written := make(chan error, 1)
			go func() { _, err := conn.Write(payload); written <- err }()
			got := make([]byte, len(payload))
			if _, err := io.ReadFull(conn, got); err != nil || !bytes.Equal(got, payload) {
				t.Fatalf("TCP transfer: %v", err)
			}
			if err := <-written; err != nil {
				t.Fatal(err)
			}
			udp, err := server.ListenUDP(endpoint)
			if err != nil {
				t.Fatal(err)
			}
			defer udp.Close()
			go func() {
				buffer := make([]byte, 2048)
				if n, peer, err := udp.ReadFrom(buffer); err == nil {
					udp.WriteTo(buffer[:n], peer)
				}
			}()
			out, err := client.DialUDP(endpoint)
			if err != nil {
				t.Fatal(err)
			}
			defer out.Close()
			out.SetDeadline(time.Now().Add(2 * time.Second))
			if _, err := out.Write([]byte("UDP WebRTC/STUN/QUIC payload")); err != nil {
				t.Fatal(err)
			}
			buffer := make([]byte, 128)
			n, err := out.Read(buffer)
			if err != nil || string(buffer[:n]) != "UDP WebRTC/STUN/QUIC payload" {
				t.Fatalf("UDP transfer: %q %v", buffer[:n], err)
			}
			if packets.Load() < 6 {
				t.Fatal("transfer did not traverse packet interfaces")
			}
		})
	}
}

func TestIndependentSpacesCanHaveIdenticalVPNAddresses(t *testing.T) {
	a, remoteA, _ := pair(t, false)
	b, remoteB, _ := pair(t, false)
	endpoint := netip.MustParseAddrPort("10.98.0.1:9876")
	for _, entry := range []struct {
		server *Stack
		reply  string
	}{{remoteA, "company A"}, {remoteB, "company B"}} {
		listener, err := entry.server.ListenTCP(endpoint)
		if err != nil {
			t.Fatal(err)
		}
		defer listener.Close()
		go func(reply string) {
			if conn, err := listener.Accept(); err == nil {
				defer conn.Close()
				io.WriteString(conn, reply)
			}
		}(entry.reply)
	}
	for _, entry := range []struct {
		client *Stack
		want   string
	}{{a, "company A"}, {b, "company B"}} {
		conn, err := entry.client.DialTCP(testContext(t), endpoint)
		if err != nil {
			t.Fatal(err)
		}
		conn.SetDeadline(time.Now().Add(5 * time.Second))
		got := make([]byte, len(entry.want))
		_, err = io.ReadFull(conn, got)
		conn.Close()
		if err != nil || string(got) != entry.want {
			t.Fatalf("Space isolation: %q, want %q: %v", got, entry.want, err)
		}
	}
}

func TestCloseRevokesActiveSocketsAndPendingOperations(t *testing.T) {
	client, server, _ := pair(t, false)
	endpoint := netip.MustParseAddrPort("10.98.0.1:9876")
	listener, err := server.ListenTCP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	conn, err := client.DialTCP(testContext(t), endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	accepted, err := listener.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer accepted.Close()
	udp, err := client.DialUDP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer udp.Close()
	results := make(chan error, 3)
	ctx := testContext(t)
	go func() { _, err := conn.Read(make([]byte, 1)); results <- err }()
	go func() { _, err := udp.Read(make([]byte, 1)); results <- err }()
	go func() {
		_, err := client.DialTCP(ctx, netip.MustParseAddrPort("10.99.0.1:80"))
		results <- err
	}()
	if err := client.Close(); err != nil {
		t.Fatal(err)
	}
	for range 3 {
		select {
		case err := <-results:
			if err == nil {
				t.Fatal("revoked operation succeeded")
			}
		case <-time.After(time.Second):
			t.Fatal("revoked operation remained blocked")
		}
	}
	if _, err := client.DialUDP(endpoint); !errors.Is(err, ErrClosed) {
		t.Fatalf("new operation after revocation: %v", err)
	}
	if _, err := client.ReadPacket(testContext(t)); !errors.Is(err, ErrClosed) {
		t.Fatalf("packet after revocation: %v", err)
	}
	if len(client.Addresses()) != 0 {
		t.Fatal("revoked tunnel still advertised WebRTC addresses")
	}
}

func TestIPv4OnlyAndAbsentDNSNeverFallBackToHost(t *testing.T) {
	client, server, _ := pair(t, false)
	if _, err := client.DialTCP(testContext(t), netip.MustParseAddrPort("[2001:db8::1]:443")); !errors.Is(err, ErrAddressFamily) {
		t.Fatalf("IPv6 outside IPv4 VPN: %v", err)
	}
	if _, err := client.DialUDP(netip.MustParseAddrPort("[2001:db8::1]:3478")); !errors.Is(err, ErrAddressFamily) {
		t.Fatalf("IPv6 UDP outside IPv4 VPN: %v", err)
	}
	if _, err := server.Lookup(testContext(t), "example.com"); !errors.Is(err, ErrNoDNS) {
		t.Fatalf("missing VPN DNS: %v", err)
	}
}

func dnsReply(query []byte, truncated bool) []byte {
	if len(query) < 17 || binary.BigEndian.Uint16(query[4:6]) != 1 {
		return nil
	}
	end := 12
	for end < len(query) && query[end] != 0 {
		end += int(query[end]) + 1
	}
	end += 5
	if end > len(query) {
		return nil
	}
	reply := append([]byte(nil), query[:end]...)
	binary.BigEndian.PutUint16(reply[2:4], 0x8180)
	binary.BigEndian.PutUint16(reply[10:12], 0)
	if truncated {
		binary.BigEndian.PutUint16(reply[2:4], 0x8380)
		return reply
	}
	qtype := binary.BigEndian.Uint16(query[end-4 : end-2])
	if qtype == 1 || qtype == 28 {
		binary.BigEndian.PutUint16(reply[6:8], 1)
		data := []byte{203, 0, 113, 7}
		if qtype == 28 {
			data = netip.MustParseAddr("2001:db8::7").AsSlice()
		}
		reply = append(reply, 0xc0, 0x0c, 0, byte(qtype), 0, 1, 0, 0, 0, 30, 0, byte(len(data)))
		reply = append(reply, data...)
	}
	return reply
}

func TestDNSTravelsInsideVPNIncludingTCPRetry(t *testing.T) {
	for name, routes := range map[string]Routes{
		"full":                         {},
		"resolver-outside-includes":    {Include: []netip.Prefix{netip.MustParsePrefix("192.0.2.0/24")}},
		"explicitly-excluded-resolver": {Exclude: []netip.Prefix{netip.MustParsePrefix("10.98.0.1/32")}},
	} {
		t.Run(name, func(t *testing.T) { testTunnelDNS(t, routes) })
	}
}

func testTunnelDNS(t *testing.T, routes Routes) {
	client, server, packets := pairRouted(t, false, routes)
	endpoint := netip.MustParseAddrPort("10.98.0.1:53")
	udp, err := server.ListenUDP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer udp.Close()
	listener, err := server.ListenTCP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	var udpQueries, tcpQueries atomic.Uint64
	go func() {
		buffer := make([]byte, 4096)
		for {
			n, peer, err := udp.ReadFrom(buffer)
			if err != nil {
				return
			}
			udpQueries.Add(1)
			udp.WriteTo(dnsReply(buffer[:n], true), peer)
		}
	}()
	var handlers sync.WaitGroup
	acceptDone := make(chan struct{})
	defer func() {
		listener.Close()
		<-acceptDone
		handlers.Wait()
	}()
	go func() {
		defer close(acceptDone)
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			handlers.Add(1)
			go func() {
				defer handlers.Done()
				defer conn.Close()
				conn.SetDeadline(time.Now().Add(2 * time.Second))
				var size [2]byte
				if _, err := io.ReadFull(conn, size[:]); err != nil {
					return
				}
				query := make([]byte, binary.BigEndian.Uint16(size[:]))
				if _, err := io.ReadFull(conn, query); err != nil {
					return
				}
				tcpQueries.Add(1)
				reply := dnsReply(query, false)
				binary.BigEndian.PutUint16(size[:], uint16(len(reply)))
				conn.Write(append(size[:], reply...))
			}()
		}
	}()
	addresses, err := client.Lookup(testContext(t), "space-vpn-fixture.invalid.")
	if err != nil {
		t.Fatal(err)
	}
	for _, address := range addresses {
		if address.Is4In6() {
			t.Fatalf("DNS returned IPv4-mapped IPv6 rejected by the native broker: %s", address)
		}
	}
	if len(addresses) != 2 || udpQueries.Load() < 2 || tcpQueries.Load() < 2 || packets.Load() < 10 {
		t.Fatalf("tunnel DNS responses=%v UDP=%d TCP=%d packets=%d", addresses, udpQueries.Load(), tcpQueries.Load(), packets.Load())
	}
}

func TestRejectsInvalidInterfaceAndUntrustedPackets(t *testing.T) {
	valid := netip.MustParseAddr("10.98.0.2")
	for _, addresses := range [][]netip.Addr{nil, {{}}, {valid, valid}, {netip.MustParseAddr("::ffff:10.98.0.2")}} {
		if s, err := New(addresses, nil, 1280); err == nil {
			s.Close()
			t.Fatalf("accepted invalid addresses: %v", addresses)
		}
	}
	client, _, _ := pair(t, false)
	for _, packet := range [][]byte{nil, {0x40}, {0x60}, {0x70}, make([]byte, maxPacketSize+1)} {
		if err := client.InjectPacket(packet); err == nil {
			t.Fatal("accepted invalid IP packet")
		}
	}
}

func TestHTTPSKeepsTLSBetweenClientAndOrigin(t *testing.T) {
	client, server, packets := pair(t, false)
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	certificate := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "fixture.invalid"},
		DNSNames: []string{"fixture.invalid"}, NotBefore: time.Now().Add(-time.Minute), NotAfter: time.Now().Add(time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
	}
	der, err := x509.CreateCertificate(rand.Reader, certificate, certificate, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(cert)
	endpoint := netip.MustParseAddrPort("10.98.0.1:443")
	listener, err := server.ListenTCP(endpoint)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	web := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, request *http.Request) {
		if request.TLS == nil || request.Host != "fixture.invalid" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		io.WriteString(w, "HTTPS through Space packet transport")
	})}
	defer web.Close()
	serveDone := make(chan error, 1)
	go func() {
		serveDone <- web.Serve(tls.NewListener(listener, &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}}))
	}()
	defer func() { web.Close(); <-serveDone }()
	tr := &http.Transport{TLSClientConfig: &tls.Config{RootCAs: roots, MinVersion: tls.VersionTLS13}, DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return client.DialTCP(ctx, endpoint)
	}}
	defer tr.CloseIdleConnections()
	request, err := http.NewRequestWithContext(testContext(t), http.MethodGet, "https://fixture.invalid/", nil)
	if err != nil {
		t.Fatal(err)
	}
	response, err := (&http.Client{Transport: tr}).Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	data, err := io.ReadAll(response.Body)
	if err != nil || string(data) != "HTTPS through Space packet transport" || response.TLS == nil || len(response.TLS.VerifiedChains) == 0 || packets.Load() < 6 {
		t.Fatalf("HTTPS: status=%d, verified=%v, packet count=%d, error=%v", response.StatusCode, response.TLS != nil && len(response.TLS.VerifiedChains) > 0, packets.Load(), err)
	}
}
