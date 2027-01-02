"""Supervise disposable Aven checks on a POSIX build host."""

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

if __package__:
    from .engine import managed_path
else:
    from engine import managed_path

ROOT = Path(__file__).resolve().parents[1]
GIB = 1024**3
LIMIT = 8 * GIB
RESERVE = 2 * GIB
AREAS = ("cargo", "swift", "stage", "tmp")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(root, *args):
    return subprocess.check_output(["git", "-C", root, *args], text=True).rstrip("\n")


def common(root):
    require(
        not any(key in os.environ for key in ("GIT_DIR", "GIT_COMMON_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")),
        "Unset Git path overrides",
    )
    require((root / ".git").exists(), "Expected a linked worktree or checkout root")
    directory = Path(git(root, "rev-parse", "--path-format=absolute", "--git-common-dir"))
    require(directory.name == ".git" and directory.resolve() == directory, "Expected a regular Git checkout")
    return directory.parent


def identity(path):
    info = path.lstat()
    require(stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid(), f"Unsafe directory: {path}")
    require(path.resolve(strict=True) == path, f"Redirected directory: {path}")
    return [info.st_dev, info.st_ino]


def storage(root):
    local = common(root) / ".local"
    local.mkdir(exist_ok=True)
    identity(local)
    store = local / "build-sessions"
    store.mkdir(mode=0o700, exist_ok=True)
    identity(store)
    require(not store.stat().st_mode & 0o077, f"Expected private directory: {store}")
    return store


@contextlib.contextmanager
def lease(store, name="lock"):
    with os.fdopen(os.open(store / name, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600), "r+") as lock:
        info = os.fstat(lock.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.getuid(), "Unsafe lock")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ValueError("Another worktree owns the build slot. Wait for its checks to finish.") from error
        yield lock


def write_record(path, record):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        json.dump(record, stream, sort_keys=True)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(stream.name, path)


def read_record(path):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)) as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.getuid(), "Unsafe receipt")
        return json.load(stream)


def usage(path):
    result = subprocess.run(["du", "-skx", path], capture_output=True, text=True, check=False)
    if result.returncode:
        # Cargo replaces temporary files while du walks them. Always recheck once stopped.
        if result.stderr and all("No such file or directory" in line for line in result.stderr.splitlines()):
            return None
        raise ValueError(f"Cannot measure {path}: {result.stderr}")
    return int(result.stdout.split()[0]) * 1024


def group_alive(group):
    try:
        os.killpg(group, 0)
    except ProcessLookupError:
        return False
    return True


def check_handles(lock, directory, inodes):
    # Require a positive control on the same local filesystem, even for an empty run.
    control = os.fstat(lock.fileno())
    result = subprocess.run(["lsof", "-nP", "-F0pDin"], capture_output=True, timeout=90, check=True)
    errors = result.stderr
    if sys.platform == "darwin":
        # macOS lsof may warn about a disconnected SMB guest volume. Only accept
        # the complete diagnostic with an explicitly different device number.
        warning = rb'lsof: WARNING: can\x27t stat\(\) smbfs file system /Volumes/[^\n]+\n      Output information may be incomplete\.\n      assuming "dev=([0-9a-fA-F]+)" from mount table\n'
        for match in re.finditer(warning, errors):
            require(int(match[1], 16) != control.st_dev, "Incomplete local open-file check")
        errors = re.sub(warning, b"", errors)
    require(not errors, "Incomplete open-file check. Inspect lsof diagnostics before retrying.")
    found = False
    prefix = os.fsencode(directory)
    for entry in result.stdout.split(b"\0\n"):
        fields = {part[:1]: part[1:] for part in entry.split(b"\0")}
        name = fields.get(b"n", b"")
        if name == prefix or name.startswith(prefix + b"/"):
            raise ValueError(f"Build files still open under {directory}")
        if b"D" in fields and b"i" in fields and int(fields[b"D"], 16) == control.st_dev:
            inode = int(fields[b"i"])
            require(inode not in inodes, f"Open build file under {directory}")
            found |= inode == control.st_ino
    require(found, "Open-file check missed the build lock")


def snapshot(directory, device):
    # Work only inside private compiler trees. Never descend into links or mounts.
    entries = {}
    links = {}

    def failed(error):
        raise error

    for parent, dirs, files in os.walk(directory, onerror=failed):
        for name in dirs + files:
            path = Path(parent) / name
            info = path.lstat()
            require(info.st_uid == os.getuid() and info.st_dev == device, f"Foreign entry: {path}")
            if stat.S_ISDIR(info.st_mode):
                require(not path.is_mount(), f"Mounted directory: {path}")
            elif stat.S_ISREG(info.st_mode):
                links[info.st_ino] = links.get(info.st_ino, info.st_nlink) - 1
            else:
                require(stat.S_ISLNK(info.st_mode), f"Unexpected file type: {path}")
            entries[path] = (info.st_ino, info.st_ctime_ns, info.st_size, info.st_mtime_ns)
    require(not any(links.values()), "Build files have external hard links")
    return entries


def verify(store, record):
    require(re.fullmatch(r"run-[a-z0-9_]{8}", record["name"]), "Invalid build receipt")
    device, _ = identity(store)
    require(record["parent"] == identity(store), "Changed storage directory")
    directory = store / record["name"]
    require(identity(directory) == record["directory"] and directory.stat().st_dev == device, "Changed session")
    require(set(record["areas"]) == set(AREAS), "Invalid session areas")
    children = list(directory.iterdir())
    if record.get("retiring") is not True:
        require({child.name for child in children} == set(AREAS), "Changed area or missing session directory")
    for child in children:
        require(child.name in AREAS and identity(child) == record["areas"][child.name], f"Changed area: {child}")
    return directory


def remove_verified(directory, entries, device, inode):
    # Unlink only the audited inventory. A new entry blocks rmdir. Never
    # resolve an intermediate link during removal, including on recovery.
    def remove(parent, path, expected):
        fd = os.open(path.name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent)
        try:
            info = os.fstat(fd)
            require((info.st_dev, info.st_ino) == (device, expected), f"Replaced directory: {path}")
            for name in os.listdir(fd):
                child = path / name
                current = os.stat(name, dir_fd=fd, follow_symlinks=False)
                stamp = entries.get(child)
                require(stamp and (device, stamp[0]) == (current.st_dev, current.st_ino), f"Changed entry: {child}")
                if stat.S_ISDIR(current.st_mode):
                    remove(fd, child, stamp[0])
                else:
                    # An earlier unlink of the same inode changes ctime.
                    require(current.st_size == stamp[2] and current.st_mtime_ns == stamp[3], f"Changed file: {child}")
                    os.unlink(name, dir_fd=fd)
            require(os.path.samestat(info, os.stat(path.name, dir_fd=parent, follow_symlinks=False)), "Moved directory")
            os.rmdir(path.name, dir_fd=parent)
        finally:
            os.close(fd)

    parent = os.open(directory.parent, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        remove(parent, directory, inode)
    finally:
        os.close(parent)


def reconcile(store, lock):
    path = store / "pending.json"
    if os.path.lexists(path):
        record = read_record(path)
        require(re.fullmatch(r"run-[a-z0-9_]{8}", record["name"]), "Invalid receipt")
        if record.get("retiring") and not os.path.lexists(store / record["name"]):
            require(record["parent"] == identity(store), "Invalid retirement")
            finish(store, path, record)
        else:
            retire(store, lock, record, path)
    require(not list(store.glob("run-*")), f"Unregistered session in {store}. Inspect before reuse.")


def retire(store, lock, record, path):
    directory = verify(store, record)
    group = record["group"]
    require(group is None or (type(group) is int and group > 1 and not group_alive(group)), "Build still running")
    entries = snapshot(directory, record["parent"][0])
    inodes = {item[0] for item in entries.values()} | {record["directory"][1]}
    check_handles(lock, directory, inodes)
    require(verify(store, record) == directory and snapshot(directory, record["parent"][0]) == entries, "Build changed")
    require(os.path.samestat(os.fstat(lock.fileno()), (store / "lock").lstat()), "Lease changed")
    record["retiring"] = True
    write_record(path, record)
    remove_verified(directory, entries, *record["directory"])
    require(not os.path.lexists(directory), f"Cleanup pending for {directory}")
    finish(store, path, record)


def finish(store, path, record):
    directory = store / record["name"]
    record["free_after"] = shutil.disk_usage(store).free
    write_record(store / "last.json", record)
    path.unlink()
    print(
        f"Retired {directory} · free bytes {record['free_before']} → {record['free_after']}",
        file=sys.stderr,
        flush=True,
    )


def environment(directory):
    env = os.environ.copy()
    env.pop("SWIFTPM_BUILD_DIR", None)
    env.update(
        PATH=managed_path(),
        CARGO_TARGET_DIR=str(directory / "cargo"),
        CARGO_BUILD_TARGET_DIR=str(directory / "cargo"),
        CARGO_BUILD_BUILD_DIR=str(directory / "cargo"),
        CARGO_INCREMENTAL="0",
        CARGO_PROFILE_DEV_DEBUG="0",
        CARGO_PROFILE_TEST_DEBUG="0",
        AVEN_BUILD_SCRATCH=str(directory),
        AVEN_TEST_SCRATCH=str(directory / "tmp"),
        PYTHONDONTWRITEBYTECODE="1",
        GIT_OPTIONAL_LOCKS="0",
        TMPDIR=str(directory / "tmp"),
        CLANG_MODULE_CACHE_PATH=str(directory / "tmp/clang"),
        SWIFTPM_MODULECACHE_OVERRIDE=str(directory / "tmp/swiftpm"),
    )
    return env


def measure(directory, record):
    used = usage(directory)
    if used is not None:
        record["peak_sample"] = max(record["peak_sample"], used)
        require(used <= LIMIT, f"Session exceeded {LIMIT // GIB} GiB. Split the checks.")
    require(shutil.disk_usage(directory).free >= RESERVE, "Build host reserve reached")


@contextlib.contextmanager
def cancellation():
    received = []
    handlers = {}
    for item in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        handlers[item] = signal.signal(item, lambda number, _: received.append(number))
    try:
        yield received
    finally:
        for item, handler in handlers.items():
            signal.signal(item, handler)


def execute(root, command, directory, record, received, timeout):
    # A killed supervisor must never leave an unrecorded producer. EOF before
    # the group is durable exits the child without starting the command.
    gate = "import os,sys\nif os.read(0,1)==b'1': os.execvp(sys.argv[1],sys.argv[1:])"
    if command[0] == "swift":
        command = [*command[:2], "--scratch-path", directory / "swift", *command[2:]]
    args = [sys.executable, "-I", "-S", "-c", gate, *command]
    deadline = time.monotonic() + timeout
    with subprocess.Popen(
        args, start_new_session=True, stdin=subprocess.PIPE, cwd=root, env=environment(directory)
    ) as job:
        try:
            record["group"] = job.pid
            write_record(directory.parent / "pending.json", record)
            job.stdin.write(b"1")
            job.stdin.close()
            sample = time.monotonic() + 3
            while job.poll() is None:
                if received:
                    return 128 + received[0]
                now = time.monotonic()
                require(now < deadline, "Build session timed out")
                if now >= sample:
                    measure(directory, record)
                    sample = time.monotonic() + 5
                time.sleep(0.15)
            if received:
                return 128 + received[0]
            return job.returncode if job.returncode >= 0 else 128 - job.returncode
        finally:
            if job.poll() is None:
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(job.pid, signal.SIGTERM)
                try:
                    job.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    with contextlib.suppress(ProcessLookupError):
                        os.killpg(job.pid, signal.SIGKILL)
                    job.wait()


def run(root, label, command, timeout=3600, *, cwd=None):
    store = storage(root)
    with lease(store) as lock, cancellation() as received:
        reconcile(store, lock)
        free = shutil.disk_usage(store).free
        require(free >= LIMIT + RESERVE, "Insufficient space for build and host reserve")
        revision = git(root, "rev-parse", "HEAD")
        branch = git(root, "rev-parse", "--abbrev-ref", "HEAD")
        changes = git(root, "diff", "HEAD", "--binary", "--no-ext-diff").encode()
        directory = Path(tempfile.mkdtemp(dir=store, prefix="run-"))
        for name in AREAS:
            (directory / name).mkdir(mode=0o700)
        record = dict(
            name=directory.name,
            directory=identity(directory),
            parent=identity(store),
            areas={name: identity(directory / name) for name in AREAS},
            tracked_diff=hashlib.sha256(changes).hexdigest(),
            task=branch,
            source=str(root),
            revision=revision,
            suite=label,
            supervisor=os.getpid(),
            free_before=free,
            group=None,
            peak_sample=0,
            result="interrupted",
        )
        pending = store / "pending.json"
        write_record(pending, record)
        print(f"Build session {directory} · {label} · {branch} · {revision}", file=sys.stderr, flush=True)
        try:
            require(not received, "Session cancelled before launch")
            code = execute(cwd or root, command, directory, record, received, timeout)
            measure(directory, record)
            require(
                git(root, "rev-parse", "HEAD") == revision
                and git(root, "diff", "HEAD", "--binary", "--no-ext-diff").encode() == changes,
                "Source changed during tests",
            )
            record["result"] = code
            return code
        finally:
            verify(store, record)
            write_record(pending, record)
            reconcile(store, lock)


def status(store):
    record = None
    print(f"{store} · {shutil.disk_usage(store).free / GIB:.2f} GiB free")
    if (store / "pending.json").exists():
        record = read_record(store / "pending.json")
        directory = verify(store, record)
        try:
            with lease(store):
                state = "Pending cleanup"
        except ValueError:
            state = "Active"
        print(f"{state}: {directory} · {usage(directory)} bytes")
        print(json.dumps(record, indent=2))
    else:
        print("No registered session")
        if (store / "last.json").exists():
            print("Last result:", json.dumps(read_record(store / "last.json"), indent=2))
    for item in store.glob("run-*"):
        if not record or item.name != record["name"]:
            print(f"Unregistered: {item}")


def checkouts(root):
    worktrees = git(root, "worktree", "list", "--porcelain", "-z").split("\0")
    return {Path(item[9:]) for item in worktrees if item.startswith("worktree ")}


def audit(root):
    # Discovery never grants deletion authority. Chromium is inventoried separately.
    roots = checkouts(root)
    skip = {
        ".git",
        "engines",
        "aven-windows-cross",
        "aven-linux-cross",
        "aven-windows-sdk",
        "linux-cross",
        "build-sessions",
    }
    found = {}
    for tree in sorted(roots):
        if not tree.is_dir() or tree.resolve() != tree:
            continue
        for folder, dirs, files in os.walk(tree):
            path = Path(folder)
            dirs[:] = [d for d in dirs if d not in skip and path / d not in roots]
            if ".rustc_info.json" in files or "build.db" in files:
                found[path] = usage(path) or 0
                dirs.clear()
    print(f"Unclassified compiler roots ({len(found)}). Report only. Sizes may overlap.")
    for folder, size in sorted(found.items(), key=lambda item: -item[1]):
        print(f"{size / GIB:7.2f} GiB  {folder}")


def current(root):
    """Only the group released by execute() owns this scratch directory."""
    if "AVEN_BUILD_SCRATCH" not in os.environ:
        return None
    store = storage(root)
    record = read_record(store / "pending.json")
    directory = verify(store, record)
    require(
        record["source"] == str(root)
        and record["group"] == os.getpgrp()
        and not record.get("retiring")
        and os.environ["AVEN_BUILD_SCRATCH"] == str(directory),
        "Unowned build session",
    )
    return directory


def direct(root, command, *, cwd=None):
    require(command and command[0] in ("cargo", "swift"), "Use run cargo or run swift")
    require(not any(arg.startswith("@") for arg in command), "Use explicit build arguments")
    if command[0] == "cargo":
        require(command[1:2] in (["test"], ["check"], ["build"]), "Expected cargo test, check or build")
        require(
            not any(
                arg.startswith(
                    ("--target-dir", "--build-dir", "--config", "--artifact-dir", "--out-dir", "--release", "--profile")
                )
                or re.match(r"^-[qv]*r", arg)
                for arg in command
            ),
            "Use session defaults for disposable Cargo checks",
        )
    else:
        require(command[1:2] in (["test"], ["build"]), "Expected swift test or build")
        require(
            not any(
                arg.startswith(
                    (
                        "--scratch-path",
                        "--build-path",
                        "--swift-sdks-path",
                        "--show-bin-path",
                        "--triple",
                        "--destination",
                        "--cache-path",
                        "--config-path",
                        "--security-path",
                        "--toolset",
                        "--package-cache-path",
                        "--skip-build",
                        "--configuration",
                        "-c",
                        "--disable-sandbox",
                    )
                )
                for arg in command
            ),
            "Use session scratch",
        )
        if sys.platform == "darwin" and command[1] == "test":
            flags = command[: command.index("--") if "--" in command else None]
            require(
                any(
                    flag == "--filter" and value and not value.startswith("-")
                    for flag, value in zip(flags, flags[1:], strict=False)
                ),
                "Select reviewed non-window tests with --filter",
            )
    return run(root, " ".join(command[:2]), command, cwd=cwd)


def main(*, check_adapter=None):
    if sys.argv[1:2] == ["run"]:
        return direct(ROOT, sys.argv[2:])
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("test", "status", "audit", "clean"))
    parser.add_argument("--source", type=Path, default=ROOT)
    parser.add_argument(
        "--suite",
        choices=("sync", "modules", "desktop", "adblock", "folio", "folio-sibling", "folio-host", "module-host"),
        default="sync",
    )
    parser.add_argument("--timeout", type=int, default=3600)
    args = parser.parse_args()
    root = args.source.resolve(strict=True)
    require(args.timeout > 0, "Use a positive timeout")
    require(
        Path(git(root, "rev-parse", "--show-toplevel")) == root and common(root) == common(ROOT),
        "Select an Aven worktree from the same clone",
    )
    if args.action == "test":
        require(root == ROOT or args.suite == "desktop", "Use --source only for reviewed desktop migration worktrees")
        if check_adapter:
            check_adapter(root, args.suite)
        if args.suite == "desktop":
            require((root / "tools/check_desktop_components.py").is_file(), "Select the migration worktree")
            # The migration runner reads SCRATCH in main and passes it to every helper.
            command = [
                sys.executable,
                "-c",
                'import os,sys,pathlib; sys.path.insert(0,"tools"); '
                'import check_desktop_components as runner; runner.SCRATCH=pathlib.Path(os.environ["AVEN_BUILD_SCRATCH"]); runner.main()',
            ]
        elif args.suite == "module-host":
            command = [sys.executable, "tools/build_modules.py", "--bundle", "modules/example", "--test-example"]
        elif args.suite == "folio-host":
            command = ["sh", "tools/folio-eidos/build.sh"]
        elif args.suite == "folio-sibling":
            command = ["sh", "tools/folio-eidos/check.sh"]
        elif args.suite == "folio":
            command = [os.environ.get("PYTHON") or "python3.14", "tools/folio_build.py", "--test"]
        else:
            crate = {"sync": "core/sync-provider", "modules": "modules", "adblock": "chromium/adblock"}[args.suite]
            command = ["cargo", "test", "--manifest-path", f"{crate}/Cargo.toml", "--locked", "--workspace"]
        return run(root, args.suite, command, args.timeout)
    store = storage(root)
    if args.action == "clean":
        with lease(store) as lock:
            reconcile(store, lock)
    else:
        if __package__:
            from . import chromium_host
        else:
            import chromium_host

        status(store)
        chromium_host.report(root, measure=args.action == "audit")
        if args.action == "audit":
            audit(root)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"Build session failed: {error}. Check build-status before reuse.")
