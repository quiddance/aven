"""Bind four synthetic interaction traces to the exact samples in a pinned snapshot group."""

import hashlib
import json

if __package__:
    from . import compare_desktop_traces as traces
    from . import desktop_snapshots as snapshots
else:
    import compare_desktop_traces as traces
    import desktop_snapshots as snapshots

ROLES = {
    "required": "required",
    "baseline": "reference",
    "candidate": "candidate",
    "main_repeat": "reference",
    "candidate_repeat": "candidate",
}
SCHEMA = {
    **dict.fromkeys(ROLES, lambda value: isinstance(value, str) and value.strip()),
    "required_sha256": snapshots.digest,
    "baseline_sha256": snapshots.digest,
}


def load(path, name, pin):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 4 * 1024 * 1024:
        raise snapshots.Invalid(f"{name} invalid journey file")
    raw = path.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    if pin is not None and digest != pin:
        raise snapshots.Invalid(f"{name} journey digest mismatch")
    data = json.loads(raw.decode(), object_pairs_hook=traces.unique_object)
    if error := traces.validate(data, ROLES[name]):
        raise snapshots.Invalid(f"{name} journey: {error}")
    return data, digest


def bind(name, trace, required, report):
    if name != "required" and any(trace[key] != report[name][key] for key in ("run", "build")):
        raise snapshots.Invalid(f"{name} journey identity mismatch")
    if len(trace["checkpoints"]) != len(required["frames"]):
        raise snapshots.Invalid(f"{name} journey checkpoint count mismatch")
    for index, (step, frame) in enumerate(zip(trace["checkpoints"], required["frames"], strict=True), 1):
        context = dict(frame, platform=required["platform"])
        for key in traces.CONTEXT:
            if trace[key] != context[key]:
                raise snapshots.Invalid(f"{name} journey frame {index} changed {key}")
        expected = {key: step[key] for key in traces.STEP}
        if name != "required":
            expected.update(focus=step["focus"], clock=f"journey-{step['time_ms']}ms")
        for key, value in expected.items():
            if frame[key] != value:
                raise snapshots.Invalid(f"{name} journey frame {index} changed {key}")


def repeat_difference(original, repeat):
    # Repeats must share a build. The cross-implementation comparator requires distinct builds.
    for index, (left, right) in enumerate(zip(original["checkpoints"], repeat["checkpoints"], strict=True), 1):
        for key in traces.EVIDENCE:
            if left[key] != right[key]:
                return f"checkpoint {index} changed {key}"
    return None


def check(root, journey, required_path, report):
    snapshots.validate(journey, SCHEMA, "journey")
    required, pin = snapshots.load(required_path, "required")
    if pin != report["required_sha256"]:
        raise snapshots.Invalid("snapshot requirements changed before journey check")
    if report["baseline"]["build"] == report["candidate"]["build"]:
        raise snapshots.Invalid("journey requires distinct builds")
    data, result = {}, {}
    for name in ROLES:
        key = name + "_sha256"
        try:
            data[name], result[key] = load(root / journey[name], name, journey.get(key))
        except snapshots.Invalid:
            raise
        except (OSError, ValueError, RecursionError) as error:
            raise snapshots.Invalid(f"{name} unreadable or malformed journey") from error
        bind(name, data[name], required, report)
    result["comparisons"] = {
        "cross": traces.first_difference(data["required"], data["baseline"], data["candidate"]),
        "repeat_cross": traces.first_difference(data["required"], data["main_repeat"], data["candidate_repeat"]),
        "main_repeat": repeat_difference(data["baseline"], data["main_repeat"]),
        "candidate_repeat": repeat_difference(data["candidate"], data["candidate_repeat"]),
    }
    return result
