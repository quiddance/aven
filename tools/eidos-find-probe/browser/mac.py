"""Build the opt-in AvenUI Find candidate in isolation. Never install or launch it."""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from contextlib import ExitStack
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
import build_sessions

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
EIDOS = ROOT.parent / "eidos"
CUSTOS = ROOT.parent / "custos"

SDK = "920cb43701b89963f67cf692dbbeda907c3195fc"
CUSTOS_REV = "b0ffc57d7b1a659e912b1fc13515b89aa83adf62"
FEATURES = (
    "aven-find-probe/apple-submit-selection,aven-find-probe/button-feedback,"
    "aven-find-probe/windows-accelerator,localized-counts,macos-swiftui-count"
)
ENTRY = "PageFindBar(store: store).padding(.top, developerHeaderInset)"


def check(condition, message):
    if not condition:
        raise ValueError(message)


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, text=True).strip()


def pin(root, expected):
    check(git(root, "rev-parse", "HEAD") == expected, "Unexpected revision")
    check(not git(root, "status", "--porcelain"), "Dirty input checkout")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def isolated_env(slot):
    allowed = (
        "PATH",
        "HOME",
        "TMPDIR",
        "DEVELOPER_DIR",
        "CARGO_HOME",
        "RUSTUP_HOME",
        "CLANG_MODULE_CACHE_PATH",
        "SWIFTPM_MODULECACHE_OVERRIDE",
        "AVEN_BUILD_SCRATCH",
    )
    return {
        **{k: os.environ[k] for k in allowed if k in os.environ},
        "CARGO_TARGET_DIR": str(slot / "cargo"),
        "CARGO_BUILD_TARGET_DIR": str(slot / "cargo"),
        "CARGO_BUILD_BUILD_DIR": str(slot / "cargo"),
        "CARGO_BUILD_JOBS": "4",
        "CARGO_INCREMENTAL": "0",
        "CARGO_PROFILE_DEV_DEBUG": "0",
    }


def run(slot, *args, cwd=ROOT):
    subprocess.run(args, cwd=cwd, env=isolated_env(slot), check=True)


def dependencies(slot):
    host = slot / "host"
    host.mkdir(exist_ok=True)
    shutil.copyfile(EIDOS / "include/eidos_ui.h", host / "eidos_ui.h")
    (host / "module.modulemap").write_text('module EidosBridge { header "eidos_ui.h" export * }\n')
    sources = sorted(p for p in (EIDOS / "backends/apple").glob("*.swift") if p.name != "main.swift")
    run(
        slot,
        "xcrun",
        "swiftc",
        "-j",
        "4",
        "-Onone",
        "-target",
        "arm64-apple-macosx14.0",
        "-module-cache-path",
        host / "cache",
        "-I",
        host,
        "-Xfrontend",
        "-import-module",
        "-Xfrontend",
        "EidosBridge",
        "-emit-library",
        "-static",
        "-emit-module",
        "-module-name",
        "EidosHost",
        "-emit-module-path",
        host / "EidosHost.swiftmodule",
        *sources,
        "-o",
        host / "libEidosHost.a",
    )
    run(
        slot,
        "cargo",
        "build",
        "--locked",
        "--offline",
        "--lib",
        "--target",
        "aarch64-apple-darwin",
        "--manifest-path",
        HERE.parent / "combined/Cargo.toml",
        "--features",
        FEATURES,
        "--target-dir",
        slot / "cargo",
    )
    return host, slot / "cargo/aarch64-apple-darwin/debug/libaven_combined_probe.a"


def stage_journey(ui):
    # Review all startup and shutdown hooks again whenever the shipping controller changes.
    window = ui / "AvenWindow.swift"
    check(sha(window) == "531b91cd757e15e9f72e4819f1e12d8a117c158417e124cbe2280c1df135a4a0", "Review AvenWindow")
    source = window.read_text()

    def replace_once(target, replacement):
        nonlocal source
        check(source.count(target) == 1, "Review journey hook: " + target.splitlines()[0])
        source = source.replace(target, replacement)

    def replace_block(start, end, replacement):
        check(source.count(start) == source.count(end) == 1, "Review journey block: " + start)
        replace_once(source[source.index(start) : source.index(end, source.index(start))], replacement)

    replace_block(
        "public func showAvenPreview() {",
        '@_cdecl("AvenUIShutdown")',
        r"""public func showAvenPreview() {}

@_cdecl("AvenUIStart")
public func avenUIStart(_ pointer: UnsafeMutableRawPointer) {
    MainActor.assumeIsolated {
        guard let engine = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? AVEngine else {
            fputs("Invalid Chromium Find engine\n", stderr)
            NSApp.terminate(nil)
            return
        }
        avenWindow = ChromiumFindJourney.start(engine)
    }
}

@_cdecl("AvenUIOpenURL")
public func avenUIOpenURL(_ url: NSURL, _ modifiers: UInt) {}

""",
    )
    replace_block(
        "            let smoke = ProcessInfo.processInfo.arguments",
        "        let window = AvenBrowserWindow(",
        """            store = AvenStore(
                engine: engine, stateURL: statePath, pasteboard: NSPasteboard.withUniqueName(),
                privateProfile: privateProfile, mediaLibrary: MediaLibrary(roots: []), monitorDownloadFiles: false)
        }
""",
    )
    replace_once("BrowserUpdates(distribution: engine != nil)", "BrowserUpdates(distribution: false)")
    replace_once("        DockIconChoice.restore(store)\n", "")
    # Do not start either the smoke runner or automatic site style updates.
    replace_once(
        "        if let engine {\n            smoke =",
        "        if let engine, !ChromiumFindJourney.running {\n            smoke =",
    )
    replace_once("finishingSmoke: smoke?.isFinishing == true", "finishingSmoke: ChromiumFindJourney.finished")
    window.write_text(source)
    driver = ui / "ChromiumFindJourney.swift"
    check(not driver.exists(), "Duplicate Chromium journey")
    shutil.copy2(HERE / driver.name, driver)


def stage(package, tests, journey):
    # Materialize only the tracked Swift package inputs. Never edit the user's checkouts.
    paths = [
        "Package.swift",
        "Package.resolved",
        "core/Sources",
        "core/Tests",
        "platforms/macos/Sources",
        "platforms/macos/Tests",
        "platforms/macos/chromium/bridge",
        "platforms/ios/Sources",
        "platforms/ios/Tests",
    ]
    for item in git(ROOT, "ls-files", "--", *paths).splitlines():
        path = ROOT / item
        check(path.resolve() == path and path.is_file(), "Unexpected source link or missing file")
        dest = package / item
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, dest)
    ui = package / "platforms/macos/Sources/AvenUI"
    entry = ui / "AvenView.swift"
    original = entry.read_text()
    check(original.count(ENTRY) == 1, "Review the current Find call site")
    panel = "MacFindPanel(store: store)"
    if journey:
        stage_journey(ui)
        panel = "MacFindPanel(store: store, onPresentation: ChromiumFindJourney.presented)"
    entry.write_text(original.replace(ENTRY, ENTRY.replace("PageFindBar(store: store)", panel)))
    for source in [
        HERE / "MacFindPanel.swift",
        HERE / "MacFindBinding.swift",
        HERE.parent / "geometry/FindTemplates.swift",
        ROOT / "core/Sources/AvenCoreDesktopBridge/FindWireIntent.swift",
    ]:
        check(not (ui / source.name).exists(), "Duplicate Find source")
        shutil.copy2(source, ui / source.name)
    if tests:
        dest = package / "platforms/macos/Tests/AvenUITests/BrowserFindTests.swift"
        check(not dest.exists(), "Duplicate Find test")
        shutil.copy2(HERE / dest.name, dest)


def build(slot, tests, journey):
    revision = git(ROOT, "rev-parse", "HEAD")
    for repo, ref in [(ROOT, revision), (EIDOS, SDK), (CUSTOS, CUSTOS_REV)]:
        pin(repo, ref)
    archive = CUSTOS / "target/release/libcustos.a"
    custos_hash = sha(archive)
    record = slot / "receipt.json"
    host, combined = dependencies(slot)
    with tempfile.TemporaryDirectory(dir=slot) as tmp:
        package = Path(tmp) / "aven"
        (package.parent / "custos").symlink_to(CUSTOS.resolve(), target_is_directory=True)
        stage(package, tests, journey)
        options = [
            "--scratch-path",
            slot / "swift",
            "-j",
            "4",
            "--disable-automatic-resolution",
            "-Xswiftc",
            "-DAVEN_FIND_APPLE_TEMPLATES",
            "-Xswiftc",
            "-I",
            "-Xswiftc",
            host,
            "-Xlinker",
            host / "libEidosHost.a",
            "-Xlinker",
            combined,
        ]
        run(slot, "xcrun", "swift", "build", "--product", "AvenUI", *options, cwd=package)
        if tests:
            run(slot, "xcrun", "swift", "build", "--build-tests", *options, cwd=package)
    image = slot / "swift/arm64-apple-macosx/debug/libAvenUI.dylib"
    symbols = subprocess.check_output(["xcrun", "nm", "-gU", image], text=True).splitlines()
    for symbol in ["_aven_find_presented_create", "_eidos_app_create", "_eidos_ui_updates"]:
        check(sum(line.endswith(" T " + symbol) for line in symbols) == 1, "Invalid factory count: " + symbol)
    for repo, ref in [(ROOT, revision), (EIDOS, SDK), (CUSTOS, CUSTOS_REV)]:
        pin(repo, ref)
    check(custos_hash == sha(archive), "Custos changed during build")
    receipt = {
        "aven": revision,
        "eidos": SDK,
        "custos": CUSTOS_REV,
        "custos_archive": custos_hash,
        "host": sha(host / "libEidosHost.a"),
        "combined": sha(combined),
        "image": sha(image),
        "compiled_tests": tests,
        "chromium_journey": journey,
    }
    if tests:
        receipt["xctest"] = sha(image.parent / "AvenPackageTests.xctest/Contents/MacOS/AvenPackageTests")
    with tempfile.NamedTemporaryFile(mode="w", dir=slot, delete=False) as output:
        json.dump(receipt, output, indent=2)
        output.write("\n")
    Path(output.name).replace(record)
    print("Linked isolated AvenUI", json.dumps(receipt, sort_keys=True))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--build-tests", action="store_true")
    mode.add_argument("--chromium-journey", action="store_true")
    args = parser.parse_args()
    scratch = build_sessions.current(ROOT)
    if scratch is None:
        command = [sys.executable, "-B", str(Path(__file__).resolve()), *sys.argv[1:]]
        raise SystemExit(build_sessions.run(ROOT, "Mac Find probe", command))
    slot = scratch / "stage/find-browser"
    slot.mkdir(mode=0o700)
    common = build_sessions.common(ROOT)
    with ExitStack() as locks:
        for folder in sorted({common / ".local", ROOT / ".local"}):
            folder.mkdir(exist_ok=True)
            build_sessions.identity(folder)
            locks.enter_context(build_sessions.lease(folder, "engine-operation.lock"))
        build(slot, args.build_tests, args.chromium_journey)


if __name__ == "__main__":
    main()
