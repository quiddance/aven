"""Stage the small, architecture-matched private Space runtime beside Chromium."""

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ARCHITECTURES = {"x64": "amd64", "arm64": "arm64"}


def check_elf(data: bytes, machine: int) -> None:
    if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01" or int.from_bytes(data[18:20], "little") != machine:
        raise ValueError("Vault executable does not match the requested Linux architecture")


def provider(archive: Path, entry: dict) -> bytes:
    if hashlib.sha256(archive.read_bytes()).hexdigest() != entry["sha256"]:
        raise ValueError("Vault provider archive checksum does not match provider.lock.json")
    with tarfile.open(archive) as source:
        members = [member for member in source if member.name == "gocryptfs"]
        if len(members) != 1 or not members[0].isfile() or not 0 < members[0].size < 32 * 1024 * 1024:
            raise ValueError("Vault archive must contain one regular gocryptfs executable")
        with source.extractfile(members[0]) as stream:
            data = stream.read()
    check_elf(data, entry["elfMachine"])
    return data


def stage(output: Path, arch: str, cache: Path, sdk: Path) -> None:
    receipt = json.loads((sdk / "custos-linux.json").read_text())
    if (
        receipt.get("architecture") != arch
        or receipt.get("abi") != 1
        or receipt.get("sqlite") is not True
        or receipt.get("hardware") != "tpm2-tss"
    ):
        raise ValueError("An architecture-matched ABI1/SQLite Linux custos package is required")
    for name in ("custos-owner", "Custos-LICENSE.txt"):
        path = sdk / name
        if (
            path.is_symlink()
            or not path.is_file()
            or hashlib.sha256(path.read_bytes()).hexdigest() != receipt.get("files", {}).get(name)
        ):
            raise ValueError("SDK file checksum mismatch: " + name)
    lock = json.loads((ROOT / "provider.lock.json").read_text())
    entry = lock["architectures"][ARCHITECTURES[arch]]
    output.mkdir(parents=True, exist_ok=True)
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / f"gocryptfs-{lock['version']}-{arch}.tar.gz"
    if not archive.exists():
        with tempfile.NamedTemporaryFile(dir=cache, delete=False) as temporary:
            pending = Path(temporary.name)
        try:
            subprocess.run(
                [
                    "curl",
                    "--disable",
                    "--fail",
                    "--location",
                    "--proto",
                    "=https",
                    "--proto-redir",
                    "=https",
                    "--max-time",
                    "180",
                    "--output",
                    str(pending),
                    "--",
                    entry["url"],
                ],
                check=True,
            )
            provider(pending, entry)
            os.replace(pending, archive)
        finally:
            pending.unlink(missing_ok=True)
    data = provider(archive, entry)
    # Validate both outputs before replacing either current runtime file.
    with tempfile.TemporaryDirectory(prefix=".vault-stage-", dir=output) as temporary:
        staging = Path(temporary)
        owner = sdk / "custos-owner"
        check_elf(owner.read_bytes(), entry["elfMachine"])
        shutil.copyfile(owner, staging / owner.name)
        (staging / owner.name).chmod(0o755)
        (staging / "gocryptfs").write_bytes(data)
        (staging / "gocryptfs").chmod(0o755)
        for name in ("custos-owner", "gocryptfs"):
            os.replace(staging / name, output / name)
    (output / "CustosVault-LICENSE.txt").write_text(
        (ROOT / "THIRD_PARTY_NOTICES.txt").read_text() + "\n" + (sdk / "Custos-LICENSE.txt").read_text()
    )
    shutil.copyfile(sdk / "custos-linux.json", output / "custos-linux.json")
    (output / "aven-vault-runtime.json").write_text(
        json.dumps(
            {
                "securityCore": "custos",
                "abi": 1,
                "provider": lock["name"],
                "version": lock["version"],
                "architecture": arch,
                "archiveSHA256": entry["sha256"],
                "files": {
                    name: hashlib.sha256((output / name).read_bytes()).hexdigest()
                    for name in ("custos-owner", "gocryptfs")
                },
            },
            indent=2,
        )
        + "\n"
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--arch", choices=ARCHITECTURES, required=True)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--custos-sdk", type=Path, required=True)
    args = parser.parse_args()
    stage(args.output, args.arch, args.cache, args.custos_sdk)
