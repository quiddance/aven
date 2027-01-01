"""Build the opt-in AvenUI Find candidate in isolation. Never install or launch it."""

import argparse
import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
from contextlib import ExitStack
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
EIDOS = ROOT.parent / "eidos"
CUSTOS = ROOT.parent / "custos"
SLOT = ROOT / ".local/find-browser"
SDK = "1480c27978bf5123f335c45a55200d7fb4dd0450"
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


def isolated_env():
    allowed = ("PATH", "HOME", "TMPDIR", "DEVELOPER_DIR", "CARGO_HOME", "RUSTUP_HOME")
    return {
        **{k: os.environ[k] for k in allowed if k in os.environ},
        "CARGO_BUILD_JOBS": "4",
        "CARGO_INCREMENTAL": "0",
        "CARGO_PROFILE_DEV_DEBUG": "0",
    }


def run(*args, cwd=ROOT):
    subprocess.run(args, cwd=cwd, env=isolated_env(), check=True)


def dependencies():
    host = SLOT / "host"
    host.mkdir(exist_ok=True)
    shutil.copyfile(EIDOS / "include/eidos_ui.h", host / "eidos_ui.h")
    (host / "module.modulemap").write_text('module EidosBridge { header "eidos_ui.h" export * }\n')
    sources = sorted(p for p in (EIDOS / "backends/apple").glob("*.swift") if p.name != "main.swift")
    run(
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
        SLOT / "cargo",
    )
    return host, SLOT / "cargo/aarch64-apple-darwin/debug/libaven_combined_probe.a"


def stage(package, tests):
    # Materialize only the tracked Swift package inputs. Never edit the user's checkouts.
    paths = [
        "Package.swift",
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
    entry.write_text(original.replace(ENTRY, ENTRY.replace("PageFindBar", "MacFindPanel")))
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


def build(tests):
    revision = git(ROOT, "rev-parse", "HEAD")
    for repo, ref in [(ROOT, revision), (EIDOS, SDK), (CUSTOS, CUSTOS_REV)]:
        pin(repo, ref)
    archive = CUSTOS / "target/release/libcustos.a"
    custos_hash = sha(archive)
    record = SLOT / "receipt.json"
    record.unlink(missing_ok=True)
    host, combined = dependencies()
    with tempfile.TemporaryDirectory(dir=SLOT) as tmp:
        package = Path(tmp) / "aven"
        (package.parent / "custos").symlink_to(CUSTOS.resolve(), target_is_directory=True)
        stage(package, tests)
        options = [
            "--scratch-path",
            SLOT / "swift",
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
        run("xcrun", "swift", "build", "--product", "AvenUI", *options, cwd=package)
        if tests:
            run("xcrun", "swift", "build", "--build-tests", *options, cwd=package)
    image = SLOT / "swift/arm64-apple-macosx/debug/libAvenUI.dylib"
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
    }
    if tests:
        receipt["xctest"] = sha(image.parent / "AvenPackageTests.xctest/Contents/MacOS/AvenPackageTests")
    with tempfile.NamedTemporaryFile(mode="w", dir=SLOT, delete=False) as output:
        json.dump(receipt, output, indent=2)
        output.write("\n")
    Path(output.name).replace(record)
    print("Linked isolated AvenUI", receipt["image"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build-tests", action="store_true")
    args = parser.parse_args()
    SLOT.mkdir(parents=True, exist_ok=True)
    check(SLOT.resolve() == SLOT, "Expected isolated build slot")
    common = Path(git(ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir")).parent
    with ExitStack() as locks:
        for folder in sorted({common / ".local", ROOT / ".local"}):
            guard = locks.enter_context((folder / "engine-operation.lock").open("a"))
            fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
        build(args.build_tests)


if __name__ == "__main__":
    main()
