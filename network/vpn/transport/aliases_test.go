package transport

import (
	"net/netip"
	"slices"
	"testing"

	"golang.org/x/net/dns/dnsmessage"
)

func TestAliasesRequireMatchingQuestionChainAndAddress(t *testing.T) {
	host := "shop.example"
	client := dnsmessage.MustNewName(host + ".")
	shared := dnsmessage.MustNewName("shared.example.")
	end := dnsmessage.MustNewName("terminal.test.")
	ip := netip.MustParseAddr("192.0.2.1")
	q := dnsmessage.Question{Name: client, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}
	cname := func(from, to dnsmessage.Name) dnsmessage.Resource {
		return dnsmessage.Resource{Header: dnsmessage.ResourceHeader{Name: from, Class: dnsmessage.ClassINET}, Body: &dnsmessage.CNAMEResource{CNAME: to}}
	}
	record := dnsmessage.Resource{Header: dnsmessage.ResourceHeader{Name: end, Class: dnsmessage.ClassINET}, Body: &dnsmessage.AResource{A: ip.As4()}}
	message := func() dnsmessage.Message {
		return dnsmessage.Message{Header: dnsmessage.Header{Response: true, ID: 42}, Questions: []dnsmessage.Question{q}, Answers: []dnsmessage.Resource{cname(client, shared), cname(shared, end), record}}
	}
	observe := func(a *aliasAnswer, m dnsmessage.Message) {
		wire, err := m.Pack()
		if err != nil {
			t.Fatal(err)
		}
		dns := observedDNS{answer: a, host: host, id: 42, question: q}
		dns.observe(wire)
	}
	var a aliasAnswer
	observe(&a, message())
	if !slices.Equal(a.forAddresses([]netip.Addr{ip}), []string{host, "shared.example", "terminal.test"}) {
		t.Fatal("missing chain")
	}
	if a.forAddresses([]netip.Addr{ip.Next()}) != nil {
		t.Fatal("different address")
	}
	alternative := message()
	alternative.Answers = []dnsmessage.Resource{cname(client, end), record}
	observe(&a, alternative)
	if a.forAddresses([]netip.Addr{ip}) != nil {
		t.Fatal("conflicting answers")
	}
	for name, mutate := range map[string]func(*dnsmessage.Message){
		"wrong id":           func(m *dnsmessage.Message) { m.ID++ },
		"unrelated question": func(m *dnsmessage.Message) { m.Questions[0].Name = end },
		"truncated":          func(m *dnsmessage.Message) { m.Truncated = true },
		"cycle":              func(m *dnsmessage.Message) { m.Answers[1] = cname(shared, client) },
		"unrelated address":  func(m *dnsmessage.Message) { m.Answers[2].Header.Name = client },
		"unrelated alias":    func(m *dnsmessage.Message) { m.Answers[1] = cname(client, end) },
		"wrong type":         func(m *dnsmessage.Message) { m.Questions[0].Type = dnsmessage.TypeAAAA },
	} {
		t.Run(name, func(t *testing.T) {
			var answer aliasAnswer
			m := message()
			mutate(&m)
			observe(&answer, m)
			if answer.forAddresses([]netip.Addr{ip}) != nil {
				t.Fatal("unexpected aliases")
			}
		})
	}
}
