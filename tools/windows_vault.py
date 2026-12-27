"""Prepare and package Aven's pinned, separately owned Windows vault provider."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import tarfile
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent.parent
IDENTITY = ROOT / "platforms/windows/vault/AvenProviderIdentity.h"
VERSION = "1.4.5.2"
COMMIT = "b26be49f89cbe728307709719c4baa14b2d50210"
DOKAN_VERSION = "2.3.1.1000"
DOKAN_MOUNT_BEFORE = "8cd1daf3452bfd6721bac90833139ee7c6a97257e96754cf72b74f79c61ff6c6"
DOKAN_MOUNT_AFTER = "2d7c7ce30e1e718cf2b1b075522ca15547878406081d24f89c0bbab2d87ea5b7"
DOKAN_PATCH = ROOT / "platforms/windows/vault/dokan-mount-attributes.patch"
DOKAN_PATCH_SHA256 = "922ded2be3e7501fdc6c74b976b263011154454e4c6528f782d16e38773f6a69"
DOKAN_HASHES = {
    "arm64": "f812a5bf11c15bc3910a1f0f53830ff771ceb3c80458f10686b0f45b0db91d2e",
    "x64": "69ff8cb37bfec3a75921c85ffd1c6370b50a9ec4ecef2cf3a009d488dcbf5465",
}
OPENSSL = {
    "version": "3.5.9",
    "url": "https://github.com/openssl/openssl/releases/download/openssl-3.5.9/openssl-3.5.9.tar.gz",
    "sha256": "603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a",
}
SOURCE_ARCHIVES = {
    "cppcryptfs-v1.4.5.2.zip": {
        "url": "https://github.com/bailey27/cppcryptfs/archive/refs/tags/v1.4.5.2.zip",
        "sha256": "21e274f6ded94def4ad1ab8c2ff7634975da6599cc6eaecf66a1e5c1eac827bd",
        "commit": COMMIT,
    },
    "rapidjson-v1.1.0.zip": {
        "url": "https://github.com/Tencent/rapidjson/archive/refs/tags/v1.1.0.zip",
        "sha256": "8e00c38829d6785a2dfb951bb87c6974fa07dfe488aa5b25deec4b8bc0f6a3ab",
        "commit": "f54b0e47a08782a6131cc3d60f94d038fa6e0a51",
    },
    "dokany-v2.3.1.1000.zip": {
        "url": "https://github.com/dokan-dev/dokany/archive/refs/tags/v2.3.1.1000.zip",
        "sha256": "e017405580bf1cede17a7d5fe0d310571ff81dbb10cf4c9f8033ff89ee477fc8",
        "commit": "f1d5de68ff459af94e309cfdd171e4b8ca2af4dd",
    },
}


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(block)
    return value.hexdigest()


def patch_dokan(source: Path) -> None:
    if digest(DOKAN_PATCH) != DOKAN_PATCH_SHA256:
        raise ValueError("Reviewed Dokany patch changed")
    mount = source / "dokan/mount.c"
    if digest(mount) != DOKAN_MOUNT_BEFORE:
        raise ValueError("Pinned Dokany mount source changed or is already patched")
    before = b"CreateFile(MountPoint, GENERIC_WRITE, 0, NULL, OPEN_EXISTING,"
    after = b"CreateFile(MountPoint, FILE_WRITE_ATTRIBUTES, 0, NULL, OPEN_EXISTING,"
    contents = mount.read_bytes()
    if contents.count(before) != 2:
        raise ValueError("Pinned Dokany reparse-point opens changed")
    patched = contents.replace(before, after)
    if hashlib.sha256(patched).hexdigest() != DOKAN_MOUNT_AFTER:
        raise ValueError("Dokany attribute-only patch differs from its reviewed bytes")
    mount.write_bytes(patched)


def verify_dokan(cache: Path) -> dict[str, str]:
    if digest(DOKAN_PATCH) != DOKAN_PATCH_SHA256:
        raise ValueError("Reviewed Dokany patch changed")
    leaf = "dokany-v2.3.1.1000.zip"
    archive = cache / "downloads" / leaf
    if digest(archive) != SOURCE_ARCHIVES[leaf]["sha256"]:
        raise ValueError("Pinned Dokany source archive changed")
    source = cache / "source/dokany-2.3.1.1000"
    records = {}
    with ZipFile(archive) as upstream:
        for entry in upstream.infolist():
            if entry.is_dir():
                continue
            relative = PurePosixPath(entry.filename).relative_to("dokany-2.3.1.1000")
            expected = (
                DOKAN_MOUNT_AFTER
                if str(relative) == "dokan/mount.c"
                else hashlib.sha256(upstream.read(entry)).hexdigest()
            )
            actual = digest(source / relative)
            if actual != expected:
                raise ValueError(f"Pinned Dokany source changed: {relative}")
            records[str(relative)] = actual
    entries = list(source.rglob("*"))
    if (
        any(path.is_symlink() for path in entries)
        or {path.relative_to(source).as_posix() for path in entries if path.is_file()} != records.keys()
    ):
        raise ValueError("Pinned Dokany source membership changed")
    return records


def prepare(cache: Path) -> None:
    destination = cache / "source"
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("The fixed source slot must be empty before preparation")
    for leaf, identity in SOURCE_ARCHIVES.items():
        if digest(cache / "downloads" / leaf) != identity["sha256"]:
            raise ValueError(f"Pinned source hash mismatch: {leaf}")
    for leaf in SOURCE_ARCHIVES:
        with ZipFile(cache / "downloads" / leaf) as archive:
            members = archive.infolist()
            if sum(member.file_size for member in members) > 32 * 1024 * 1024:
                raise ValueError("Source archive exceeds the bounded extraction size")
            for member in members:
                parts = PurePosixPath(member.filename.replace("\\", "/")).parts
                if member.filename.startswith(("/", "\\")) or ".." in parts or ":" in member.filename:
                    raise ValueError("Unsafe source archive path")
                if member.external_attr >> 16 & 0o170000 == 0o120000:
                    raise ValueError("Source archive contains a symbolic link")
            archive.extractall(destination)
    (cache / "source-pins.json").write_text(json.dumps(SOURCE_ARCHIVES, indent=2) + "\n", encoding="utf-8")


def unpack_openssl(cache: Path) -> None:
    archive = cache / "downloads/openssl-3.5.9.tar.gz"
    if digest(archive) != OPENSSL["sha256"]:
        raise ValueError("Pinned OpenSSL source hash mismatch")
    destination = cache / "source/openssl-3.5.9"
    if destination.exists():
        raise ValueError("OpenSSL source slot is already populated")
    with tarfile.open(archive, "r:gz") as source:
        members = source.getmembers()
        if sum(member.size for member in members) > 512 * 1024 * 1024:
            raise ValueError("OpenSSL source exceeds the bounded extraction size")
        for member in members:
            parts = PurePosixPath(member.name).parts
            if not parts or parts[0] != "openssl-3.5.9" or ".." in parts or ":" in member.name or "\\" in member.name:
                raise ValueError("Unsafe OpenSSL source path")
            if not (member.isfile() or member.isdir()):
                raise ValueError("OpenSSL source contains a link or special file")
        # Copy regular files into a fresh tree. Keep executable bits for the build
        # scripts without restoring archive ownership or special permissions.
        destination.mkdir(parents=True)
        for member in members:
            target = destination.joinpath(*PurePosixPath(member.name).parts[1:])
            if member.isdir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with source.extractfile(member) as stream, target.open("xb") as output:
                shutil.copyfileobj(stream, output)
            target.chmod(member.mode & 0o755)


def replace(text: str, before: str, after: str, count: int = 1) -> str:
    actual = text.count(before)
    if actual != count:
        raise ValueError(f"Pinned source changed: expected {count}, found {actual}: {before[:90]!r}")
    return text.replace(before, after)


def function_body(text: str, declaration: str, body: str) -> str:
    start = text.index(declaration)
    opening = text.index("{", start)
    depth = 1
    cursor = opening + 1
    while depth:
        if text[cursor] == "{":
            depth += 1
        elif text[cursor] == "}":
            depth -= 1
        cursor += 1
    return text[: opening + 1] + "\n" + body + "\n" + text[cursor - 1 :]


def source_changes(source: Path) -> dict[Path, str]:
    if (source / "version.txt").read_text(encoding="utf-8-sig").strip() != VERSION:
        raise ValueError("Only cppcryptfs 1.4.5.2 is admitted")
    changes = {}

    def load(name: str) -> str:
        return (source / name).read_text(encoding="utf-8-sig")

    text = load("libipc/common.h")
    text = replace(text, "#pragma once", '#pragma once\n#include "AvenProviderIdentity.h"')
    changes[Path("libipc/common.h")] = text
    text = function_body(
        load("libipc/common.cpp"),
        "const wchar_t* GetNamedPipeName(bool check_env)",
        "  return AvenProviderPipeName().c_str();",
    )
    changes[Path("libipc/common.cpp")] = text
    text = replace(
        load("libipc/client.cpp"),
        "if (!ValidateNamedPipeConnection(server_process_id))",
        "if (!AvenProviderPeer(server_process_id) || !ValidateNamedPipeConnection(server_process_id))",
    )
    changes[Path("libipc/client.cpp")] = text

    text = load("cppcryptfs/cppcryptfs.cpp")
    text = replace(
        text, '#include "../libipc/server.h"', '#include "../libipc/server.h"\n#include "../libipc/common.h"'
    )
    text = replace(
        text,
        'const WCHAR *szUniqueNamedMutex = L"cppcryptfs-A7DDB0CF-A856-4E8A-A4E9-722473FB5E49";',
        "const WCHAR *szUniqueNamedMutex = AvenProviderMutexName().c_str();",
    )
    text = replace(
        text, 'FindWindow(L"#32770", L"cppcryptfs")', 'FindWindow(L"#32770", AvenProviderWindowName().c_str())', 2
    )
    text = replace(
        text, 'CCryptPropertySheet dlg(L"cppcryptfs");', "CCryptPropertySheet dlg(AvenProviderWindowName().c_str());"
    )
    text = replace(text, 'SetRegistryKey(_T("cppcryptfs"));', 'SetRegistryKey(_T("Aven\\\\Private Storage"));')
    text = replace(text, "::MessageBox(", "theApp.AvenSilentMessageBox(", 4)
    text = replace(text, "ShowWindow(hWnd, SW_SHOWNORMAL);", "// Aven's receiver is never a visible UI.")
    text = replace(
        text, "\tStartNamedPipeServer();", "\t// The receiver starts only after password buffers are locked."
    )
    text = replace(
        text,
        "// CcppcryptfsApp initialization",
        """bool CcppcryptfsApp::StartBackendReceiver()
{
  return StartNamedPipeServer();
}

// CcppcryptfsApp initialization""",
    )
    for method, args in [
        ("WriteProfileInt", "section, entry, val"),
        ("WriteProfileString", "section, entry, val"),
        ("WriteProfileBinary", "section, entry, pData, nBytes"),
    ]:
        text = replace(text, f"return CWinApp::{method}({args});", "return TRUE;")
    text = function_body(text, "void CcppcryptfsApp::RecreateSystemTrayIcon()", "  // Aven owns the only visible UI.")
    changes[Path("cppcryptfs/cppcryptfs.cpp")] = text
    text = replace(
        load("cppcryptfs/cppcryptfs.h"),
        '#define CPPCRYPTFS_REG_PATH L"Software\\\\cppcryptfs\\\\cppcryptfs\\\\"',
        '#define CPPCRYPTFS_REG_PATH L"Software\\\\Aven\\\\Private Storage\\\\cppcryptfs\\\\"',
    )
    text = replace(
        text,
        "virtual BOOL InitInstance() override;",
        """virtual BOOL InitInstance() override;
    bool m_bAvenStartupFailed = true;
    bool StartBackendReceiver();
    int ExitInstance() override {
        const int result = CWinApp::ExitInstance();
        return m_bAvenStartupFailed ? ERROR_NOT_ENOUGH_MEMORY : result;
    }
    int DoMessageBox(LPCTSTR, UINT, UINT) override { return IDCANCEL; }
    int AvenSilentMessageBox(HWND, LPCWSTR, LPCWSTR, UINT) { return IDCANCEL; }""",
    )
    changes[Path("cppcryptfs/cppcryptfs.h")] = text

    text = replace(
        load("cppcryptfs/ui/CryptSettings.cpp"),
        "auto val = theApp.GetProfileInt(CryptSettingsRegValName, it->second.regval_name.c_str(), it->second.default);",
        """auto val = it->second.default;
    if (key == ENABLE_SAVING_PASSWORDS || key == OPEN_ON_MOUNTING)
        val = 0;
    if (key == NEVER_SAVE_HISTORY || key == DENY_OTHER_SESSIONS || key == DENY_SERVICES ||
        key == WARN_IF_IN_USE_ON_DISMOUNT)
        val = 1;""",
    )
    changes[Path("cppcryptfs/ui/CryptSettings.cpp")] = text
    text = replace(
        load("cppcryptfs/ui/CryptPropertySheet.cpp"), "m_bHideAfterInit = FALSE;", "m_bHideAfterInit = TRUE;", 3
    )
    text = function_body(
        text, "BOOL CCryptPropertySheet::CanClose()", "  return MountPointManager::getInstance().empty();"
    )
    text = replace(text, "BOOL bResult = CPropertySheet::OnInitDialog();", "CPropertySheet::OnInitDialog();")
    text = replace(text, "return bResult;", "return FALSE;")
    text = function_body(
        text,
        "BOOL CCryptPropertySheet::OnNcCreate(LPCREATESTRUCT lpCreateStruct)",
        """  lpCreateStruct->style = (lpCreateStruct->style & ~WS_VISIBLE) | WS_DISABLED;
  lpCreateStruct->dwExStyle |= WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
  return CPropertySheet::OnNcCreate(lpCreateStruct);""",
    )
    text = function_body(text, "void CCryptPropertySheet::OnIdrShowcppcryptfs()", "  // Aven owns the only visible UI.")
    text = replace(text, "EndDialog(IDCLOSE);", "m_bAvenExitRequested = true;\n\t\tEndModalLoop(IDCLOSE);")
    text = function_body(
        text,
        "INT_PTR CCryptPropertySheet::DoModal()",
        """  m_bAvenExitRequested = false;
  if (!Create(nullptr, WS_POPUP | WS_DISABLED, WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW)) {
    theApp.m_bAvenStartupFailed = true;
    return -1;
  }
  if (theApp.m_bAvenStartupFailed) {
    DestroyWindow();
    return -1;
  }
  int result = IDCLOSE;
  if (!m_bAvenExitRequested) {
    if (!theApp.StartBackendReceiver()) {
      theApp.m_bAvenStartupFailed = true;
      DestroyWindow();
      return -1;
    }
    result = RunModalLoop(MLF_NOIDLEMSG | MLF_NOKICKIDLE);
  }
  if (::IsWindow(m_hWnd))
    DestroyWindow();
  return result;""",
    )
    text = replace(
        text,
        'MessageBox(L"unable to lock command line buffer", L"cppcryptfs", MB_ICONERROR | MB_OK);',
        'ConsoleErrMesPipe(L"unable to lock command line buffer", hPipe);',
    )
    changes[Path("cppcryptfs/ui/CryptPropertySheet.cpp")] = text
    changes[Path("cppcryptfs/ui/CryptPropertySheet.h")] = replace(
        load("cppcryptfs/ui/CryptPropertySheet.h"),
        "BOOL m_bHideAfterInit;",
        "BOOL m_bHideAfterInit;\n\tbool m_bAvenExitRequested = false;",
    )
    text = replace(
        load("cppcryptfs/ui/MountPropertyPage.cpp"),
        """if (!m_password.ArePasswordBuffersLocked()) {
\t\tMessageBox(LocUtils::GetStringFromResources(IDS_UNABLE_LOCK_BUFFER).c_str(), L"cppcryptfs", MB_OK | MB_ICONERROR);
\t}""",
        """if (!m_password.ArePasswordBuffersLocked()) {
        theApp.m_bAvenStartupFailed = true;
        return FALSE;
    }
    theApp.m_bAvenStartupFailed = false;""",
    )
    text = replace(
        text,
        "return TRUE;  // return TRUE unless you set the focus to a control\n\t\t\t\t  // EXCEPTION: OCX Property Pages should return FALSE",
        "return FALSE;  // This hidden receiver never requests keyboard focus.",
    )
    changes[Path("cppcryptfs/ui/MountPropertyPage.cpp")] = text
    return changes


def patch_source(source: Path) -> None:
    # Validate every edit before mutating the reusable dependency checkout.
    changes = source_changes(source)
    records = {}
    for relative, text in changes.items():
        path = source / relative
        before = digest(path)
        path.write_bytes(text.encode("utf-8"))
        records[str(relative)] = {"before": before, "after": digest(path)}
    shutil.copyfile(IDENTITY, source / "libipc/AvenProviderIdentity.h")
    receipt = {
        "upstream_version": VERSION,
        "upstream_commit": COMMIT,
        "scope": "Aven-owned IPC/window/settings identity and secret persistence; filesystem engine unchanged",
        "files": records,
        "identity_sha256": digest(IDENTITY),
    }
    (source / "AvenProviderPatch.json").write_text(json.dumps(receipt, indent=2) + "\n", encoding="utf-8")


def projects(source: Path, dokan: Path, rapidjson: Path, openssl: Path) -> None:
    for name in ("cppcryptfs", "cppcryptfsctl", "libcommonutil", "libcppcryptfs", "libipc"):
        project = source / name / f"{name}.vcxproj"
        text = project.read_text(encoding="utf-8-sig")
        # Upstream projects use absolute developer-machine dependency paths.
        text = re.sub(r"(?i)c:\\git\\rapidjson\\include", lambda _: str(rapidjson / "include"), text)
        text = re.sub(r"(?i)c:\\git\\openssl-(?:amd64|arm64|x86)-static\\", lambda _: str(openssl) + "\\", text)
        text = re.sub(r"(?i)C:\\Program Files(?: \(X86\))?\\OpenSSL\\include", lambda _: str(openssl / "include"), text)
        text = re.sub(r"(?i)C:\\Program Files\\Dokan\\Dokan Library-2\.3\.1", lambda _: str(dokan), text)
        text = text.replace(str(dokan) + "\\arm64\\lib\\", str(dokan) + "\\lib\\")
        text = replace(
            text,
            '<Import Project="$(VCTargetsPath)\\Microsoft.Cpp.targets" />',
            f"""<PropertyGroup>
    <IncludePath>{openssl / "include"};{rapidjson / "include"};{dokan / "include"};$(IncludePath)</IncludePath>
    <OutDir>$(AvenVaultBuildRoot)\\bin\\</OutDir>
    <OutputPath>$(AvenVaultBuildRoot)\\bin\\</OutputPath>
    <IntDir>$(AvenVaultBuildRoot)\\obj\\{name}\\</IntDir>
  </PropertyGroup>
  <Import Project="$(VCTargetsPath)\\Microsoft.Cpp.targets" />""",
        )
        project.write_bytes(text.encode("utf-8"))


def package(cache: Path, output: Path, destination: Path, driver: Path, arch: str) -> None:
    source = cache / "source/cppcryptfs-1.4.5.2"
    dokan_source = cache / "source/dokany-2.3.1.1000"
    rapidjson_source = cache / "source/rapidjson-1.1.0"
    openssl_source = cache / "source/openssl-3.5.9"
    if digest(driver) != DOKAN_HASHES[arch]:
        raise ValueError("Driver installer hash differs from the pinned official release")
    if destination.exists() and any(destination.iterdir()):
        raise ValueError("Package into an empty bounded staging slot; do not overwrite a working package")
    if not (source / "AvenProviderPatch.json").is_file():
        raise ValueError("Unpatched provider cannot be packaged")
    build = json.loads((output / "AvenProviderBuild.json").read_text(encoding="utf-8-sig"))
    if build["architecture"] != arch or build["patch_sha256"].lower() != digest(source / "AvenProviderPatch.json"):
        raise ValueError("Build receipt does not match this patched source/architecture")
    dokan_build = json.loads((output / "AvenDokanBuild.json").read_text(encoding="utf-8-sig"))
    if (
        dokan_build["architecture"] != arch
        or dokan_build["patch_sha256"] != digest(DOKAN_PATCH)
        or dokan_build["source_files"] != verify_dokan(cache)
        or dokan_build["recipe_sha256"] != digest(ROOT / "platforms/windows/vault/build-dokan.ps1")
        or dokan_build["tool_sha256"] != digest(Path(__file__))
    ):
        raise ValueError("Dokany user-mode build receipt does not match its pinned source")
    for name in ("cppcryptfs.exe", "cppcryptfsctl.exe", "dokan2.dll"):
        path = output / name
        expected = dokan_build["binary_sha256"] if name == "dokan2.dll" else build["binaries"][name].lower()
        if digest(path) != expected:
            raise ValueError("Built provider bytes changed")
        with path.open("rb") as stream:
            header = stream.read(64)
            if header[:2] != b"MZ":
                raise ValueError("Provider is not a Windows image")
            stream.seek(int.from_bytes(header[60:64], "little"))
            machine = stream.read(6)
        if machine != b"PE\x00\x00" + (0xAA64 if arch == "arm64" else 0x8664).to_bytes(2, "little"):
            raise ValueError("Provider architecture mismatch")
    dokan_archive = cache / "downloads/dokany-v2.3.1.1000.zip"
    if digest(dokan_archive) != SOURCE_ARCHIVES[dokan_archive.name]["sha256"]:
        raise ValueError("Corresponding Dokany source changed")
    destination.mkdir(parents=True, exist_ok=True)
    files = {
        output / "cppcryptfs.exe": "AvenVaultProvider.exe",
        output / "cppcryptfsctl.exe": "AvenVaultControl.exe",
        output / "dokan2.dll": "dokan2.dll",
        driver: f"Dokan_{'ARM64' if arch == 'arm64' else 'x64'}.msi",
        source / "LICENSE.txt": "notices/cppcryptfs-LICENSE.txt",
        source / "AvenProviderPatch.json": "notices/AvenProviderPatch.json",
        output / "AvenProviderBuild.json": "notices/AvenProviderBuild.json",
        output / "AvenDokanBuild.json": "notices/AvenDokanBuild.json",
        dokan_source / "license.lgpl.txt": "notices/Dokany-LGPL.txt",
        ROOT / "platforms/windows/vault/licenses/GPL-3.0.txt": "notices/GPL-3.0.txt",
        dokan_source / "license.mit.txt": "notices/Dokany-MIT.txt",
        dokan_archive: "source/dokany-v2.3.1.1000.zip",
        DOKAN_PATCH: "source/platforms/windows/vault/dokan-mount-attributes.patch",
        ROOT / "platforms/windows/vault/build-dokan.ps1": "source/platforms/windows/vault/build-dokan.ps1",
        Path(__file__): "source/tools/windows_vault.py",
        ROOT / "platforms/windows/vault/DOKANY_MODIFICATIONS.md": "notices/Dokany-Modifications.md",
        rapidjson_source / "license.txt": "notices/RapidJSON-LICENSE.txt",
        openssl_source / "LICENSE.txt": "notices/OpenSSL-LICENSE.txt",
    }
    for license_file in (source / "cppcryptfs/res/lic").glob("*.txt"):
        files[license_file] = "notices/cppcryptfs/" + license_file.name
    if (openssl_source / "NOTICE").is_file():
        files[openssl_source / "NOTICE"] = "notices/OpenSSL-NOTICE.txt"
    for original, relative in files.items():
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(original, target)
    manifest = {
        "schema": 1,
        "architecture": arch,
        "cppcryptfs": VERSION,
        "dokan": DOKAN_VERSION,
        "openssl": OPENSSL,
        "source": {"cppcryptfs": COMMIT, "dokan": DOKAN_VERSION},
        "files": {relative: digest(destination / relative) for relative in files.values()},
    }
    (destination / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def check_distribution(root: Path, arch: str) -> None:
    """Recheck source and attribution after assembling the final Windows tree."""
    storage = root / "PrivateStorage"
    # A build without the optional provider must not ship an orphaned library.
    for path in root.rglob("*"):
        if (
            path.name.lower() in {"dokan2.dll", "avenvaultprovider.exe", "avenvaultcontrol.exe"}
            and path.parent != storage
        ):
            raise ValueError("Unexpected Windows vault location")
    if not storage.exists():
        return
    manifest_path = storage / "manifest.json"
    if not manifest_path.is_file():
        raise ValueError("Missing Windows vault manifest")
    manifest = json.loads(manifest_path.read_bytes())
    if (
        manifest.get("architecture") != arch
        or manifest.get("dokan") != DOKAN_VERSION
        or manifest.get("cppcryptfs") != VERSION
        or manifest.get("schema") != 1
    ):
        raise ValueError("Wrong Windows vault package")
    files = manifest["files"]
    pinned = distribution_pins(arch)
    required = {
        "AvenVaultProvider.exe",
        "AvenVaultControl.exe",
        "dokan2.dll",
    }
    if not required.issubset(files) or any(files.get(name) != value for name, value in pinned.items()):
        raise ValueError("Incomplete or outdated Windows vault sources and notices")
    actual = {path.relative_to(storage).as_posix(): path for path in storage.rglob("*") if path.is_file()}
    del actual["manifest.json"]
    if set(actual) != set(files) or any(
        not path.stat().st_size or digest(path) != files[name] for name, path in actual.items()
    ):
        raise ValueError("Windows vault distribution differs from its manifest")


def distribution_pins(arch: str) -> dict[str, str]:
    archive = f"dokany-v{DOKAN_VERSION}.zip"
    installer = "Dokan_ARM64.msi" if arch == "arm64" else "Dokan_x64.msi"
    return {
        f"source/{archive}": SOURCE_ARCHIVES[archive]["sha256"],
        "source/platforms/windows/vault/dokan-mount-attributes.patch": DOKAN_PATCH_SHA256,
        "source/platforms/windows/vault/build-dokan.ps1": digest(ROOT / "platforms/windows/vault/build-dokan.ps1"),
        "source/tools/windows_vault.py": digest(Path(__file__)),
        "notices/Dokany-Modifications.md": digest(ROOT / "platforms/windows/vault/DOKANY_MODIFICATIONS.md"),
        "notices/GPL-3.0.txt": digest(ROOT / "platforms/windows/vault/licenses/GPL-3.0.txt"),
        "notices/Dokany-LGPL.txt": "a853c2ffec17057872340eee242ae4d96cbf2b520ae27d903e1b2fef1a5f9d1c",
        "notices/Dokany-MIT.txt": "7c7007fc460a096242df72182da1158536e62b170dea738d338bb6ebb394b27c",
        "notices/OpenSSL-LICENSE.txt": "7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a",
        "notices/RapidJSON-LICENSE.txt": "a140e5d46fe734a1c78f1a3c3ef207871dd75648be71fdda8e309b23ab8b1f32",
        "notices/cppcryptfs-LICENSE.txt": "f7dce037f1f81c3a376da7cc2aa9267fd3f9bfdc85a4234fdfb28311a299e4b6",
        "notices/cppcryptfs/aessiv_en.txt": "8c12f4c5ddbe8c6581a0e30d615457baf178387896e9c8b3d0acb266290ec58b",
        "notices/cppcryptfs/cppcryptfs_en.txt": "5dcbe067c790437ac8500d9f8486bb9785efa12afbf6ff73ea3652ff6ec3e580",
        "notices/cppcryptfs/dokany_lib_en.txt": "d2eee3d9df15248b83c6a9bf84e3f95e2f89254c7f5ffc9aca07196c6d2f03ad",
        "notices/cppcryptfs/dokany_mir_en.txt": "ed8bfbcc4ec74073aa5b706b164e49886a78e0238269540028bce079cf04e1e2",
        "notices/cppcryptfs/getopt_en.txt": "45300e9e15a91769913d7b69278525f46a2392b4536fe198b2e6b5ad8b27e614",
        "notices/cppcryptfs/openssl_en.txt": "8970b2646d2793e1100e013b98e90c01be3ade261cde0db570d748a434328a05",
        "notices/cppcryptfs/rapidjson_en.txt": "0fc0427dbe4e582b889025bded74d6acc4e5b686173079ec6fa318522a01fe75",
        "notices/cppcryptfs/secure_edit_en.txt": "05a109d2b627824cbe9f0c74c081a207b8d779b8c152f46ef4002baf92b7f81a",
        installer: DOKAN_HASHES[arch],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="action", required=True)
    staging = subparsers.add_parser("prepare")
    staging.add_argument("cache", type=Path)
    patch = subparsers.add_parser("patch")
    patch.add_argument("source", type=Path)
    dokan_patch = subparsers.add_parser("patch-dokan")
    dokan_patch.add_argument("source", type=Path)
    dokan_verify = subparsers.add_parser("verify-dokan")
    dokan_verify.add_argument("cache", type=Path)
    configure = subparsers.add_parser("projects")
    for name in ("source", "dokan", "rapidjson", "openssl"):
        configure.add_argument(name, type=Path)
    openssl = subparsers.add_parser("unpack-openssl")
    openssl.add_argument("cache", type=Path)
    bundle = subparsers.add_parser("package")
    for name in ("cache", "output", "destination", "driver"):
        bundle.add_argument(name, type=Path)
    bundle.add_argument("--arch", choices=tuple(DOKAN_HASHES), required=True)
    args = parser.parse_args()
    if args.action == "prepare":
        prepare(args.cache)
    elif args.action == "patch":
        patch_source(args.source)
    elif args.action == "patch-dokan":
        patch_dokan(args.source)
    elif args.action == "verify-dokan":
        print(json.dumps(verify_dokan(args.cache), sort_keys=True))
    elif args.action == "projects":
        projects(args.source, args.dokan, args.rapidjson, args.openssl)
    elif args.action == "unpack-openssl":
        unpack_openssl(args.cache)
    else:
        package(args.cache, args.output, args.destination, args.driver, args.arch)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
