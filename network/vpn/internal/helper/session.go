// Package helper binds one authenticated VPN provider and one flow channel
// to the lifetime of a single Space and connection generation.
package helper

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"strings"
	"sync"
	"unicode/utf8"

	"quiddance.com/aven/vpn/broker"
	"quiddance.com/aven/vpn/openconnect"
	"quiddance.com/aven/vpn/transport"
)

const maxMessage = 65536

type setup struct {
	Version    int                `json:"version"`
	Space      string             `json:"space"`
	Generation uint64             `json:"generation"`
	VPN        openconnect.Config `json:"vpn"`
}

type event struct {
	Kind       string            `json:"kind"`
	ID         uint64            `json:"id,omitempty"`
	Generation uint64            `json:"generation"`
	Form       *openconnect.Form `json:"form,omitempty"`
	URL        string            `json:"url,omitempty"`
	Error      string            `json:"error,omitempty"`
	Addresses  []netip.Addr      `json:"addresses,omitempty"`
}

type reply struct {
	ID       uint64            `json:"id"`
	Values   map[string]string `json:"values,omitempty"`
	Accepted bool              `json:"accepted"`
}

type channel struct {
	ctx        context.Context
	conn       io.ReadWriteCloser
	generation uint64
	writeMu    sync.Mutex
	requestMu  sync.Mutex
	nextID     uint64
	replies    chan reply
}

type Provider func(context.Context, openconnect.Config, openconnect.Authentication, func(*transport.Stack) error) error
type FlowServer func(context.Context, *transport.Stack, string, uint64) error

// Run takes ownership of both channels. Closing either active channel revokes
// the generation. Only the provider may supply the tunnel and its split routes.
func Run(control io.ReadWriteCloser, flows io.Closer, connectVPN Provider, serve FlowServer) error {
	defer control.Close()
	defer flows.Close()
	var config setup
	if err := readJSON(control, &config); err != nil {
		return err
	}
	if !validSetup(config) {
		return errors.New("invalid VPN helper setup")
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	stop := context.AfterFunc(ctx, func() { control.Close(); flows.Close() })
	defer stop()
	pipe := &channel{ctx: ctx, conn: control, generation: config.Generation, replies: make(chan reply, 1)}
	readerDone := make(chan struct{})
	go func() { defer close(readerDone); defer cancel(); pipe.receive() }()
	defer func() { cancel(); control.Close(); <-readerDone }()
	var brokerDone chan error
	err := connectVPN(ctx, config.VPN, pipe, func(tunnel *transport.Stack) error {
		if err := pipe.send(event{Kind: "transport-ready", Addresses: tunnel.Addresses()}); err != nil {
			return err
		}
		brokerDone = make(chan error, 1)
		go func() { brokerDone <- serve(ctx, tunnel, config.Space, config.Generation); cancel() }()
		return nil
	})
	if err != nil && ctx.Err() == nil {
		pipe.send(event{Kind: "stopped", Error: err.Error()})
	}
	cancel()
	flows.Close()
	if brokerDone != nil {
		<-brokerDone
	}
	return err
}

func validSetup(config setup) bool {
	if config.Version != broker.Version || config.Generation == 0 || len(config.Space) != 36 || config.VPN.Validate() != nil {
		return false
	}
	for _, index := range []int{8, 13, 18, 23} {
		if config.Space[index] != '-' {
			return false
		}
	}
	data, err := hex.DecodeString(strings.ReplaceAll(config.Space, "-", ""))
	return err == nil && len(data) == 16
}

func readJSON(conn io.Reader, value any) error {
	var size [4]byte
	if _, err := io.ReadFull(conn, size[:]); err != nil {
		return err
	}
	n := binary.BigEndian.Uint32(size[:])
	if n == 0 || n > maxMessage {
		return errors.New("VPN message exceeds limit")
	}
	data := make([]byte, n)
	if _, err := io.ReadFull(conn, data); err != nil {
		return err
	}
	if !utf8.Valid(data) {
		return errors.New("invalid VPN message encoding")
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(value); err != nil {
		return errors.New("invalid VPN message")
	}
	if decoder.Decode(new(any)) != io.EOF {
		return errors.New("trailing VPN message data")
	}
	return nil
}

func writeJSON(conn io.Writer, value any) error {
	data, err := json.Marshal(value)
	if err != nil {
		return err
	}
	if len(data) == 0 || len(data) > maxMessage {
		return errors.New("VPN message exceeds limit")
	}
	var size [4]byte
	binary.BigEndian.PutUint32(size[:], uint32(len(data)))
	_, err = io.Copy(conn, bytes.NewReader(append(size[:], data...)))
	return err
}

func (c *channel) send(message event) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	message.Generation = c.generation
	return writeJSON(c.conn, message)
}

func (c *channel) receive() error {
	for {
		var response reply
		if err := readJSON(c.conn, &response); err != nil {
			return err
		}
		select {
		case c.replies <- response:
		case <-c.ctx.Done():
			return c.ctx.Err()
		}
	}
}

func (c *channel) request(ctx context.Context, message event) (reply, error) {
	c.requestMu.Lock()
	defer c.requestMu.Unlock()
	c.nextID++
	message.ID = c.nextID
	if err := c.send(message); err != nil {
		return reply{}, err
	}
	select {
	case response := <-c.replies:
		if response.ID != message.ID || !response.Accepted {
			return reply{}, errors.New("VPN authentication cancelled")
		}
		return response, nil
	case <-ctx.Done():
		return reply{}, ctx.Err()
	case <-c.ctx.Done():
		return reply{}, c.ctx.Err()
	}
}

func (c *channel) Fill(ctx context.Context, form openconnect.Form) (map[string]string, error) {
	response, err := c.request(ctx, event{Kind: "authenticate", Form: &form})
	return response.Values, err
}

func (c *channel) OpenBrowser(ctx context.Context, url string) bool {
	_, err := c.request(ctx, event{Kind: "open-authentication-browser", URL: url})
	return err == nil
}
