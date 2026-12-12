"""Linux release archives must retain the matching encrypted-Space runtime."""

import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("package_update", Path(__file__).parents[1] / "package_update.py")
PACKAGE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PACKAGE)


class LinuxVaultPackageTests(unittest.TestCase):
    def test_matching_runtime_and_refusal_of_wrong_or_modified_binaries(self):
        for arch, machine, recorded in (("amd64", 62, "x64"), ("arm64", 183, "arm64")):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                data = bytearray(64)
                data[:6] = b"\x7fELF\x02\x01"
                data[18:20] = machine.to_bytes(2, "little")
                files = {}
                for name in ("custos-owner", "gocryptfs"):
                    (root / name).write_bytes(data)
                    (root / name).chmod(0o755)
                    files[name] = hashlib.sha256(data).hexdigest()
                (root / "aven-vault-runtime.json").write_text(
                    json.dumps({"architecture": recorded, "files": files, "securityCore": "custos", "abi": 1})
                )
                (root / "custos-linux.json").write_text(
                    json.dumps(
                        {"architecture": recorded, "abi": 1, "sqlite": True, "hardware": "tpm2-tss", "files": files}
                    )
                )
                license_file = root / "CustosVault-LICENSE.txt"
                license_file.write_text("Fixture notice")
                PACKAGE.check_linux_vault(root, arch)
                with self.assertRaisesRegex(ValueError, "architecture"):
                    PACKAGE.check_linux_vault(root, "arm64" if arch == "amd64" else "amd64")
                license_file.write_text("")
                with self.assertRaisesRegex(ValueError, "license"):
                    PACKAGE.check_linux_vault(root, arch)
                license_file.write_text("Fixture notice")
                (root / "gocryptfs").write_bytes(data + b"changed")
                with self.assertRaisesRegex(ValueError, "checksum"):
                    PACKAGE.check_linux_vault(root, arch)


if __name__ == "__main__":
    unittest.main()
