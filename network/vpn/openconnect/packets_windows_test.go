package openconnect

import (
	"bytes"
	"os"
	"testing"
	"time"
)

func TestPacketPipeBoundariesAndCancellation(t *testing.T) {
	pipe, handle, err := NewPacketPipe()
	if err != nil {
		t.Fatal(err)
	}
	defer pipe.Close()
	peer := os.NewFile(uintptr(handle), "vpn-test")
	defer peer.Close()
	if err := peer.SetDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	messages := [][]byte{{0x45, 0, 0, 1}, bytes.Repeat([]byte{0x60}, 1280)}
	for _, packet := range messages {
		if _, err := peer.Write(packet); err != nil {
			t.Fatal(err)
		}
	}
	buf := make([]byte, 4096)
	for _, packet := range messages {
		n, truncated, err := pipe.ReadPacketInto(buf)
		if err != nil || truncated || !bytes.Equal(buf[:n], packet) {
			t.Fatalf("packet framing: %d %t %v", n, truncated, err)
		}
		if _, err := pipe.Write(packet); err != nil {
			t.Fatal(err)
		}
	}
	for _, packet := range messages {
		n, err := peer.Read(buf)
		if err != nil || !bytes.Equal(buf[:n], packet) {
			t.Fatal("provider packet boundary", n, err)
		}
	}
	done := make(chan error, 1)
	go func() { _, _, err := pipe.ReadPacketInto(buf); done <- err }()
	pipe.Close()
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("closed packet pipe returned data")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("packet read still blocked")
	}
}
