#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
if [ -d .git ] || [ -f .git ]; then
    if [ -z "${AVEN_BUILD_SCRATCH:-}" ] && [ "${GITHUB_ACTIONS:-}" != true ]; then
        exec "${PYTHON:-python3.14}" tools/build_sessions.py test --suite folio-host
    fi
    if [ -n "${AVEN_BUILD_SCRATCH:-}" ]; then
        "${PYTHON:-python3.14}" -c 'import sys; sys.path.insert(0, "tools"); import build_sessions as s; s.current(s.ROOT)'
    fi
fi
eidos="$(cd "${AVEN_FOLIO_SDK:-..}/eidos" && pwd -P)"
out="${AVEN_FOLIO_SDK:-$PWD/.local}/folio-eidos"
export CARGO_TARGET_DIR="$out/target"
if [ -n "${AVEN_BUILD_SCRATCH:-}" ]; then
    export CARGO_TARGET_DIR="$AVEN_BUILD_SCRATCH/cargo"
    work=$(mktemp -d "$AVEN_BUILD_SCRATCH/stage/macos.XXXXXXXX")
    if [ -n "${AVEN_FOLIO_SDK:-}" ]; then
        ln -s "$eidos" "$AVEN_BUILD_SCRATCH/stage/eidos"
    fi
else
    mkdir -p "$out"
    work=$(mktemp -d "${AVEN_FOLIO_SDK:-$out}/macos.XXXXXXXX")
    trap 'rm -rf "$work"' EXIT
fi
project="$work/project"
toolbar="$PWD/tools/folio-eidos"
if [ -n "${AVEN_FOLIO_SDK:-}" ]; then
    # Keep the checked-in Cargo path to ../../../eidos without touching sibling checkouts.
    toolbar="$work/tools/folio-eidos"
    mkdir -p "$toolbar"
    cp -R tools/folio-eidos/Cargo.toml tools/folio-eidos/Cargo.lock tools/folio-eidos/src "$toolbar/"
fi
mkdir -p "$project"
cargo run --locked --manifest-path "$eidos/Cargo.toml" -p eidos-cli -- build "$toolbar" --target macos --out "$project"
python3 "$eidos/scripts/build.py" macos "$project"
cmp tools/folio-eidos/Cargo.lock "$toolbar/Cargo.lock"
mkdir -p "$out/host"
for file in EidosHost.swiftmodule eidos_ui.h module.modulemap libEidosHost.a; do
    cp "$project/build/$file" "$out/host/$file.next"
    mv "$out/host/$file.next" "$out/host/$file"
done
# Advertise the two factories only after all four host files are installed.
touch "$out/host/lorica-v1"
