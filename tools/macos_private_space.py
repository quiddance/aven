"""Test the final, trusted Mac browser library with a disposable Custos journal."""

import argparse
import os
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "platforms/macos/Tests/PrivateSpaceJournal.c"


def check_private_space(library: Path, custos: Path = ROOT.parent / "custos") -> None:
    library = library.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="aven-private-space-") as directory:
        root = Path(directory).resolve()
        # SwiftPM's install name stays @rpath/libAvenUI.dylib after staging.
        linked = root / "libAvenUI.dylib"
        linked.symlink_to(library)
        probe = root / "check"
        subprocess.run(
            [
                "xcrun",
                "clang",
                "-I",
                custos / "include",
                SOURCE,
                linked,
                "-Xlinker",
                "-rpath",
                "-Xlinker",
                root,
                "-o",
                probe,
            ],
            check=True,
        )
        env = {k: v for k, v in os.environ.items() if not k.startswith("DYLD_")}
        subprocess.run([probe, library, root / "metadata.sqlite"], cwd=root, env=env, timeout=30, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path, help="AvenUI dylib from an isolated sibling-SDK build")
    check_private_space(parser.parse_args().library)
