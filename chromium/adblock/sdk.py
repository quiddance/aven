"""Find the Chromium adapters from the same locked SDK as the Rust library."""

import json
import subprocess
from pathlib import Path


def chromium():
    root = Path(__file__).resolve().parent
    host = subprocess.check_output(["rustc", "-vV"], text=True).split("host: ")[1].splitlines()[0]
    metadata = json.loads(
        subprocess.check_output(
            ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", host],
            cwd=root,
        )
    )
    (sdk,) = [package for package in metadata["packages"] if package["name"] == "lorica-sdk"]
    return Path(sdk["manifest_path"]).parent / "chromium"


if __name__ == "__main__":
    print(chromium())
