//go:build vpnfixtures

package openconnect

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"quiddance.com/aven/vpn/internal/vpntest"
	"quiddance.com/aven/vpn/transport"
)

func TestAuthenticatedTunnelCarriesPageTraffic(t *testing.T) {
	for _, disableUDP := range []bool{false, true} {
		t.Run("TLSOnly="+strconv.FormatBool(disableUDP), func(t *testing.T) {
			server, err := vpntest.Start()
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
			defer cancel()
			ca := filepath.Join(t.TempDir(), "ca.pem")
			if err := os.WriteFile(ca, server.Certificate(), 0600); err != nil {
				t.Fatal(err)
			}
			ready := make(chan *transport.Stack, 1)
			done := make(chan error, 1)
			go func() {
				done <- FixtureTunnel(ctx, Config{Gateway: server.Gateway.URL, Protocol: "anyconnect", DisableUDP: disableUDP}, ca, func(s *transport.Stack) error { ready <- s; return nil })
			}()
			defer func() { cancel(); <-done }()
			var tunnel *transport.Stack
			select {
			case tunnel = <-ready:
			case err := <-done:
				done <- err
				t.Fatalf("setup: %v", err)
			case <-ctx.Done():
				t.Fatal(ctx.Err())
			}
			ips, names, err := tunnel.LookupHost(ctx, "private.aven.test", true)
			if err != nil || len(ips) != 1 || ips[0].String() != "10.98.0.1" || len(names) != 2 || names[0] != "private.aven.test" || names[1] != "www.google-analytics.com" {
				t.Fatalf("unexpected tunnel CNAME: %v %v %v", ips, names, err)
			}
			roots := x509.NewCertPool()
			roots.AddCert(server.PublicTLS.Certificate())
			tr := &http.Transport{TLSClientConfig: &tls.Config{RootCAs: roots, ServerName: "example.com"}, DialContext: func(ctx context.Context, _, address string) (net.Conn, error) {
				host, port, err := net.SplitHostPort(address)
				if err != nil {
					return nil, err
				}
				addresses, err := tunnel.Lookup(ctx, host)
				if err != nil {
					return nil, err
				}
				number, err := strconv.ParseUint(port, 10, 16)
				if err != nil {
					return nil, err
				}
				return tunnel.DialTCP(ctx, netip.AddrPortFrom(addresses[0], uint16(number)))
			}}
			defer tr.CloseIdleConnections()
			client := http.Client{Transport: tr, Timeout: 3 * time.Second}
			for _, scheme := range []string{"http", "https"} {
				for _, path := range []string{"/probe", "/large"} {
					response, err := client.Get(scheme + "://private.aven.test" + path)
					if err != nil {
						t.Fatal(err)
					}
					data, err := io.ReadAll(response.Body)
					response.Body.Close()
					if err != nil {
						t.Fatal(err)
					}
					if response.StatusCode != 200 || (path == "/probe" && string(data) != "private-ok") || (path == "/large" && len(data) != 128*1024) {
						t.Fatalf("invalid %s %s: status=%d bytes=%d", scheme, path, response.StatusCode, len(data))
					}
				}
			}
			if _, err := tunnel.Lookup(ctx, "absent.aven.test"); err == nil {
				t.Fatal("unknown name resolved")
			}
			counts := server.Counts()
			if counts["outbound-packet"] < 10 || counts["inbound-packet"] < 10 {
				t.Fatal(counts)
			}
			server.Drop()
			select {
			case err := <-done:
				done <- err
				if err == nil || ctx.Err() != nil || len(tunnel.Addresses()) != 0 {
					t.Fatalf("server termination did not retire the tunnel: %v", err)
				}
			case <-ctx.Done():
				t.Fatal("server termination was retried instead of retired")
			}
		})
	}
}

func TestFixtureRejectsNonLoopbackGateway(t *testing.T) {
	for _, gateway := range []string{"https://example.com:443", "http://127.0.0.1:443", "https://user@127.0.0.1:443", "https://127.0.0.1"} {
		if err := FixtureTunnel(context.Background(), Config{Gateway: gateway, Protocol: "anyconnect"}, "", func(*transport.Stack) error { return nil }); err == nil {
			t.Fatalf("accepted %s", gateway)
		}
	}
}

func TestAuthenticatedSplitRoutesReachPublicInternetWithoutTunnelingIt(t *testing.T) {
	server, err := vpntest.Start()
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	server.SetSplitRouting(true)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	ca := filepath.Join(t.TempDir(), "ca.pem")
	if err := os.WriteFile(ca, server.Certificate(), 0600); err != nil {
		t.Fatal(err)
	}
	ready, done := make(chan *transport.Stack, 1), make(chan error, 1)
	go func() {
		done <- FixtureTunnel(ctx, Config{Gateway: server.Gateway.URL, Protocol: "anyconnect"}, ca, func(s *transport.Stack) error { ready <- s; return nil })
	}()
	defer func() { cancel(); <-done }()
	var tunnel *transport.Stack
	select {
	case tunnel = <-ready:
	case err := <-done:
		done <- err
		t.Fatalf("setup: %v", err)
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	roots := x509.NewCertPool()
	roots.AddCert(server.PublicTLS.Certificate())
	tr := &http.Transport{TLSClientConfig: &tls.Config{RootCAs: roots, ServerName: "example.com"}, DialContext: func(ctx context.Context, _, endpoint string) (net.Conn, error) {
		host, port, err := net.SplitHostPort(endpoint)
		if err != nil {
			return nil, err
		}
		addresses, err := tunnel.Lookup(ctx, host)
		if err != nil {
			return nil, err
		}
		number, err := strconv.ParseUint(port, 10, 16)
		if err != nil {
			return nil, err
		}
		return tunnel.DialTCP(ctx, netip.AddrPortFrom(addresses[0], uint16(number)))
	}}
	defer tr.CloseIdleConnections()
	client := &http.Client{Transport: tr, Timeout: 3 * time.Second}
	for _, target := range []string{"http://private.aven.test/probe", "https://private.aven.test/probe", strings.Replace(server.Public.URL, "127.0.0.1", "public.aven.test", 1) + "/probe", strings.Replace(server.PublicTLS.URL, "127.0.0.1", "public.aven.test", 1) + "/probe"} {
		response, err := client.Get(target)
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(response.Body)
		response.Body.Close()
		if err != nil || response.StatusCode != 200 || (!strings.Contains(string(data), "-ok")) {
			t.Fatalf("split page %s: %q %v", target, data, err)
		}
	}
	if server.Counts()["direct-public:/probe"] != 2 || server.Counts()["private:/probe"] != 2 {
		t.Fatal(server.Counts())
	}
	// A reconnect must retire previously granted direct capabilities if policy changes.
	server.SetSplitRouting(false)
	server.Interrupt()
	select {
	case err := <-done:
		done <- err
		if err == nil || !strings.Contains(err.Error(), "network settings changed") {
			t.Fatalf("route change: %v", err)
		}
	case <-ctx.Done():
		t.Fatal("changed routing policy was reused")
	}
	if _, err := tunnel.DialTCP(ctx, netip.MustParseAddrPort("127.0.0.1:443")); err == nil {
		t.Fatal("retired split route admitted traffic")
	}
}

func TestAuthenticatedTunnelSurvivesTransportReconnect(t *testing.T) {
	server, err := vpntest.Start()
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	ca := filepath.Join(t.TempDir(), "ca.pem")
	if err := os.WriteFile(ca, server.Certificate(), 0600); err != nil {
		t.Fatal(err)
	}
	ready := make(chan *transport.Stack, 1)
	done := make(chan error, 1)
	go func() {
		done <- FixtureTunnel(ctx, Config{Gateway: server.Gateway.URL, Protocol: "anyconnect", DisableUDP: true}, ca, func(s *transport.Stack) error { ready <- s; return nil })
	}()
	defer func() { cancel(); <-done }()
	var tunnel *transport.Stack
	select {
	case tunnel = <-ready:
	case err := <-done:
		done <- err
		t.Fatalf("setup: %v", err)
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	tr := &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return tunnel.DialTCP(ctx, netip.MustParseAddrPort("10.98.0.1:80"))
	}}
	defer tr.CloseIdleConnections()
	client := http.Client{Transport: tr, Timeout: 5 * time.Second}
	probe := func() {
		t.Helper()
		response, err := client.Get("http://private.aven.test/probe")
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(response.Body)
		response.Body.Close()
		if err != nil || string(data) != "private-ok" {
			t.Fatalf("probe after reconnect: %q, %v", data, err)
		}
	}
	probe()
	server.Interrupt()
	for server.Counts()["tunnel-connected"] < 2 {
		select {
		case err := <-done:
			done <- err
			t.Fatalf("temporary interruption ended authenticated session: %v", err)
		case <-ctx.Done():
			t.Fatal("tunnel did not reconnect")
		case <-time.After(10 * time.Millisecond):
		}
	}
	probe()
	tr.CloseIdleConnections()
	probe()
	select {
	case <-ready:
		t.Fatal("reconnect republished a second transport")
	default:
	}
	server.SetTunnelDNS(netip.MustParseAddr("10.98.0.9"))
	server.Interrupt()
	select {
	case err := <-done:
		done <- err
		if err == nil || !strings.Contains(err.Error(), "network settings changed") {
			t.Fatalf("changed tunnel configuration: %v", err)
		}
	case <-ctx.Done():
		t.Fatal("changed tunnel configuration was not retired")
	}
	if _, err := tunnel.DialTCP(ctx, netip.MustParseAddrPort("10.98.0.1:80")); err == nil {
		t.Fatal("retired configuration accepted a new flow")
	}
}

func TestAuthenticatedTunnelKeepAlivePreventsIdleDisconnect(t *testing.T) {
	for _, enabled := range []bool{false, true} {
		t.Run(strconv.FormatBool(enabled), func(t *testing.T) {
			server, err := vpntest.Start()
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			server.SetSplitRouting(true)
			idle := time.Second
			if enabled {
				idle = 35 * time.Second
			}
			server.SetIdleTimeout(idle)
			ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
			defer cancel()
			ca := filepath.Join(t.TempDir(), "ca.pem")
			if err := os.WriteFile(ca, server.Certificate(), 0600); err != nil {
				t.Fatal(err)
			}
			ready, done := make(chan *transport.Stack, 1), make(chan error, 1)
			go func() {
				done <- FixtureTunnel(ctx, Config{Gateway: server.Gateway.URL, Protocol: "anyconnect", KeepAlive: enabled}, ca,
					func(s *transport.Stack) error { ready <- s; return nil })
			}()
			defer func() { cancel(); <-done }()
			select {
			case <-ready:
			case err := <-done:
				done <- err
				t.Fatalf("setup: %v", err)
			case <-ctx.Done():
				t.Fatal(ctx.Err())
			}
			if !enabled {
				select {
				case err := <-done:
					done <- err
					if err == nil || ctx.Err() != nil {
						t.Fatalf("idle termination: %v", err)
					}
				case <-ctx.Done():
					t.Fatal("idle VPN remained connected with keep-alive off")
				}
				if counts := server.Counts(); counts["idle-disconnected"] != 1 || counts["outbound-packet"] != 0 {
					t.Fatal(counts)
				}
				return
			}
			select {
			case err := <-done:
				done <- err
				t.Fatalf("keep-alive did not prevent idle termination: %v", err)
			case <-time.After(37 * time.Second):
			case <-ctx.Done():
				t.Fatal(ctx.Err())
			}
			counts := server.Counts()
			if counts["outbound-packet"] != 2 || counts["inbound-packet"] != 2 || counts["idle-disconnected"] != 0 {
				t.Fatalf("expected only two ping round trips: %v", counts)
			}
			// Keep-alive cannot override an explicit server logout.
			server.Drop()
			select {
			case err := <-done:
				done <- err
				if err == nil || ctx.Err() != nil {
					t.Fatalf("server logout: %v", err)
				}
			case <-ctx.Done():
				t.Fatal("server logout ignored")
			}
		})
	}
}
