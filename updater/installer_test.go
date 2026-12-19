//go:build darwin

package main

import (
	"bufio"
	"io"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestInstallerHandoff(t *testing.T) {
	for _, approval := range []string{"", "install\n"} {
		name := "cancel"
		if approval != "" {
			name = "commit"
		}
		t.Run(name, func(t *testing.T) {
			dir, err := os.MkdirTemp("", "aven-")
			if err != nil {
				t.Fatal(err)
			}
			defer os.Remove(dir)
			address := &net.UnixAddr{Name: filepath.Join(dir, "approval"), Net: "unix"}
			l, err := net.ListenUnix("unix", address)
			if err != nil {
				t.Fatal(err)
			}
			defer l.Close()
			peer, err := net.DialUnix("unix", nil, address)
			if err != nil {
				t.Fatal(err)
			}
			defer peer.Close()
			relay, err := l.AcceptUnix()
			if err != nil {
				t.Fatal(err)
			}
			defer relay.Close()
			deadline := time.Now().Add(5 * time.Second)
			if err := peer.SetDeadline(deadline); err != nil {
				t.Fatal(err)
			}
			if err := relay.SetDeadline(deadline); err != nil {
				t.Fatal(err)
			}
			input, writer := io.Pipe()
			defer writer.Close()
			events, output := io.Pipe()
			defer events.Close()
			done := make(chan error, 1)
			go func() { done <- relayApproval(relay, input, output); output.Close() }()
			const offer = "{\"type\":\"ready\"}\n"
			if _, err := io.WriteString(peer, offer); err != nil {
				t.Fatal(err)
			}
			if got, err := bufio.NewReader(events).ReadString('\n'); got != offer || err != nil {
				t.Fatalf("offer %q: %v", got, err)
			}
			if approval != "" {
				if _, err := io.WriteString(writer, approval); err != nil {
					t.Fatal(err)
				}
			}
			writer.Close()
			if got, err := io.ReadAll(peer); err != nil || string(got) != approval {
				t.Fatalf("approval %q: %v", got, err)
			}
			peer.Close()
			if err := <-done; err != nil {
				t.Fatal(err)
			}
		})
	}
}

func TestInstallerRejectsInvalidChannel(t *testing.T) {
	for _, address := range []string{"approval", "/tmp/other"} {
		if serveInstaller(t.Context(), address) == nil {
			t.Fatal("accepted invalid installer channel")
		}
	}
}
