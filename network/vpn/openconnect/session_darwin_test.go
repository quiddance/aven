package openconnect

import (
	"context"
	"testing"

	"quiddance.com/aven/vpn/transport"
)

func TestGatewayValidationRejectsAmbiguousOrCredentialBearingAddresses(t *testing.T) {
	for _, gateway := range []string{
		"", "http://vpn.example", "https://name:password@vpn.example", "https://vpn.example?token=secret",
		"https://vpn.example?", "https://vpn.example#fragment", "https://vpn.example:0", "https://vpn.example:65536",
		"https://vpn.example:", "https://vpn.example\n", "https://vpn.example\\other", "https://vpn.example/%00",
		"https://vpn.example/%5cother", "https://[fe80::1%25en0]", "https:example.com",
	} {
		if err := (Config{Gateway: gateway, Protocol: "anyconnect"}).Validate(); err == nil {
			t.Fatalf("accepted gateway %q", gateway)
		}
	}
	for _, gateway := range []string{"https://vpn.example", "https://vpn.example:8443/realm", "https://[2001:db8::1]/group"} {
		for _, protocol := range []string{"anyconnect", "gp", "nc", "pulse", "f5", "fortinet", "array"} {
			if err := (Config{Gateway: gateway, Protocol: protocol}).Validate(); err != nil {
				t.Fatalf("valid gateway/protocol %s/%s: %v", gateway, protocol, err)
			}
		}
	}
	if err := (Config{Gateway: "https://vpn.example", Protocol: "other"}).Validate(); err == nil {
		t.Fatal("accepted unknown protocol")
	}
}

type unusedAuthentication struct{ t *testing.T }

func (a unusedAuthentication) Fill(context.Context, Form) (map[string]string, error) {
	a.t.Error("cancelled session requested credentials")
	return nil, context.Canceled
}
func (a unusedAuthentication) OpenBrowser(context.Context, string) bool {
	a.t.Error("cancelled session opened authentication browser")
	return false
}

func TestCancelledSessionNeverAuthenticatesOrCreatesTransport(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	err := Run(ctx, Config{Gateway: "https://vpn.invalid", Protocol: "anyconnect"}, unusedAuthentication{t}, func(*transport.Stack) error {
		t.Error("cancelled session became ready")
		return nil
	})
	if err != context.Canceled {
		t.Fatalf("cancelled session: %v", err)
	}
}
