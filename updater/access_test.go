package main

import (
	"archive/tar"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

func TestUpdateContentSnapshot(t *testing.T) {
	dir := t.TempDir()
	archive := filepath.Join(dir, "archive")
	headers := []tar.Header{{Name: "locales/en-US.pak", Size: 1}, {Name: "empty.pak"}, {Name: "Aven.exe", Size: 1}}
	data := tarball(t, headers)
	if err := os.WriteFile(archive, data, 0o600); err != nil {
		t.Fatal(err)
	}
	item := &artifact{Size: int64(len(data)), SHA256: fmt.Sprintf("%x", sha256.Sum256(data))}
	files := make(archiveContents)
	if err := unpackFiles(t.Context(), archive, filepath.Join(dir, "candidate"), files, item); err != nil {
		t.Fatal(err)
	}
	for name, contents := range map[string]string{"locales/en-US.pak": "x", "empty.pak": "", "Aven.exe": "x"} {
		if files[filepath.FromSlash(name)] != sha256.Sum256([]byte(contents)) {
			t.Fatalf("missing archive digest for %q", name)
		}
	}
}

func TestWindowsUpdateRejectsBrowserData(t *testing.T) {
	for _, name := range []string{"User Data/Local State", "folder/PROFILE abc/data", "nested/Cookies-journal", "Workspace.json"} {
		if windowsArchivePath(name) {
			t.Fatalf("permitted user data in app-code directory: %q", name)
		}
	}
	for _, name := range []string{"chrome.dll", "locales/en-US.pak", "Custos/licenses/SQLite.txt"} {
		if !windowsArchivePath(name) {
			t.Fatalf("rejected app code: %q", name)
		}
	}
}

func TestUpdateAccessFailureKeepsOriginal(t *testing.T) {
	for _, phase := range []string{"before rename", "after rename", "installation changed"} {
		t.Run(phase, func(t *testing.T) {
			dir := t.TempDir()
			root := filepath.Join(dir, "Aven.app")
			stage := filepath.Join(dir, "stage")
			next := filepath.Join(stage, "candidate")
			config := configuration{Version: "1.0.0", Feed: "https://example.test/feed", PublicKey: make([]byte, 32)}
			bytes, err := json.Marshal(config)
			if err != nil {
				t.Fatal(err)
			}
			create := func(path string) {
				t.Helper()
				if err := os.MkdirAll(filepath.Dir(configPath(path)), 0o700); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(configPath(path), bytes, 0o600); err != nil {
					t.Fatal(err)
				}
			}
			create(root)
			create(next)
			original, err := installationIdentity(root)
			if err != nil {
				t.Fatal(err)
			}
			wantRoot := original
			if phase == "installation changed" {
				if err := os.Rename(root, filepath.Join(dir, "moved")); err != nil {
					t.Fatal(err)
				}
				create(root)
				wantRoot, err = installationIdentity(root)
				if err != nil {
					t.Fatal(err)
				}
			}
			refused := errors.New("access check failed")
			var checks []string
			verify := func(path string) error {
				checks = append(checks, path)
				if phase == "before rename" || path == root {
					return refused
				}
				return nil
			}
			preserve, err := install(root, stage, next, original, config, time.Now().Add(time.Hour), verify)
			if preserve || err == nil || errors.Is(err, refused) != (phase != "installation changed") {
				t.Fatalf("unexpected result: preserve=%v, error=%v", preserve, err)
			}
			expected := []string{next}
			if phase == "after rename" {
				expected = append(expected, root)
			}
			if !slices.Equal(checks, expected) {
				t.Fatalf("checked %q, expected %q", checks, expected)
			}
			if current, err := os.Stat(root); err != nil || !os.SameFile(current, wantRoot) {
				t.Fatalf("wrong installation left in place: %v", err)
			}
			if _, err := os.Stat(filepath.Join(stage, "previous")); !os.IsNotExist(err) {
				t.Fatal("rollback did not finish")
			}
			receipt := filepath.Join(dir, "support", "failure.json")
			if err := writeFailure(receipt, err.Error()); err != nil {
				t.Fatal(err)
			}
			var event updateEvent
			data, readErr := os.ReadFile(receipt)
			if readErr != nil || json.Unmarshal(data, &event) != nil || event.Type != "error" || event.Message != err.Error() {
				t.Fatalf("wrong failure result: %q, error=%v", data, readErr)
			}
		})
	}
}

func TestRecoveryCopySurvivesBlockedRollback(t *testing.T) {
	dir := t.TempDir()
	root, next, previous := filepath.Join(dir, "app"), filepath.Join(dir, "candidate"), filepath.Join(dir, "previous")
	for _, path := range []string{root, next} {
		if err := os.Mkdir(path, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	original, err := installationIdentity(root)
	if err != nil {
		t.Fatal(err)
	}
	preserve, err := replace(root, next, previous, func(string) error {
		if err := os.WriteFile(next, []byte("occupied"), 0o600); err != nil {
			t.Fatal(err)
		}
		return errors.New("failed final verification")
	})
	if !preserve || err == nil {
		t.Errorf("blocked rollback must preserve the recovery directory, got preserve=%v, err=%v", preserve, err)
	}
	if data, readErr := os.ReadFile(next); readErr != nil || string(data) != "occupied" {
		t.Errorf("rollback overwrote the occupied path: %q, %v", data, readErr)
	}
	if backup, err := os.Stat(previous); err != nil || !os.SameFile(original, backup) {
		t.Fatalf("previous installation was lost: %v", err)
	}
}
