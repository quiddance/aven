package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	maxManifest = 512 << 10
	maxDownload = 4 << 30
)

type configuration struct {
	Version   string `json:"version"`
	Feed      string `json:"feed"`
	PublicKey []byte `json:"publicKey"`
}

type release struct {
	Product   string     `json:"product"`
	Schema    int        `json:"schema"`
	Version   string     `json:"version"`
	Expires   time.Time  `json:"expires"`
	Notes     string     `json:"notes"`
	Artifacts []artifact `json:"artifacts"`
}

type artifact struct {
	OS     string `json:"os"`
	Arch   string `json:"arch"`
	URL    string `json:"url"`
	Size   int64  `json:"size"`
	SHA256 string `json:"sha256"`
}

type signedRelease struct {
	Manifest  []byte `json:"manifest"`
	Signature []byte `json:"signature"`
}

func version(value string) ([3]uint32, error) {
	var result [3]uint32
	parts := strings.Split(value, ".")
	if len(parts) != len(result) {
		return result, fmt.Errorf("invalid release version %q", value)
	}
	for i, part := range parts {
		n, err := strconv.ParseUint(part, 10, 32)
		if err != nil || strconv.FormatUint(n, 10) != part {
			return result, fmt.Errorf("invalid release version %q", value)
		}
		result[i] = uint32(n)
	}
	return result, nil
}

func newer(next, current [3]uint32) bool {
	for i := range next {
		if next[i] != current[i] {
			return next[i] > current[i]
		}
	}
	return false
}

func secureURL(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && u.Scheme == "https" && u.Hostname() != "" && u.User == nil && u.Fragment == ""
}

func configPath(root string) string {
	if runtime.GOOS == "darwin" {
		return filepath.Join(root, "Contents", "Resources", "AvenUpdate.json")
	}
	return filepath.Join(root, "AvenUpdate.json")
}

func readConfig(root string) (configuration, error) {
	var config configuration
	file, err := os.Open(configPath(root))
	if err != nil {
		return config, err
	}
	defer file.Close()
	data, err := readBounded(file, 8192)
	if err != nil {
		return config, err
	}
	if err := json.Unmarshal(data, &config); err != nil {
		return config, err
	}
	if _, err := version(config.Version); err != nil {
		return config, err
	}
	if !secureURL(config.Feed) || len(config.PublicKey) != ed25519.PublicKeySize {
		return config, errors.New("invalid update feed or signing key")
	}
	return config, nil
}

func parseManifest(data []byte, now time.Time) (release, error) {
	var manifest release
	if err := json.Unmarshal(data, &manifest); err != nil {
		return manifest, err
	}
	if manifest.Product != "Aven" || manifest.Schema != 1 {
		return manifest, errors.New("unsupported Aven update manifest")
	}
	if _, err := version(manifest.Version); err != nil {
		return manifest, err
	}
	if !manifest.Expires.After(now) || manifest.Expires.After(now.Add(31*24*time.Hour)) {
		return manifest, errors.New("update manifest has an invalid expiration")
	}
	if len(manifest.Notes) > 16_384 || len(manifest.Artifacts) == 0 || len(manifest.Artifacts) > 6 {
		return manifest, errors.New("invalid release notes or artifact list")
	}
	seen := make(map[[2]string]bool)
	for _, item := range manifest.Artifacts {
		target := [2]string{item.OS, item.Arch}
		hash, err := hex.DecodeString(item.SHA256)
		if (item.OS != "darwin" && item.OS != "linux" && item.OS != "windows") ||
			(item.Arch != "amd64" && item.Arch != "arm64") || seen[target] ||
			!secureURL(item.URL) || item.Size <= 0 || item.Size > maxDownload || err != nil || len(hash) != 32 {
			return manifest, errors.New("invalid or duplicate release artifact")
		}
		seen[target] = true
	}
	return manifest, nil
}

func verifyManifest(data, key []byte, now time.Time) (release, error) {
	var envelope signedRelease
	if err := json.Unmarshal(data, &envelope); err != nil {
		return release{}, err
	}
	if len(key) != ed25519.PublicKeySize || !ed25519.Verify(key, envelope.Manifest, envelope.Signature) {
		return release{}, errors.New("update manifest signature is invalid")
	}
	return parseManifest(envelope.Manifest, now)
}

func (manifest release) selectArtifact(config configuration, goos, arch string) *artifact {
	current, _ := version(config.Version)
	next, _ := version(manifest.Version)
	if !newer(next, current) {
		return nil
	}
	for _, item := range manifest.Artifacts {
		if item.OS == goos && item.Arch == arch {
			return &item
		}
	}
	return nil
}

func updateClient() *http.Client {
	return &http.Client{CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) >= 5 || !secureURL(req.URL.String()) {
			return errors.New("unsafe update redirect")
		}
		return nil
	}}
}

func fetch(ctx context.Context, client *http.Client, address string) (*http.Response, error) {
	if !secureURL(address) {
		return nil, errors.New("updates require HTTPS")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Aven Updater")
	response, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	if response.StatusCode != http.StatusOK {
		response.Body.Close()
		return nil, fmt.Errorf("update server returned HTTP %d", response.StatusCode)
	}
	return response, nil
}

func readBounded(reader io.Reader, limit int64) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(reader, limit+1))
	if int64(len(data)) > limit {
		return nil, errors.New("update metadata exceeds its size limit")
	}
	return data, err
}

func getRelease(ctx context.Context, client *http.Client, config configuration) (release, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	response, err := fetch(ctx, client, config.Feed)
	if err != nil {
		return release{}, err
	}
	defer response.Body.Close()
	data, err := readBounded(response.Body, maxManifest)
	if err != nil {
		return release{}, err
	}
	return verifyManifest(data, config.PublicKey, time.Now())
}

func sameTrust(a, b configuration) bool {
	return a.Feed == b.Feed && bytes.Equal(a.PublicKey, b.PublicKey)
}
