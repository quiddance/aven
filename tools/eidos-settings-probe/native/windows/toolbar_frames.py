"""Embed the six synthetic QUI-579 snapshots and expected scoped toolbar deliveries."""

import json
import sys
from pathlib import Path


def emit(fixtures, out):
    lines = (fixtures / "toolbar-native-v1.jsonl").read_bytes().splitlines()
    actions = ("edit-current", "back", "forward", "stop", "reload", "edit-current")
    if len(lines) != len(actions):
        raise ValueError("expected six toolbar snapshots")
    prefix = "AAAAAAAA-BBBB-CCCC-DDDD-0000000000"
    owner = prefix + "01"
    with (out / "ToolbarFrames.h").open("x", encoding="ascii") as header:
        print(f'constexpr char owner[] = "{owner}";', file=header)
        print("constexpr struct { const char* frame; const char* intent; } steps[] = {", file=header)
        for index, action in enumerate(actions):
            frame = json.loads(lines[index])
            if frame["window"] != owner or frame["revision"] != index + 1:
                raise ValueError("unexpected toolbar scope or order")
            for key, base in (("address", 11), ("navigation", 21)):
                component = frame[key]
                if key == "navigation" and index == 5:
                    if component is not None:
                        raise ValueError("unexpected navigation")
                elif component["window"] != owner or component["token"] != f"{prefix}{base + index}":
                    raise ValueError("unexpected component scope or token")
            token = f"{prefix}{(11 if action == 'edit-current' else 21) + index}"
            literal = "".join(f"\\{byte:03o}" for byte in lines[index])
            print(f'  {{"{literal}", "1|{owner}|{token}|{action}"}},', file=header)
        print("};", file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
