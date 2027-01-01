package transport

import (
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"

	"golang.org/x/net/dns/dnsmessage"
)

// Preserve PacketConn so net.Resolver uses UDP framing. One socket belongs to
// one query. Pass every byte through unchanged, even for unusable metadata.
type packetConn interface {
	net.Conn
	net.PacketConn
}
type observedDNS struct {
	packetConn
	host     string
	answer   *aliasAnswer
	id       uint16
	question dnsmessage.Question
}

func (c *observedDNS) Write(b []byte) (int, error) {
	var p dnsmessage.Parser
	h, err := p.Start(b)
	if err == nil {
		c.id = h.ID
		c.question, _ = p.Question()
	}
	return c.packetConn.Write(b)
}

func (c *observedDNS) Read(b []byte) (int, error) {
	n, err := c.packetConn.Read(b)
	if err == nil {
		c.observe(b[:n])
	}
	return n, err
}

type aliasAnswer struct {
	sync.Mutex
	names     []string
	ips       []netip.Addr
	ambiguous bool
}

func (a *aliasAnswer) forAddresses(ips []netip.Addr) []string {
	a.Lock()
	defer a.Unlock()
	if a.ambiguous || len(ips) == 0 || len(a.names) < 2 {
		return nil
	}
	for _, ip := range ips {
		if !slices.Contains(a.ips, ip) {
			return nil
		}
	}
	return a.names
}

func (c *observedDNS) observe(b []byte) {
	var p dnsmessage.Parser
	h, err := p.Start(b)
	if err != nil || !h.Response || h.ID != c.id || h.OpCode != 0 || h.Truncated || h.RCode != dnsmessage.RCodeSuccess {
		return
	}
	q, err := p.Question()
	if err != nil || q != c.question || q.Class != dnsmessage.ClassINET || !strings.EqualFold(q.Name.String(), c.host+".") {
		return
	}
	if _, err = p.Question(); err != dnsmessage.ErrSectionDone {
		return
	}
	names := []string{c.host}
	var ips []netip.Addr
	for {
		rr, err := p.Answer()
		if err == dnsmessage.ErrSectionDone {
			break
		}
		if err != nil || rr.Header.Class != dnsmessage.ClassINET {
			return
		}
		if !strings.EqualFold(rr.Header.Name.String(), names[len(names)-1]+".") {
			return
		}
		switch v := rr.Body.(type) {
		case *dnsmessage.CNAMEResource:
			name := strings.TrimSuffix(strings.ToLower(v.CNAME.String()), ".")
			if len(ips) > 0 || len(names) >= 8 || name == "" || slices.Contains(names, name) {
				return
			}
			names = append(names, name)
		case *dnsmessage.AResource:
			if q.Type != dnsmessage.TypeA {
				return
			}
			ips = append(ips, netip.AddrFrom4(v.A))
		case *dnsmessage.AAAAResource:
			if q.Type != dnsmessage.TypeAAAA {
				return
			}
			ips = append(ips, netip.AddrFrom16(v.AAAA))
		default:
			return
		}
	}
	if len(ips) == 0 {
		return
	}
	a := c.answer
	a.Lock()
	defer a.Unlock()
	if a.names != nil && !slices.Equal(a.names, names) || len(a.ips)+len(ips) > 256 {
		a.ambiguous = true
		return
	}
	a.names = names
	a.ips = append(a.ips, ips...)
}
