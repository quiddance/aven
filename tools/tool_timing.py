"""Opt-in, aggregate-only command timing for local macOS and Linux worktrees."""

import argparse
import json
import os
import signal
import subprocess
import sys
import time
from contextlib import ExitStack, contextmanager
from datetime import datetime, timezone
from pathlib import Path

if os.name == "posix":
    import fcntl

FAMILIES = ("all", "git", "search", "style", "test", "build", "benchmark", "other")
CACHES = ("unknown", "cold", "warm")
DAY = 86400
WINDOW = 14 * DAY
RETENTION = WINDOW + 7 * DAY
TIMING_ERRORS = (OSError, ValueError, KeyError, TypeError, OverflowError, subprocess.CalledProcessError)


def directory():
    git = subprocess.check_output(
        ["git", "rev-parse", "--path-format=absolute", "--git-common-dir"], text=True, stderr=subprocess.DEVNULL
    )
    common = Path(git.rstrip("\n"))
    if common.name != ".git":
        raise ValueError("Use an ordinary local clone or linked worktree")
    return common.parent / ".local" / "tool-timing"


def save(path, state):
    if not state:
        path.unlink(missing_ok=True)
        return
    pending = path.with_suffix(".pending")
    try:
        with pending.open("x") as out:
            os.fchmod(out.fileno(), 0o600)
            json.dump(state, out)
        os.replace(pending, path)
    finally:
        pending.unlink(missing_ok=True)


@contextmanager
def transaction(root, guard):
    # Byte zero protects the read-modify-write. It is never held across the command.
    fcntl.lockf(guard, fcntl.LOCK_EX, 1)
    try:
        path = root / "totals.json"
        if path.is_symlink():
            raise ValueError("Invalid timing file")
        # A forced stop during an atomic update can leave at most this one staging file.
        path.with_suffix(".pending").unlink(missing_ok=True)
        previous = path.read_bytes() if path.exists() else None
        state = json.loads(previous) if previous else {}
        if not isinstance(state, dict) or (state and not isinstance(state.get("totals"), dict)):
            raise ValueError("Invalid timing state")
        now = time.time()
        if state and now >= state["start"] + RETENTION:
            state.clear()
        yield state, now
        if previous != (json.dumps(state).encode() if state else None):
            save(path, state)
    finally:
        fcntl.lockf(guard, fcntl.LOCK_UN, 1)


def bucket(state, family):
    return state["totals"].setdefault(
        family,
        dict(
            runs=0,
            failures=0,
            retries=0,
            cpu_s=0,
            peak_bytes=0,
            sum_ns=0,
            wall_ns=0,
            lock_samples=0,
            lock_ms=0,
            unknown=0,
            cold=0,
            warm=0,
        ),
    )


def activity_offset(state, name):
    # A stopped window may still have live wrappers. Reserve distinct lock ranges per window.
    # POSIX record locks past EOF do not allocate storage or extend the guard file.
    return int(state["start"] * 1_000_000) * len(FAMILIES) + FAMILIES.index(name) + 1


def alone(guard, offset):
    # A shared byte lock lives only while a wrapper is active. The OS releases it even on a crash.
    try:
        fcntl.lockf(guard, fcntl.LOCK_EX | fcntl.LOCK_NB, 1, offset)
    except (BlockingIOError, PermissionError):
        return False
    return True


def begin(state, guard, family, tick):
    for name in ("all", family):
        row = bucket(state, name)
        offset = activity_offset(state, name)
        if alone(guard, offset) or "since" not in row:
            row["since"] = tick
        fcntl.lockf(guard, fcntl.LOCK_SH, 1, offset)


def finish(state, guard, args, start, end, code, usage):
    for name in ("all", args.family):
        row = bucket(state, name)
        # Charge each shared interval to the first finisher, even for nested overlaps.
        row["wall_ns"] += end - row["since"]
        offset = activity_offset(state, name)
        if alone(guard, offset):
            del row["since"]
        else:
            row["since"] = end
        fcntl.lockf(guard, fcntl.LOCK_UN, 1, offset)
        row["runs"] += 1
        row["failures"] += int(code != 0)
        row["retries"] += int(args.retry)
        row[args.cache] += 1
        row["sum_ns"] += end - start
        if usage:
            row["cpu_s"] += usage.ru_utime + usage.ru_stime
            scale = 1 if sys.platform == "darwin" else 1024
            row["peak_bytes"] = max(row["peak_bytes"], usage.ru_maxrss * scale)


def execute(command):
    # Inherit descriptors directly. Never capture or parse the child's streams.
    try:
        pid = os.posix_spawnp(command[0], command, dict(os.environ, AVEN_TIMING_OFF="1"), setsigdef=(signal.SIGPIPE,))
    except OSError as error:
        print(error.strerror, file=sys.stderr)
        return (127 if isinstance(error, FileNotFoundError) else 126), None

    def forward(signum, frame):
        try:
            os.kill(pid, signum)
        except ProcessLookupError:
            pass

    saved = {sig: signal.signal(sig, forward) for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)}
    try:
        _, status, usage = os.wait4(pid, 0)
    finally:
        for sig, handler in saved.items():
            signal.signal(sig, handler)
    code = os.waitstatus_to_exitcode(status)
    return (128 - code if code < 0 else code), usage


def report(state, now):
    if not state:
        print("Local timing is off.")
        return
    end = state["start"] + WINDOW
    status = "active" if now < end else "complete"
    print(f"Sample {status}. Cutoff {datetime.fromtimestamp(end, timezone.utc).isoformat()}")
    print("family runs failed retries cold warm unknown wall_s sum_s cpu_s peak_MiB lock_samples lock_ms")
    for name, row in sorted(state["totals"].items()):
        print(
            name,
            row["runs"],
            row["failures"],
            row["retries"],
            row["cold"],
            row["warm"],
            row["unknown"],
            round(row["wall_ns"] / 1e9, 4),
            round(row["sum_ns"] / 1e9, 4),
            round(row["cpu_s"], 4),
            round(row["peak_bytes"] / 2**20, 2),
            row["lock_samples"],
            row["lock_ms"] if row["lock_samples"] else "-",
        )


def prepare(stack, args):
    if os.environ.get("AVEN_TIMING_OFF") and args.action in ("start", "run", "lock"):
        return
    root = directory()
    if root.parent.is_symlink() or root.is_symlink():
        raise ValueError("Expected a private timing directory")
    if args.action == "start":
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if not root.exists():
        if args.action in ("stop", "report"):
            report({}, 0)
        return
    info = root.stat()
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("Expected a private timing directory")
    fd = os.open(root / "guard", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    guard = stack.enter_context(os.fdopen(fd, "r+b"))
    with transaction(root, guard) as (state, now):
        if args.action == "stop":
            state.clear()
            return report(state, now)
        if args.action == "start" and not state:
            state.update(start=now, totals={})
        if args.action in ("start", "report"):
            return report(state, now)
        if not state or not state["start"] <= now < state["start"] + WINDOW:
            return
        if args.action == "lock":
            for name in ("all", args.family):
                row = bucket(state, name)
                row["lock_samples"] += 1
                row["lock_ms"] += args.ms
            return
        window = state["start"]
        start = time.monotonic_ns()
        begin(state, guard, args.family, start)
    return root, guard, window, start


def invoke(args):
    with ExitStack() as stack:
        try:
            sample = prepare(stack, args)
        except TIMING_ERRORS:
            stack.close()
            if args.action != "run":
                raise SystemExit("Cannot access the local timing sample.") from None
            print("Local timing unavailable. Running without measurement.", file=sys.stderr)
            sample = None
        if args.action != "run":
            return

        # Keep execution outside both accounting error handlers. Never retry a child.
        code, usage = execute(args.command)
        if sample:
            root, guard, window, start = sample
            try:
                with transaction(root, guard) as (state, now):
                    if state.get("start") == window and window <= now < window + WINDOW:
                        finish(state, guard, args, start, time.monotonic_ns(), code, usage)
            except TIMING_ERRORS:
                print("Timing update failed. Keeping the command result.", file=sys.stderr)
        return code


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    actions = parser.add_subparsers(dest="action", required=True)
    for name in ("start", "report", "stop"):
        actions.add_parser(name)
    lock = actions.add_parser("lock")
    lock.add_argument("family", choices=FAMILIES[1:])
    lock.add_argument("ms", type=int)
    run = actions.add_parser("run")
    run.add_argument("--retry", action="store_true")
    run.add_argument("--cache", choices=CACHES, default="unknown")
    run.add_argument("family", choices=FAMILIES[1:])
    run.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if args.action == "run" and not args.command:
        parser.error("Expected a command")
    if args.action == "lock" and not 0 <= args.ms <= WINDOW * 1000:
        parser.error("Lock wait is outside the sample window")
    if sys.platform not in ("linux", "darwin"):
        parser.error("Local timing requires Linux or macOS")
    return invoke(args)


if __name__ == "__main__":
    sys.exit(main())
