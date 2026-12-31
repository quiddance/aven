"""Embed the pinned synthetic Settings search frames as exact UTF-8 bytes."""

import hashlib
import sys
from pathlib import Path


def emit(fixtures, out):
    data = (fixtures / "search-v1.jsonl").read_bytes().replace(b"\r\n", b"\n")
    if hashlib.sha256(data).hexdigest() != "27e7b4a1347a485fbf7bb168ef32d843bdf021bcd830c8cb71af2035cb79d0a9":
        raise ValueError("unexpected Settings search fixture")
    with (out / "SearchFrames.h").open("x", encoding="ascii") as header:
        print("constexpr std::string_view frames[] = {", file=header)
        for frame in data.splitlines():
            literal = "".join(f"\\{byte:03o}" for byte in frame)
            print(f'    "{literal}",', file=header)
        print("};", file=header)


if __name__ == "__main__":
    emit(Path(sys.argv[1]), Path(sys.argv[2]))
