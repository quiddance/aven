package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func TestUpdateErrorMessage(t *testing.T) {
	request := &url.Error{Op: "Get", URL: "https://example.test/download?token=private", Err: context.DeadlineExceeded}
	if got := updateErrorMessage(fmt.Errorf("download: %w", request)); got != "Could not reach the update server. Try again later." {
		t.Fatalf("unexpected network message: %q", got)
	}
	validation := errors.New("invalid release signature")
	if got := updateErrorMessage(validation); got != validation.Error() {
		t.Fatalf("lost validation error: %q", got)
	}
}

func TestSignedReleaseAndArtifact(t *testing.T) {
	ctx := context.Background()
	packageData := tarball(t, []tar.Header{{Name: "aven", Mode: 0o755, Size: 1}})
	var feed []byte
	feedReady := make(chan struct{})
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/feed":
			<-feedReady
			_, _ = w.Write(feed)
		case "/archive":
			_, _ = w.Write(packageData)
		default:
			http.Redirect(w, r, "http://"+r.Host+"/archive", http.StatusFound)
		}
	}))
	defer server.Close()
	client := server.Client()
	client.CheckRedirect = updateClient().CheckRedirect

	now := time.Now()
	manifest := release{
		Product: "Aven", Schema: 1, Version: "1.10.0", Expires: now.Add(time.Hour),
		Artifacts: []artifact{{
			OS: "linux", Arch: "arm64", URL: server.URL + "/archive",
			Size: int64(len(packageData)), SHA256: fmt.Sprintf("%x", sha256.Sum256(packageData)),
		}},
	}
	payload, err := json.Marshal(manifest)
	if err != nil {
		t.Fatal(err)
	}
	key, secret, err := ed25519.GenerateKey(nil)
	if err != nil {
		t.Fatal(err)
	}
	envelope := signedRelease{Manifest: payload, Signature: ed25519.Sign(secret, payload)}
	feed, err = json.Marshal(envelope)
	if err != nil {
		t.Fatal(err)
	}
	close(feedReady)
	config := configuration{Version: "1.9.0", Feed: server.URL + "/feed", PublicKey: key}
	verified, err := getRelease(ctx, client, config)
	if err != nil {
		t.Fatal(err)
	}
	item := verified.selectArtifact(config, "linux", "arm64")
	if item == nil || verified.selectArtifact(config, "linux", "amd64") != nil ||
		verified.selectArtifact(config, "windows", "arm64") != nil {
		t.Fatal("selected the wrong platform or architecture")
	}
	for _, installed := range []string{"1.10.0", "1.11.0"} {
		if verified.selectArtifact(configuration{Version: installed}, "linux", "arm64") != nil {
			t.Fatal("offered the installed version or a downgrade")
		}
	}
	if _, err := verifyManifest(feed, key, manifest.Expires); err == nil {
		t.Fatal("accepted an expired release")
	}
	envelope.Manifest = bytes.Replace(envelope.Manifest, []byte("1.10.0"), []byte("1.11.0"), 1)
	tampered, err := json.Marshal(envelope)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := verifyManifest(tampered, key, now); err == nil {
		t.Fatal("accepted modified release metadata")
	}

	dir := t.TempDir()
	archive := filepath.Join(dir, "verified.tar.gz")
	if err := download(ctx, client, *item, archive); err != nil {
		t.Fatal(err)
	}
	if err := unpackFiles(ctx, archive, filepath.Join(dir, "candidate"), make(archiveContents), item); err != nil {
		t.Fatal(err)
	}
	// A different valid gzip stream can replace the download between the
	// download and extraction steps. Changing only its header keeps its size.
	changed := bytes.Clone(packageData)
	changed[4] ^= 1
	for name, data := range map[string][]byte{
		"same-size": changed,
		"trailing":  append(bytes.Clone(packageData), 0),
	} {
		t.Run(name, func(t *testing.T) {
			if err := os.WriteFile(archive, data, 0o600); err != nil {
				t.Fatal(err)
			}
			if err := unpackFiles(ctx, archive, filepath.Join(dir, name), make(archiveContents), item); err == nil {
				t.Fatal("accepted changed release bytes after download")
			}
		})
	}
	for name, modify := range map[string]func(*artifact){
		"digest":   func(item *artifact) { item.SHA256 = fmt.Sprintf("%064x", 0) },
		"size":     func(item *artifact) { item.Size++ },
		"redirect": func(item *artifact) { item.URL = server.URL + "/redirect" },
	} {
		t.Run(name, func(t *testing.T) {
			invalid := *item
			modify(&invalid)
			if err := download(ctx, client, invalid, filepath.Join(dir, name)); err == nil {
				t.Fatal("accepted an invalid download")
			}
		})
	}
}

func TestArchiveRejectsEscapes(t *testing.T) {
	for name, entries := range map[string][]tar.Header{
		"traversal": {{Name: "../outside", Mode: 0o644, Size: 1}},
		"link":      {{Name: "link", Typeflag: tar.TypeSymlink, Linkname: "../outside"}},
		"collision": {
			{Name: "link", Typeflag: tar.TypeSymlink, Linkname: "real"},
			{Name: "link/file", Mode: 0o644, Size: 1},
			{Name: "real", Typeflag: tar.TypeDir, Mode: 0o755},
		},
	} {
		t.Run(name, func(t *testing.T) {
			dir := t.TempDir()
			archive := filepath.Join(dir, "update.tar.gz")
			if err := os.WriteFile(archive, tarball(t, entries), 0o600); err != nil {
				t.Fatal(err)
			}
			if err := unpack(context.Background(), archive, filepath.Join(dir, "candidate")); err == nil {
				t.Fatal("accepted an unsafe archive")
			}
		})
	}
}

func TestArchivePreservesInternalLinks(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Windows update archives use regular files and directories")
	}
	dir := t.TempDir()
	archive := filepath.Join(dir, "update.tar.gz")
	contents := tarball(t, []tar.Header{
		{Name: "Versions/A/Aven", Mode: 0o755, Size: 1},
		{Name: "Versions/Current", Typeflag: tar.TypeSymlink, Linkname: "A"},
		{Name: "Aven", Typeflag: tar.TypeSymlink, Linkname: "Versions/Current/Aven"},
	})
	if err := os.WriteFile(archive, contents, 0o600); err != nil {
		t.Fatal(err)
	}
	alias := filepath.Join(t.TempDir(), "alias")
	if err := os.Symlink(dir, alias); err != nil {
		t.Fatal(err)
	}
	destination := filepath.Join(alias, "candidate")
	if err := unpack(context.Background(), archive, destination); err != nil {
		t.Fatal(err)
	}
	if data, err := os.ReadFile(filepath.Join(destination, "Aven")); err != nil || string(data) != "x" {
		t.Fatalf("archive link did not resolve inside the candidate: %v", err)
	}
}

func TestReplacementRestoresOriginalOnFailure(t *testing.T) {
	for _, outcome := range []string{"success", "missing candidate", "launch failure"} {
		t.Run(outcome, func(t *testing.T) {
			dir := t.TempDir()
			root, next, previous := filepath.Join(dir, "root"), filepath.Join(dir, "candidate"), filepath.Join(dir, "previous")
			for _, installation := range []string{root, next} {
				if installation == next && outcome == "missing candidate" {
					continue
				}
				if err := os.Mkdir(installation, 0o700); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(filepath.Join(installation, "version"), []byte(installation), 0o600); err != nil {
					t.Fatal(err)
				}
			}
			preserve, err := replace(root, next, previous, func(string) error {
				if outcome == "launch failure" {
					return errors.New("launch failed")
				}
				return nil
			})
			if preserve || (err == nil) != (outcome == "success") {
				t.Fatalf("unexpected replacement result, preserve=%v, error=%v", preserve, err)
			}
			expected := root
			if outcome == "success" {
				expected = next
			}
			data, err := os.ReadFile(filepath.Join(root, "version"))
			if err != nil || string(data) != expected {
				t.Fatalf("wrong installation after replacement, %q, error=%v", data, err)
			}
		})
	}
}

func tarball(t *testing.T, headers []tar.Header) []byte {
	t.Helper()
	var data bytes.Buffer
	compressed := gzip.NewWriter(&data)
	archive := tar.NewWriter(compressed)
	for _, header := range headers {
		if err := archive.WriteHeader(&header); err != nil {
			t.Fatal(err)
		}
		if header.Size > 0 {
			if _, err := archive.Write([]byte("x")); err != nil {
				t.Fatal(err)
			}
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	if err := compressed.Close(); err != nil {
		t.Fatal(err)
	}
	return data.Bytes()
}
