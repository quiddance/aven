"""Deterministic, target-specific Aven release plans. No network or publication."""

import hashlib
import json
import re
import subprocess
from dataclasses import dataclass
from urllib.parse import urlsplit

REPO = "quiddance/aven"
URL = f"https://github.com/{REPO}"
KINDS = {"feature": "New features", "fix": "Fixes", "security": "Security", "chromium": "Browser engine"}
SCOPES = {"all", "macos", "windows", "linux", "ios", "android"}
MAX_NOTES = 16 * 1024
STABLE_TAGS = ("stable/v", "macos/v")
NIGHTLY_TAGS = ("nightly/v", "macos-nightly/v")


@dataclass(frozen=True)
class Target:
    name: str
    os: str
    arch: str
    lock: str
    native: tuple[str, ...]

    @property
    def folder(self):
        return f"releases/{self.name}"

    @property
    def stable_prefixes(self):
        return STABLE_TAGS if self.name == "macos" else (f"{self.name}/v",)

    def tag(self, version):
        return self.stable_prefixes[0] + version


MAC = Target(
    "macos",
    "darwin",
    "arm64",
    "platforms/macos/chromium/lock.json",
    (
        "platforms/macos/chromium",
        "chromium/adblock",
        "platforms/desktop/chromium/automatic_downloads.h",
        "platforms/desktop/chromium/aven_essential_preview_script.inc",
        "platforms/desktop/chromium/command_history.h",
        "platforms/desktop/chromium/content_fullscreen.h",
        "platforms/desktop/chromium/cosmetic_matches.h",
        "platforms/desktop/chromium/cosmetic_page.h",
        "platforms/desktop/chromium/cosmetic_renderer.h",
        "platforms/desktop/chromium/navigation_privacy.cc",
        "platforms/desktop/chromium/navigation_privacy.h",
        "platforms/desktop/chromium/site_privacy.h",
        "platforms/desktop/chromium/site_privacy.cc",
        "platforms/desktop/chromium/debugging_consent.h",
        "platforms/desktop/chromium/extension_panel_url.h",
        "platforms/desktop/chromium/full_page_capture.inc",
        "platforms/desktop/chromium/import_history.h",
        "platforms/desktop/chromium/local_form_policy.h",
        "platforms/desktop/chromium/page_screenshot.h",
        "platforms/desktop/chromium/picture_in_picture.h",
        "platforms/desktop/chromium/reader_article.h",
        "platforms/desktop/chromium/site_script.h",
        "platforms/desktop/chromium/sidebar_playback.h",
        "platforms/desktop/chromium/web_file_input.h",
        "platforms/desktop/chromium/web_prompt_text.h",
        "platforms/desktop/chromium/ffmpeg-adts.patch",
        "platforms/desktop/chromium/pdf_viewer.patch",
        "platforms/desktop/chromium/pdf_commands.h",
        "platforms/desktop/chromium/platform_codecs.patch",
        "tools/engine.py",
        "tools/platform_codecs.py",
    ),
)


def git(*args):
    return subprocess.check_output(["git", *args], text=True).rstrip("\n")


def digest(data):
    return hashlib.sha256(data.encode()).hexdigest()


def serialize(data):
    return json.dumps(data, indent=2, ensure_ascii=False, sort_keys=True) + "\n"


def numeric(value, count=3):
    if not isinstance(value, str) or not re.fullmatch(r"(0|[1-9][0-9]{0,9})(\.(0|[1-9][0-9]{0,9}))*", value):
        raise ValueError(f"Invalid numeric version {value!r}")
    numbers = tuple(map(int, value.split(".")))
    if len(numbers) != count or max(numbers) > 4294967295:
        raise ValueError(f"Invalid version {value}")
    return numbers


def previous_tag(releases, target=MAC):
    versions = {}
    for release in releases:
        tag = release["tag_name"]
        if not release["draft"] and not release["prerelease"] and tag.startswith(target.stable_prefixes):
            versions[numeric(tag.partition("/v")[2])] = tag
    return versions[max(versions)] if versions else None


def next_version(previous, kinds, bump="auto"):
    if not previous:
        return "1.0.0"
    major, minor, patch = numeric(previous)
    if bump == "auto":
        bump = "minor" if "feature" in kinds else "patch"
    values = {"major": (major + 1, 0, 0), "minor": (major, minor + 1, 0), "patch": (major, minor, patch + 1)}
    version = ".".join(map(str, values[bump]))
    numeric(version)
    return version


def plain(text):
    if not text or any(ord(c) < 32 for c in text) or any(c in text for c in "<>|[]!\u202e") or "://" in text:
        raise ValueError("Use one plain sentence without raw markup or URLs")
    return text


def fragment(path, text):
    if not re.fullmatch(r"changes/[a-z0-9][a-z0-9-]*\.md", path):
        raise ValueError(f"Use changes/<short-slug>.md for {path}")
    lines = text.strip().splitlines()
    header = lines[0].split() if lines else []
    if len(header) != 2 or len(lines) != 2:
        raise ValueError(f"{path} needs a scope and type, then one line of text")
    scope, kind = header
    targets = scope.split(",")
    if not set(targets) <= SCOPES or len(targets) != len(set(targets)) or ("all" in targets and len(targets) > 1):
        raise ValueError(f"Invalid target in {path}")
    if kind not in (*KINDS, "internal"):
        raise ValueError(f"Invalid change type in {path}")
    return {"path": path, "targets": targets, "kind": kind, "text": plain(lines[1].strip())}


def changes(previous, revision, *, allow_unreleased_edits=False):
    if previous:
        diff = git("diff", "--no-renames", "--name-status", previous, revision, "--", "changes/").splitlines()
        if not allow_unreleased_edits and any(not line.startswith("A\t") for line in diff):
            raise ValueError("Published fragments are immutable. Add a new correction or revert fragment.")
        paths = [line[2:] for line in diff if line.startswith(("A\t", "M\t"))]
    else:
        paths = git("ls-tree", "-r", "--name-only", revision, "--", "changes/").splitlines()
    return [fragment(path, git("show", f"{revision}:{path}")) for path in paths]


def validate_notes(notes):
    if len(notes.encode()) > MAX_NOTES or not notes.endswith("\n") or "\r" in notes:
        raise ValueError("Notes must be LF-terminated UTF-8 within 16 KiB")
    lines = notes.splitlines()
    if not lines or not re.fullmatch(r"# [^#].*", lines[0]) or not any(line.startswith("## ") for line in lines):
        raise ValueError("Expected a title and at least one card")
    code = False
    for i, line in enumerate(lines):
        if line == "```":
            code = not code
            continue
        if code:
            continue
        if line != line.strip() or (i and line.startswith("#") and not re.match(r"^#{2,3} \S", line)):
            raise ValueError("Unsupported heading or indentation")
        for link in re.findall(r"\[[^\[\]]+\]\(([^()\s]+)\)", line):
            url = urlsplit(link)
            if url.scheme != "https" or not url.hostname or url.username is not None or "\\" in link:
                raise ValueError("Use HTTPS links only")
        rest = re.sub(r"\[[^\[\]]+\]\([^()\s]+\)", "", line)
        if re.search(r"[<\[\]|\x00-\x1f]|!\[|```", rest) or "![" in line or re.search(r"(?i)\w+://", rest):
            raise ValueError("Unsupported Markdown, HTML, image or bare URL")
    if code:
        raise ValueError("Unclosed code block")


def render(version, items, launch=None):
    if launch is not None:
        notes = launch.rstrip()
    else:
        notes = f"# Aven {version}\n\nHere’s what changed in this update."
    for kind, title in KINDS.items():
        entries = [i["text"] for i in items if i["kind"] == kind]
        if entries:
            notes += f"\n\n## {title}\n" + "\n".join("- " + e for e in entries)
    notes += "\n"
    validate_notes(notes)
    return notes


def lock_at(revision, target=MAC):
    lock = json.loads(git("show", f"{revision}:{target.lock}"))
    numeric(lock["version"], 4)
    if (
        lock["schema"] != 1
        or lock["target"] != "arm64-mac"
        or lock["upstream"] != "https://chromium.googlesource.com/chromium/src.git"
        or not all(re.fullmatch("[0-9a-f]{40}", lock[k]) for k in ("commit", "depot_tools_commit"))
    ):
        raise ValueError("Invalid Chromium pins")
    return lock


def release_plan(base, previous, bump="auto", urgency="auto", target=MAC):
    if not re.fullmatch("[0-9a-f]{40}", base):
        raise ValueError("Plan requires an exact commit")
    last = None
    if previous:
        if not previous.startswith(target.stable_prefixes):
            raise ValueError("Incorrect target tag")
        numeric(previous.partition("/v")[2])
        last = git("rev-parse", "--verify", f"refs/tags/{previous}^{{commit}}")
        if git("merge-base", last, base) != last:
            raise ValueError("Previous release is outside main history")
    items = [i for i in changes(last, base) if target.name in i["targets"] or "all" in i["targets"]]
    kinds = {i["kind"] for i in items}
    if last and not kinds.intersection(KINDS):
        return None
    if bump not in ("auto", "patch", "minor", "major") or urgency not in ("auto", "regular", "urgent"):
        raise ValueError("Unknown release policy")
    version = next_version(previous.split("/v")[1] if previous else None, kinds, bump)
    lock = lock_at(base, target)
    native = git("ls-tree", "-r", base, "--", *target.native)
    native_changed = last is None or native != git("ls-tree", "-r", last, "--", *target.native)
    urgent = urgency == "urgent" or (urgency == "auto" and "security" in kinds)
    notes = render(version, items, git("show", f"{base}:releases/launch/{target.name}.md") if not last else None)
    plan = {
        "schema": 1,
        "target": target.name,
        "os": target.os,
        "arch": target.arch,
        "channel": "stable",
        "base": base,
        "previous": previous,
        "previous_commit": last,
        "version": version,
        "tag": target.tag(version),
        "bump": bump,
        "urgency": urgency,
        "priority": "urgent" if urgent else "regular",
        "native_inputs_sha256": digest(native),
        "native_changed": native_changed,
        "chromium": lock,
        "fragments": [i["path"] for i in items],
        "generated_notes_sha256": digest(notes),
    }
    return plan, notes


def outputs(plan, notes, history):
    validate_notes(notes)
    body = notes + f"\n## Engine\n\nChromium {plan['chromium']['version']}\n"
    if history:
        body += "\n## Changes and contributors\n\n" + "\n".join(history) + "\n"
    if plan["previous"]:
        body += f"\n[Full comparison]({URL}/compare/{plan['previous']}...{plan['tag']})\n"
    return {"plan.json": serialize(plan), "notes.md": notes, "changelog.md": body}


def freeze(base, revision, previous, target=MAC):
    if git("rev-parse", revision + "^1") != base:
        raise ValueError("Release plan is stale. Regenerate against the exact preceding main commit.")
    files = git("diff", "--name-only", base, revision).splitlines()
    if not files or not set(files) <= {
        target.folder + "/" + name for name in ("plan.json", "notes.md", "changelog.md")
    }:
        raise ValueError("A release PR may change only its three release files")

    def read(name):
        return subprocess.check_output(["git", "show", f"{revision}:{target.folder}/{name}"]).decode()

    plan = json.loads(read("plan.json"))
    expected = release_plan(base, previous, plan["bump"], plan["urgency"], target)
    if not expected or expected[0] != plan:
        raise ValueError("The version, base, engine or fragments no longer match main")
    if read("plan.json") != serialize(plan):
        raise ValueError("Release plan must match canonical JSON")
    notes = read("notes.md")
    validate_notes(notes)
    changelog = read("changelog.md")
    generated = expected[1]
    if not changelog.startswith(generated + f"\n## Engine\n\nChromium {plan['chromium']['version']}\n"):
        raise ValueError("Regenerate changelog from reviewed notes")
    changelog = notes + changelog[len(generated) :]
    receipt = {
        **plan,
        "commit": revision,
        "plan_sha256": digest(read("plan.json")),
        "notes_sha256": digest(notes),
        "changelog_sha256": digest(changelog),
    }
    website = {k: receipt[k] for k in ("target", "arch", "version", "tag", "channel", "commit")}
    website.update(notes=notes, chromium=plan["chromium"]["version"], release_url=f"{URL}/releases/tag/{plan['tag']}")
    return {
        "plan.json": read("plan.json"),
        "candidate.json": serialize(receipt),
        "website.json": serialize(website),
        "notes.md": notes,
        "changelog.md": changelog,
    }
