#!/bin/bash
# Run on the macOS host with the Ubuntu prototype window active at chromium.org.
set -euo pipefail

vm=${AVEN_LINUX_VM:-Ubuntu 26.04 ARM64}
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
out=${1:-"$repo/.local/linux-e2e/$(date -u +%Y%m%d-%H%M%S)"}
mkdir -p "$out"

send() { prlctl send-key-event "$vm" --scancode "$@" >/dev/null; }
ctrl() {
    send 29 --event press
    send "$1"
    send 29 --event release
}
swap_side() {
    send 29 --event press
    send 42 --event press
    send 31
    send 42 --event release
    send 29 --event release
}
capture() { prlctl capture "$vm" --file "$out/$1.png"; }

sleep 1
capture 01-sidebar
ctrl 38
sleep 0.3
capture 02-command
send 1
ctrl 31
capture 03-sidebar-hidden
ctrl 31
swap_side
capture 04-sidebar-right
swap_side

ctrl 20
for code in 18 45 30 50 25 38 18 52 46 24 50 28; do
    send "$code"
done
sleep 2
capture 05-two-tabs
ctrl 17
capture 06-closed-tab

printf 'Inspect the captures in %s\n' "$out"
