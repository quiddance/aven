"""Compare synthetic captures or propose a reviewed successor. See plans/eidos/desktop-snapshots.md."""

import hashlib
import json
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


def run(args):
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
    print(json.dumps(report, indent=2))
    if diagnostic:
        return 3
    if args.command == "paired":
        return int(
            any(
                item["changed"]
                for item in (report, report["main_repeat"], report["candidate_repeat"], report["repeat_cross"])
            )
        )
    return int(args.command == "compare" and bool(report["changed"]))


def main(argv):
    parser = pixels.Parser(description=__doc__, allow_abbrev=False)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("compare", "paired", "initialize", "propose"):
        sub = commands.add_parser(command, allow_abbrev=False)
        sub.add_argument("required", type=Path)
        sub.add_argument("baseline", type=Path)
        sub.add_argument("candidate", type=Path)
        sub.add_argument("--baseline-sha256", required=True)
        if command == "paired":
            sub.set_defaults(stable_revision=None)
            sub.add_argument("--main-revision", required=True)
            sub.add_argument("--candidate-revision", required=True)
            sub.add_argument("--main-repeat", type=Path, required=True)
            sub.add_argument("--candidate-repeat", type=Path, required=True)
            continue
        revision = sub.add_mutually_exclusive_group(required=True)
        revision.add_argument("--main-revision", help="verified main SHA of initial capture")
        revision.add_argument("--stable-revision", help="approved successor SHA")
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
