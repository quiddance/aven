"""Compile Aven's web prompt policy and Windows engine adapters against inert peers."""

import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def main():
    with tempfile.TemporaryDirectory(prefix="aven-web-prompt-") as directory:
        path = Path(directory)
        for platform, names in (
            ("desktop", ("web_prompt_kind.h", "web_prompt.h", "web_prompt_text.h", "web_prompt_hooks.h")),
            ("windows", ("web_prompt_bridge.h", "web_prompt_native.h")),
        ):
            for name in names:
                source = (ROOT / "platforms" / platform / "chromium" / name).read_text()
                (path / name).write_text(
                    "".join(line for line in source.splitlines(True) if not line.startswith("#include"))
                )
        subprocess.run(
            [
                "clang++",
                "-std=c++20",
                "-Wall",
                "-Werror",
                "-fsanitize=address,undefined",
                "-I",
                str(path),
                str(Path(__file__).with_suffix(".cc")),
                "-o",
                str(path / "test"),
            ],
            check=True,
        )
        subprocess.run([str(path / "test")], check=True)
    print("Web prompts: document ownership, cancellation, sign-in, external handoff and focus peers PASS")


if __name__ == "__main__":
    main()
