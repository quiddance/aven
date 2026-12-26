package main

import (
	"path/filepath"
	"testing"
)

func TestMacFailureReceipt(t *testing.T) {
	for feed, product := range map[string]string{
		"https://aven.space/updates/stable/darwin/arm64.json":  "Aven",
		"https://aven.space/updates/nightly/darwin/arm64.json": "Aven Nightly",
		"https://updates.aven.invalid/rehearsal.json":          "Aven",
	} {
		want := filepath.Join("home", "Library", "Application Support", product, "Updates", "LastFailure.json")
		if got := macFailureReceipt("home", feed); got != want {
			t.Fatalf("receipt for %s = %s, want %s", feed, got, want)
		}
	}
}
