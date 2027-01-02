"""Run a pinned suite of paired desktop captures offline. See plans/eidos/desktop-snapshots.md."""

import argparse
import hashlib
import json
import sys
from pathlib import Path

if __package__:
    from . import desktop_snapshot_journey, desktop_snapshot_report
    from . import desktop_snapshots as snapshots
else:
    import desktop_snapshot_journey
    import desktop_snapshot_report
    import desktop_snapshots as snapshots

CAPTURES = ("baseline", "candidate", "main_repeat", "candidate_repeat")
PATHS = ("required", *CAPTURES)
GROUP = {
    "name": snapshots.known_id,
    "platform": snapshots.HEADER["platform"],
    "candidate_revision": snapshots.SOURCE["revision"],
    "baseline_sha256": snapshots.digest,
    "required_sha256": snapshots.digest,
    **dict.fromkeys(PATHS, lambda value: isinstance(value, str) and value.strip()),
}


def load_plan(args):
    if not snapshots.SOURCE["revision"](args.main_revision):
        raise snapshots.Invalid("invalid main revision")
    if not args.plan.is_file() or args.plan.stat().st_size > 4 * 1024 * 1024:
        raise snapshots.Invalid("invalid plan file")
    raw = args.plan.read_bytes()
    if hashlib.sha256(raw).hexdigest() != args.plan_sha256:
        raise snapshots.Invalid("plan digest mismatch")
    plan = json.loads(raw.decode(), object_pairs_hook=snapshots.traces.unique_object)
    snapshots.validate(plan, {"groups": lambda v: isinstance(v, list) and v}, "plan")
    return plan["groups"]


def compare(args, group, runs):
    if group["candidate_revision"] == args.main_revision:
        raise snapshots.Invalid("candidate revision matches main")
    pair = argparse.Namespace(
        command="paired",
        evidence=None,
        stable_revision=None,
        main_revision=args.main_revision,
        candidate_revision=group["candidate_revision"],
        baseline_sha256=group["baseline_sha256"],
        **{key: args.plan.parent / group[key] for key in PATHS},
    )
    report = snapshots.evaluate(pair)
    if report["platform"] != group["platform"]:
        raise snapshots.Invalid("group platform mismatch")
    if report["required_sha256"] != group["required_sha256"]:
        raise snapshots.Invalid("requirements digest mismatch")
    identities = {report[key]["run"] for key in CAPTURES}
    if runs & identities:
        raise snapshots.Invalid("reused capture run")
    runs.update(identities)
    comparisons = {"cross": report, **{key: report[key] for key in ("repeat_cross", "main_repeat", "candidate_repeat")}}
    summary = {
        key: {
            "changed_frames": len(item["changed"]),
            "changed_pixels": sum(frame["changed_pixels"] for frame in item["frames"].values()),
        }
        for key, item in comparisons.items()
    }
    result = {"status": "changed" if snapshots.status(pair, report) else "pass", "summary": summary, "report": report}
    if "journey" in group:
        journey = desktop_snapshot_journey.check(args.plan.parent, group["journey"], pair.required, report)
        result["journey"] = journey
        if any(journey["comparisons"].values()):
            result["status"] = "changed"
    return result


def check_groups(args, result):
    names, platforms, runs = set(), set(), set()
    groups = load_plan(args)
    for index, group in enumerate(groups, 1):
        entry = {"index": index, "status": "invalid"}
        result["groups"].append(entry)
        try:
            schema = GROUP
            if isinstance(group, dict) and "journey" in group:
                schema = GROUP | {"journey": lambda value: isinstance(value, dict)}
            snapshots.validate(group, schema, "group")
            entry.update(name=group["name"], platform=group["platform"])
            name = group["name"].lower()
            if name in names:
                raise snapshots.Invalid("duplicate group name")
            names.add(name)
            platforms.add(group["platform"])
            entry.update(compare(args, group, runs))
        except snapshots.Invalid as error:
            entry["error"] = str(error)
        except (OSError, ValueError, RecursionError):
            entry["error"] = "invalid manifest, frame or file"
    for platform in sorted({"macos", "windows"} - platforms):
        result["errors"].append(f"missing {platform} group")
    if args.html and not result["errors"] and all(entry["status"] != "invalid" for entry in result["groups"]):
        desktop_snapshot_report.export(args, groups, result)


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("plan", type=Path)
    parser.add_argument("--plan-sha256", required=True)
    parser.add_argument("--main-revision", required=True)
    parser.add_argument("--html", type=Path, metavar="NEW_FILE", help="write a private offline HTML report")
    args = parser.parse_args(argv)
    result = {"main_revision": args.main_revision, "plan_sha256": args.plan_sha256, "errors": [], "groups": []}
    try:
        check_groups(args, result)
    except snapshots.Invalid as error:
        result["errors"].append(str(error))
    except (OSError, ValueError, RecursionError):
        result["errors"].append("invalid plan or file")
    print(json.dumps(result, indent=2))
    statuses = {entry["status"] for entry in result["groups"]}
    if result["errors"] or "invalid" in statuses:
        return 2
    return int("changed" in statuses)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
