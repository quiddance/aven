#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
if [ -z "${AVEN_BUILD_SCRATCH:-}" ]; then
    exec "${PYTHON:-python3.14}" tools/build_sessions.py test --suite folio-sibling
fi
"${PYTHON:-python3.14}" -c 'import sys; sys.path.insert(0, "tools"); import build_sessions as s; s.current(s.ROOT)'
cargo test --locked --manifest-path tools/folio-eidos/Cargo.toml
# The persistent release SDK has its own target and linker paths.
env -u CARGO_BUILD_BUILD_DIR -u CARGO_BUILD_TARGET_DIR -u CARGO_TARGET_DIR "${PYTHON:-python3.14}" -c 'import sys; sys.path.insert(0, "tools"); import engine; engine.build_canvas()'
canvas="${AVEN_CANVAS_PATH:-$PWD/../aven-canvas}"
gpu="$(dirname "$canvas")/eidos/crates/eidos-canvas"
cargo test --locked --manifest-path "$gpu/Cargo.toml" -- --include-ignored
cargo test --locked --manifest-path "$canvas/native/Cargo.toml" -- --include-ignored --skip check_viewer_fixture --test-threads=1
swift test --package-path "$gpu/apple" --scratch-path "$AVEN_BUILD_SCRATCH/stage/host-tests"
swift test --scratch-path "$AVEN_BUILD_SCRATCH/swift" --filter Folio
