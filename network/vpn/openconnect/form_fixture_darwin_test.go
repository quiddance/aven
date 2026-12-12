//go:build vpnfixtures

package openconnect

import "testing"

func TestNativeAuthenticationFormsAndRealmChanges(t *testing.T) {
	if err := checkFormFixtures(); err != nil {
		t.Fatal(err)
	}
}
