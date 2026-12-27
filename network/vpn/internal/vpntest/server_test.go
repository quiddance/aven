//go:build vpnfixtures

package vpntest

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestOriginResponses(t *testing.T) {
	server := &Server{counts: make(map[string]int)}
	for _, tc := range []struct{ path, contentType, body string }{
		{"/page", "text/html; charset=utf-8", "<!doctype html><title>public-ready</title><h1>public fixture</h1>"},
		{"/probe", "text/plain; charset=utf-8", "public-ok"},
		{"/large", "application/octet-stream", strings.Repeat("\x00", 128*1024)},
	} {
		response := httptest.NewRecorder()
		server.origin("public", response, httptest.NewRequest("GET", tc.path, nil))
		if response.Header().Get("Content-Type") != tc.contentType || response.Body.String() != tc.body {
			t.Errorf("unexpected origin response for %s", tc.path)
		}
	}
}
