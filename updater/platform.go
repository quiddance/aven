package main

import (
	"context"
	"errors"
	"fmt"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

func executable(root string) string {
	switch runtime.GOOS {
	case "darwin":
		return filepath.Join(root, "Contents", "MacOS", "Aven")
	case "windows":
		return filepath.Join(root, "Aven.exe")
	default:
		return filepath.Join(root, "aven")
	}
}

func helperPath(root string) string {
	switch runtime.GOOS {
	case "darwin":
		return filepath.Join(root, "Contents", "Helpers", "aven-updater")
	case "windows":
		return filepath.Join(root, "aven-updater.exe")
	default:
		return filepath.Join(root, "aven-updater")
	}
}

func verifyPlatform(ctx context.Context, current, candidate string) error {
	if runtime.GOOS != "darwin" {
		// The release signature authenticates the entire portable installation on these platforms.
		return nil
	}
	data, err := exec.CommandContext(ctx, "/usr/bin/codesign", "-d", "-r-", current).CombinedOutput()
	if err != nil {
		return fmt.Errorf("reading the installed app signature: %w", err)
	}
	for _, line := range strings.Split(string(data), "\n") {
		requirement, ok := strings.CutPrefix(line, "designated => ")
		if !ok || strings.Contains(requirement, "cdhash") {
			continue
		}
		if output, err := exec.CommandContext(ctx, "/usr/bin/codesign", "--verify", "--deep", "--strict",
			"-R", "="+requirement, candidate).CombinedOutput(); err != nil {
			return fmt.Errorf("update does not match Aven’s installed code signature: %w: %s", err, strings.TrimSpace(string(output)))
		}
		// The replacement must pass the Mac's execution policy before it is offered.
		if err := exec.CommandContext(ctx, "/usr/sbin/spctl", "--assess", "--type", "execute", candidate).Run(); err != nil {
			return fmt.Errorf("Gatekeeper rejected the staged update: %w", err)
		}
		return nil
	}
	return errors.New("Aven needs a stable code signing identity to install updates")
}

func relaunch(root string) error {
	if runtime.GOOS == "darwin" {
		return exec.Command("/usr/bin/open", "-n", root).Run()
	}
	// Resolve only a fixed application name inside the verified installation.
	// An explicit relative path bypasses PATH lookup. Preserve the full argv[0].
	if !filepath.IsAbs(root) {
		return errors.New("relaunch requires an absolute installation directory")
	}
	target := executable(root)
	if err := requireExecutable(target); err != nil {
		return err
	}
	var command *exec.Cmd
	if runtime.GOOS == "windows" {
		command = exec.Command(".\\Aven.exe")
	} else {
		command = exec.Command("./aven")
	}
	command.Dir = root
	command.Args[0] = target
	if err := command.Start(); err != nil {
		return err
	}
	_ = command.Process.Release()
	return nil
}
