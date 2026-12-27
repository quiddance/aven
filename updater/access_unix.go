//go:build darwin || linux

package main

import (
	"context"
	"os"
)

func createCandidate(path string) error {
	return os.Mkdir(path, 0o755)
}

func candidateVerifier(context.Context, string, archiveContents) (verifyCandidate, error) {
	return func(string) error { return nil }, nil
}

func moveInstallation(from, to string) error {
	return os.Rename(from, to)
}
