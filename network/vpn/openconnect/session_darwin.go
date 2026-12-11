// Package openconnect authenticates and transports VPN packets without changing
// the Mac's interfaces, routes, DNS, or other applications' networking.
package openconnect

/*
#cgo darwin LDFLAGS: -lopenconnect -framework Security -framework CoreFoundation
#include "provider.h"
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"os"
	"runtime/cgo"
	"slices"
	"strconv"
	"strings"
	"sync"
	"unicode"
	"unsafe"

	"golang.org/x/sys/unix"
	"quiddance.com/aven/vpn/transport"
)

type Config struct {
	Gateway    string `json:"gateway"`
	Protocol   string `json:"protocol"`
	DisableUDP bool   `json:"disableUDP,omitempty"`
	KeepAlive  bool   `json:"keepAlive,omitempty"`
}

type Choice struct {
	Value string `json:"value"`
	Label string `json:"label"`
}
type Field struct {
	Name    string   `json:"name"`
	Label   string   `json:"label"`
	Secret  bool     `json:"secret"`
	Choices []Choice `json:"choices,omitempty"`
	Value   string   `json:"value,omitempty"`
}
type Form struct {
	Gateway string  `json:"gateway"`
	Message string  `json:"message,omitempty"`
	Error   string  `json:"error,omitempty"`
	Fields  []Field `json:"fields"`
}

type Authentication interface {
	Fill(context.Context, Form) (map[string]string, error)
	OpenBrowser(context.Context, string) bool
}

func (c Config) Validate() error {
	if len(c.Gateway) == 0 || len(c.Gateway) > 2048 || strings.ContainsAny(c.Gateway, "\\") || strings.ContainsFunc(c.Gateway, func(r rune) bool { return unicode.IsControl(r) || unicode.IsSpace(r) }) {
		return errors.New("invalid VPN gateway")
	}
	u, err := url.Parse(c.Gateway)
	if err != nil || u.Scheme != "https" || u.Opaque != "" || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" || u.RawFragment != "" || strings.HasSuffix(u.Host, ":") || strings.Contains(u.Hostname(), "%") || strings.ContainsAny(u.Path, "\\") || strings.ContainsFunc(u.Path, unicode.IsControl) {
		return errors.New("VPN gateway must be an HTTPS address without credentials, query, or fragment")
	}
	if u.Port() != "" {
		port, err := strconv.Atoi(u.Port())
		if err != nil || port < 1 || port > 65535 {
			return errors.New("invalid VPN gateway port")
		}
	}
	switch c.Protocol {
	case "anyconnect", "gp", "nc", "pulse", "f5", "fortinet", "array":
		return nil
	default:
		return errors.New("unsupported VPN protocol")
	}
}

type session struct {
	ctx                 context.Context
	vpn                 *C.struct_openconnect_info
	auth                Authentication
	mu                  sync.Mutex
	commandFD           int
	certificateRejected bool
	authErr             error
	tunnel              *transport.Stack
	network             tunnelConfiguration
	reconnectErr        error
	selectedGroups      map[string]string
}

type tunnelConfiguration struct {
	addresses, dns []netip.Addr
	gateway        netip.Addr
	mtu            int
	routes         transport.Routes
}

var initSSL = sync.OnceValue(func() error {
	if C.openconnect_init_ssl() != 0 {
		return errors.New("VPN TLS backend unavailable")
	}
	return nil
})

// Run calls ready only after authentication and the packet stack are available.
// The caller must still establish browser enforcement before publishing a VPN
// connected state. On any exit this connection generation is revoked.
func Run(ctx context.Context, config Config, auth Authentication, ready func(*transport.Stack) error) error {
	if err := config.Validate(); err != nil {
		return err
	}
	if auth == nil || ready == nil {
		return errors.New("VPN callbacks required")
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	if err := initSSL(); err != nil {
		return err
	}
	s := &session{ctx: ctx, auth: auth, commandFD: -1}
	handle := cgo.NewHandle(s)
	defer handle.Delete()
	s.vpn = C.aven_vpn_new(C.uintptr_t(handle))
	if s.vpn == nil {
		return errors.New("VPN backend unavailable")
	}
	defer func() {
		s.mu.Lock()
		s.commandFD = -1
		C.openconnect_vpninfo_free(s.vpn)
		s.mu.Unlock()
	}()
	protocol := C.CString(config.Protocol)
	defer C.free(unsafe.Pointer(protocol))
	gateway := C.CString(config.Gateway)
	defer C.free(unsafe.Pointer(gateway))
	if C.openconnect_set_protocol(s.vpn, protocol) != 0 || C.openconnect_parse_url(s.vpn, gateway) != 0 {
		return errors.New("VPN configuration rejected")
	}
	// Corporate host-check binaries are not authorized to execute inside Aven.
	csd := C.CString("/usr/bin/false")
	csdResult := C.openconnect_setup_csd(s.vpn, C.getuid(), 1, csd)
	C.free(unsafe.Pointer(csd))
	if csdResult != 0 {
		return errors.New("VPN host-check execution could not be disabled")
	}
	fd := int(C.openconnect_setup_cmd_pipe(s.vpn))
	if fd < 0 {
		return errors.New("VPN cancellation pipe unavailable")
	}
	s.mu.Lock()
	s.commandFD = fd
	s.mu.Unlock()
	stop := context.AfterFunc(ctx, func() {
		s.mu.Lock()
		if s.commandFD >= 0 {
			C.aven_vpn_cancel(C.int(s.commandFD))
		}
		s.mu.Unlock()
	})
	defer stop()
	if C.openconnect_obtain_cookie(s.vpn) != 0 {
		if s.certificateRejected {
			return errors.New("VPN gateway certificate is not trusted")
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if s.authErr != nil {
			return s.authErr
		}
		return errors.New("VPN sign-in failed")
	}
	return s.runTunnel(config, ready)
}

func (s *session) runTunnel(config Config, ready func(*transport.Stack) error) error {
	ctx := s.ctx
	if config.DisableUDP {
		C.openconnect_disable_dtls(s.vpn)
	}
	if C.openconnect_make_cstp_connection(s.vpn) != 0 {
		return errors.New("VPN tunnel connection failed")
	}
	network, err := s.readConfiguration()
	if err != nil {
		return err
	}
	tunnel, err := transport.NewRouted(network.addresses, network.dns, network.mtu, network.routes)
	if err != nil {
		return err
	}
	defer tunnel.Close()
	s.tunnel = tunnel
	s.network = network
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		return err
	}
	for _, fd := range fds {
		unix.CloseOnExec(fd)
	}
	// setup_tun_fd leaves this caller-provided descriptor owned by its caller;
	// no vpnc-script is configured. Darwin TUN frames have a four-byte AF prefix.
	defer unix.Close(fds[0])
	file := os.NewFile(uintptr(fds[1]), "aven-vpn-packets")
	conn, err := net.FileConn(file)
	file.Close()
	if err != nil {
		return err
	}
	defer conn.Close()
	if C.openconnect_setup_tun_fd(s.vpn, C.int(fds[0])) != 0 {
		return errors.New("VPN packet descriptor rejected")
	}
	if !config.DisableUDP {
		C.openconnect_setup_dtls(s.vpn, 60)
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	pumpDone := make(chan error, 1)
	go func() {
		pumpDone <- tunnel.Pump(ctx, conn.(*net.UnixConn), transport.PacketFraming{IPv4Family: unix.AF_INET, IPv6Family: unix.AF_INET6})
		s.mu.Lock()
		if s.commandFD >= 0 {
			C.aven_vpn_cancel(C.int(s.commandFD))
		}
		s.mu.Unlock()
	}()
	defer func() { cancel(); <-pumpDone }()
	if err := ready(tunnel); err != nil {
		return err
	}
	if config.KeepAlive {
		done := make(chan struct{})
		go func() { defer close(done); tunnel.KeepAlive(ctx, network.gateway) }()
		defer func() { cancel(); <-done }()
	}
	// Keep the authenticated tunnel through temporary outages; no direct fallback.
	code := int(C.openconnect_mainloop(s.vpn, 300, C.RECONNECT_INTERVAL_MIN))
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if s.reconnectErr != nil {
		return s.reconnectErr
	}
	return fmt.Errorf("VPN tunnel ended (%d)", code)
}

func (s *session) readConfiguration() (tunnelConfiguration, error) {
	var info *C.struct_oc_ip_info
	if C.openconnect_get_ip_info(s.vpn, &info, nil, nil) != 0 || info == nil {
		return tunnelConfiguration{}, errors.New("VPN supplied no interface configuration")
	}
	var addresses, dns []netip.Addr
	address6 := info.addr6
	if address6 == nil {
		address6 = info.netmask6
	}
	for _, field := range []*C.char{info.addr, address6} {
		text, err := boundedString(field, 256)
		if err != nil {
			return tunnelConfiguration{}, err
		}
		if text == "" {
			continue
		}
		address, err := netip.ParseAddr(text)
		if err != nil {
			prefix, prefixErr := netip.ParsePrefix(text)
			if prefixErr != nil {
				return tunnelConfiguration{}, errors.New("invalid VPN interface address")
			}
			address = prefix.Addr()
		}
		addresses = append(addresses, address)
	}
	for _, field := range info.dns {
		text, err := boundedString(field, 256)
		if err != nil {
			return tunnelConfiguration{}, err
		}
		if text == "" {
			continue
		}
		address, err := netip.ParseAddr(text)
		if err != nil {
			return tunnelConfiguration{}, errors.New("invalid VPN DNS address")
		}
		dns = append(dns, address)
	}
	readRoutes := func(list *C.struct_oc_split_include) ([]string, error) {
		var values []string
		for row := list; row != nil; row = row.next {
			if len(values) >= 4096 {
				return nil, errors.New("too many VPN routes")
			}
			value, err := boundedString(row.route, 256)
			if err != nil || value == "" {
				return nil, errors.New("invalid VPN route")
			}
			values = append(values, value)
		}
		return values, nil
	}
	include, err := readRoutes(info.split_includes)
	if err != nil {
		return tunnelConfiguration{}, err
	}
	exclude, err := readRoutes(info.split_excludes)
	if err != nil {
		return tunnelConfiguration{}, err
	}
	routes, err := transport.ParseRoutes(include, exclude)
	if err != nil {
		return tunnelConfiguration{}, err
	}
	gatewayText, _ := boundedString(info.gateway_addr, 256)
	gateway, _ := netip.ParseAddr(gatewayText)
	return tunnelConfiguration{addresses: addresses, dns: dns, gateway: gateway, mtu: int(info.mtu), routes: routes}, nil
}

func boundedString(value *C.char, maximum int) (string, error) {
	if value == nil {
		return "", nil
	}
	n := C.strnlen(value, C.size_t(maximum+1))
	if int(n) > maximum {
		return "", errors.New("VPN response exceeds limit")
	}
	return C.GoStringN(value, C.int(n)), nil
}

//export AvenVPNCheckCertificate
func AvenVPNCheckCertificate(handle C.uintptr_t) C.int {
	s := cgo.Handle(handle).Value().(*session)
	result := C.aven_vpn_verify(s.vpn)
	s.certificateRejected = result != 0
	return result
}

//export AvenVPNReconnected
func AvenVPNReconnected(handle C.uintptr_t) {
	s := cgo.Handle(handle).Value().(*session)
	network, err := s.readConfiguration()
	if err == nil && network.mtu == s.network.mtu &&
		slices.Equal(network.addresses, s.network.addresses) && slices.Equal(network.dns, s.network.dns) && network.routes.Equal(s.network.routes) {
		return
	}
	// Changed interface settings require a fresh browser route generation.
	s.reconnectErr = errors.New("VPN network settings changed; reconnect required")
	if s.tunnel != nil {
		s.tunnel.Close()
	}
	s.mu.Lock()
	if s.commandFD >= 0 {
		C.aven_vpn_cancel(C.int(s.commandFD))
	}
	s.mu.Unlock()
}

//export AvenVPNOpenBrowser
func AvenVPNOpenBrowser(handle C.uintptr_t, uri *C.char) C.int {
	s := cgo.Handle(handle).Value().(*session)
	text, err := boundedString(uri, 8192)
	u, urlErr := url.Parse(text)
	if err != nil || urlErr != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil || !s.auth.OpenBrowser(s.ctx, text) {
		return -1
	}
	return 0
}

//export AvenVPNAuthForm
func AvenVPNAuthForm(handle C.uintptr_t, raw *C.struct_oc_auth_form) C.int {
	s := cgo.Handle(handle).Value().(*session)
	if raw == nil || s.ctx.Err() != nil {
		return C.OC_FORM_RESULT_CANCELLED
	}
	form, options, err := s.readForm(raw)
	if err != nil {
		s.authErr = err
		return C.OC_FORM_RESULT_ERR
	}
	values, err := s.auth.Fill(s.ctx, form)
	if err != nil {
		s.authErr = errors.New("VPN authentication cancelled")
		return C.OC_FORM_RESULT_CANCELLED
	}
	if len(values) != len(options) {
		return C.OC_FORM_RESULT_ERR
	}
	if raw.authgroup_opt != nil {
		group := raw.authgroup_opt
		name, err := boundedString(group.form.name, 256)
		if err != nil {
			return C.OC_FORM_RESULT_ERR
		}
		if value, ok := values[name]; ok && options[name] == &group.form {
			current := ""
			for _, field := range form.Fields {
				if field.Name == name {
					current = field.Value
				}
			}
			for _, choice := range unsafe.Slice(group.choices, int(group.nr_choices)) {
				if choice != nil && C.GoString(choice.name) == value && value != current {
					text := C.CString(value)
					code := C.aven_vpn_set_option_value(&group.form, text)
					C.aven_vpn_free_secret(text)
					if code != 0 {
						return C.OC_FORM_RESULT_ERR
					}
					if s.selectedGroups == nil {
						s.selectedGroups = make(map[string]string)
					}
					if len(s.selectedGroups) >= 256 {
						return C.OC_FORM_RESULT_ERR
					}
					s.selectedGroups[form.Gateway+"\x00"+name] = value
					return C.OC_FORM_RESULT_NEWGROUP
				}
			}
		}
	}
	for name, option := range options {
		value, ok := values[name]
		if !ok || len(value) > 8192 || strings.IndexByte(value, 0) >= 0 {
			s.authErr = errors.New("incomplete VPN authentication response")
			return C.OC_FORM_RESULT_ERR
		}
		if option._type == C.OC_FORM_OPT_SELECT {
			selectOption := (*C.struct_oc_form_opt_select)(unsafe.Pointer(option))
			choices := unsafe.Slice(selectOption.choices, int(selectOption.nr_choices))
			matched := false
			for _, choice := range choices {
				if choice != nil && C.GoString(choice.name) == value {
					matched = true
					break
				}
			}
			if !matched {
				return C.OC_FORM_RESULT_ERR
			}
		}
		text := C.CString(value)
		result := C.aven_vpn_set_option_value(option, text)
		C.aven_vpn_free_secret(text)
		if result != 0 {
			return C.OC_FORM_RESULT_ERR
		}
	}
	return C.OC_FORM_RESULT_OK
}

func (s *session) readForm(raw *C.struct_oc_auth_form) (Form, map[string]*C.struct_oc_form_opt, error) {
	form := Form{}
	var err error
	host, err := boundedString(C.openconnect_get_dnsname(s.vpn), 1024)
	if err != nil {
		return form, nil, err
	}
	form.Gateway = "https://" + net.JoinHostPort(strings.Trim(host, "[]"), strconv.Itoa(int(C.openconnect_get_port(s.vpn))))
	form.Message, err = boundedString(raw.message, 4096)
	if err != nil {
		return form, nil, err
	}
	form.Error, err = boundedString(raw.error, 4096)
	if err != nil {
		return form, nil, err
	}
	options := make(map[string]*C.struct_oc_form_opt)
	seen := make(map[*C.struct_oc_form_opt]bool)
	var fields []*C.struct_oc_form_opt
	for option := raw.opts; option != nil; option = option.next {
		if len(seen) >= 256 || seen[option] {
			return form, nil, errors.New("invalid VPN authentication form")
		}
		seen[option] = true
		fields = append(fields, option)
	}
	if raw.authgroup_opt != nil {
		group := &raw.authgroup_opt.form
		if group._type != C.OC_FORM_OPT_SELECT {
			return form, nil, errors.New("invalid VPN authentication group")
		}
		if !seen[group] {
			fields = append(fields, group)
		}
	}
	if len(fields) > 256 {
		return form, nil, errors.New("VPN authentication form exceeds field limit")
	}
	formSize := len(form.Gateway) + len(form.Message) + len(form.Error)
	for _, option := range fields {
		if option.flags&C.OC_FORM_OPT_IGNORE != 0 {
			continue
		}
		if option._type == C.OC_FORM_OPT_HIDDEN || option._type == C.OC_FORM_OPT_TOKEN || option._type == C.OC_FORM_OPT_SSO_TOKEN || option._type == C.OC_FORM_OPT_SSO_USER {
			continue
		}
		field := Field{Secret: option._type == C.OC_FORM_OPT_PASSWORD}
		field.Name, err = boundedString(option.name, 256)
		if err != nil || field.Name == "" || options[field.Name] != nil {
			return form, nil, errors.New("invalid VPN authentication field")
		}
		field.Label, err = boundedString(option.label, 1024)
		if err != nil {
			return form, nil, err
		}
		if option._type == C.OC_FORM_OPT_SELECT {
			selectOption := (*C.struct_oc_form_opt_select)(unsafe.Pointer(option))
			if selectOption.nr_choices <= 0 || selectOption.nr_choices > 256 || selectOption.choices == nil {
				return form, nil, errors.New("invalid VPN authentication choices")
			}
			for _, choice := range unsafe.Slice(selectOption.choices, int(selectOption.nr_choices)) {
				if choice == nil {
					return form, nil, errors.New("invalid VPN authentication choice")
				}
				value, err := boundedString(choice.name, 256)
				if err != nil || value == "" {
					return form, nil, errors.New("invalid VPN authentication choice value")
				}
				label, err := boundedString(choice.label, 1024)
				if err != nil {
					return form, nil, err
				}
				field.Choices = append(field.Choices, Choice{Value: value, Label: label})
				formSize += len(value) + len(label)
				if formSize > 65536 {
					return form, nil, errors.New("VPN authentication form exceeds limit")
				}
			}
		} else if option._type != C.OC_FORM_OPT_TEXT && option._type != C.OC_FORM_OPT_PASSWORD {
			return form, nil, errors.New("unsupported VPN authentication field")
		}
		if !field.Secret {
			field.Value, err = boundedString(option._value, 8192)
			if err != nil {
				return form, nil, err
			}
		}
		if raw.authgroup_opt != nil && option == &raw.authgroup_opt.form {
			index := int(raw.authgroup_selection)
			if index >= 0 && index < len(field.Choices) {
				field.Value = field.Choices[index].Value
			}
			if selected, ok := s.selectedGroups[form.Gateway+"\x00"+field.Name]; ok {
				for _, choice := range field.Choices {
					if choice.Value == selected {
						field.Value = selected
						break
					}
				}
			}
		}
		formSize += len(field.Name) + len(field.Label) + len(field.Value)
		if formSize > 65536 {
			return form, nil, errors.New("VPN authentication form exceeds limit")
		}
		options[field.Name] = option
		form.Fields = append(form.Fields, field)
	}
	return form, options, nil
}
