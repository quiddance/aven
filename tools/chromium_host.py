"""Check the reviewed Chromium pin and account for local engine storage."""

import base64
import contextlib
import json
import os
import subprocess
import sys
from pathlib import Path

if __package__:
    from . import build_sessions as sessions
    from . import chromium_metadata, engine, release_plan
else:
    import build_sessions as sessions
    import chromium_metadata
    import engine
    import release_plan

MAC = "engines"
TREES = (MAC, "aven-linux-cross", "aven-windows-cross")
PIN = release_plan.MAC.lock
MAIN = "refs/remotes/origin/main"
PENDING = "chromium-pending.json"


def active(root):
    """Use the reviewed Git blob. Neither HEAD nor a local candidate is a fallback."""
    common = sessions.common(root)
    sessions.require(
        sessions.git(common, "for-each-ref", "--format=%(refname)", MAIN) == MAIN,
        "Missing reviewed Chromium pin. Run git fetch origin main.",
    )
    pin = engine.validate_lock(json.loads(sessions.git(common, "show", f"{MAIN}:{PIN}")))
    return MAIN, pin


def pin_json(root):
    print(json.dumps(active(root)[1], sort_keys=True))


def require_pin(root, expected):
    sessions.require(active(root)[1] == expected, "Chromium pin changed or runtime is stale. Requalify before reuse.")


def local_roots(root, *, reporting=False):
    for tree in sorted(sessions.checkouts(root)):
        local = tree / ".local"
        if local.exists() or local.is_symlink():
            try:
                sessions.identity(local)
            except (OSError, ValueError) as error:
                if not reporting:
                    raise
                print(f"Skipped {local}: {error}")
                continue
            yield local


def slots(local, kind, *, reporting=False):
    directory = local / kind
    if directory.exists() or directory.is_symlink():
        sessions.identity(directory)
        for entry in sorted(directory.iterdir()):
            if entry.is_symlink() or entry.is_dir():
                try:
                    sessions.identity(entry)
                except (OSError, ValueError) as error:
                    if not reporting:
                        raise
                    print(f"Skipped {entry}: {error}")
                    continue
                yield entry


def revision(slot):
    src = slot / "src"
    if not src.exists() and not src.is_symlink():
        return None
    sessions.identity(src)
    if not (src / ".git").exists() and not (src / ".git").is_symlink():
        return None  # Never let Git fall through to the enclosing Aven repository.
    sessions.identity(src / ".git")
    return sessions.git(src, "--git-dir=.git", "rev-parse", "--verify", "HEAD")


def protected(local, head, pin):
    for name in ("accepted.json", "previous-accepted.json"):
        path = local / name
        if path.exists():
            lock = engine.validate_lock(sessions.read_record(path)["lock"])
            if lock["commit"] == head and release_plan.numeric(lock["version"], 4) < release_plan.numeric(
                pin["version"], 4
            ):
                return True
    return False


@contextlib.contextmanager
def operation(root, lock, *, explicit, action="sync"):
    """Serialize local engine CLI producers across the linked worktrees."""
    store = sessions.storage(root)
    with sessions.lease(store, "chromium.lock"):
        pending = store / PENDING
        if pending.exists() or pending.is_symlink():
            raise ValueError(f"Verify interrupted Chromium producer retirement before reuse: {pending}")
        ref, pin = active(root)
        candidate = lock != pin
        if candidate and (
            not explicit
            or lock["commit"] == pin["commit"]
            or release_plan.numeric(lock["version"], 4) <= release_plan.numeric(pin["version"], 4)
        ):
            raise ValueError(f"Expected Chromium {pin['version']} from {ref}. Review a newer candidate with --lock.")
        target = root / ".local" / MAC / lock["commit"]
        for local in local_roots(root):
            for slot in slots(local, MAC):
                head = revision(slot)
                if slot == target:
                    if head and head != lock["commit"]:
                        raise ValueError(f"Unexpected Chromium revision at {slot}")
                    continue
                if slot.name == lock["commit"] or head == lock["commit"]:
                    raise ValueError(f"Chromium slot already exists at {slot}. Coordinate with its owner.")
                if slot.name == pin["commit"] and head in (None, pin["commit"]):
                    continue
                if head is None and (slot / "prepared.json").is_file():
                    continue  # Retired checkout with receipts and no Git source.
                if head == slot.name and protected(local, head, pin):
                    continue
                if candidate or not target.exists():
                    raise ValueError(f"Review the existing Chromium staging slot before allocating another: {slot}")
        with producer(pending, target, lock, action):
            yield
            require_pin(root, pin)


@contextlib.contextmanager
def producer(pending, target, lock, action):
    # A killed parent drops its flock even if gclient or Ninja survives.
    # Record intent before any child starts. Leave it on interruption.
    record = dict(pid=os.getpid(), action=action, target=str(target), lock=lock)
    path = os.environ["PATH"]
    sessions.write_record(pending, record)
    try:
        os.environ["PATH"] = sessions.managed_path()
        yield
    except (OSError, ValueError):
        pending.unlink()
        raise
    # Even exit 1 can conceal a killed nested Ninja process. Keep the
    # receipt for every subprocess failure until retirement is verified.
    else:
        pending.unlink()
    finally:
        os.environ["PATH"] = path


def desktop_tools(root, pin):
    """Resolve the common pinned depot_tools even when PATH names another GN."""
    tools = sessions.common(root) / ".local/depot_tools"
    sessions.identity(tools)
    sessions.identity(tools / ".git")
    sessions.require(
        sessions.git(tools, "rev-parse", "--verify", "HEAD") == pin["depot_tools_commit"]
        and not sessions.git(tools, "status", "--porcelain", "--untracked-files=normal"),
        "Qualify the clean pinned depot_tools checkout before building",
    )
    for name in ("gn", "autoninja"):
        path = tools / name
        sessions.require(
            path.resolve() == path and path.is_file() and os.access(path, os.X_OK), f"Invalid {name} launcher"
        )
    return tools


def preview_source(root, config):
    source = Path(config["source"])
    sessions.require(
        config["qualified"] is True
        and source in sessions.checkouts(root)
        and sessions.common(source) == sessions.common(root)
        and engine.read_lock(source / PIN) == config["chromium"] == active(source)[1],
        "Review the qualified Linux preview checkout",
    )
    return source


@contextlib.contextmanager
def cross(root, platform, arch, src=None, *, qualified=None, compile_desktop=False):
    """Hold the Mac producer lease through staging, GN and compilation."""
    sessions.require(platform in ("linux", "windows") and arch in ("arm64", "x64"), "Unknown cross target")
    store = sessions.storage(root)
    with sessions.lease(store, "chromium.lock"):
        pending = store / PENDING
        sessions.require(not os.path.lexists(pending), f"Check interrupted Chromium producer: {pending}")
        _, pin = active(root)
        if qualified is not None:
            sessions.require(pin == qualified, "Requalify the Linux preview for the active pin")
        kind = f"aven-{platform}-cross"
        slot = sessions.common(root) / ".local" / kind / pin["version"].split(".")[0]
        if src is not None:
            sessions.require(
                src.absolute() == slot / "src", f"Expected the registered {platform} checkout at {slot}/src"
            )
        sessions.identity(slot)
        sessions.require(revision(slot) == pin["commit"], f"Wrong {platform} Chromium HEAD")
        for local in local_roots(root):
            for other in slots(local, kind):
                if other != slot and revision(other) == pin["commit"]:
                    raise ValueError(f"Duplicate {platform} checkout at {other}")
        target = slot / "src/out" / f"aven-{'win' if platform == 'windows' else platform}-{arch}"
        for path in (target.parent, target, slot / "src/aven_desktop"):
            if os.path.lexists(path):
                sessions.identity(path)
        tools = desktop_tools(root, pin) if compile_desktop else None
        with producer(pending, target, pin, f"{platform}-{arch}"):
            if tools:
                os.environ["PATH"] = str(tools) + os.pathsep + os.environ["PATH"]
            yield pin
            if tools:
                desktop_tools(root, pin)
            require_pin(root, pin)
            sessions.require(revision(slot) == pin["commit"], "Chromium source changed during the build")


def describe(label, lock, pin):
    state = "matches" if lock == pin else "DIFFERS"
    print(f"{label}: {lock['version']} {lock['commit']} ({state})")


def describe_worktree(root, pin):
    path = root / PIN
    try:
        sessions.require(path.resolve() == path and path.is_file(), "Invalid lock path")
        local = engine.read_lock(path)
    except (ValueError, OSError, TypeError):
        print("Worktree file unavailable or invalid. Local builds follow the reviewed pin.")
        return
    if local == pin:
        describe("Worktree", local, pin)
    else:
        print(f"Worktree file: {local['version']} {local['commit']} (local builds follow the reviewed pin)")


def report(root, *, measure=False):
    ref, pin = active(root)
    print(f"Chromium pin ({ref}): {pin['version']} {pin['commit']}")
    describe_worktree(root, pin)
    print("Engine storage · report only · source HEAD does not verify binaries")
    pending = sessions.common(root) / ".local/build-sessions" / PENDING
    if pending.exists() or pending.is_symlink():
        print(f"Active or interrupted Chromium operation: {pending}")
    seen = set()
    for local in local_roots(root, reporting=True):
        for name in (
            "accepted",
            "previous-accepted",
            "macos-arm64-build",
            "macos-build-rollback",
            "macos-build-pending",
        ):
            path = local / f"{name}.json"
            if path.exists() or path.is_symlink():
                try:
                    describe(path, engine.validate_lock(sessions.read_record(path)["lock"]), pin)
                except (ValueError, KeyError, TypeError, OSError):
                    print(f"Unverified receipt (skipped): {path}")
        for kind in TREES:
            try:
                inventory = list(slots(local, kind, reporting=True))
            except (OSError, ValueError) as error:
                print(f"Incomplete inventory for {local / kind}: {error}")
                continue
            for slot in inventory:
                try:
                    head = revision(slot)
                except (OSError, ValueError, subprocess.CalledProcessError) as error:
                    show_size(slot, f"unverified source ({error})", measure)
                    continue
                state = "no source HEAD"
                if head:
                    state = "matches" if head == pin["commit"] else f"other HEAD {head}"
                    if (kind, head) in seen:
                        state += " · duplicate"
                    seen.add((kind, head))
                show_size(slot, state, measure)
        verified = local / "verified"
        if verified.is_symlink():
            print(f"Skipped redirected snapshot directory: {verified}")
        elif verified.is_dir():
            sessions.identity(verified)
            show_size(verified, "protected snapshots", measure)


def show_size(path, state, measure):
    size = sessions.usage(path) if measure else None
    prefix = ""
    if measure:
        prefix = "busy" if size is None else f"{size / sessions.GIB:7.2f} GiB"
    print(f"  {prefix}  {state}  {path}")


def published(ref):
    from release_flow import api

    entry = api(f"contents/{PIN}?ref={ref}")
    return engine.validate_lock(json.loads(base64.b64decode(entry["content"])))


def check(root):
    from release_flow import pages

    ref, pin = active(root)
    print(f"Chromium pin ({ref}): {pin['version']} {pin['commit']}")
    describe_worktree(root, pin)
    upstream = published("main")
    describe("Aven main", upstream, pin)
    tag = release_plan.previous_tag(pages("releases"))
    if tag:
        describe(f"Aven Stable {tag}", published(tag), pin)
    else:
        print("No published Aven Stable tag")
    shares = chromium_metadata.stable_rollouts()
    version = chromium_metadata.latest_mac_version(shares)
    for number, fraction in shares.items():
        if release_plan.numeric(number, 4) > release_plan.numeric(version, 4):
            print(f"Limited rollout: {number} ({fraction:.2%})")
    commit = chromium_metadata.release_commit(version)
    before, after = (release_plan.numeric(v, 4) for v in (upstream["version"], version))
    if after == before and commit != upstream["commit"]:
        raise ValueError("Stable tag differs from the reviewed Chromium commit")
    if after > before:
        action = "review patch" if after[:3] == before[:3] else "review migration"
    else:
        action = "matches main" if after == before else "main ahead · keep pin"
    print(f"Broad Mac ARM64 Stable: {version} {commit} · {action}")
    if pin != upstream:
        raise ValueError("Local pin differs from Aven main. Fetch origin main and review before building.")
    require_pin(root, pin)


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["--pin"]:
            pin_json(engine.ROOT)
        else:
            check(engine.ROOT)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"Chromium check failed: {error}")
