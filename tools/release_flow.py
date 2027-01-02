"""GitHub release PRs and read-only release candidate handoff."""

import argparse
import json
import os
import re
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from release_plan import MAC, REPO, URL, changes, digest, freeze, git, outputs, previous_tag, release_plan

BRANCH = "automation/release-macos"
PREVIEW = Path("out/release")


def api(endpoint, payload=None):
    args = ["gh", "api", f"repos/{REPO}/{endpoint}"]
    if payload is not None:
        args += ["--method", "POST", "--input", "-"]
        return json.loads(subprocess.check_output(args, input=json.dumps(payload), text=True))
    return json.loads(subprocess.check_output(args, text=True))


def pages(endpoint):
    for page in range(1, 101):
        batch = api(f"{endpoint}{'&' if '?' in endpoint else '?'}per_page=100&page={page}")
        yield from batch
        if len(batch) < 100:
            return
    raise ValueError("Too many API pages to establish the full release history")


def summary(message):
    print(message.replace("\n::", "\n ::"))
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
            print(message, file=stream)


def merged(sha):
    return [
        pr
        for pr in pages(f"commits/{sha}/pulls")
        if pr["merged_at"] and pr["base"]["ref"] == "main" and pr["base"]["repo"]["full_name"] == REPO
    ]


def escape(value):
    return re.sub(r"([^\w .,-])", r"\\\1", value)[:256]


def associations(commits, *, preview):
    if not preview:
        yield from map(merged, commits)
        return
    # Bound outstanding reads even on failure. Preserve first-parent order for duplicate credits.
    with ThreadPoolExecutor(max_workers=4) as pool:
        for start in range(0, len(commits), 4):
            yield from pool.map(merged, commits[start : start + 4])


def history(plan, *, preview=False):
    if not plan["previous"]:
        return []
    commits = git("rev-list", "--first-parent", f"{plan['previous_commit']}..{plan['base']}").splitlines()
    lines = []
    seen = set()
    for sha, prs in zip(commits, associations(commits, preview=preview), strict=True):
        if not prs:
            lines.append(
                f"- [{sha[:9]}]({URL}/commit/{sha}) {escape(git('show', '-s', '--format=%s', sha))} (direct commit)"
            )
        for pr in prs:
            number = int(pr["number"])
            if number not in seen:
                author = (pr.get("user") or {}).get("login", "deleted user")
                lines.append(f"- [#{number}]({URL}/pull/{number}) {escape(pr['title'])} by {escape(author)}")
                seen.add(number)
    return lines


def write_files(folder, files):
    folder.mkdir(parents=True, exist_ok=True)
    for name, data in files.items():
        (folder / name).write_text(data)


def require_main():
    if (
        os.environ.get("GITHUB_REPOSITORY") != REPO
        or os.environ.get("GITHUB_REF") != "refs/heads/main"
        or os.environ.get("GITHUB_EVENT_NAME") not in ("workflow_dispatch", "push", "release")
        or git("rev-parse", "HEAD") != os.environ["GITHUB_SHA"]
        or api("commits/main")["sha"] != os.environ["GITHUB_SHA"]
    ):
        raise ValueError("Release writes require the current trusted main commit")


def update_branch(branch, title, files, description):
    require_main()
    base = git("rev-parse", "HEAD")
    ref = "refs/heads/" + branch
    remote = git("ls-remote", "--heads", "origin", ref).split()
    old = remote[0] if remote else ""
    if old:
        git("fetch", "--no-tags", "origin", ref)
        if git("rev-parse", "FETCH_HEAD") != old:
            raise ValueError("Branch changed during refresh")
        if git("merge-base", base, old) != old:
            # Never discard maintainer edits, including edits to the release notes.
            parent = git("rev-parse", old + "^1")
            if git(
                "show", "-s", "--format=%B", old
            ) != f"Aven automation {branch}\n\nTree {git('rev-parse', old + '^{tree}')}" or not set(
                git("diff", "--name-only", parent, old).splitlines()
            ) <= set(files):
                raise ValueError(f"Preserving manual edits on {branch}. Reconcile and regenerate before retrying.")
    # A private index avoids mutating the checkout, following symlinks or staging unrelated files.
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(tmp) / "index"))

        def index(*args):
            return subprocess.check_output(["git", *args], env=env, text=True).strip()

        index("read-tree", base)
        for path, content in files.items():
            blob = subprocess.check_output(["git", "hash-object", "-w", "--stdin"], input=content, text=True).strip()
            index("update-index", "--add", "--cacheinfo", f"100644,{blob},{path}")
        tree = index("write-tree")
        if not old or tree != git("rev-parse", old + "^{tree}"):
            message = f"Aven automation {branch}\n\nTree {tree}"
            commit = git(
                "-c",
                "user.name=github-actions[bot]",
                "-c",
                "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                "commit-tree",
                tree,
                "-p",
                base,
                "-m",
                message,
            )
            git("push", f"--force-with-lease={ref}:{old}", "origin", f"{commit}:{ref}")
    existing = api(f"pulls?state=open&head=quiddance:{branch}&base=main")
    if existing:
        summary("Updated " + existing[0]["html_url"])
        return
    summary(f"[Open the prepared PR]({URL}/compare/main...{branch}?expand=1)")
    try:
        pr = api("pulls", dict(head=branch, base="main", title=title, body=description, draft=True))
    except subprocess.CalledProcessError as exc:
        if "not permitted to create or approve pull requests" in str(exc.output).lower():
            summary("Organization policy blocked PR creation. Use the comparison link above.")
            return
        raise
    summary(pr["html_url"])


def plan_release(base, previous, bump, urgency, write):
    if write:
        existing = git("ls-tree", base, "--", MAC.folder + "/plan.json")
        if existing:
            queued = json.loads(git("show", base + ":" + MAC.folder + "/plan.json"))
            if queued["tag"] != previous:
                summary("An approved plan still awaits publication. No new release branch created.")
                return
        if previous is None and os.environ["GITHUB_EVENT_NAME"] != "workflow_dispatch":
            summary("First release requires manual launch planning.")
            return
    result = release_plan(base, previous, bump, urgency)
    if not result:
        summary("No user-facing macOS changes since the last published macOS tag.")
        return
    plan, notes = result
    if git("tag", "--list", plan["tag"]):
        raise ValueError("Proposed release tag already exists")
    files = outputs(plan, notes, history(plan, preview=not write))
    write_files(PREVIEW, files)
    summary(f"Proposed {plan['tag']} · {plan['priority']} priority\n\n" + notes)
    if write:
        update_branch(
            BRANCH,
            f"Release Aven for macOS {plan['version']}",
            {MAC.folder + "/" + k: v for k, v in files.items()},
            "Review the version, Chromium pin and changelog. Edit notes.md for final wording. Squash or merge the reviewed plan. Publication requires the signed distribution checks.",
        )


def candidate(base, head, previous, require_merge):
    if require_merge:
        prs = merged(head)
        if not any(
            pr["merge_commit_sha"] == head
            and pr["head"]["ref"] == BRANCH
            and pr["head"]["repo"]
            and pr["head"]["repo"]["full_name"] == REPO
            for pr in prs
        ):
            raise ValueError("A release requires a merged release PR on main")
    files = freeze(base, head, previous)
    if git("tag", "--list", json.loads(files["candidate.json"])["tag"]):
        raise ValueError("Proposed release tag already exists")
    write_files(PREVIEW, files)
    summary(f"Candidate at `{head}` · notes SHA-256 `{digest(files['notes.md'])}`\n\n" + files["notes.md"])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("preview", "propose", "check", "main"))
    parser.add_argument("--bump", choices=("auto", "major", "minor", "patch"), default="auto")
    parser.add_argument("--urgency", choices=("auto", "regular", "urgent"), default="auto")
    args = parser.parse_args()
    head = git("rev-parse", "HEAD")
    previous = previous_tag(pages("releases"))
    if args.mode == "check":
        base = os.environ["PR_BASE"]
        paths = git("diff", "--name-only", base, head).splitlines()
        if any(path.startswith(MAC.folder + "/") for path in paths):
            candidate(base, head, previous, False)
        elif not changes(base, head, allow_unreleased_edits=True):
            raise ValueError("Add changes/<slug>.md. Use internal for work without user-facing changes.")
        elif previous:
            changes("refs/tags/" + previous, head)
        return
    if args.mode == "main":
        before = os.environ["BEFORE"]
        if git("diff", "--name-only", before, head, "--", MAC.folder):
            candidate(before, head, previous, True)
            return
    plan_release(head, previous, args.bump, args.urgency, args.mode != "preview")


if __name__ == "__main__":
    main()
