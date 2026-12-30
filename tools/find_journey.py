"""Emit only required Find checkpoints. See plans/eidos/find-journey.md."""

import json
import sys

if __package__:
    from . import compare_desktop_traces as traces
else:
    import compare_desktop_traces as traces


def required(config):
    schema = {key: check for key, check in traces.CONTEXT.items() if key != "journey"}
    schema["initial_match"] = lambda value: type(value) is int and 1 <= value <= 3
    if error := traces.validate_fields(config, schema, "configuration"):
        raise ValueError(error)
    mac = config["platform"] == "macos"
    first = config["initial_match"]
    if not mac and first != 1:
        raise ValueError("Windows prototype starts at match 1")

    shortcut = "cmd+f" if mac else "ctrl+f"
    query = "set.needle" if mac else "set.Juniper"
    focused = "focused" if mac else "focused-selected"

    def match(offset):
        return f"match.{(first - 1 + offset) % 3 + 1}.of.3"

    steps = [
        ("draft", "type.page-draft", "tab-a.draft-retained"),
        ("open", shortcut, "tab-a.focused.empty"),
        ("query", query, match(0)),
        ("next", "return", match(1)),
        ("previous", "shift+return", match(0)),
        ("button-previous", "click.previous", match(-1)),
        ("button-next", "click.next", match(0)),
        ("refocus", "focus.query", "query.focused"),
        ("absent", "set.absent-zyx", "match.0.of.0"),
        ("clear", "clear.query", "empty.count-hidden.arrows-disabled"),
        ("dismiss", "escape", "tab-a.hidden.page-focused.draft-retained"),
        ("reopen", shortcut, "tab-a.focused.empty"),
        ("seed", "set.absent-zyx", "match.0.of.0"),
        ("switch", "select.tab-b", "tab-b.hidden.tab-a-stopped"),
        ("repeat", shortcut, f"tab-b.{focused}.absent-zyx.0.of.0"),
        ("finish", "escape", "tab-b.hidden.page-focused"),
    ]
    result = {
        **{key: value for key, value in config.items() if key != "initial_match"},
        "journey": "find",
        "checkpoints": [{"id": key, "input": event, "state": state} for key, event, state in steps],
    }
    if error := traces.validate(result, "required"):
        raise ValueError(error)
    return result


def main():
    try:
        config = json.load(sys.stdin, object_pairs_hook=traces.unique_object)
        result = required(config)
    except (ValueError, RecursionError, OSError):
        print("Invalid Find configuration", file=sys.stderr)
        return 2
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
