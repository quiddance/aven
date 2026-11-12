# Aven app updates

Aven uses one Go updater for portable installations on macOS, Windows, and Linux, on arm64 and x64. The helper reads an HTTPS release feed, verifies its Ed25519 signature against the public key bundled with Aven, and offers a strictly newer release for the running platform and architecture. It checks the download against the signed byte count and SHA-256 before extracting it. On macOS it also verifies the candidate against the installed app’s designated code-signing requirement.

On macOS, Aven checks at startup and every four hours while automatic updates are enabled. The General settings toggle is browser-wide and defaults on. Aven stages updates in the background and shows a sidebar badge once verification and staging finish. Restart to Update checks for unsaved work before quitting. Aven opens a temporary What’s New tab on the first launch of the installed version. Chromium source synchronization and verification continue through the separate [Chromium workflow](CHROMIUM_UPDATES.md).

## Build a release artifact

Use a self-contained, user-writable installation directory. Keep profiles, Keychain-backed data, and workspace state in their usual application-data locations outside the installation. For package-manager or administrator-managed installs, updates should go through that distribution channel. The helper runs with the user’s existing permissions.

Generate a signing key once, on the release signing machine, using Go 1.24 or newer. Store the private seed outside the checkout in release-signing storage. The command prints the public key to bundle with every release.

```sh
go -C updater run . keygen /secure/release/aven-update.key
```

Configure each target before platform signing. Use `darwin`, `linux`, or `windows` for the target OS and `arm64` or `amd64` for the architecture. The macOS app’s version in `Info.plist` must match the version provided here. The existing Chromium development output relies on libraries outside the app bundle and needs a separate distribution build.

```sh
python3 tools/package_update.py configure \
  --root /path/to/Aven.app --os darwin --arch arm64 --version 1.1.0 \
  --feed "$AVEN_RELEASE_FEED" --public-key "$AVEN_RELEASE_PUBLIC_KEY"
```

On macOS, sign the helper with the other nested code, sign the outer bundle with Aven’s distribution identity, and complete the release’s notarization steps. Verify the distributed artifact through the normal macOS release checks. The updater uses system code-signature validation and launches the replacement through Launch Services.

Package the finalized installation. This prints one JSON artifact entry for the release manifest.

```sh
python3 tools/package_update.py pack \
  --root /path/to/Aven.app --os darwin --arch arm64 \
  --url "$AVEN_ARTIFACT_URL" --output /path/to/aven-1.1.0-macos-arm64.tar.gz
```

Create a JSON object with `product` set to `Aven`, `schema` set to `1`, the numeric `version` in `major.minor.patch` format, an `expires` timestamp in RFC 3339 format, `notes` as a Markdown string, and `artifacts` as an array of entries from `pack`. Use at most one artifact per OS and architecture. The helper accepts an expiration up to 31 days ahead and requires a valid timestamp when it checks the feed and when it installs. Refresh and re-sign the feed before it expires, even when the release version stays the same.

```sh
go -C updater run . sign /secure/release/aven-update.key release.json > aven-feed.json
```

Publish the immutable archives first, then replace the signed feed at its configured URL. The feed and public key remain pinned across updates. A feed migration or signer rotation currently requires a separately distributed build. The current protocol uses one release signer and expiration; it does not implement TUF’s root rotation or threshold signing.

## Connect a native host

On macOS, `BrowserUpdater` in AvenKit checks for an offer and prepares it asynchronously. `prepare` returns a `PreparedBrowserUpdate` once the replacement has been verified and staged. Keep that object alive while waiting for approval. Use `cancel()` to discard it. Before requesting termination, use `recordReleaseForShutdown(_:)` to save the staged notes. Call `commitForShutdown()` when Chromium accepts termination, or discard the receipt if quitting was canceled. On startup, `takeInstalledRelease()` consumes the receipt and returns its notes only when the running app matches the staged version. `takePreviousFailure()` returns and consumes any recorded replacement failure.

Other hosts can use the same line-based process protocol.

| Command | Result |
| --- | --- |
| `aven-updater check --root ABSOLUTE_INSTALL_PATH` | One JSON line with `type: current` or `type: available`. An offer includes `version`, `notes`, and download `size` in bytes. |
| `aven-updater prepare --root ABSOLUTE_INSTALL_PATH --version VERSION --pid BROWSER_PID --result FAILURE_FILE` | Downloads and stages the selected release, then emits a JSON `ready` event with the version, signed notes, and expiration as Unix seconds in `expiresAt`. Send `install\n` after shutdown is approved. Close standard input without sending it to cancel. |

Errors use a JSON line with `type: error` and `message`, plus a nonzero exit code. The optional result file should be in the user’s application-data directory. On Windows, run a copy of the helper from a private directory outside the install root so Windows can move the original executable. On every platform, the helper waits for the browser process to exit before replacing the directory. The launched app must be able to restore its session through its normal startup path.

The helper keeps the previous installation until the replacement and relaunch request succeed. If either operation fails it attempts to restore the previous installation. This is a directory replacement with recovery, using two renames. If power loss or forced termination interrupts it and the app is missing, the original can be recovered from the adjacent `.aven-update-*/previous` directory. Before recovering, check that the helper has exited and that the destination path is vacant. Remove a leftover per-installation `.update-lock` directory only after the interrupted replacement has been resolved. The helper does not monitor the replacement after the OS accepts the launch request.

## Write and preview What’s New

The renderer uses native Aven components on the current Space’s backdrop. Use a leading `#` heading for the hero title and a short opening paragraph for the introduction. Each `##` heading starts a card. Within cards, `###` adds a subheading, `-` adds bullet items, `>` adds a callout, and fenced blocks show monospaced code. Use inline emphasis, code, and HTTPS links in the text. Links open in Aven when clicked. Notes can be up to 16 KiB and are rendered as text and native views.

```sh
python3 tools/preview.py
open -n .local/AvenPreview.app --args --preview-update
```

Hover over **Aven Update Ready** above the Space buttons and click **Restart to Update**. In the interface preview, this opens the sample What’s New tab in the same window. Use **Aven → Preview App Update** to show the badge again.

## Provenance

- Attyx local checkout `2e996f9`, reviewed on 11 November 2026. Its macOS and Windows updaters use release metadata to select a platform download and apply it during a restart. Aven implements that behavior in its own shared Go helper. Attyx source review covered `src/app/macos_updater.m`, `src/app/windows_updater.c`, and `src/overlay/update_check.zig`.
- Signed release metadata and expiration were informed by the [TUF specification](https://theupdateframework.github.io/specification/v1.0.36/), reviewed on 11 November 2026. Aven’s implementation lives in `updater/`, `tools/package_update.py`, and `Sources/AvenKit/BrowserUpdater.swift`.
- The update interface follows the owner’s 11 November 2026 request for a sidebar badge with a hover action and a temporary release-notes tab. The supplied screenshots served as visual inspiration for those states. Aven’s badge and release-notes components are independently authored in `BrowserUpdates.swift` and `WhatsNewView.swift`.
- The owner’s screen recording of 11 November 2026 at 15:20:41 shows the badge waiting for sustained hover, growing upward, and revealing its actions before returning to its compact state. Aven uses that behavior as a reference for its own transition in `SidebarUpdateBadge`.
- The owner’s follow-up on 11 November 2026 asked for more vivid release notes and a stronger restart button. Both use Aven’s own cobalt and violet palette. The release page still picks up the current Space’s accent and backdrop.
