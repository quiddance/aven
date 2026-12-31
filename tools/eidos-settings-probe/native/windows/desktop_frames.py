"""Embed synthetic desktop snapshots and expected events without guest file access."""

import sys
from pathlib import Path


def emit(fixtures, out):
    owner = b"AAAAAAAA-BBBB-CCCC-DDDD-000000000000"
    sibling = b"AAAAAAAA-BBBB-CCCC-DDDD-000000000012"
    initial, refresh, clear = (fixtures / "window-v1.jsonl").read_bytes().splitlines()
    tab, command, find, updated_tab, updated_command, updated_find = (
        (fixtures / "window-events-v1.jsonl").read_bytes().splitlines()
    )
    values = {
        "firstOwner": owner,
        "secondOwner": sibling,
        "firstOpen": initial,
        "firstRefresh": refresh,
        "firstClear": clear,
        "firstTab": tab,
        "firstCommand": command,
        "firstNext": find,
        "refreshedTab": updated_tab,
        "refreshedCommand": updated_command,
        "refreshedNext": updated_find,
        "secondOpen": initial.replace(owner, sibling),
        "secondTab": tab.replace(owner, sibling),
        "secondCommand": command.replace(owner, sibling),
    }
    with (out / "DesktopFrames.h").open("x", encoding="ascii") as header:
        for key, value in values.items():
            # Avoid any dependency on the compiler's source character set.
            literal = "".join(f"\\{byte:03o}" for byte in value)
            print(f'constexpr char {key}[] = "{literal}";', file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
