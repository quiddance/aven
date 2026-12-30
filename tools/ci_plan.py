"""Choose PR checks from the tested merge tree, without opening a private cache."""

import argparse
import json
import os
import subprocess
from pathlib import Path

import release_plan as rp
from ci_timing import actions


def touches(paths, roots):
    return any(path == root or path.startswith(root + "/") for path in paths for root in roots)


def is_documentation(path):
    # Release fragments, generated notes and bundled notices are also Markdown.
    if path.startswith(("docs/", "assets/readme/")):
        return path.endswith((".md", ".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg"))
    if path.endswith(".md") and ("/" not in path or path.startswith(("plans/", "advisor-plans/"))):
        return True
    return path == ".github/pull_request_template.md" or (
        path.startswith(("platforms/", "tools/", "core/", "assets/")) and path.endswith("/README.md")
    )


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
            "tools/ci_swift.py",
            "tools/ci_plan.py",
            "tools/ci_timing.py",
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
    native_checks = touches(
        paths,
        (
            "platforms/windows/args.gn",
            "platforms/windows/chromium/platform_codecs.patch",
            "platforms/windows/Tests/pdf_viewer_test.cc",
            "platforms/windows/Tests/pdf_viewer_test.py",
            "platforms/windows/Tests/zoom_shortcuts_test.py",
            "platforms/windows/WinUI/PdfToolbar.h",
            "platforms/windows/chromium/pdf_native.h",
            "platforms/windows/chromium/aven_pdf.h",
            "platforms/windows/chromium/pdf_bridge.h",
            "platforms/desktop/build.py",
            "tools/fixtures/media-probe.mjs",
            "tools/fixtures/protected-media.html",
            "tools/fixtures/native-audio.aac",
            "tools/fixtures/native-media.mp4",
            "tools/media_probe.py",
            "tools/tests/media_probe.test.mjs",
            "tools/tests/test_media_probe.py",
            "tools/tests/test_platform_media.py",
        ),
    )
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
        or touches(
            paths,
            (
                "tools/folio-eidos/pins.json",
                "platforms/macos",
                "platforms/ios",
                "assets/aven-icon",
                "tools/macos_application.swift",
                "tools/macos_private_space.py",
            ),
        )
    )
    return dict(
        core=core,
        mac=mac,
        folio=all_jobs
        or touches(
            paths,
            (
                "Package.swift",
                "tools/folio-eidos",
                "core/folio-files",
                "tools/folio_build.py",
                "tools/engine.py",
                "platforms/macos/Sources/CAvenFolio",
                "platforms/macos/Sources/AvenKit/AvenStore.swift",
                "platforms/macos/Sources/AvenUI/AvenWindow.swift",
                "platforms/macos/Sources/AvenUI/EngineSmoke.swift",
            ),
        )
        or any("Folio" in Path(path).name and path.startswith(("core/", "platforms/macos/")) for path in paths),
        vpn=vpn,
        updater=updater,
        native=all_jobs or native or native_checks,
        adblock=all_jobs or touches(paths, ("chromium/adblock",)),
        tooling=all_jobs or touches(paths, ("tools", "Makefile", ".github/workflows")),
    )


def changes(base, head):
    raw = subprocess.check_output(["git", "diff", "--no-renames", "--name-only", "-z", base, head])
    return [os.fsdecode(p) for p in raw.split(b"\0") if p]


def pending_paths(base, head):
    """Replay first-parent changes since the last successful main push, even across reverts."""
    history = rp.git("rev-list", "--first-parent", "--max-count=101", head).splitlines()[1:]
    if base not in history or os.environ.get("GITHUB_REPOSITORY", rp.REPO).lower() != rp.REPO:
        return None
    try:
        runs = actions("workflows/ci.yml/runs?branch=main&event=push&status=success&per_page=20")
        green = {
            run["head_sha"]
            for run in runs["workflow_runs"]
            if run["event"] == "push" and run["head_branch"] == "main" and run["conclusion"] == "success"
        }
    except (KeyError, TypeError, ValueError, OSError, subprocess.SubprocessError):
        print("::warning::Cannot read successful main runs. Selecting every check.")
        return None
    anchor = next((sha for sha in history[history.index(base) :] if sha in green), None)
    if not anchor:
        return None
    raw = subprocess.check_output(
        [
            "git",
            "log",
            "--first-parent",
            "--diff-merges=first-parent",
            "--no-renames",
            "--name-only",
            "--format=",
            "-z",
            f"{anchor}..{head}",
        ]
    )
    return anchor, {os.fsdecode(p) for p in raw.split(b"\0") if p}


def documentation_only(paths):
    return bool(paths) and all(map(is_documentation, paths))


def engine_summary(base, head, paths):
    before = rp.lock_at(base) if base else None
    after = rp.lock_at(head)
    native = touches(paths, rp.MAC.native)
    route = "unknown cache baseline"
    if before:
        route = engine_route(before, after, native) + " assuming a compatible cache on the base revision"
    if before != after or rp.MAC.lock in paths:
        from chromium_roll import resolve

        if resolve(after["version"]) != after["commit"]:
            raise ValueError("Chromium tag does not match the proposed commit")
    return (
        f"Chromium {after['version']} — {route}. "
        "The private build verifies the actual cache and toolchain. PRs never compile Chromium.\n"
    )


def main(*, scope_only=False):
    head = rp.git("rev-parse", "HEAD")
    event = os.environ["GITHUB_EVENT_NAME"]
    base = os.environ["BASE"]
    full = event == "workflow_dispatch"
    note = ""
    previous = None
    if event == "push" and not scope_only:
        pending = pending_paths(base, head)
        if pending is None:
            full = True
            note = "No verified main baseline. Running every check.\n"
            # With no trusted baseline, verify the tip tag even if the last commit was docs only.
            base = None
            paths = []
        else:
            anchor, paths = pending
            current = changes(base, head)
            paths.update(current)
            previous = classify([] if documentation_only(current) else current)
            base = anchor
    else:
        if not base or base == "0" * 40:
            base = rp.git("rev-parse", "HEAD^1")
        paths = changes(base, head)
    docs_only = not full and documentation_only(paths)
    output = Path(os.environ["GITHUB_OUTPUT"])
    if scope_only:
        with output.open("a") as out:
            print(f"docs_only={str(docs_only).lower()}", file=out)
        if docs_only:
            print("Documentation only. Skipping release checks.")
        return

    if docs_only:
        jobs = classify([])
        summary = "### Documentation only\n\nNo builds or tests selected.\n"
    else:
        jobs = classify(paths)
        if full:
            jobs = dict.fromkeys(jobs, True)
        selected = ", ".join(name for name, run in jobs.items() if run) or "metadata only"
        summary = f"### Build checks\n\nSelected checks — {selected}\n\n" + engine_summary(base, head, paths)
    if previous is not None:
        added = ", ".join(k for k, enabled in jobs.items() if enabled and not previous[k])
        note = f"Last successful main push `{base}`. Additional checks — {added or 'none'}.\n"
    summary += "\n" + note
    print(summary)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as out:
        out.write(summary)
    with output.open("a") as out:
        print("jobs=" + json.dumps(jobs, separators=(",", ":")), file=out)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--scope-only", action="store_true", help="Only report whether release checks can be skipped")
    main(scope_only=parser.parse_args().scope_only)
