package broker

import (
	"bytes"
	"net/netip"
	"testing"
)

func FuzzUDPRecords(f *testing.F) {
	f.Add([]byte{0, 0, 0, 0})
	var valid bytes.Buffer
	if err := writeDatagram(&valid, []byte("fixture"), netip.MustParseAddrPort("10.98.0.1:443"), 3); err != nil {
		f.Fatal(err)
	}
	f.Add(valid.Bytes())
	f.Fuzz(func(t *testing.T, data []byte) {
		payload, peer, tos, err := readDatagram(bytes.NewReader(data))
		if err != nil {
			return
		}
		if len(payload) > maxDatagram || !peer.IsValid() || peer.Port() == 0 {
			t.Fatal("invalid accepted datagram")
		}
		var encoded bytes.Buffer
		if err := writeDatagram(&encoded, payload, peer, tos); err != nil {
			t.Fatal(err)
		}
		roundTrip, destination, marking, err := readDatagram(&encoded)
		if err != nil || destination != peer || marking != tos || !bytes.Equal(roundTrip, payload) {
			t.Fatal("datagram round trip changed data or destination")
		}
	})
}
