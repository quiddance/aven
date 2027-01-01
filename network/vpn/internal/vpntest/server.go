//go:build vpnfixtures

// Package vpntest is an Aven-authored, loopback-only CSTP peer with an isolated
// IP network. The private origin has no host socket or route.
package vpntest

import (
	"bytes"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"html/template"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync"
	"time"

	"quiddance.com/aven/vpn/transport"
)

type Server struct {
	Gateway                       *httptest.Server
	Public                        *httptest.Server
	PublicTLS                     *httptest.Server
	privateTLS, tunneledPublicTLS *http.Server
	peer                          *transport.Stack
	private, tunneledPublic       *http.Server
	cancel                        context.CancelFunc
	mu                            sync.Mutex
	counts                        map[string]int
	connections                   map[net.Conn]bool
	dns                           netip.Addr
	split                         bool
	idleTimeout                   time.Duration
}

func Start() (*Server, error) {
	ctx, cancel := context.WithCancel(context.Background())
	s := &Server{cancel: cancel, counts: make(map[string]int), connections: make(map[net.Conn]bool), dns: netip.MustParseAddr("10.98.0.1")}
	var err error
	s.peer, err = transport.New([]netip.Addr{netip.MustParseAddr("10.98.0.1")}, nil, 1400)
	if err != nil {
		cancel()
		return nil, err
	}
	s.Public = httptest.NewServer(http.HandlerFunc(s.public))
	s.PublicTLS = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.count("direct-public:" + r.URL.Path)
		s.origin("public", w, r)
	}))
	port := s.Public.Listener.Addr().(*net.TCPAddr).Port
	for _, entry := range []struct {
		port uint16
		name string
	}{{80, "private"}, {uint16(port), "public"}} {
		listener, err := s.peer.ListenTCP(netip.AddrPortFrom(netip.MustParseAddr("10.98.0.1"), entry.port))
		if err != nil {
			s.Close()
			return nil, err
		}
		name := entry.name
		server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { s.origin(name, w, r) })}
		if name == "private" {
			s.private = server
		} else {
			s.tunneledPublic = server
		}
		go server.Serve(listener)
	}
	tlsPort := s.PublicTLS.Listener.Addr().(*net.TCPAddr).Port
	for _, entry := range []struct {
		port uint16
		name string
	}{{443, "private"}, {uint16(tlsPort), "public"}} {
		listener, err := s.peer.ListenTCP(netip.AddrPortFrom(netip.MustParseAddr("10.98.0.1"), entry.port))
		if err != nil {
			s.Close()
			return nil, err
		}
		name := entry.name
		server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { s.origin(name, w, r) })}
		if name == "private" {
			s.privateTLS = server
		} else {
			s.tunneledPublicTLS = server
		}
		go server.Serve(tls.NewListener(listener, s.PublicTLS.TLS.Clone()))
	}
	dns, err := s.peer.ListenUDP(netip.MustParseAddrPort("10.98.0.1:53"))
	if err != nil {
		s.Close()
		return nil, err
	}
	go func() {
		defer dns.Close()
		buffer := make([]byte, 4096)
		for {
			n, from, err := dns.ReadFrom(buffer)
			if err != nil {
				return
			}
			s.mu.Lock()
			split := s.split
			s.mu.Unlock()
			if reply := DNSReply(buffer[:n], split); reply != nil {
				dns.WriteTo(reply, from)
			}
		}
	}()
	s.Gateway = httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { s.tunnel(ctx, w, r) }))
	return s, nil
}

func (s *Server) Certificate() []byte {
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: s.Gateway.Certificate().Raw})
}
func (s *Server) SPKI() string {
	key, _ := x509.MarshalPKIXPublicKey(s.PublicTLS.Certificate().PublicKey)
	sum := sha256.Sum256(key)
	return base64.StdEncoding.EncodeToString(sum[:])
}
func (s *Server) Counts() map[string]int {
	s.mu.Lock()
	defer s.mu.Unlock()
	c := make(map[string]int)
	for k, v := range s.counts {
		c[k] = v
	}
	return c
}
func (s *Server) count(key string) { s.mu.Lock(); s.counts[key]++; s.mu.Unlock() }
func (s *Server) Drop() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for c := range s.connections {
		c.SetWriteDeadline(time.Now().Add(time.Second))
		c.Write([]byte{'S', 'T', 'F', 1, 0, 0, 9, 0})
		c.Close()
	}
}
func (s *Server) Interrupt() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for c := range s.connections {
		c.Close()
	}
}
func (s *Server) SetTunnelDNS(address netip.Addr) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.dns = address
}
func (s *Server) SetSplitRouting(enabled bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.split = enabled
}
func (s *Server) SetIdleTimeout(timeout time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.idleTimeout = timeout
}

func (s *Server) Close() {
	s.cancel()
	s.Drop()
	if s.PublicTLS != nil {
		s.PublicTLS.Close()
	}
	if s.privateTLS != nil {
		s.privateTLS.Close()
	}
	if s.tunneledPublicTLS != nil {
		s.tunneledPublicTLS.Close()
	}
	if s.Gateway != nil {
		s.Gateway.Close()
	}
	if s.Public != nil {
		s.Public.Close()
	}
	if s.private != nil {
		s.private.Close()
	}
	if s.tunneledPublic != nil {
		s.tunneledPublic.Close()
	}
	if s.peer != nil {
		s.peer.Close()
	}
}
func (s *Server) public(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/counts":
		json.NewEncoder(w).Encode(s.Counts())
	case "/disconnect":
		s.Drop()
		w.WriteHeader(204)
	case "/routing/split", "/routing/full":
		s.SetSplitRouting(r.URL.Path == "/routing/split")
		w.WriteHeader(204)
	default:
		s.count("direct-public:" + r.URL.Path)
		s.origin("public", w, r)
	}
}

var originPage = template.Must(template.New("origin").Parse(
	"<!doctype html><title>{{.}}-ready</title><h1>{{.}} fixture</h1>"))
var originStatus = template.Must(template.New("status").Parse("{{.}}"))
var largePayload = make([]byte, 128*1024)

func (s *Server) origin(name string, w http.ResponseWriter, r *http.Request) {
	s.count(name + ":" + r.URL.Path)
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if r.URL.Path == "/wait" {
		w.Header().Set("Content-Type", "text/plain")
		_ = originStatus.Execute(w, "pending")
		w.(http.Flusher).Flush()
		<-r.Context().Done()
		return
	}
	if r.URL.Path == "/large" {
		w.Header().Set("Content-Type", "application/octet-stream")
		http.ServeContent(w, r, "large.bin", time.Time{}, bytes.NewReader(largePayload))
		return
	}
	if r.URL.Path == "/advanced" {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		io.WriteString(w, advancedPage)
		return
	}
	if r.URL.Path == "/alias-redirect" {
		http.Redirect(w, r, "/alias-final", http.StatusFound)
		return
	}
	if r.URL.Path == "/page" {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_ = originPage.Execute(w, name)
	} else {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		_ = originStatus.Execute(w, name+"-ok")
	}
}
func (s *Server) tunnel(ctx context.Context, w http.ResponseWriter, r *http.Request) {
	if r.Method != "CONNECT" {
		http.Error(w, "CONNECT required", 400)
		return
	}
	// One peer owns the test address; refuse overlapping clients rather than mix packets.
	s.mu.Lock()
	if len(s.connections) != 0 {
		s.mu.Unlock()
		http.Error(w, "fixture busy", 409)
		return
	}
	conn, rw, err := w.(http.Hijacker).Hijack()
	if err != nil {
		s.mu.Unlock()
		return
	}
	defer conn.Close()
	s.connections[conn] = true
	dns := s.dns
	split := s.split
	idleTimeout := s.idleTimeout
	s.mu.Unlock()
	defer func() { s.mu.Lock(); delete(s.connections, conn); s.mu.Unlock() }()
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	fmt.Fprintf(rw, "HTTP/1.1 200 CONNECTED\r\nX-CSTP-Version: 1\r\nX-CSTP-Address: 10.98.0.2\r\nX-CSTP-Netmask: 255.255.255.0\r\nX-CSTP-DNS: %s\r\nX-CSTP-MTU: 1400\r\nX-CSTP-Keepalive: 30\r\n", dns)
	if split {
		fmt.Fprint(rw, "X-CSTP-Split-Include: 10.98.0.0/255.255.255.0\r\nX-CSTP-Split-Exclude: 127.0.0.0/255.0.0.0\r\n")
	}
	fmt.Fprint(rw, "\r\n")
	if rw.Flush() != nil {
		return
	}
	s.count("tunnel-connected")
	if idleTimeout > 0 {
		conn.SetReadDeadline(time.Now().Add(idleTimeout))
	}
	writer := make(chan struct{})
	defer func() { cancel(); <-writer }()
	go func() {
		defer close(writer)
		for {
			packet, err := s.peer.ReadPacket(ctx)
			if err != nil {
				return
			}
			h := []byte{'S', 'T', 'F', 1, 0, 0, 0, 0}
			binary.BigEndian.PutUint16(h[4:6], uint16(len(packet)))
			if _, err = conn.Write(append(h, packet...)); err != nil {
				return
			}
			s.count("inbound-packet")
		}
	}()
	for {
		var h [8]byte
		if _, err = io.ReadFull(rw, h[:]); err != nil {
			if failure, ok := err.(net.Error); ok && failure.Timeout() && idleTimeout > 0 {
				s.count("idle-disconnected")
				conn.SetWriteDeadline(time.Now().Add(time.Second))
				conn.Write([]byte{'S', 'T', 'F', 1, 0, 0, 9, 0})
			}
			return
		}
		if string(h[:4]) != "STF\x01" {
			return
		}
		p := make([]byte, binary.BigEndian.Uint16(h[4:6]))
		if _, err = io.ReadFull(rw, p); err != nil {
			return
		}
		if h[6] == 0 {
			if idleTimeout > 0 {
				conn.SetReadDeadline(time.Now().Add(idleTimeout))
			}
			s.count("outbound-packet")
			if s.peer.InjectPacket(p) != nil {
				return
			}
		}
	}
}

// DNSReply serves only the two synthetic names used by Aven tunnel tests.
func DNSReply(query []byte, split bool) []byte {
	if len(query) < 17 || binary.BigEndian.Uint16(query[4:6]) != 1 {
		return nil
	}
	end := 12
	name := ""
	for end < len(query) && query[end] != 0 {
		n := int(query[end])
		if n > 63 || end+1+n >= len(query) {
			return nil
		}
		name += string(query[end+1:end+1+n]) + "."
		end += n + 1
	}
	end += 5
	if end > len(query) {
		return nil
	}
	reply := append([]byte(nil), query[:end]...)
	binary.BigEndian.PutUint16(reply[2:4], 0x8180)
	binary.BigEndian.PutUint16(reply[6:8], 0)
	binary.BigEndian.PutUint16(reply[8:10], 0)
	binary.BigEndian.PutUint16(reply[10:12], 0)
	if name != "public.aven.test." && name != "private.aven.test." {
		binary.BigEndian.PutUint16(reply[2:4], 0x8183)
		return reply
	}
	if binary.BigEndian.Uint16(query[end-4:end-2]) == 1 {
		owner := 12
		binary.BigEndian.PutUint16(reply[6:8], 1)
		if name == "private.aven.test." {
			// A synthetic answer entirely inside the fixture tunnel. No
			// connection or DNS query goes to the canonical name.
			canonical := []byte("\x03www\x10google-analytics\x03com\x00")
			binary.BigEndian.PutUint16(reply[6:8], 2)
			reply = append(reply, 0xc0, 0x0c, 0, 5, 0, 1, 0, 0, 0, 1, 0, byte(len(canonical)))
			owner = len(reply)
			reply = append(reply, canonical...)
		}
		reply = append(reply, 0xc0, byte(owner), 0, 1, 0, 1, 0, 0, 0, 1, 0, 4)
		if split && name == "public.aven.test." {
			reply = append(reply, 127, 0, 0, 1)
		} else {
			reply = append(reply, 10, 98, 0, 1)
		}
	}
	return reply
}

const advancedPage = `<!doctype html><link rel="icon" href="data:,"><title>testing</title><script>
(async () => {
  const expected = location.search === "?both";
  for (const type of ["webgl", "webgl2"]) {
    const gl = document.createElement("canvas").getContext(type);
    const ext = "WEBGL_debug_renderer_info";
    if (!gl || gl.getSupportedExtensions().includes(ext) === expected ||
        Boolean(gl.getExtension(ext)) === expected) return document.title = "graphics-failed";
    gl.clearColor(0, 1, 0, 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    const pixel = new Uint8Array(4);
    gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, pixel);
    if (pixel.join() !== "0,255,0,255") return document.title = "pixel-failed";
  }
  for (const path of ["/alias-body", "/alias-redirect"]) {
    let delivered = false;
    try {
      delivered = await (await fetch(path, {cache: "no-store"})).text() === "private-ok";
    } catch {}
    if (delivered === expected) return document.title = "unexpected-" + path;
  }
  document.title = "advanced-ready";
})();
</script>`
