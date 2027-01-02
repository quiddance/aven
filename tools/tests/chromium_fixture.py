"""Synthetic lock for tooling tests, independent of any local roll in progress."""

PIN = {
    "schema": 1,
    "version": "159.0.1.9",
    "commit": "d" * 40,
    "depot_tools_commit": "e" * 40,
    "upstream": "https://chromium.googlesource.com/chromium/src.git",
    "target": "arm64-mac",
}
