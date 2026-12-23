#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
eidos="$(cd ../eidos && pwd -P)"
out="$PWD/.local/folio-eidos"
export CARGO_TARGET_DIR="$out/target"
mkdir -p "$out"
project=$(mktemp -d "$out/macos.XXXXXXXX")
trap 'rm -rf "$project"' EXIT
cargo run --locked --manifest-path "$eidos/Cargo.toml" -p eidos-cli -- build "$PWD/tools/folio-eidos" --target macos --out "$project"
python3 "$eidos/scripts/build.py" macos "$project"
mkdir -p "$out/host"
for file in EidosHost.swiftmodule eidos_ui.h module.modulemap libEidosHost.a; do
    cp "$project/build/$file" "$out/host/$file.next"
    mv "$out/host/$file.next" "$out/host/$file"
done
