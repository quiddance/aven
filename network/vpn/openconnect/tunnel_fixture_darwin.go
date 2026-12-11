//go:build vpnfixtures

package openconnect

/*
#include "provider.h"
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"errors"
	"net/url"
	"runtime/cgo"
	"unsafe"

	"quiddance.com/aven/vpn/transport"
)

// The fixture trusts only its generated loopback certificate. It performs no
// corporate authentication and uses the production post-authentication path.
func FixtureTunnel(ctx context.Context, config Config, certificate string, ready func(*transport.Stack) error) error {
	if err := config.Validate(); err != nil {
		return err
	}
	u, err := url.Parse(config.Gateway)
	if err != nil || u.Scheme != "https" || u.Hostname() != "127.0.0.1" || u.Port() == "" || ready == nil {
		return errors.New("fixture gateway must be loopback")
	}
	if err := initSSL(); err != nil {
		return err
	}
	s := &session{ctx: ctx, commandFD: -1}
	handle := cgo.NewHandle(s)
	defer handle.Delete()
	s.vpn = C.aven_vpn_new(C.uintptr_t(handle))
	if s.vpn == nil {
		return errors.New("fixture provider unavailable")
	}
	defer C.openconnect_vpninfo_free(s.vpn)
	address, ca, cookie := C.CString(config.Gateway), C.CString(certificate), C.CString("fixture-only")
	defer C.free(unsafe.Pointer(address))
	defer C.free(unsafe.Pointer(ca))
	defer C.free(unsafe.Pointer(cookie))
	if C.openconnect_parse_url(s.vpn, address) != 0 || C.openconnect_set_cafile(s.vpn, ca) != 0 || C.openconnect_set_cookie(s.vpn, cookie) != 0 {
		return errors.New("fixture configuration rejected")
	}
	s.commandFD = int(C.openconnect_setup_cmd_pipe(s.vpn))
	if s.commandFD < 0 {
		return errors.New("fixture cancellation unavailable")
	}
	stopped := make(chan struct{})
	stop := context.AfterFunc(ctx, func() { C.aven_vpn_cancel(C.int(s.commandFD)); close(stopped) })
	defer func() {
		if !stop() {
			<-stopped
		}
	}()
	return s.runTunnel(config, ready)
}
