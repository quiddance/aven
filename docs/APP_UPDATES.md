# Aven app updates

The Go updater supports portable installations on macOS, Windows, and Linux on arm64 and x64. The macOS and Windows clients integrate the helper in configured releases. The helper reads an HTTPS release feed, verifies its Ed25519 signature against the public key bundled with Aven, and offers a strictly newer release for the running platform and architecture. It checks the download against the signed byte count and SHA-256 before extracting it. On macOS the candidate must match the installed app’s designated code-signing requirement, contain the next background installer and pass Gatekeeper assessment.

On macOS, Aven checks at startup and every four hours while automatic updates are enabled. The General settings toggle is browser-wide and defaults on. Aven stages updates in the background and shows a sidebar badge once verification and staging finish. Restart to Update checks for unsaved work before quitting. Aven opens a temporary What’s New tab on the first launch of the installed version. Chromium source synchronization and verification continue through the separate [Chromium workflow](CHROMIUM_UPDATES.md).

On Windows, **Settings → General → Updates** shows the saved automatic download preference and the current status. With automatic downloads on, Aven checks at startup, when enabled and every four hours. **Check for Updates** also works when automatic downloads are off. A verified, staged update replaces that action with **Restart to Update**. The eligible main window also shows [Aven Update Ready](UI_BEHAVIOR.md#windows-update-ready-badge--28-december-2026) in the sidebar. Both surfaces use the same preference and only the main window can initiate restart. Aven requests normal quit approval before authorizing installation. A development build shows why updates are unavailable and makes no requests. See [Windows behavior and test limits](UI_BEHAVIOR.md#windows-app-updates--15-december-2026).

## Windows replacement and recovery

On Windows, the updater gives the **new candidate directory only** the two
inheritable Chromium read/execute grants used by
[install_access.ps1](../platforms/windows/install_access.ps1). It creates the
directory after verifying the archive and before extraction. The current
installation, staging parent and recovery directory receive no new grants.
The installing account gets Modify on the new tree so extraction and cleanup
work even when the staging parent supplies no inheritable access for that user.
Files inherit access as they are created. Keep app data outside the archive.

Before offering restart, the helper checks both grants throughout the tree,
compares file contents against hashes collected during extraction and records
relative names, Windows file IDs and file hashes in memory.
It refuses reparse points, hardlinked files and incomplete Chromium data.
After approval and browser exit it checks again under the installation lock,
and again after renaming the candidate into place. A failed final check uses
the same rollback path as a failed launch request. Failure before readiness
goes to the running browser. Failure during replacement uses the existing
result file for the next launch. If rollback itself fails, preserve the
adjacent `.aven-update-*/previous` directory for manual recovery as described
[below](#connect-a-native-host).

The helper checks explicit capability access and changes since staging.
This does not prove successful renderer startup or monitor the process after
launch. In an isolated account test the final signed packages on each target
architecture. Veto a late unload, retry, check session restoration and inspect
sandboxed renderers after replacement. Repeat with a rejected download, a
changed staged file, interrupted replacement and failed relaunch. Verify the
previous installation and a single consumed failure result where applicable.

Implementation basis for [QUI-154](https://linear.app/quiddance/issue/QUI-154),
23 December 2026, was Aven `57afef48`, the existing Windows install and
[update path](../updater/install.go), and Microsoft's
[new-object DACL rules](https://learn.microsoft.com/en-us/windows/win32/secauthz/dacl-for-a-new-object).
The [Windows adapter](../updater/access_windows.go) uses `golang.org/x/sys`
v0.51.0. Cache the pinned module with `go -C updater mod download` before an
offline Windows build. `configure` stages `AvenUpdaterNotices.txt` from the
matching [license and patent texts](../network/vpn/licenses), and `pack`
checks that file. Run `go -C updater test -race ./...` on the host. Cross-build
the [Windows tests](../updater/access_windows_test.go) on the host using
`GOOS=windows GOARCH=arm64 CGO_ENABLED=0 go -C updater test -c -o "$TEST_EXE" .`
and repeat with `amd64`. Run the corresponding executable with
`-test.run '^TestWindowsCandidateAccess$'` in the isolated Windows test account.

## macOS installation and restart

Package both the command-line helper and `Contents/Helpers/Aven Installer.app` with `tools/package_update.py configure`. Sign the helper and the background app separately with the release identity before signing and notarizing Aven. Keep the browser’s file quarantine settings intact. Install Aven in a writable Applications folder before testing an upgrade.

The Go helper checks the feed. For preparation it asks Launch Services to start the bundled installer in the background. A one-use Unix socket in a private directory carries the request, progress and browser decision. The installer checks its own location against the installation and only accepts the standard Aven failure receipt path when supplied. It downloads and verifies the package, then waits for the browser's approval and exit before replacing the application and reopening it through Launch Services. A canceled request closes the pipe without sending approval. Test both cancellation and acceptance with `go -C updater test ./...` on macOS.

### Verification and sources

On 19 December 2026, macOS ARM64 testing of Aven main `d6d06f48` and launch draft `ab38ed9b` found that a replacement created by the browser’s child process acquired download quarantine. The system asked whether to open the app and the release receipt stayed pending. A signed background installer allowed the normal restart into 1.0.0 and a visible What’s New page. The test used a private HTTPS feed, a synthetic 0.0.0 predecessor and an automated restart action. The updated browser checked again on launch. The four-hour timer and production distribution were outside this test.

Implementation references include [installer transport](../updater/installer.go), [platform checks](../updater/platform.go), [approval tests](../updater/installer_test.go), [packaging](../tools/package_update.py) and [bundle tests](../tools/tests/test_macos_update_package.py). Platform references include Apple’s [file quarantine setting](https://developer.apple.com/documentation/bundleresources/information-property-list/lsfilequarantineenabled), [updating Mac software](https://developer.apple.com/documentation/security/updating-mac-software) and the macOS `open` command.

## Build a release artifact

Keep `Aven-LICENSE.txt` and `Aven-NOTICE.txt` from the matching source revision
at the installation root for Windows and Linux and under
`Contents/Resources/Libraries` for macOS. The updater packager checks both
against the root LICENSE and NOTICE before writing the archive. For Windows,
also follow [runtime and provider qualification](../platforms/windows/README.md#release-qualification).

Use a self-contained, user-writable installation directory. Keep profiles, Keychain-backed data, and workspace state in their usual application-data locations outside the installation. For package-manager or administrator-managed installs, updates should go through that distribution channel. The helper runs with the user’s existing permissions.

Use Go 1.27.5 or newer for the updater. The packaging script uses `GOTOOLCHAIN=local`, so ensure the required compiler is on `PATH` before configuring an installation. See the [shared Go dependency inventory](../network/vpn/THIRD_PARTY.md).

Generate a signing key once, on the release signing machine. Store the private seed outside the checkout in release-signing storage. The command prints the public key to bundle with every release.

```sh
go -C updater run . keygen /secure/release/aven-update.key
```

Configure each target before platform signing. Use `darwin`, `linux`, or `windows` for the target OS and `arm64` or `amd64` for the architecture. The macOS app’s version in `Info.plist` must match the version provided here. The existing Chromium development output relies on libraries outside the app bundle and needs a separate distribution build.

```sh
python3 tools/package_update.py configure \
  --root /path/to/Aven.app --os darwin --arch arm64 --version 1.1.0 \
  --feed "$AVEN_RELEASE_FEED" --public-key "$AVEN_RELEASE_PUBLIC_KEY"
```

For Windows, put the release executable at `Aven.exe` and make `llvm-rc` and `llvm-cvtres` available on the build host’s `PATH`. The `configure` command compiles [the helper manifest](../updater/aven-updater.exe.manifest) for the selected architecture in a temporary build directory. It embeds `asInvoker` so the helper runs with the browser’s permissions. Sign the packaged helper and application after configuration. Ship `aven-updater.exe` and `AvenUpdate.json` beside `Aven.exe`. A plain Go build omits the Windows resource and can fail to launch with Windows error 740. On startup, Aven copies the bundled helper into its private directory outside the installation.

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

[Updater sources and provenance](PROVENANCE.md#source-basis)
