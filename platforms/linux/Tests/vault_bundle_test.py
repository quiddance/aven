"""Reject wrong-architecture and substituted Linux vault release inputs."""

import hashlib
import importlib.util
import io
import tarfile
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("vault_build", Path(__file__).parents[1] / "vault/build.py")
BUILD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BUILD)


class BundleTests(unittest.TestCase):
    def test_both_architectures_are_checked(self):
        for machine in (62, 183):
            data = bytearray(64)
            data[:6] = b"\x7fELF\x02\x01"
            data[18:20] = machine.to_bytes(2, "little")
            BUILD.check_elf(data, machine)
            with self.assertRaises(ValueError):
                BUILD.check_elf(data, 183 if machine == 62 else 62)
        with self.assertRaises(ValueError):
            BUILD.check_elf(b"\x7fELF", 62)

    def test_checksum_and_archive_member_are_required(self):
        with tempfile.TemporaryDirectory() as temporary:
            archive = Path(temporary) / "provider.tar.gz"
            for symbolic in (False, True):
                with tarfile.open(archive, "w:gz") as stream:
                    member = tarfile.TarInfo("gocryptfs")
                    member.size = 64
                    if symbolic:
                        member.type = tarfile.SYMTYPE
                        member.linkname = "/usr/bin/true"
                    stream.addfile(member, io.BytesIO(bytes(64)))
                entry = {"sha256": "0" * 64, "elfMachine": 62}
                with self.assertRaisesRegex(ValueError, "checksum"):
                    BUILD.provider(archive, entry)
                entry["sha256"] = hashlib.sha256(archive.read_bytes()).hexdigest()
                with self.assertRaises(ValueError):
                    BUILD.provider(archive, entry)


if __name__ == "__main__":
    unittest.main()
