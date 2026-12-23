#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
CARGO_TARGET_DIR="$PWD/.local/folio-eidos/target" cargo test --locked --manifest-path tools/folio-eidos/Cargo.toml
"${PYTHON:-python3.14}" -c 'import sys; sys.path.insert(0, "tools"); import engine; engine.build_canvas()'
canvas="${AVEN_CANVAS_PATH:-$PWD/../aven-canvas}"
gpu="$(dirname "$canvas")/eidos/crates/eidos-canvas"
cargo test --locked --manifest-path "$gpu/Cargo.toml" --target-dir "$canvas/target" -- --include-ignored
cargo test --locked --manifest-path "$canvas/native/Cargo.toml" --target-dir "$canvas/target" -- --include-ignored --skip check_viewer_fixture --test-threads=1
swift test --package-path "$gpu/apple" --scratch-path .local/host-tests
swift test --scratch-path .local/swift-build --filter Folio
