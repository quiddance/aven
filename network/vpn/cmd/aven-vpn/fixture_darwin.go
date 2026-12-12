//go:build vpnfixtures

package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"quiddance.com/aven/vpn/openconnect"
	"quiddance.com/aven/vpn/transport"
)

// This test build differs only in gateway trust and synthetic authentication;
// the browser IPC, broker, packet stack and OpenConnect tunnel are unchanged.
func init() {
	if len(os.Args) == 2 && os.Args[1] == "--fixture-version" {
		fmt.Println("aven-vpn-fixture-v1")
		os.Exit(0)
	}
	connectVPN = func(ctx context.Context, config openconnect.Config, auth openconnect.Authentication, ready func(*transport.Stack) error) error {
		executable, err := os.Executable()
		if err != nil {
			return err
		}
		return openconnect.FixtureTunnel(ctx, config, filepath.Join(filepath.Dir(executable), "../Resources/VPNFixture/ca.pem"), ready)
	}
}
