package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"time"
)

func installerApp(root string) string {
	return filepath.Join(root, "Contents", "Helpers", "Aven Installer.app")
}

// Run the signed background installer under Launch Services. The browser keeps
// the same single-use approval pipe. Closing it without approval cancels staging.
func startInstaller(ctx context.Context, root string, args []string) error {
	self, err := os.Executable()
	if err != nil || self != helperPath(root) {
		return errors.New("launch the updater from the installed application")
	}
	app := installerApp(root)
	if err := requireExecutable(filepath.Join(app, "Contents", "MacOS", "aven-updater")); err != nil {
		return err
	}
	// Use a short path for sockaddr_un even when TMPDIR is deeply nested.
	dir, err := os.MkdirTemp("/private/tmp", "aven-")
	if err != nil {
		return err
	}
	defer os.Remove(dir)
	address := filepath.Join(dir, "approval")
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: address, Net: "unix"})
	if err != nil {
		return err
	}
	defer listener.Close()
	launch, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	deadline, _ := launch.Deadline()
	if err := listener.SetDeadline(deadline); err != nil {
		return err
	}
	if err := exec.CommandContext(launch, "/usr/bin/open", "-n", "-g", app, "--args", "installer", address).Run(); err != nil {
		return fmt.Errorf("starting Aven Installer: %w", err)
	}
	conn, err := listener.AcceptUnix()
	if err != nil {
		return err
	}
	defer conn.Close()
	listener.Close()
	if err := json.NewEncoder(conn).Encode(args); err != nil {
		return err
	}
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	return relayApproval(conn, os.Stdin, os.Stdout)
}

func relayApproval(conn *net.UnixConn, input io.Reader, output io.Writer) error {
	go func() {
		_, _ = io.Copy(conn, io.LimitReader(input, 64))
		_ = conn.CloseWrite()
	}()
	_, err := io.Copy(output, conn)
	return err
}

func serveInstaller(ctx context.Context, address string) error {
	if runtime.GOOS != "darwin" || filepath.Base(address) != "approval" || filepath.Dir(filepath.Dir(address)) != "/private/tmp" {
		return errors.New("invalid installer request")
	}
	channel, err := net.DialTimeout("unix", address, 10*time.Second)
	if err != nil {
		return err
	}
	defer channel.Close()
	var args []string
	if err := channel.SetReadDeadline(time.Now().Add(10 * time.Second)); err != nil {
		return err
	}
	if err := json.NewDecoder(io.LimitReader(channel, 16384)).Decode(&args); err != nil {
		return err
	}
	if err := channel.SetReadDeadline(time.Time{}); err != nil {
		return err
	}
	if err := runUpdate(ctx, "prepare", args, channel); err != nil {
		return json.NewEncoder(channel).Encode(updateEvent{Type: "error", Message: updateErrorMessage(err)})
	}
	return nil
}
