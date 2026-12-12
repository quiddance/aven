//go:build vpnfixtures

package main

import (
	"encoding/json"
	"os"
	"os/signal"
	"path/filepath"
	"quiddance.com/aven/vpn/internal/vpntest"
	"syscall"
)

func main() {
	if len(os.Args) != 2 {
		panic("usage: vpn-test-server OUTPUT_DIRECTORY")
	}
	s, err := vpntest.Start()
	if err != nil {
		panic(err)
	}
	defer s.Close()
	dir := os.Args[1]
	if err = os.MkdirAll(dir, 0700); err != nil {
		panic(err)
	}
	if err = os.WriteFile(filepath.Join(dir, "ca.pem"), s.Certificate(), 0600); err != nil {
		panic(err)
	}
	metadata, _ := json.Marshal(map[string]string{"gateway": s.Gateway.URL, "public": s.Public.URL, "publicTLS": s.PublicTLS.URL, "spki": s.SPKI()})
	if err = os.WriteFile(filepath.Join(dir, "server.json"), metadata, 0600); err != nil {
		panic(err)
	}
	done := make(chan os.Signal, 1)
	signal.Notify(done, os.Interrupt, syscall.SIGTERM)
	<-done
}
