package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"syscall"
	"time"
)

func main() {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	if err := run(ctx, os.Args[1:]); err != nil {
		_ = json.NewEncoder(os.Stdout).Encode(updateEvent{Type: "error", Message: updateErrorMessage(err)})
		os.Exit(1)
	}
}

// Network errors can include the full feed or download URL, including its query.
// The helper's JSON message is shown directly in the browser.
func updateErrorMessage(err error) string {
	var requestError *url.Error
	if errors.As(err, &requestError) {
		return "Could not reach the update server. Try again later."
	}
	return err.Error()
}

func run(ctx context.Context, args []string) error {
	if len(args) == 0 {
		return errors.New("expected check, prepare, keygen, or sign")
	}
	switch args[0] {
	case "keygen":
		if len(args) != 2 {
			return errors.New("usage: aven-updater keygen PRIVATE_KEY_PATH")
		}
		return generateKey(args[1])
	case "sign":
		if len(args) != 3 {
			return errors.New("usage: aven-updater sign PRIVATE_KEY_PATH MANIFEST_PATH")
		}
		return signManifest(args[1], args[2])
	case "installer":
		if len(args) != 2 {
			return errors.New("expected installer channel")
		}
		return serveInstaller(ctx, args[1])
	case "check", "prepare":
		return runUpdate(ctx, args[0], args[1:], nil)
	default:
		return errors.New("unknown updater command")
	}
}

func macFailureReceipt(home, feed string) string {
	product := "Aven"
	if feed == "https://aven.space/updates/nightly/darwin/arm64.json" {
		product = "Aven Nightly"
	}
	return filepath.Join(home, "Library", "Application Support", product, "Updates", "LastFailure.json")
}

func runUpdate(ctx context.Context, command string, args []string, channel net.Conn) error {
	flags := flag.NewFlagSet(command, flag.ContinueOnError)
	directory := flags.String("root", "", "absolute path to Aven’s installation")
	expected := flags.String("version", "", "release version accepted by the user")
	pid := flags.Int("pid", 0, "browser process to wait for")
	result := flags.String("result", "", "optional failure result path for the relaunched browser")
	if err := flags.Parse(args); err != nil {
		return err
	}
	if flags.NArg() != 0 {
		return errors.New("unexpected updater arguments")
	}
	root, err := installation(*directory)
	if err != nil {
		return err
	}
	config, err := readConfig(root)
	if err != nil {
		return err
	}
	if command == "prepare" {
		if runtime.GOOS == "darwin" {
			if channel == nil {
				return startInstaller(ctx, root, args)
			}
			exe, err := os.Executable()
			if err != nil {
				return err
			}
			home, err := os.UserHomeDir()
			if err != nil || (*result != "" && *result != macFailureReceipt(home, config.Feed)) {
				return errors.New("unexpected installation receipt location")
			}
			if exe != filepath.Join(installerApp(root), "Contents", "MacOS", "aven-updater") {
				return errors.New("wrong installer location")
			}
			return prepare(ctx, updateClient(), root, config, *expected, *pid, channel, channel, *result)
		}
		return prepare(ctx, updateClient(), root, config, *expected, *pid, os.Stdin, os.Stdout, *result)
	}
	manifest, err := getRelease(ctx, updateClient(), config)
	if err != nil {
		return err
	}
	event := updateEvent{Type: "current"}
	if item := manifest.selectArtifact(config, runtime.GOOS, runtime.GOARCH); item != nil {
		event = updateEvent{Type: "available", Version: manifest.Version, Notes: manifest.Notes, Size: item.Size}
	}
	return json.NewEncoder(os.Stdout).Encode(event)
}

func generateKey(destination string) error {
	public, private, err := ed25519.GenerateKey(nil)
	if err != nil {
		return err
	}
	file, err := os.OpenFile(destination, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	_, writeErr := file.Write(private.Seed())
	if err := errors.Join(writeErr, file.Close()); err != nil {
		return err
	}
	_, err = fmt.Fprintln(os.Stdout, base64.StdEncoding.EncodeToString(public))
	return err
}

func signManifest(keyPath, manifestPath string) error {
	key, err := os.Open(keyPath)
	if err != nil {
		return err
	}
	defer key.Close()
	seed, err := readBounded(key, ed25519.SeedSize)
	if err != nil || len(seed) != ed25519.SeedSize {
		return errors.New("invalid Ed25519 release signing key")
	}
	file, err := os.Open(manifestPath)
	if err != nil {
		return err
	}
	defer file.Close()
	manifest, err := readBounded(file, maxManifest/2)
	if err != nil {
		return err
	}
	if _, err := parseManifest(manifest, time.Now()); err != nil {
		return err
	}
	return json.NewEncoder(os.Stdout).Encode(signedRelease{
		Manifest: manifest, Signature: ed25519.Sign(ed25519.NewKeyFromSeed(seed), manifest),
	})
}
