"""Drive the Ubuntu Workspace test from the Parallels host."""

import argparse
import json
import shlex
import subprocess
import time
from pathlib import Path

SCAN_CODES = {
    **dict(zip("1234567890", range(2, 12), strict=True)),
    **dict(zip("qwertyuiop", range(16, 26), strict=True)),
    **dict(zip("asdfghjkl", range(30, 39), strict=True)),
    **dict(zip("zxcvbnm", range(44, 51), strict=True)),
    " ": 57,
    ".": 52,
    "/": 53,
    "-": 12,
    ":": 39,
    "#": 4,
    "=": 13,
    "`": 41,
    ",": 51,
}
NAMED_KEYS = {"Return": 28, "Escape": 1, "Tab": 15, "Space": 57, "Up": 72, "Down": 80, "F4": 62, "F10": 68}
MODIFIERS = {"ctrl": 29, "shift": 42, "alt": 56}


def send(vm, code, event=None):
    command = ["prlctl", "send-key-event", vm, "--scancode", str(code)]
    if event:
        command.extend(["--event", event])
    subprocess.run(command, check=True, stdout=subprocess.DEVNULL)


def modified_key(vm, modifier, code):
    chord(vm, [modifier], code)


def chord(vm, modifiers, code):
    pressed = []
    try:
        for modifier in modifiers:
            send(vm, modifier, "press")
            pressed.append(modifier)
        send(vm, code)
    finally:
        for modifier in reversed(pressed):
            send(vm, modifier, "release")


def replace_text(vm, value, running):
    modified_key(vm, 29, SCAN_CODES["a"])
    send(vm, 14)
    for character in value:
        if not running():
            return
        code = SCAN_CODES[character.lower()]
        if character.isupper() or character in ":#":
            modified_key(vm, 42, code)
        else:
            send(vm, code)
        time.sleep(0.075)


def deliver(vm, action, value, output, running, guest_pointer, held):
    if action == "edit":
        replace_text(vm, value, running)
    elif action == "key":
        send(vm, (NAMED_KEYS | SCAN_CODES)[value])
    elif action == "shortcut":
        modifiers, key = value
        chord(vm, [MODIFIERS[modifier] for modifier in modifiers], (SCAN_CODES | NAMED_KEYS)[key])
    elif action == "hold":
        modifier, pressed = value
        code = MODIFIERS[modifier]
        if pressed:
            send(vm, code, "press")
            held.add(code)
        else:
            send(vm, code, "release")
            held.discard(code)
    elif action == "click" and guest_pointer:
        x, y, shift = value
        if not all(isinstance(coord, int) and 0 <= coord <= 4096 for coord in (x, y)):
            raise RuntimeError(f"Invalid guest pointer location {(x, y)}")
        shift = shift and MODIFIERS["shift"] not in held
        if shift:
            send(vm, 42, "press")
        try:
            command = shlex.join([guest_pointer, str(x), str(y)])
            subprocess.run(["prlctl", "exec", vm, "/bin/bash", "-c", shlex.quote(command)], check=True, timeout=6)
        finally:
            if shift:
                send(vm, 42, "release")
    elif action == "capture" and value in {
        "browser-empty-dark",
        "browser-empty-light",
        "media-empty-dark",
        "media-empty-light",
        "media-no-matches",
        "spaces-manager-board",
        "spaces-manager-menu",
        "spaces-manager-light",
        "spaces-manager-dark",
        "spaces-manager-locked",
        "empty",
        "workspace",
        "command",
        "unload",
        "unload-visible",
        "unload-background",
        "unload-retry-1",
        "unload-retry-2",
        "space-appearance",
        "space-editor",
        "space-identity-left",
        "space-identity-right-custom",
        "space-identity-footer",
        "space-gradient-draft-dark",
        "space-gradient-draft-light",
        "profile-storage",
        "find-results",
        "find-cleared",
        "downloads-complete",
        "downloads-paused",
        "downloads-cancelled",
        "command-submit-timeout",
        "split-side-by-side",
        "split-stacked",
        "split-light",
        "split-command-light",
        "split-command-dark",
        "split-command-preview",
        "split-command-grid",
        "quick-view-open",
        "quick-view-veto",
        "quick-view-pointer-diagnostic",
        "quick-promotion-before",
        "quick-promotion-adopted",
        "quick-promotion-state",
        "recent-tabs",
        "recent-tabs-unload",
        "recent-tabs-page",
        "recent-tabs-outside",
        "settings-general",
        "settings-links",
        "settings-return",
        "regular-window-command",
        "regular-window-draft",
        "regular-window-primary-hidden",
        "regular-window-rehost-diagnostic",
        "archive-list",
        "archive-return",
        "reopen-last-blocked",
        "private-empty",
        "private-page",
        "private-beforeunload",
        "private-reopened",
        "website-profiles-empty",
        "website-profiles-rules",
        "website-profiles-error",
        "website-profiles-focus",
        "website-profile-route-blocked",
        "website-profile-route-allowed",
        "title-bar-menu",
        "title-bar-hidden",
        "title-bar-right",
        "page-actions-zoom",
        "page-actions-outside",
        "glance-blank",
        "glance-maximized",
        "glance-live",
        "glance-unload",
    }:
        time.sleep(0.4)
        subprocess.run(["prlctl", "capture", vm, "--file", str(output / f"{value}.png")], check=True)
    else:
        raise RuntimeError(f"Unrecognized test action {action!r}")


def run(vm, guest_test, executable, guest_output, output, guest_pointer=None):
    environment = {
        "XDG_RUNTIME_DIR": "/run/user/1000",
        "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus",
        "WAYLAND_DISPLAY": "wayland-0",
    }
    command = shlex.join(
        ["env", *(f"{key}={value}" for key, value in environment.items()), guest_test, executable, guest_output]
    )
    guest_command = ["prlctl", "exec", vm, "/usr/bin/sudo", "-u", "parallels", "/bin/bash", "-c"]
    read_command = guest_command[:-2] + ["/bin/cat"]
    subprocess.run([*guest_command, shlex.quote(shlex.join(["mkdir", "-m", "700", guest_output]))], check=True)
    sequence = 0
    error = None
    held = set()
    with subprocess.Popen([*guest_command, shlex.quote(command)]) as guest:
        try:
            while guest.poll() is None:
                message = subprocess.run(
                    [*read_command, f"{guest_output}/input.json"],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=5,
                )
                if message.returncode or not message.stdout.strip():
                    time.sleep(0.2)
                    continue
                event, action, value = json.loads(message.stdout)
                if int(event) == sequence:
                    time.sleep(0.2)
                    continue
                if guest.poll() is not None:
                    break
                if int(event) != sequence + 1:
                    raise RuntimeError(f"Expected input event {sequence + 1}. Received {event!r}.")
                deliver(vm, action, value, output, lambda: guest.poll() is None, guest_pointer, held)
                if guest.poll() is not None:
                    break
                ack = shlex.join(["printf", "%s", event]) + " > " + shlex.quote(f"{guest_output}/input-ack")
                for _ in range(3):
                    status = subprocess.run(
                        [*guest_command, shlex.quote(ack)], check=False, capture_output=True, timeout=4
                    )
                    if status.returncode == 0 or guest.poll() is not None:
                        break
                else:
                    status.check_returncode()
                sequence += 1
        except (OSError, ValueError, subprocess.SubprocessError, RuntimeError) as failure:
            error = failure
        finally:
            for code in held:
                try:
                    send(vm, code, "release")
                except (OSError, subprocess.SubprocessError) as failure:
                    if error is None:
                        error = failure
    for name in ("result.json", "browser.log"):
        for _ in range(3):
            collected = subprocess.run(
                [*read_command, f"{guest_output}/{name}"],
                capture_output=True,
                check=False,
                timeout=10,
            )
            if collected.returncode != 255:
                break
        (output / name).write_bytes(collected.stdout)
        if not guest.returncode and error is None:
            collected.check_returncode()
    if error is not None:
        raise error
    if guest.returncode:
        raise subprocess.CalledProcessError(guest.returncode, guest.args)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm")
    parser.add_argument("guest_test", help="Absolute path to executable test script in Ubuntu")
    parser.add_argument("executable", help="Absolute path to the Swift-linked browser in Ubuntu")
    parser.add_argument("guest_output", help="Absolute result directory in Ubuntu")
    parser.add_argument("output", type=Path, help="Local evidence directory")
    parser.add_argument("--guest-pointer", help="Guest path to the disposable absolute-position mouse helper")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    run(args.vm, args.guest_test, args.executable, args.guest_output, args.output, args.guest_pointer)


if __name__ == "__main__":
    main()
