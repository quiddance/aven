# Rebuilding and relinking Aven for Apple silicon

Aven’s Chromium framework includes FFmpeg, libusbx, WebKit-derived Blink code, Hunspell and Symphonia. The VPN helper uses dynamic libraries. You can modify these libraries, rebuild or replace them in a local copy and debug the result. No Quiddance account, private signing key, paid service or production update endpoint is needed.

## Get the matching materials

1. Open **Aven → About Aven → Open Source Acknowledgments** and follow the release link. Alternatively open [Aven releases](https://github.com/quiddance/aven/releases) and select `stable/vX.Y.Z` or `nightly/vX.Y.Z` matching the installed version. Earlier releases keep their `macos/v` or `macos-nightly/v` tags.
2. Download the matching DMG, `Aven-X.Y.Z-macos-arm64-sources.zip` and `SHA256SUMS` from that same release. Verify the two downloaded files against their SHA-256 entries. Use a **new, empty directory** for each source kit. Run the following commands from the unzipped directory containing `sources.json`. Use macOS on Apple silicon, Python 3.12 or later, Xcode with command line tools, Git and a working shell.
3. Mount the verified DMG. Use its read-only Aven.app as the input. Substitute the real mount path in the examples. Work from a separate test account. Local builds may share user data locations with other versions of Aven.

```sh
python3 aven/tools/relink_macos.py verify
```

The manifest identifies the exact browser revision, toolchain, Chromium/depot_tools pins, upstream archives, build configuration, Homebrew versions and original library hashes. The helper checks kit inputs before each command. Leave them intact and make changes in separate build directories. The ZIP includes the public browser source needed to rebuild the framework and VPN helper. The release tag provides the rest of the browser source. For dependency licenses and copyright information see `notices/` and the upstream archives.

## Change a VPN library

The `source/` directory contains the upstream archives. Use the corresponding `formulas/` recipe for its build options, revision, dependencies and any changes, including the supplied files in `patches/`. The bundled .rb files are Homebrew recipes and require the Homebrew build environment. A resource used only to install a separate script is not a library. In particular, Aven neither installs nor invokes vpnc-script. Keep the existing library name, ABI and Apple silicon architecture. Build in your own prefix. Do not overwrite the installed Homebrew libraries or modify the signed release.

For example, with Xcode and Homebrew build tools installed, build a modified OpenConnect 9.21 dylib. Check `formulas/openconnect.rb` for exact flags and any additional dependencies. The package's own INSTALL instructions cover other platforms.

```sh
brew install pkgconf gettext gnutls nettle gmp p11-kit stoken
mkdir vpn-build
tar -xf source/openconnect.tar.gz -C vpn-build
cd vpn-build/openconnect-9.21
# Edit the library here. These flags build the library for a separate local prefix.
export PATH="$(brew --prefix gettext)/bin:$PATH"
export PKG_CONFIG_PATH="$(brew --prefix gnutls)/lib/pkgconfig"
export LDFLAGS="-Wl,-headerpad_max_install_names"
./configure --prefix="$PWD/local" --with-gnutls --without-openssl --without-lz4 --without-libproxy --disable-nls --with-vpnc-script=/etc/vpnc/vpnc-script
make -j4
make install
cd ../..
python3 aven/tools/relink_macos.py copy "/Volumes/Aven/Aven.app" ./AvenLocal.app \
  --vpn "$PWD/vpn-build/openconnect-9.21/local/lib/libopenconnect.5.dylib"
```

Use repeated `--vpn` options to substitute additional libraries. The helper maps dependencies back to their recorded bundle paths. A new non-system dependency requires explicit packaging. To rebuild the Go helper separately, use the Go version in `aven/network/vpn/go.mod` and the pinned modules in go.sum. Set CGO_CPPFLAGS and CGO_LDFLAGS for your prefix and run `go build -trimpath -o ./aven-vpn ./cmd/aven-vpn` from that module. See `aven/tools/vpn.py` for the original staging and install-name changes.

## Change a Chromium library and relink the framework

The source kit includes the following materials.

- `source/ffmpeg.tar.gz` contains Chromium’s pinned FFmpeg source. The accompanying `ffmpeg-adts.patch` applies in the FFmpeg checkout.
- `source/chromium-libraries.tar.gz` contains unpatched files from the locked Chromium revision. It covers libusbx, Blink common code, public interfaces, renderer and build tools, Hunspell and the vendored Symphonia crates. It omits the Blink web test suites, local test server configuration and a documentation symlink. Use `source/chromium-libraries.json` to identify the revision, files modified by Aven and the included Symphonia crate paths.
- Current source uses `aven/platforms/macos/chromium/patches/native-ui.patch` and `aven/platforms/desktop/chromium/platform_codecs.patch` for Aven’s Chromium changes, including edits to Blink. Older source kits may include both in `native-ui.patch`. Use the patches from the matching kit. The license texts and attributions are in `notices/`. The archive and patch together describe the source used for the build.

The following procedure works for all of these libraries. The helper's `media` command rebuilds the entire Chromium framework target, including changes outside the media stack.

This route uses source rebuilding. It needs network access to Chromium’s Git and package services, the matching Xcode SDK, native Rust with the aarch64-apple-darwin target, Cargo and at least 100 GiB free before sync. The initial build can take hours. The source ZIP supplies the Aven overlay and distribution GN arguments. The helper fetches the larger surrounding Chromium source, deps and toolchain at the locked revisions. No hosted Aven build cache is required.

```sh
python3 aven/tools/relink_macos.py prepare
# The printed path ends in third_party/ffmpeg. Go up two levels to find src.
# Make your changes under src, for example in third_party/libusb/src/libusb,
# third_party/blink/renderer, third_party/hunspell or the corresponding
# third_party/rust/chromium_crates_io/vendor/symphonia* crate.
# For FFmpeg, edit third_party/ffmpeg directly.
# To use the supplied archive as the starting tree, extract it over that directory
# before editing, then reapply aven/platforms/desktop/chromium/ffmpeg-adts.patch
# (aven/platforms/macos/chromium/patches/ffmpeg-adts.patch in earlier kits)
# in the extracted FFmpeg tree. The preparation command already does this for the Git checkout.
python3 aven/tools/relink_macos.py media -j 8
python3 aven/tools/relink_macos.py copy "/Volumes/Aven/Aven.app" ./AvenMedia.app --media
```

The synced checkout already contains the library sources with Aven’s edits applied. To compare against upstream, unpack the library archive into a separate empty directory. Do not unpack it over the prepared checkout. Doing so would discard Blink edits. From the prepared src directory, use `git diff HEAD -- third_party/blink` to inspect them. Keep edits in this checkout between builds. Rerun the last two commands with a fresh destination for each replacement.

Preparation applies Aven’s patch and embedder, builds the pinned ad blocker and writes `distribution.gn` to `out/Aven/args.gn`. It verifies the FFmpeg revision and applies the accompanying LGPL ADTS demuxer patch. Apple frameworks handle AAC and H.264. The media command runs GN and the chrome target without re-syncing over your changes. Run it again after editing. The copy command replaces the framework executable using the release’s install names. Keep the public bridge, Chromium version and resource ABI compatible. You may combine `--media` and `--vpn`.

## Test the local copy

The tool requires an intact input signature and matching source manifest. It refuses an existing output, creates a separate copy, removes its official update configuration, changes the bundle identifier to `dev.aven.browser.relinked` and signs the nested code locally using ad hoc signatures. The result is for your own use and has no official notarization. The tool never launches a browser. Do not distribute the modified copy as an official Aven release. Leave macOS security settings enabled.

```sh
codesign --verify --deep --strict --verbose=2 ./AvenLocal.app
otool -L ./AvenLocal.app/Contents/Frameworks/VPN/libopenconnect.5.dylib
```

Use your isolated test account to exercise the feature you modified. Review local signing requirements if a feature such as Keychain access needs a developer identity. The official app and signing credentials remain unchanged.
