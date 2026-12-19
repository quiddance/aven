"""Choose PR checks from the tested merge tree, without opening a private cache."""

import json
import os
import subprocess
from pathlib import Path

import release_plan as rp


def touches(paths, roots):
    return any(path == root or path.startswith(root + "/") for path in paths for root in roots)


def engine_route(before, after, changed):
    if before == after:
        return "incremental native build" if changed else "reuse cached engine"
    old, new = (rp.numeric(pin["version"], 4) for pin in (before, after))
    if old[:3] == new[:3] and new > old and before["depot_tools_commit"] == after["depot_tools_commit"]:
        return "incremental Chromium patch"
    return "cold build review"


def classify(paths):
    all_jobs = touches(
        paths,
        (
            ".github/workflows/ci.yml",
            ".github/workflows/swift-tests.yml",
            "tools/ci_swift.py",
            "tools/ci_plan.py",
            "tools/tests/test_ci_plan.py",
        ),
    )
    core = all_jobs or touches(
        paths,
        (
            "core",
            "Package.swift",
            "Package.resolved",
            "platforms/desktop/prototype",
            ".github/workflows/portable-core.yml",
        ),
    )
    native = touches(paths, rp.MAC.native)
    vpn = all_jobs or touches(
        paths, ("network/vpn", "tools/vpn_smoke.py", "tools/tests/test_vpn_smoke.py", ".github/workflows/vpn.yml")
    )
    updater = all_jobs or touches(
        paths,
        (
            "updater",
            "tools/package_update.py",
            "tools/tests/test_macos_update_package.py",
            "tools/tests/test_windows_updater_package.py",
        ),
    )
    mac = (
        core
        or native
        or updater
        or vpn
        or touches(paths, ("platforms/macos", "platforms/ios", "assets/aven-icon", "tools/macos_application.swift"))
    )
    return dict(
        core=core,
        mac=mac,
        vpn=vpn,
        updater=updater,
        native=all_jobs or native,
        adblock=all_jobs or touches(paths, ("chromium/adblock",)),
        tooling=all_jobs or touches(paths, ("tools", "Makefile", ".github/workflows")),
    )


def changes(base, head):
    raw = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", base, head])
    return [os.fsdecode(p) for p in raw.split(b"\0") if p]


def main():
    head = rp.git("rev-parse", "HEAD")
    base = os.environ["BASE"]
    if not base or base == "0" * 40:
        base = rp.git("rev-parse", "HEAD^1")
    paths = changes(base, head)
    jobs = classify(paths)
    if os.environ["GITHUB_EVENT_NAME"] == "workflow_dispatch":
        jobs = dict.fromkeys(jobs, True)
    before, after = rp.lock_at(base), rp.lock_at(head)
    native = touches(paths, rp.MAC.native)
    route = engine_route(before, after, native)
    if before != after:
        from chromium_roll import resolve

        if resolve(after["version"]) != after["commit"]:
            raise ValueError("Chromium tag does not match the proposed commit")
    selected = ", ".join(name for name, run in jobs.items() if run) or "metadata only"
    summary = (
        f"### Build checks\n\nSelected checks — {selected}\n\n"
        f"Chromium {after['version']} — {route} assuming a compatible cache on the base revision. "
        "The private build verifies the actual cache and toolchain. PRs never compile Chromium.\n"
    )
    print(summary)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as out:
        out.write(summary)
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
        print("jobs=" + json.dumps(jobs, separators=(",", ":")), file=out)


if __name__ == "__main__":
    main()
