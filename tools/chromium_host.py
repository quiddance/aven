"""Check the reviewed Chromium pin and account for local engine storage."""

import base64
import contextlib
import json
import os
import subprocess
import sys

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
    # Use a committed pin even when the caller has edited its candidate lock.
    ref = MAIN if sessions.git(root, "for-each-ref", "--format=%(refname)", MAIN) == MAIN else "HEAD"
    pin = engine.validate_lock(json.loads(sessions.git(sessions.common(root), "show", f"{ref}:{PIN}")))
    return ref, pin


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
        # A killed parent drops its flock even if gclient or Ninja survives.
        # Record intent before any child starts. Leave it on interruption.
        record = dict(pid=os.getpid(), action=action, target=str(target), lock=lock)
        sessions.write_record(pending, record)
        try:
            yield
        except (OSError, ValueError):
            pending.unlink()
            raise
        except subprocess.CalledProcessError as error:
            if 0 < error.returncode < 128:
                pending.unlink()
            raise
        else:
            pending.unlink()


def describe(label, lock, pin):
    state = "matches" if lock == pin else "DIFFERS"
    print(f"{label}: {lock['version']} {lock['commit']} ({state})")


def report(root, *, measure=False):
    ref, pin = active(root)
    print(f"Chromium pin ({ref}): {pin['version']} {pin['commit']}")
    describe("Worktree", engine.read_lock(root / PIN), pin)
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
    caller = engine.read_lock(root / PIN)
    describe("Worktree", caller, pin)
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
    if caller != pin:
        raise ValueError("Worktree lock differs from the reviewed pin. Check the task checkout before building.")


if __name__ == "__main__":
    try:
        check(engine.ROOT)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"Chromium check failed: {error}")
