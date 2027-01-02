"""Compose the existing synthetic desktop and toolbar inputs for the page slot."""

import json
import sys
from pathlib import Path

from desktop_frames import emit as desktop_frames


def compact(value):
    return json.dumps(value, separators=(",", ":"), sort_keys=True, ensure_ascii=False)


def emit(desktop, out):
    fixtures = desktop / "desktop-view/tests/fixtures"
    desktop_frames(fixtures, out)
    initial, refresh, clear = (fixtures / "window-v1.jsonl").read_text(encoding="utf-8").splitlines()
    toolbar = (desktop / "toolbar-view/tests/fixtures/toolbar-v1.jsonl").read_text(encoding="utf-8").splitlines()
    owner = json.loads(initial)["window"]
    values = {}
    for revision, (base, page, index) in enumerate(
        [(initial, 1, 0), (refresh, 1, 1), (initial, 2, 2), (initial, 2, 4), (initial, 3, 5)], 1
    ):
        frame = json.loads(base)
        frame["revision"] = revision
        content = frame["content"]
        bar = json.loads(toolbar[index])
        for part in (bar, bar["address"], bar["navigation"]):
            if part is not None:
                part["window"] = owner
        bar["page"] = page
        content["toolbar"] = bar
        if revision <= 2:
            key, action = ("address", "edit-current") if revision == 1 else ("navigation", "back")
            values[f"action{revision}"] = compact(
                dict(
                    version=1,
                    window=owner,
                    space=content["space"],
                    revision=revision,
                    kind="toolbar",
                    payload=f"1|{owner}|{bar[key]['token']}|{action}",
                )
            )
        else:
            content["sidebar_token"] = f"AAAAAAAA-BBBB-CCCC-DDDD-{41 + revision:012}"
            del content["commands"]
            if revision == 3:
                content["find"]["document"] = 2
                content["find"]["state"].update(generation=2, replace_query="second")
            else:
                del content["find"]
            if revision == 5:
                content["sidebar"]["rows"] = [{"divider": {}}, {"newTab": {}}]
        values[f"frame{revision}"] = compact(frame)
    values["clearPage"] = compact(dict(json.loads(clear), revision=6))
    with (out / "PageFrames.h").open("x", encoding="ascii") as header:
        for name, text in values.items():
            literal = "".join(f"\\{byte:03o}" for byte in text.encode())
            print(f'constexpr char {name}[] = "{literal}";', file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
