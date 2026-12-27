package main

import (
	"crypto/sha256"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"golang.org/x/sys/windows"
)

func TestWindowsCandidateAccess(t *testing.T) {
	parent := t.TempDir()
	acl := func(path string) string {
		t.Helper()
		sd, err := windows.GetNamedSecurityInfo(path, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION)
		if err != nil || sd.String() == "" {
			t.Fatalf("reading test directory access: %v", err)
		}
		return sd.String()
	}
	before := acl(parent)
	root := filepath.Join(parent, "candidate")
	if err := createCandidate(root); err != nil {
		t.Fatal(err)
	}
	if err := createCandidate(root); err == nil {
		t.Fatal("accepted an existing directory")
	}
	files := make(archiveContents)
	if _, err := candidateVerifier(t.Context(), root, files); err == nil {
		t.Fatal("accepted incomplete app")
	}
	if err := os.Mkdir(filepath.Join(root, "locales"), 0o700); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"Aven.exe", "aven-updater.exe", "chrome.dll", "icudtl.dat", "resources.pak", "locales/en-US.pak"} {
		files[filepath.FromSlash(name)] = sha256.Sum256([]byte("fixture"))
		if err := os.WriteFile(filepath.Join(root, name), []byte("fixture"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := candidateVerifier(t.Context(), root, nil); err == nil {
		t.Fatal("accepted files missing from archive")
	}
	verify, err := candidateVerifier(t.Context(), root, files)
	if err != nil {
		t.Fatal(err)
	}
	installed := filepath.Join(parent, "installed")
	if err := os.Rename(root, installed); err != nil {
		t.Fatal(err)
	}
	if err := verify(installed); err != nil {
		t.Fatal(err)
	}
	binary := filepath.Join(installed, "chrome.dll")
	if err := os.WriteFile(binary, []byte("changed"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := verify(installed); err == nil {
		t.Fatal("accepted modified app")
	}
	if err := os.Link(binary, filepath.Join(parent, "alias")); err != nil {
		t.Fatal(err)
	}
	if _, err := candidateVerifier(t.Context(), installed, files); !errors.Is(err, errAccess) {
		t.Fatal("accepted hardlink")
	}
	if err := os.Remove(binary); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(parent, "outside")
	if err := os.WriteFile(outside, []byte("fixture"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(outside, binary); err != nil {
		t.Fatal(err)
	}
	if _, err := candidateVerifier(t.Context(), installed, files); !errors.Is(err, errAccess) {
		t.Fatal("accepted a file moved in without capability grants")
	}
	if acl(parent) != before {
		t.Fatal("parent ACL changed")
	}
}

func TestWindowsInstallationMoves(t *testing.T) {
	dir := t.TempDir()
	for len(dir) < 270 {
		dir = filepath.Join(dir, "long-installation-path")
	}
	root := filepath.Join(dir, "app")
	previous := filepath.Join(dir, "previous")
	if err := os.MkdirAll(root, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(previous, []byte("occupied"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := moveInstallation(root, previous); err == nil {
		t.Fatal("overwrote occupied backup path")
	}
	if data, err := os.ReadFile(previous); err != nil || string(data) != "occupied" {
		t.Fatalf("backup changed: %q, %v", data, err)
	}
	if err := os.Remove(previous); err != nil {
		t.Fatal(err)
	}
	if err := moveInstallation(root, previous); err != nil {
		t.Fatal(err)
	}
}
