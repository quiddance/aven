"""Compare synthetic captures or propose a reviewed successor. See plans/eidos/desktop-snapshots.md."""

import hashlib
import json
import os
import re
import sys
from pathlib import Path

if __package__:
    from . import compare_desktop_pixels as pixels
    from . import compare_desktop_traces as traces
else:
    import compare_desktop_pixels as pixels
    import compare_desktop_traces as traces


def known_id(value):
    return traces.identifier(value) and value.lower() != "unknown"


def digest(value):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value)


HEADER = {"platform": traces.CONTEXT["platform"], "frames": lambda v: isinstance(v, list) and v}
SOURCE = {
    "run": known_id,
    "build": known_id,
    "revision": lambda v: isinstance(v, str) and re.fullmatch("[0-9a-f]{40}", v),
}
FRAME = {**traces.CONTEXT, **traces.STEP}
del FRAME["platform"]
FRAME.update(
    dict.fromkeys(
        ("renderer", "capture_api", "color_space", "alpha", "focus", "selection", "clock"), traces.identifier
    ),
    motion=lambda v: v == "unknown" or traces.CONTEXT["motion"](v),
    contrast=lambda v: v == "unknown" or traces.CONTEXT["contrast"](v),
    width=lambda v: type(v) is int,
    height=lambda v: type(v) is int,
    format=lambda v: v in ("rgba", "bgra"),
)
REVIEW = {
    "previous_sha256": digest,
    "candidate_sha256": digest,
    "repeat_sha256": digest,
    "repeat_run": known_id,
    "reviewer": known_id,
    "issue": lambda v: isinstance(v, str) and re.fullmatch("QUI-[1-9][0-9]*", v),
    "changed": lambda v: v == [] or traces.identifiers(v),
}


class Invalid(ValueError):
    pass


def validate(data, schema, role):
    if error := traces.validate_fields(data, schema, role):
        raise Invalid(error)


def load(path, role, required=None):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 4 * 1024 * 1024:
        raise Invalid(f"{role} invalid manifest file")
    raw = path.read_bytes()
    data = json.loads(raw.decode(), object_pairs_hook=traces.unique_object)
    header = HEADER.copy()
    fields = FRAME.copy()
    if required is not None:
        header.update(SOURCE)
        fields["sha256"] = digest
    if role == "baseline" and isinstance(data, dict) and "review" in data:
        validate(data["review"], REVIEW, "review")
        header["review"] = lambda _: True
    validate(data, header, role)
    ids = set()
    for index, frame in enumerate(data["frames"], 1):
        validate(frame, fields, f"{role} frame {index}")
        pixels.frame_size(frame["width"], frame["height"], frame["format"])
        if frame["id"].lower() in ids:
            raise Invalid(f"{role} duplicate id")
        ids.add(frame["id"].lower())
    if required is not None:
        if data["platform"] != required["platform"] or len(data["frames"]) != len(required["frames"]):
            raise Invalid(f"{role} platform or count mismatch")
        for expected, actual in zip(required["frames"], data["frames"], strict=True):
            for key in FRAME:
                if expected[key] != actual[key]:
                    raise Invalid(f"{role} {expected['id']} changed {key}")
        names = {f"{frame['id']}.raw" for frame in data["frames"]}
        if {p.name for p in path.parent.iterdir()} != names | {"manifest.json"}:
            raise Invalid(f"{role} missing or extra files")
    return data, hashlib.sha256(raw).hexdigest()


def read(directory, frame):
    path = directory / (frame["id"] + ".raw")
    if path.is_symlink():
        raise Invalid("linked frame")
    raw = pixels.read_frame(path, pixels.frame_size(frame["width"], frame["height"], frame["format"]))
    if hashlib.sha256(raw).hexdigest() != frame["sha256"]:
        raise Invalid(f"{frame['id']} checksum mismatch")
    return raw


def contributors(baseline):
    runs = {baseline["run"]}
    if "review" in baseline:
        runs.add(baseline["review"]["repeat_run"])
        if len(runs) != 2:
            raise Invalid("duplicate snapshot contributors")
    return runs


def propose(args, required, baseline, candidate, report):
    if args.command == "initialize":
        if args.stable_revision or dict(candidate, run=baseline["run"]) != baseline:
            raise Invalid("initial snapshot requires an identical main repeat")
        source = baseline
        repeat_dir = args.candidate
        changed = []
    else:
        if not args.stable_revision:
            raise Invalid("proposal requires a stable predecessor")
        source = candidate
        repeat_dir = args.repeat
        changed = args.changed
    review = {
        "previous_sha256": args.baseline_sha256,
        "candidate_sha256": args.candidate_sha256,
        "reviewer": args.reviewer,
        "issue": args.issue,
        "changed": changed,
    }
    if args.candidate_sha256 != report["candidate_sha256"] or sorted(changed) != sorted(report["changed"]):
        raise Invalid("reviewed digest or exact set of changes differs")
    repeat, review["repeat_sha256"] = load(repeat_dir / "manifest.json", "repeat", required)
    review["repeat_run"] = repeat["run"]
    validate(review, REVIEW, "review")
    if args.command == "propose" and repeat["run"] in contributors(baseline) | {candidate["run"]}:
        raise Invalid("reused repeat run")
    if repeat != dict(candidate, run=repeat["run"]):
        raise Invalid("unstable repeat or different build")
    for frame in repeat["frames"]:
        read(repeat_dir, frame)

    # Never replace an existing snapshot. Write the manifest last so incomplete copies fail closed.
    if any(d.resolve() in args.output.resolve().parents for d in (args.baseline, args.candidate, repeat_dir)):
        raise Invalid("output inside capture")
    args.output.mkdir()
    for frame in candidate["frames"]:
        (args.output / (frame["id"] + ".raw")).write_bytes(read(args.candidate, frame))
    raw = (json.dumps(dict(source, review=review), indent=2) + "\n").encode()
    (args.output / "manifest.json").write_bytes(raw)
    report["proposed_sha256"] = hashlib.sha256(raw).hexdigest()


def differences(left_dir, left, right_dir, right):
    frames = {}
    changed = []
    for ref, new in zip(left["frames"], right["frames"], strict=True):
        result = pixels.compare(read(left_dir, ref), read(right_dir, new), ref["width"], ref["height"], ref["format"])
        frames[ref["id"]] = result
        if result["changed_pixels"]:
            changed.append(ref["id"])
    return {"frames": frames, "changed": changed}


def paired(args, required, baseline, candidate, report):
    if candidate["revision"] != args.candidate_revision:
        raise Invalid("candidate revision mismatch")
    runs = {baseline["run"], candidate["run"]}

    def repeat(role, directory, original_dir, original):
        data, sha = load(directory / "manifest.json", role, required)
        if data["run"] in runs:
            raise Invalid("reused repeat run")
        runs.add(data["run"])
        if data["build"] != original["build"] or data["revision"] != original["revision"]:
            raise Invalid(f"{role} build or revision mismatch")
        report[role] = {
            "sha256": sha,
            **{key: data[key] for key in SOURCE},
            **differences(original_dir, original, directory, data),
        }
        return data

    main_repeat = repeat("main_repeat", args.main_repeat, args.baseline, baseline)
    candidate_repeat = repeat("candidate_repeat", args.candidate_repeat, args.candidate, candidate)
    report["repeat_cross"] = differences(args.main_repeat, main_repeat, args.candidate_repeat, candidate_repeat)


def check_destination(args, captures):
    # Require canonical paths, including the parent of the fresh destination.
    output = args.evidence
    for path in (args.required, *captures, output.parent):
        if ".." in path.parts or path.absolute() != path.resolve(strict=True):
            raise Invalid("aliased evidence path")
    if output.exists() or output.is_symlink() or output.name in ("", ".."):
        raise Invalid("evidence destination must be new")
    for directory in captures:
        if any(directory.samefile(parent) for parent in output.absolute().parents):
            raise Invalid("evidence inside capture")
        if any(path.stat().st_nlink != 1 for path in directory.iterdir()):
            raise Invalid("linked capture file")
    if args.required.stat().st_nlink != 1:
        raise Invalid("linked requirements")


def write_private(path, data):
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as stream:
        stream.write(data)


def export_evidence(args, required, report):
    captures = {"baseline": args.baseline, "candidate": args.candidate}
    pairs = [("cross", "baseline", "candidate", report)]
    if args.command == "paired":
        captures.update(main_repeat=args.main_repeat, candidate_repeat=args.candidate_repeat)
        pairs.extend(
            [
                ("main_repeat", "baseline", "main_repeat", report["main_repeat"]),
                ("candidate_repeat", "candidate", "candidate_repeat", report["candidate_repeat"]),
                ("repeat_cross", "main_repeat", "candidate_repeat", report["repeat_cross"]),
            ]
        )
    output = args.evidence
    check_destination(args, captures.values())
    output.mkdir(mode=0o700)
    report["ordered_frames"] = required["frames"]
    # Each capture is stored once per frame. Recheck the validated digests on the
    # second pass and publish the index last so partial exports cannot be reviewed.
    for index, frame in enumerate(required["frames"], 1):
        saved = {}
        for name, left, right, comparison in pairs:
            result = comparison["frames"][frame["id"]]
            for role, checksum in ((left, "reference_sha256"), (right, "candidate_sha256")):
                if role not in saved:
                    saved[role] = read(captures[role], dict(frame, sha256=result[checksum]))
                    write_private(output / f"{index}-{role}.raw", saved[role])
            delta = bytes(abs(a - b) for a, b in zip(saved[left], saved[right], strict=True))
            files = {
                "before": f"{index}-{left}.raw",
                "after": f"{index}-{right}.raw",
                "delta": f"{index}-{name}-delta.raw",
                "delta_sha256": hashlib.sha256(delta).hexdigest(),
            }
            write_private(output / files["delta"], delta)
            result["evidence"] = files
    write_private(output / "report.json", (json.dumps(report, indent=2) + "\n").encode())


def evaluate(args):
    required, required_hash = load(args.required, "required")
    baseline, before = load(args.baseline / "manifest.json", "baseline", required)
    candidate, after = load(args.candidate / "manifest.json", "candidate", required)
    if ("review" in baseline) != bool(args.stable_revision):
        raise Invalid("wrong baseline type")
    if baseline["revision"] != (args.main_revision or args.stable_revision):
        raise Invalid("baseline revision mismatch")
    diagnostic = args.command == "compare" and args.diagnostic
    if not diagnostic:
        for frame in required["frames"]:
            for key, value in frame.items():
                if isinstance(value, str) and value.lower() == "unknown":
                    raise Invalid(f"{frame['id']} unknown {key}")
    if before != args.baseline_sha256:
        raise Invalid("baseline digest mismatch")
    if candidate["run"] in contributors(baseline):
        raise Invalid("reused run")
    report = {
        "diagnostic": diagnostic,
        "platform": required["platform"],
        "required_sha256": required_hash,
        "baseline_sha256": before,
        "candidate_sha256": after,
        "baseline": {key: baseline[key] for key in SOURCE},
        "candidate": {key: candidate[key] for key in SOURCE},
    }
    report.update(differences(args.baseline, baseline, args.candidate, candidate))
    if args.command == "paired":
        paired(args, required, baseline, candidate, report)
    elif args.command != "compare":
        propose(args, required, baseline, candidate, report)
    if args.command in ("compare", "paired") and args.evidence is not None:
        export_evidence(args, required, report)
    return report


def status(args, report):
    if report["diagnostic"]:
        return 3
    if args.command == "paired":
        return int(
            any(
                item["changed"]
                for item in (report, report["main_repeat"], report["candidate_repeat"], report["repeat_cross"])
            )
        )
    return int(args.command == "compare" and bool(report["changed"]))


def run(args):
    report = evaluate(args)
    print(json.dumps(report, indent=2))
    return status(args, report)


def main(argv):
    parser = pixels.Parser(description=__doc__, allow_abbrev=False)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("compare", "paired", "initialize", "propose"):
        sub = commands.add_parser(command, allow_abbrev=False)
        sub.add_argument("required", type=Path)
        sub.add_argument("baseline", type=Path)
        sub.add_argument("candidate", type=Path)
        sub.add_argument("--baseline-sha256", required=True)
        if command in ("compare", "paired"):
            sub.add_argument("--evidence", type=Path, metavar="NEW_DIR", help="retain private raw frames and deltas")
        if command == "paired":
            sub.set_defaults(stable_revision=None)
            sub.add_argument("--main-revision", required=True)
            sub.add_argument("--candidate-revision", required=True)
            sub.add_argument("--main-repeat", type=Path, required=True)
            sub.add_argument("--candidate-repeat", type=Path, required=True)
            continue
        revision = sub.add_mutually_exclusive_group(required=True)
        sub.set_defaults(main_revision=None, stable_revision=None)
        if command != "propose":
            revision.add_argument("--main-revision", help="verified main SHA of initial capture")
        if command != "initialize":
            revision.add_argument("--stable-revision", help="approved snapshot SHA")
        if command == "compare":
            sub.add_argument("--diagnostic", action="store_true", help="permit unknown capture metadata for triage")
        else:
            sub.add_argument("--candidate-sha256", required=True)
            if command == "propose":
                sub.add_argument("--repeat", type=Path, required=True)
                sub.add_argument("--changed", action="append", required=True)
            sub.add_argument("--output", type=Path, required=True)
            sub.add_argument("--issue", required=True)
            sub.add_argument("--reviewer", required=True)
    try:
        return run(parser.parse_args(argv))
    except Invalid as exc:
        print(exc, file=sys.stderr)
    except (OSError, ValueError, RecursionError):
        print("Invalid arguments, malformed manifest, invalid or blank frame, or file error", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
