package transport

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"strings"
)

// Routes is the authenticated server's policy, not a fallback after a failed dial.
type Routes struct {
	Include, Exclude []netip.Prefix
}

func ParseRoutes(include, exclude []string) (Routes, error) {
	if len(include)+len(exclude) > 4096 {
		return Routes{}, errors.New("too many VPN routes")
	}
	parse := func(values []string) ([]netip.Prefix, error) {
		var result []netip.Prefix
		for _, value := range values {
			prefix, err := netip.ParsePrefix(value)
			if err != nil {
				host, mask, found := strings.Cut(value, "/")
				address, addressErr := netip.ParseAddr(host)
				netmask, maskErr := netip.ParseAddr(mask)
				if !found || addressErr != nil || maskErr != nil || address.Zone() != "" || netmask.Zone() != "" || address.BitLen() != netmask.BitLen() {
					return nil, errors.New("invalid VPN route")
				}
				ones, bits := net.IPMask(netmask.AsSlice()).Size()
				if bits == 0 {
					return nil, errors.New("invalid VPN route mask")
				}
				prefix = netip.PrefixFrom(address, ones)
			}
			result = append(result, prefix.Masked())
		}
		slices.SortFunc(result, func(a, b netip.Prefix) int { return strings.Compare(a.String(), b.String()) })
		return slices.Compact(result), nil
	}
	i, err := parse(include)
	if err != nil {
		return Routes{}, err
	}
	e, err := parse(exclude)
	if err != nil {
		return Routes{}, err
	}
	routes := Routes{Include: i, Exclude: e}
	return routes, routes.validate()
}

func (r Routes) validate() error {
	if len(r.Include)+len(r.Exclude) > 4096 {
		return errors.New("too many VPN routes")
	}
	for _, list := range [][]netip.Prefix{r.Include, r.Exclude} {
		for _, prefix := range list {
			if !prefix.IsValid() || prefix.Addr().Is4In6() || prefix != prefix.Masked() {
				return errors.New("invalid VPN route")
			}
		}
	}
	return nil
}

func (r Routes) allowsDirect(ipv4 bool) bool {
	includes, full := false, false
	for _, prefix := range r.Include {
		if prefix.Addr().Is4() == ipv4 {
			includes = true
			full = full || prefix.Bits() == 0
		}
	}
	for _, prefix := range r.Exclude {
		if prefix.Addr().Is4() == ipv4 {
			return true
		}
	}
	return includes && !full
}

func (r Routes) Equal(other Routes) bool {
	return slices.Equal(r.Include, other.Include) && slices.Equal(r.Exclude, other.Exclude)
}

func (s *Stack) viaTunnel(address netip.Addr) bool {
	// Supplied resolvers and the virtual interface never become host destinations.
	if slices.Contains(s.dns, address) || slices.Contains(s.addresses, address) {
		return true
	}
	tunnel, longest := true, -1
	for _, prefix := range s.routes.Include {
		if prefix.Addr().Is4() == address.Is4() {
			tunnel = false
			break
		}
	}
	for _, prefix := range s.routes.Include {
		if prefix.Contains(address) && prefix.Bits() > longest {
			tunnel, longest = true, prefix.Bits()
		}
	}
	for _, prefix := range s.routes.Exclude {
		if prefix.Contains(address) && prefix.Bits() > longest {
			tunnel, longest = false, prefix.Bits()
		}
	}
	return tunnel
}

type directConn struct {
	net.Conn
	stop func() bool
}

func (c *directConn) Close() error { c.stop(); return c.Conn.Close() }
func (c *directConn) CloseWrite() error {
	if c, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return c.CloseWrite()
	}
	return nil
}

func (s *Stack) dialDirect(ctx context.Context, network string, remote netip.AddrPort) (net.Conn, error) {
	// A post-retirement request must not initiate even a short-lived host dial.
	if s.ctx.Err() != nil {
		return nil, ErrClosed
	}
	ctx, cancel := context.WithCancel(ctx)
	stop := context.AfterFunc(s.ctx, cancel)
	defer stop()
	defer cancel()
	conn, err := (&net.Dialer{}).DialContext(ctx, network, remote.String())
	if err != nil {
		return nil, err
	}
	bound := &directConn{Conn: conn, stop: context.AfterFunc(s.ctx, func() { conn.Close() })}
	if s.ctx.Err() != nil {
		bound.Close()
		return nil, ErrClosed
	}
	return bound, nil
}
