package helper

import (
	"bytes"
	"context"
	"encoding/binary"
	"net"
	"testing"
	"time"

	"quiddance.com/aven/vpn/openconnect"
)

func TestPrivateAuthenticationChannelCorrelatesRepliesAndCancelsOnParentExit(t *testing.T) {
	for _, correctID := range []bool{true, false} {
		client, server := net.Pipe()
		ctx, cancel := context.WithCancel(context.Background())
		pipe := &channel{ctx: ctx, conn: server, generation: 71, replies: make(chan reply, 1)}
		done := make(chan error, 1)
		go func() { defer cancel(); done <- pipe.receive() }()
		parentDone := make(chan error, 1)
		go func() {
			var message event
			if err := readJSON(client, &message); err != nil {
				parentDone <- err
				return
			}
			if message.Generation != 71 || message.Kind != "authenticate" || message.Form.Gateway != "https://vpn.invalid:443" {
				parentDone <- context.Canceled
				return
			}
			id := message.ID
			if !correctID {
				id++
			}
			parentDone <- writeJSON(client, reply{ID: id, Accepted: true, Values: map[string]string{"username": "fixture", "password": "dummy-only"}})
		}()
		values, err := pipe.Fill(ctx, openconnect.Form{Gateway: "https://vpn.invalid:443"})
		if correctID && (err != nil || values["password"] != "dummy-only") {
			t.Fatalf("auth response: %v", err)
		}
		if !correctID && err == nil {
			t.Fatal("accepted stale authentication response")
		}
		if err := <-parentDone; err != nil {
			t.Fatal(err)
		}
		client.Close()
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
			t.Fatal("parent exit did not cancel authentication")
		}
		server.Close()
		<-done
		cancel()
	}
}

func TestSetupAndMessageValidation(t *testing.T) {
	valid := setup{Version: 2, Space: "4a258d64-c4b5-46ec-b0de-a18452b0d994", Generation: 7, VPN: openconnect.Config{Gateway: "https://vpn.invalid", Protocol: "anyconnect"}}
	if !validSetup(valid) {
		t.Fatal("valid setup rejected")
	}
	for _, change := range []func(*setup){func(c *setup) { c.Generation = 0 }, func(c *setup) { c.Version = 9 }, func(c *setup) { c.Space = "not-a-space" }, func(c *setup) { c.VPN.Gateway = "http://vpn.invalid" }} {
		copy := valid
		change(&copy)
		if validSetup(copy) {
			t.Fatal("invalid setup accepted")
		}
	}
	var size [4]byte
	binary.BigEndian.PutUint32(size[:], maxMessage+1)
	if err := readJSON(bytes.NewReader(size[:]), new(reply)); err == nil {
		t.Fatal("oversized IPC message accepted")
	}
	for _, raw := range []string{`{"id":1,"secret":"unexpected"}`, `{"id":1} {"id":2}`} {
		binary.BigEndian.PutUint32(size[:], uint32(len(raw)))
		if err := readJSON(bytes.NewReader(append(size[:], []byte(raw)...)), new(reply)); err == nil {
			t.Fatal("invalid IPC message accepted")
		}
	}
}

func FuzzControlMessages(f *testing.F) {
	f.Add([]byte{0, 0, 0, 0})
	f.Add([]byte{0, 0, 0, 8, '{', '"', 'i', 'd', '"', ':', '1', '}'})
	f.Fuzz(func(t *testing.T, data []byte) {
		var parsed reply
		if readJSON(bytes.NewReader(data), &parsed) != nil {
			return
		}
		var encoded bytes.Buffer
		if err := writeJSON(&encoded, parsed); err != nil {
			// Escaping can expand a valid input beyond the outbound frame limit.
			if encoded.Len() != 0 {
				t.Fatal("rejected message emitted a partial frame")
			}
			return
		}
		var decoded reply
		if err := readJSON(&encoded, &decoded); err != nil || decoded.ID != parsed.ID || decoded.Accepted != parsed.Accepted {
			t.Fatal("control message lost its correlation")
		}
	})
}
