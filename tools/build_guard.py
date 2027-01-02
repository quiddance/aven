"""Dispatch commands from the private, installed Aven host guard. No worktree imports."""

import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_sessions as sessions

HERE = Path(__file__).resolve().parent

NATIVE = ("ninja", "autoninja", "siso", "gn", "gclient")
TOOLS = ("cargo", "swift", "swift-test", "swift-build", "xcrun", "make", *NATIVE)
TARGETS = {"build-test": "test", "build-clean": "clean", "build-audit": "audit", "build-status": "status"}


def checkout(common, cwd, args, *, scripts=()):
    """Include nested SDK/Chromium directories and manifests named from elsewhere."""
    paths = [cwd, *scripts]
    for i, arg in enumerate(args):
        key, equal, value = arg.partition("=")
        if key in ("--manifest-path", "--package-path", "-C", "--directory", "--chdir"):
            if not equal and i + 1 < len(args):
                value = args[i + 1]
            paths.append((cwd / value).resolve())
        elif arg.startswith("-C") and len(arg) > 2:
            paths.append((cwd / arg[2:]).resolve())
    # A Git hook or IDE may pass repository overrides. Discover only the
    # registered clone and reject such overrides for managed work below.
    raw = subprocess.check_output(
        ["git", "-C", common, "worktree", "list", "--porcelain", "-z"],
        env={k: v for k, v in os.environ.items() if not k.startswith("GIT_")},
        text=True,
    )
    roots = {Path(item[9:]) for item in raw.split("\0") if item.startswith("worktree ")}
    matches = set()
    for path in paths:
        for parent in (path, *path.parents):
            if parent in roots:
                matches.add(parent)
                break
    if len(matches) > 1:
        raise ValueError("Use one Aven source worktree per command")
    if not matches:
        return None
    root = matches.pop()
    sessions.require(sessions.common(root) == common, "Unregistered Aven checkout")
    return root


def probe(tool, args):
    if not args:
        return tool in ("swift", "cargo")
    if args in (["-V"], ["--version"], ["-vV"], ["-version"], ["--help"], ["-h"]):
        return True
    if tool == "cargo":
        return args[0] in ("metadata", "fetch", "tree", "locate-project", "fmt", "help", "version", "search")
    if tool == "swift":
        return args[0] in ("-print-target-info", "help", "--help", "format")
    if tool == "gn":
        return (
            args[0] in ("args", "desc", "ls", "refs", "help")
            and "--args" not in " ".join(args)
            and (args[0] != "args" or "--list" in args)
        )
    return tool == "gclient" and args[0] in ("revinfo", "status", "help")


def qualified_preview(root):
    """Keep a frozen preview adapter intact and lock its actual source checkout."""
    import chromium_host

    path = root / ".local/linux-cross/preview-qualification.json"
    sessions.identity(path.parent)
    config = sessions.read_record(path)
    source = chromium_host.preview_source(root, config)
    adapter = root / "tools/linux_run.py"
    sessions.require(
        adapter.resolve() == adapter
        and hashlib.sha256(adapter.read_bytes()).hexdigest() == config["baseline"]["tools/linux_run.py"],
        "Requalify the Linux preview adapter",
    )
    print(f"Using the qualified Linux preview source at {source}", flush=True)
    start_preview_driver(root)
    return 0


def start_preview_driver(root):
    # Keep the qualified builder and guest-side adapter. Use the installed
    # host driver so it can recheck the pin before any guest handoff.
    driver = (
        "import sys,pathlib; sys.path.insert(0,sys.argv[1]); import linux_run; "
        "linux_run.ROOT=pathlib.Path.cwd(); linux_run.main(['--build'])"
    )
    subprocess.run([sys.executable, "-I", "-B", "-S", "-c", driver, HERE], cwd=root, check=True)


# QUI-898 at 2c806db1 is the one pre-resolver producer with interruption-safe
# receipts. Older producers can release the lease while Ninja is still running.
LEGACY = {
    "engine.py": "09e6cc13b1c90830cc9eee564933a37fea78b408fdb05cd75f2d8a0d158d7e27",
    "chromium_host.py": "fab5020c39ae78e42d83238aa32145b63be4fed437b9bff2a9901510e54fe348",
    "build_sessions.py": "55163084ab74d8b91568ba11dd3971274957b263c9dbdd395ea868e398ea182c",
}


def require_legacy(root):
    for name, digest in LEGACY.items():
        path = root / "tools" / name
        sessions.require(
            path.is_file() and path.resolve() == path and hashlib.sha256(path.read_bytes()).hexdigest() == digest,
            "Unqualified legacy producer. Use a current Aven worktree.",
        )


def managed_engine(root, action):
    """Pass a private reviewed lock to compatible legacy CLIs. Never edit their checkout."""
    import chromium_host

    sessions.require(action in ("sync", "build"), "Use aven-build engine sync or build")
    adapter = root / "tools/engine.py"
    sessions.require(adapter.resolve() == adapter and adapter.is_file(), "Missing local engine adapter")
    source = adapter.read_text()
    sessions.require(
        "chromium_host.operation(" in source and "read_lock(args.lock" in source,
        "This checkout predates managed Chromium builds. Use a current task worktree. "
        "Run aven-build chromium-pin for the effective pin.",
    )
    if "def default_lock(" in source:
        return subprocess.call([sys.executable, adapter, action], cwd=root)
    require_legacy(root)
    _, pin = chromium_host.active(root)
    with tempfile.NamedTemporaryFile(mode="w", dir=sessions.storage(root), suffix=".json") as snapshot:
        json.dump(pin, snapshot)
        snapshot.flush()
        command = [sys.executable, adapter, action, "--lock", snapshot.name]
        # This CLI already takes the shared lease. Never take it twice.
        subprocess.run(command, cwd=root, check=True)
        chromium_host.require_pin(root, pin)
    return 0


def dispatch(root, cwd, tool, args):
    """None delegates to the original tool. A session returns its exact exit status."""
    if tool in ("aven-build", "make") and args == ["chromium-pin"]:
        import chromium_host

        chromium_host.pin_json(root)
        return 0
    if tool == "aven-build" and args[:1] == ["engine"]:
        sessions.require(len(args) == 2, "Expected aven-build engine sync or build")
        return managed_engine(root, args[1])
    if tool in ("aven-build", "make") and args == ["chromium-check"]:
        import chromium_host

        chromium_host.check(root)
        return 0
    if tool == "make":
        goals = set(args) & TARGETS.keys()
        if goals:
            sessions.require(len(goals) == 1 and cwd == root, "Run one Aven build target at the checkout root")
            goal = goals.pop()
            options = [arg for arg in args if arg != goal]
            sessions.require(all(arg.startswith("SUITE=") for arg in options), "Run the Aven target separately")
            suite = options[-1][6:] if options else os.getenv("SUITE", "sync")
            return session(root, [TARGETS[goal], *(["--suite", suite] if goal == "build-test" else [])])
        if "linux-build" in args:
            adapter = root / "tools/linux_run.py"
            if not adapter.is_file() or "chromium_host.require_pin(" not in adapter.read_text():
                sessions.require(
                    args == ["linux-build"]
                    and cwd == root
                    and (root / ".local/linux-cross/preview-qualification.json").is_file(),
                    "Stale Linux build adapter. Use the qualified checkout.",
                )
                return qualified_preview(root)
        if "macos-build" in args:
            import chromium_host

            state = root / ".local/macos-arm64-build.json"
            base = sessions.read_record(state if state.is_file() else root / ".local/accepted.json")
            chromium_host.require_pin(root, base["lock"])
            require_current(root, "tools/macos_run.py", "chromium_host.require_pin(")
        if "build" in args:
            platforms = [arg[9:] for arg in args if arg.startswith("PLATFORM=")]
            if (platforms[-1] if platforms else os.environ.get("PLATFORM")) in ("ios", "ios-simulator"):
                return None
            adapter = root / "tools/engine.py"
            if (
                args in (["build"], ["build", "PLATFORM=macos"], ["PLATFORM=macos", "build"])
                and ("PLATFORM=macos" in args or os.environ.get("PLATFORM", "macos") == "macos")
                and adapter.is_file()
                and "def default_lock(" not in adapter.read_text()
            ):
                sessions.require(cwd == root, "Run make build from the Aven checkout root")
                return managed_engine(root, "build")
            require_current(root, "tools/engine.py", "def default_lock(")
        return None
    if tool == "aven-build":
        return session(root, args)
    if tool == "xcrun":
        if not any(Path(arg).name in TOOLS for arg in args) or (args and args[0] in ("--find", "-f")):
            return None
        sessions.require(args[0] in TOOLS and args[0] != "xcrun", "Use the managed compiler command directly")
        if probe(args[0], args[1:]):
            return None
        tool, args = args[0], args[1:]
    if tool in ("swift-build", "swift-test"):
        tool, args = "swift", [tool.split("-")[1], *args]
    if probe(tool, args):
        return None
    if tool in NATIVE:
        raise ValueError("Use tools/engine.py, platforms/desktop/build.py or make linux-build under the Chromium lease")
    sessions.require(tool in ("cargo", "swift"), "Unsupported Aven build tool")
    return sessions.direct(root, [tool, *args], cwd=cwd)


def require_current(root, file, marker):
    path = root / file
    sessions.require(path.is_file() and marker in path.read_text(), f"Stale {file}. Use a current Aven worktree.")


ADAPTERS = {
    "module-host": ("tools/build_modules.py",),
    "folio-sibling": ("tools/folio-eidos/check.sh",),
    "folio-host": ("tools/folio-eidos/build.sh",),
    "folio": ("tools/folio_build.py", "tools/folio-eidos/build.sh"),
}


def check_adapter(root, suite):
    # The installed supervisor removes the guard PATH inside the session.
    # Only hand off to the reviewed, scratch-aware version of each adapter.
    for name in ADAPTERS.get(suite, ()):
        for file in (name, "tools/build_sessions.py"):
            path = root / file
            sessions.require(
                path.resolve() == path and path.is_file() and path.read_bytes() == (HERE.parent / file).read_bytes(),
                f"Stale or changed {file}. Run this suite in a worktree matching the installed guard.",
            )


def session(root, args):
    sessions.ROOT = root
    sys.argv = ["aven-build", *args]
    return sessions.main(check_adapter=check_adapter)


def hook(common, event):
    """Deny explicit tool paths and stale producers. Never allow or rewrite commands."""
    command = (event.get("tool_input") or {}).get("command", "")
    if event.get("tool_name") != "Bash" or not command:
        return
    cwd = Path(event.get("cwd") or os.getcwd()).resolve()
    for part in re.split(r"[;&|\n]+", command):
        try:
            words = shlex.split(part)
        except ValueError:
            continue
        if not words:
            continue
        if words[0] == "cd" and len(words) == 2:
            cwd = (cwd / words[1]).resolve()
            continue
        if words[0] in ("cat", "ls", "grep", "rg", "git", "head", "tail", "sed", "diff", "echo", "printf"):
            continue
        if not any(Path(w).name in TOOLS or w.endswith(".py") for w in words):
            continue
        scripts = [(cwd / word).resolve() for word in words if word.endswith(".py")]
        builders = [
            p
            for p in scripts
            if p.name in ("build-host.py", "preview-build.py")
            or any(
                p.as_posix().endswith("/" + name)
                for name in (
                    "platforms/desktop/build.py",
                    "tools/linux_run.py",
                    "tools/macos_run.py",
                    "tools/engine.py",
                )
            )
        ]
        root = checkout(common, cwd, words, scripts=builders)
        if root is None:
            continue
        if not cwd.is_relative_to(root) and any(Path(w).name in TOOLS for w in words):
            raise ValueError("First cd into the target Aven worktree to activate the guard")
        for i, word in enumerate(words):
            if word == "rustup" and "run" in words and "cargo" in words:
                raise ValueError("Use the guarded Cargo entry point with RUSTUP_TOOLCHAIN")
            if word.startswith("PATH=") and any(Path(w).name in TOOLS for w in words):
                raise ValueError("Keep the Aven build guard on PATH")
            name = Path(word).name
            if name in TOOLS and "/" in word and not probe(name, words[i + 1 :]):
                raise ValueError("Use the Aven-managed command on PATH instead of an absolute tool path")
            if name in ("build-host.py", "preview-build.py"):
                raise ValueError("Use the qualified Chromium cross-build entry point")
            if name == "build.py" and (cwd / word).resolve() == root / "platforms/desktop/build.py":
                require_current(root, "platforms/desktop/build.py", "compile_desktop=not args.stage_only")
            if name in ("linux_run.py", "macos_run.py") and "--build" in words:
                require_current(root, f"tools/{name}", "chromium_host.require_pin(")
            if name == "engine.py" and set(words) & {"sync", "build", "verify", "accept", "dev"}:
                require_current(root, "tools/engine.py", "chromium_host.operation(")
                require_current(root, "tools/engine.py", "def default_lock(")


def main():
    common = Path((HERE.parent / "checkout").read_text().strip())
    tool, *args = sys.argv[1:]
    if tool == "hook":
        try:
            hook(common, json.load(sys.stdin))
        except ValueError as error:
            print(
                json.dumps(
                    {
                        "hookSpecificOutput": dict(
                            hookEventName="PreToolUse", permissionDecision="deny", permissionDecisionReason=str(error)
                        )
                    }
                )
            )
        return 0
    cwd = Path.cwd()
    root = checkout(common, cwd, args)
    path = os.pathsep.join(p for p in os.environ["PATH"].split(os.pathsep) if Path(p) != HERE.parent / "bin")
    if root:
        original = os.environ["PATH"]
        os.environ["PATH"] = path
        result = dispatch(root, cwd, tool, args)
        if result is not None:
            return result
        os.environ["PATH"] = original
    if tool == "aven-build":
        raise ValueError("Run aven-build inside an Aven checkout")
    real = shutil.which(tool, path=path)
    if not real:
        raise ValueError(f"No underlying {tool} executable on PATH")
    os.execv(real, [real, *args])


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(f"Aven build guard: {error}")
