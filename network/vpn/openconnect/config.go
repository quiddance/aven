// Package openconnect defines Aven's gateway and authentication contract.
package openconnect

import (
	"context"
	"errors"
	"net/url"
	"strconv"
	"strings"
	"unicode"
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
