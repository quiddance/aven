"""Embed only the reviewed synthetic permission frames for the Windows probe."""

import hashlib
import sys
from pathlib import Path


def emit(fixtures, out):
    data = (fixtures / "permission-v1.jsonl").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != "497ff4a06c36ab3b0942d42769dc58ca6c97727d9f8f0a80a49859b574beabd8":
        raise ValueError("unexpected permission fixture")
    with (out / "PermissionFrames.h").open("x", encoding="ascii") as header:
        print("constexpr const char* frames[] = {", file=header)
        for line in data.splitlines():
            literal = "".join(f"\\{byte:03o}" for byte in line)
            print(f'  "{literal}",', file=header)
        print("};", file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
