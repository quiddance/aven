#!/usr/bin/env python3
"""Run only the reviewed, non-window desktop component suites on a Mac."""

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

import ci_swift
import folio_build

ROOT = Path(__file__).resolve().parents[1]
SCRATCH = ROOT / ".local/desktop-components"
EIDOS = "920cb43701b89963f67cf692dbbeda907c3195fc"
WINDOWS = "aarch64-pc-windows-msvc"
CRATES = (
    "platforms/desktop/identity",
    "platforms/desktop/about-view",
    "platforms/desktop/address-view",
    "platforms/desktop/menu-view",
    "platforms/desktop/sidebar-ui",
    "platforms/desktop/sidebar-view",
    "platforms/desktop/command-ui",
    "platforms/desktop/command-view",
    "platforms/desktop/connection-view",
    "platforms/desktop/download-view",
    "platforms/desktop/find-ui",
    "platforms/desktop/find-wire",
    "platforms/desktop/library-view",
    "platforms/desktop/permission-view",
    "platforms/desktop/nav-view",
    "platforms/desktop/toolbar-view",
    "platforms/desktop/settings-view",
    "platforms/desktop/desktop-view",
    "tools/eidos-find-probe",
    "tools/eidos-find-probe/combined",
    "tools/eidos-settings-probe",
)
SWIFT = (
    "AvenCoreTests.ArchivedCommandTests",
    "AvenCoreTests.FindSessionTests",
    "AvenCoreTests.SettingsCapabilityTests",
    "AvenCoreTests.SidebarSnapshotTests",
    "AvenCoreDesktopBridgeTests.ArchiveRecoveryTests",
    "AvenCoreDesktopBridgeTests.DesktopArchiveSearchTests",
    "AvenCoreDesktopBridgeTests.CommandDecorationTests",
    "AvenCoreDesktopBridgeTests.CommandSplitReturnTests",
    "AvenCoreDesktopBridgeTests.DesktopAddressBindingTests",
    "AvenCoreDesktopBridgeTests.DesktopAutofillPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopAutoArchiveTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandCatalogTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandRankingTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandRowsTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandKeyboardTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandStatusTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandSubmissionTests",
    "AvenCoreDesktopBridgeTests.DesktopCommandTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopConnectionBindingTests",
    "AvenCoreDesktopBridgeTests.DesktopDownloadHoverTests",
    "AvenCoreDesktopBridgeTests.DesktopDownloadRowsTests",
    "AvenCoreDesktopBridgeTests.DesktopDynamicPreviewTests",
    "AvenCoreDesktopBridgeTests.DesktopEssentialIconTests",
    "AvenCoreDesktopBridgeTests.DesktopFindIntentsTests",
    "AvenCoreDesktopBridgeTests.DesktopFolderMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopFolderPreviewTests",
    "AvenCoreDesktopBridgeTests.DesktopHistoryPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopIconPresetsTests",
    "AvenCoreDesktopBridgeTests.DesktopLibraryArchiveTests",
    "AvenCoreDesktopBridgeTests.DesktopLibraryResultsTests",
    "AvenCoreDesktopBridgeTests.DesktopLibraryScopeTests",
    "AvenCoreDesktopBridgeTests.DesktopLinksPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopLinksSettingsTests",
    "AvenCoreDesktopBridgeTests.DesktopNestedFolderTests",
    "AvenCoreDesktopBridgeTests.DesktopProfileEditorTests",
    "AvenCoreDesktopBridgeTests.DesktopSpaceCreationTests",
    "AvenCoreDesktopBridgeTests.DesktopSpaceProfileMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopSpaceItemEditorTests",
    "AvenCoreDesktopBridgeTests.DesktopPinnedURLEditorTests",
    "AvenCoreDesktopBridgeTests.DesktopPinnedURLMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopWebsiteProfileMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopMoveMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopQuickViewActionsTests",
    "AvenCoreDesktopBridgeTests.DesktopGlanceHeaderTests",
    "AvenCoreDesktopBridgeTests.DesktopGlancePromotionTests",
    "AvenCoreDesktopBridgeTests.DesktopProfilePaneTests",
    "AvenCoreDesktopBridgeTests.DesktopProfilePickerTests",
    "AvenCoreDesktopBridgeTests.DesktopProfilePresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopProfileRemovalTests",
    "AvenCoreDesktopBridgeTests.DesktopProviderRemovalTests",
    "AvenCoreDesktopBridgeTests.DesktopProtectionPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopPageActionsTests",
    "AvenCoreDesktopBridgeTests.DesktopPageNavigationTests",
    "AvenCoreDesktopBridgeTests.DesktopPermissionPromptTests",
    "AvenCoreDesktopBridgeTests.DesktopPermissionTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopRootFrameTests",
    "AvenCoreDesktopBridgeTests.DesktopScopedSidebarTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsCatalogTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsDemandTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsNavigationTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsSearchTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsSearchTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopSettingsTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopShortcutPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopShortcutResetTests",
    "AvenCoreDesktopBridgeTests.DesktopSidebarClearTests",
    "AvenCoreDesktopBridgeTests.DesktopSidebarIntentTests",
    "AvenCoreDesktopBridgeTests.DesktopTabIconTests",
    "AvenCoreDesktopBridgeTests.DesktopTabMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopTabRenameTests",
    "AvenCoreDesktopBridgeTests.DesktopSidebarSelectionTests",
    "AvenCoreDesktopBridgeTests.DesktopSidebarSettingsTests",
    "AvenCoreDesktopBridgeTests.DesktopSiteCatalogTests",
    "AvenCoreDesktopBridgeTests.DesktopGeneralSettingsTests",
    "AvenCoreDesktopBridgeTests.DesktopSidebarTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopSpaceResetTests",
    "AvenCoreDesktopBridgeTests.DesktopStartupSettingsTests",
    "AvenCoreDesktopBridgeTests.DesktopTabSwitcherSettingsTests",
    "AvenCoreDesktopBridgeTests.DesktopTabSwitcherTests",
    "AvenCoreDesktopBridgeTests.DesktopTabSwitcherTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopToastBindingTests",
    "AvenCoreDesktopBridgeTests.DesktopToolbarBindingTests",
    "AvenCoreDesktopBridgeTests.DesktopTrafficPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopWebsiteRulesPresentationTests",
    "AvenCoreDesktopBridgeTests.DesktopWindowTransferTests",
    "AvenCoreDesktopBridgeTests.DesktopWindowTabMenuTests",
    "AvenCoreDesktopBridgeTests.DesktopWindowToolbarTests",
)
FILTER = "^(" + "|".join(map(re.escape, SWIFT)) + ")/test"
RUST_RESULT = re.compile(r"^test result: ok\. (\d+) passed; 0 failed;", re.MULTILINE)


def verify_inputs(swift=SCRATCH / "swift", cargo=SCRATCH / "cargo"):
    if "AVEN_FOLIO_SDK" in os.environ:
        raise ValueError("Unset AVEN_FOLIO_SDK so SwiftPM uses the checked Custos sibling")
    for name, pin in (("eidos", EIDOS), ("custos", folio_build.pins()["custos"])):
        folio_build.verify((ROOT.parent / name).resolve(strict=True), pin)
    if not (ROOT.parent / "custos/target/release/libcustos.a").is_file():
        raise ValueError("Missing pinned Custos target/release/libcustos.a")
    for directory in (swift, cargo):
        if directory.resolve() != directory:
            raise ValueError("Expected a local desktop component scratch directory")
    for crate in CRATES:
        for file in ("Cargo.toml", "Cargo.lock"):
            if not (ROOT / crate / file).is_file():
                raise ValueError(f"Missing {crate}/{file}")


def swift_count(output):
    classes = set()
    passed = set()
    finished = False
    total = None
    for line in output.splitlines():
        if line.startswith("Test Suite 'Selected tests' passed at "):
            if finished:
                raise ValueError("Repeated XCTest completion")
            finished = True
        if finished and (summary := ci_swift.TOTAL.search(line)):
            if total is not None or "skipped" in line:
                raise ValueError("Unexpected XCTest totals")
            total = tuple(map(int, summary.groups()))
        if match := ci_swift.CASE.search(line):
            name, status = match.groups()
            suite = name.split()[0]
            if finished or name in passed or suite not in SWIFT or status != "passed":
                raise ValueError(f"Unexpected XCTest result in {suite}")
            classes.add(suite)
            passed.add(name)
    if missing := set(SWIFT) - classes:
        raise ValueError("Missing passing XCTest cases in " + ", ".join(sorted(missing)))
    if total != (len(passed), 0, 0):
        raise ValueError("Missing or inconsistent XCTest completion")
    return len(passed)


def rust_count(output):
    # Unit harnesses may contain no cases when the crate uses only integration tests.
    for target in re.split(r"(?m)^\s*Running tests/", output)[1:]:
        result = RUST_RESULT.search(target)
        if not result or int(result[1]) == 0:
            raise ValueError("Missing successful Rust integration cases")
    count = sum(map(int, RUST_RESULT.findall(output)))
    if not count or "test result: FAILED" in output:
        raise ValueError("Missing successful Rust component tests")
    return count


def run(*args):
    print("+", *args, flush=True)
    result = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if result.returncode:
        print(result.stdout, file=sys.stderr)
        result.check_returncode()
    return result.stdout


def check_swift(scratch=SCRATCH / "swift"):
    output = run(
        "xcrun",
        "swift",
        "test",
        "--scratch-path",
        scratch,
        "-j",
        "4",
        "--disable-automatic-resolution",
        "--filter",
        FILTER,
    )
    print(f"Swift: {swift_count(output)} passed across {len(SWIFT)} suites", flush=True)


def check_rust(crate, scratch=SCRATCH / "cargo"):
    manifest = ROOT / crate / "Cargo.toml"
    features = "[features]" in manifest.read_text().splitlines()
    for flags in [(), ("--all-features",)] if features else [()]:
        args = (
            "--color",
            "never",
            "--manifest-path",
            manifest,
            "--target-dir",
            scratch,
            "--locked",
            "--offline",
            "--tests",
            *flags,
        )
        output = run("cargo", "test", *args)
        print(f"{crate}: {rust_count(output)} passed", flush=True)
        run("cargo", "check", *args, "--target", WINDOWS)


def exchange(owner, view, *flags, owner_flags=()):
    # Only the two synthetic probes see frame and event bytes. Let EOF propagate in both directions.
    with subprocess.Popen([owner, *owner_flags], cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as swift:
        try:
            with subprocess.Popen([view, *flags], cwd=ROOT, stdin=swift.stdout, stdout=swift.stdin) as rust:
                swift.stdout.close()
                swift.stdin.close()
                try:
                    if rust.wait(timeout=10) or swift.wait(timeout=10):
                        raise ValueError("Desktop component round trip failed")
                finally:
                    if rust.poll() is None:
                        rust.kill()
        finally:
            if swift.poll() is None:
                swift.kill()


def host_target(version):
    targets = re.findall(r"^host: ((?:aarch64|x86_64)-apple-darwin)$", version, re.MULTILINE)
    if len(targets) != 1:
        raise ValueError("Expected one native macOS Rust host")
    return targets[0]


def build_peers(swift, cargo, component, example, *fixtures, owner_name=None):
    owner_name = owner_name or component
    # Link only the objects in this SwiftPM product, never stale files left by prior builds.
    debug = swift / "debug"
    owner = swift / f"{owner_name}-check"
    run(
        "xcrun",
        "swiftc",
        "-package-name",
        "aven",
        "-I",
        debug / "Modules",
        *fixtures,
        f"tools/eidos-{owner_name}-check/main.swift",
        "-Xlinker",
        "-filelist",
        "-Xlinker",
        debug / "AvenCoreDesktopBridge.product/Objects.LinkFileList",
        "-o",
        owner,
    )
    # Explicit host selection keeps a configured build.target from redirecting the executable.
    host = host_target(run("rustc", "-vV"))
    run(
        "cargo",
        "build",
        "--target",
        host,
        "--manifest-path",
        ROOT / f"platforms/desktop/{component}-view/Cargo.toml",
        "--target-dir",
        cargo,
        "--locked",
        "--offline",
        "--example",
        example,
    )
    return owner, cargo / host / "debug/examples" / example


def check_find(swift, cargo):
    exchange(
        *build_peers(
            swift, cargo, "desktop", "find_exchange", "core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift"
        )
    )
    print(
        "Find: both layouts verified navigation, document replacement, toolbar, copying, inline rename and Change Icon with retry, split, Website Profile, Move to, Pin, folder placement, Windows Essentials and dismissal",
        flush=True,
    )


def check_command(swift, cargo):
    exchange(*build_peers(swift, cargo, "command", "keyboard_exchange"))
    print("Command: verified history recovery, Shift-Return and both provider Tab decisions", flush=True)


def check_library(swift, cargo):
    exchange(*build_peers(swift, cargo, "library", "archive_exchange"))
    print(
        "Library: verified archive selections, history paging, folder search and dynamic Essential actions without browser effects",
        flush=True,
    )


def check_sidebar(swift, cargo):
    exchange(*build_peers(swift, cargo, "sidebar", "sidebar_exchange"))
    print(
        "Sidebar: verified scoped clicks, background tab menus, Move to, inline rename, retry, Clear eligibility, refresh, denial, Essential counts and icons",
        flush=True,
    )


def check_switcher(swift, cargo):
    pair = build_peers(swift, cargo, "settings", "switcher_exchange", owner_name="switcher")
    exchange(*pair)
    exchange(*pair, owner_flags=("--windows",))
    print("Tab switcher: Mac memory and Windows storage applied three choices and rejected replay", flush=True)


def check_recent(swift, cargo):
    pair = build_peers(swift, cargo, "desktop", "switcher_rows_exchange", owner_name="recent")
    exchange(*pair)
    exchange(*pair, owner_flags=("--windows",))
    print("Recent Tabs: both owners resolved duplicate labels once without activation", flush=True)


def check_toast(swift, cargo):
    pair = build_peers(
        swift,
        cargo,
        "desktop",
        "toast_exchange",
        "core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift",
        owner_name="toast",
    )
    exchange(*pair)
    exchange(*pair, "--windows")
    print("Toast: both layouts rejected replacement and expiry replays without switching tabs", flush=True)


def check_downloads(swift, cargo):
    pair = build_peers(swift, cargo, "download", "recent_downloads_exchange")
    exchange(*pair)
    exchange(*pair, "--windows", owner_flags=("--windows",))
    print("Recent Downloads: both owners rejected queued playback after dismissal", flush=True)


def check_startup(swift, cargo):
    pair = build_peers(swift, cargo, "settings", "startup_exchange", owner_name="startup")
    exchange(*pair)
    exchange(*pair, "--windows", owner_flags=("--windows",))
    print("Startup: both owners applied restore, quit warning, sidebar and full URL changes once", flush=True)


def check_settings(swift, cargo):
    exchange(*build_peers(swift, cargo, "settings", "search_exchange"))
    print(
        "Settings: verified search, General, site rules, updates, Links, Profiles, Autofill, Shortcuts, Privacy, app icon presets, profile icon and emoji retries, New Space, Set Profile, New Folder, both Edit Pinned Page actions, Website Profile, Move to, Glance header and destinations, Quick View actions and Change Icon",
        flush=True,
    )


def check_toolbar(swift, cargo):
    owner, peer = build_peers(
        swift, cargo, "toolbar", "round_trip", "core/Tests/AvenCoreDesktopBridgeTests/ToolbarFixture.swift"
    )
    exchange(owner, peer)
    exchange(owner, peer, "--windows")
    print("Toolbar: Swift and Rust exchanged five actions for each host style", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--integration-scratch", action="store_true", help="Reuse .local/swift-build and .local/rust")
    if parser.parse_args().integration_scratch:
        swift, cargo = ROOT / ".local/swift-build", ROOT / ".local/rust"
    else:
        swift, cargo = SCRATCH / "swift", SCRATCH / "cargo"
    try:
        verify_inputs(swift, cargo)
        check_swift(swift)
        for crate in CRATES:
            check_rust(crate, cargo)
        check_toolbar(swift, cargo)
        check_settings(swift, cargo)
        check_library(swift, cargo)
        check_command(swift, cargo)
        check_find(swift, cargo)
        check_sidebar(swift, cargo)
        check_switcher(swift, cargo)
        check_recent(swift, cargo)
        check_startup(swift, cargo)
        check_downloads(swift, cargo)
        check_toast(swift, cargo)
        verify_inputs(swift, cargo)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f"Desktop component check failed: {error}") from error
    print("PASS desktop component checks")


if __name__ == "__main__":
    main()
