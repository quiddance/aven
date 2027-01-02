"""Compare synthetic desktop checkpoints offline. See plans/eidos/trace-comparison.md."""

import json
import re
import sys
from pathlib import Path


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError
    return result


def identifier(value):
    return isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", value)


def identifiers(value):
    return isinstance(value, list) and value and all(map(identifier, value))


def bounds(value):
    return isinstance(value, list) and len(value) == 4 and all(type(n) is int for n in value) and min(value[2:]) > 0


CONTEXT = {
    "journey": identifier,
    "platform": lambda v: v in ("macos", "windows"),
    "os": identifier,
    "theme": lambda v: v in ("light", "dark"),
    "contrast": lambda v: v in ("normal", "high"),
    "scale_percent": lambda v: type(v) is int and v > 0,
    "motion": lambda v: v in ("normal", "reduced"),
    "locale": identifier,
}
STEP = {"id": identifier, "input": identifier, "state": identifier}
EVIDENCE = {
    "focus": lambda v: identifier(v) and v.lower() != "unknown",
    "ax": lambda v: identifiers(v) and len(set(v)) == len(v),
    "bounds": bounds,
    "time_ms": lambda v: type(v) is int and v >= 0,
    "effects": lambda v: identifiers(v) and ("none" not in v or v == ["none"]),
    "hit_target": identifier,
}


def validate_fields(obj, schema, location):
    if not isinstance(obj, dict) or obj.keys() != schema.keys():
        return f"{location} invalid fields"
    for key, check in schema.items():
        if not check(obj[key]):
            return f"{location} invalid {key}"
    return None


def validate(data, role):
    header = {**CONTEXT, "checkpoints": lambda v: isinstance(v, list) and v}
    fields = STEP
    if role != "required":
        header.update(role=lambda v: v == role, run=identifier, build=identifier)
        fields = STEP | EVIDENCE
    if error := validate_fields(data, header, role):
        return error
    seen = set()
    previous = 0
    for index, step in enumerate(data["checkpoints"], 1):
        location = f"{role} checkpoint {index}"
        if error := validate_fields(step, fields, location):
            return error
        if step["id"] in seen:
            return f"{location} duplicate id"
        seen.add(step["id"])
        if "time_ms" in step:
            if step["time_ms"] < previous:
                return f"{location} decreasing time_ms"
            previous = step["time_ms"]
    return None


def first_difference(required, reference, candidate):
    for key in ("run", "build"):
        if reference[key] == candidate[key]:
            return f"reused {key}"
    for trace in (reference, candidate):
        for key in CONTEXT:
            if trace[key] != required[key]:
                return f"{trace['role']} changed {key}"
        if len(trace["checkpoints"]) != len(required["checkpoints"]):
            return f"{trace['role']} changed checkpoint count"
        for index, (expected, actual) in enumerate(zip(required["checkpoints"], trace["checkpoints"], strict=True), 1):
            for key in STEP:
                if expected[key] != actual[key]:
                    return f"{trace['role']} checkpoint {index} changed {key}"
    for index, (before, after) in enumerate(zip(reference["checkpoints"], candidate["checkpoints"], strict=True), 1):
        for key in EVIDENCE:
            if before[key] != after[key]:
                return f"checkpoint {index} changed {key}"


def main(paths):
    if len(paths) != 3:
        print("Usage: compare_desktop_traces.py REQUIRED REFERENCE CANDIDATE", file=sys.stderr)
        return 2
    inputs = []
    for role, path in zip(("required", "reference", "candidate"), paths, strict=True):
        try:
            data = json.loads(Path(path).read_text(encoding="utf-8"), object_pairs_hook=unique_object)
        except (OSError, ValueError, RecursionError):
            print(f"{role} unreadable or invalid JSON", file=sys.stderr)
            return 2
        if error := validate(data, role):
            print(error, file=sys.stderr)
            return 2
        inputs.append(data)
    if mismatch := first_difference(*inputs):
        print(mismatch, file=sys.stderr)
        return 1
    print("Synthetic checkpoints match")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
