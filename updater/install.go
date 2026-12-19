package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

type updateEvent struct {
	Type    string `json:"type"`
	Version string `json:"version,omitempty"`
	Notes   string `json:"notes"`
	Size    int64  `json:"size,omitempty"`
	Expires int64  `json:"expiresAt,omitempty"`
	Message string `json:"message,omitempty"`
}

func prepare(ctx context.Context, client *http.Client, root string, config configuration, expected string, pid int,
	input io.Reader, output io.Writer, resultPath string) error {
	if pid <= 0 || expected == "" {
		return errors.New("preparing an update requires the browser process and the selected version")
	}
	if runtime.GOOS == "windows" {
		self, err := os.Executable()
		if err != nil {
			return err
		}
		relative, err := filepath.Rel(root, self)
		if err != nil || filepath.IsLocal(relative) {
			return errors.New("run the Windows updater from a private directory outside the installation")
		}
	}
	installed, err := os.Stat(root)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	approved := make(chan bool, 1)
	go func() {
		scanner := bufio.NewScanner(io.LimitReader(input, 64))
		commit := scanner.Scan() && scanner.Text() == "install"
		approved <- commit
		if !commit {
			cancel()
		}
	}()
	staging, err := os.MkdirTemp(filepath.Dir(root), ".aven-update-")
	if err != nil {
		return fmt.Errorf("Aven’s installation directory must be writable: %w", err)
	}
	preserve := false
	defer func() {
		if !preserve {
			_ = os.RemoveAll(staging)
		}
	}()
	manifest, err := getRelease(ctx, client, config)
	if err != nil {
		return err
	}
	item := manifest.selectArtifact(config, runtime.GOOS, runtime.GOARCH)
	if item == nil || manifest.Version != expected {
		return errors.New("the offered update changed; check for updates again")
	}
	transfer, finishTransfer := context.WithTimeout(ctx, 20*time.Minute)
	defer finishTransfer()
	archive := filepath.Join(staging, "update.tar.gz")
	if err := download(transfer, client, *item, archive); err != nil {
		return err
	}
	next := filepath.Join(staging, "candidate")
	if runtime.GOOS == "darwin" {
		next += ".app"
	}
	if err := os.Mkdir(next, 0o755); err != nil {
		return err
	}
	if err := unpack(transfer, archive, next); err != nil {
		return err
	}
	if err := os.Remove(archive); err != nil {
		return err
	}
	nextConfig, err := readConfig(next)
	if err != nil || nextConfig.Version != manifest.Version || !sameTrust(nextConfig, config) {
		return errors.New("the downloaded installation does not match the signed release and update configuration")
	}
	if err := requireExecutable(executable(next)); err != nil {
		return err
	}
	if err := requireExecutable(helperPath(next)); err != nil {
		return err
	}
	if runtime.GOOS == "darwin" {
		if err := requireExecutable(filepath.Join(installerApp(next), "Contents", "MacOS", "aven-updater")); err != nil {
			return fmt.Errorf("the release is missing its background installer: %w", err)
		}
	}
	if err := verifyPlatform(transfer, root, next); err != nil {
		return err
	}
	finishTransfer()
	if err := json.NewEncoder(output).Encode(updateEvent{
		Type: "ready", Version: manifest.Version, Notes: manifest.Notes, Expires: manifest.Expires.Unix(),
	}); err != nil {
		return err
	}
	select {
	case commit := <-approved:
		if !commit {
			return nil
		}
	case <-ctx.Done():
		return ctx.Err()
	}
	wait, finishWait := context.WithTimeout(ctx, 45*time.Second)
	defer finishWait()
	if err := waitForExit(wait, pid); err != nil {
		return fmt.Errorf("Aven did not exit before installation: %w", err)
	}
	preserve, err = install(root, staging, next, installed, config, manifest.Expires)
	if err != nil {
		message := err.Error()
		if preserve {
			message += " Previous installation: " + filepath.Join(staging, "previous")
		}
		resultErr := writeFailure(resultPath, message)
		// Relaunch the original installation only if it still occupies the path.
		if current, statErr := os.Stat(root); statErr == nil && os.SameFile(current, installed) {
			return errors.Join(err, resultErr, relaunch(root))
		}
		return errors.Join(err, resultErr)
	}
	return nil
}

func requireExecutable(path string) error {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || (runtime.GOOS != "windows" && info.Mode().Perm()&0o111 == 0) {
		return fmt.Errorf("%s is missing or is not a regular executable file", filepath.Base(path))
	}
	return nil
}

func install(root, staging, next string, installed os.FileInfo, config configuration, expires time.Time) (bool, error) {
	lock := filepath.Join(filepath.Dir(root), "."+filepath.Base(root)+".update-lock")
	if err := os.Mkdir(lock, 0o700); err != nil {
		return false, fmt.Errorf("could not lock the installation for replacement: %w", err)
	}
	defer os.Remove(lock)
	current, err := os.Lstat(root)
	if err != nil || !os.SameFile(current, installed) {
		return false, errors.New("the installation changed while the update was being prepared")
	}
	actual, err := readConfig(root)
	if err != nil || actual.Version != config.Version || !sameTrust(actual, config) || !expires.After(time.Now()) {
		return false, errors.New("the staged release or installed update configuration is no longer current")
	}
	return replace(root, next, filepath.Join(staging, "previous"), relaunch)
}

func replace(root, next, previous string, launch func(string) error) (bool, error) {
	if err := os.Rename(root, previous); err != nil {
		return false, fmt.Errorf("preserving the current installation: %w", err)
	}
	if err := os.Rename(next, root); err != nil {
		restoreErr := os.Rename(previous, root)
		return restoreErr != nil, errors.Join(fmt.Errorf("installing the update: %w", err), restoreErr)
	}
	if err := launch(root); err != nil {
		if moveErr := os.Rename(root, next); moveErr != nil {
			return true, errors.Join(err, moveErr)
		}
		restoreErr := os.Rename(previous, root)
		return restoreErr != nil, errors.Join(fmt.Errorf("relaunching Aven: %w", err), restoreErr)
	}
	return false, nil
}

func writeFailure(destination, message string) error {
	if destination == "" {
		return nil
	}
	parent := filepath.Dir(destination)
	if err := os.MkdirAll(parent, 0o700); err != nil {
		return err
	}
	file, err := os.CreateTemp(parent, ".update-result-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	encodeErr := json.NewEncoder(file).Encode(updateEvent{Type: "error", Message: message})
	if err := errors.Join(encodeErr, file.Close()); err != nil {
		return err
	}
	return os.Rename(file.Name(), destination)
}

func installation(path string) (string, error) {
	if !filepath.IsAbs(path) {
		return "", errors.New("provide an absolute installation path")
	}
	root, err := filepath.EvalSymlinks(path)
	if err != nil {
		return "", err
	}
	if filepath.Dir(root) == root || (runtime.GOOS == "darwin" && !strings.HasSuffix(root, ".app")) {
		return "", errors.New("provide Aven’s self-contained installation directory")
	}
	return root, requireExecutable(executable(root))
}
