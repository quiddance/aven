"""Exercise the production Windows file-ID resolver with inert OS calls."""

import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


class DownloadRenameTests(unittest.TestCase):
    def test_id_locates_only_verified_renames(self):
        source = (ROOT / "platforms/windows/prototype/download_file.h").read_text()
        resolver = source[
            source.index("inline InspectedDownloadPath FindRenamedDownload(") : source.index(
                "}  // namespace aven::windows"
            )
        ]
        index = (ROOT / "platforms/desktop/chromium/download_index.cc").read_text()
        start = index.index("  struct FileReference {")
        backend = index[start : index.index("#endif", start)]
        start = index.index("    if (!reference.path.empty() && reference.path != metadata.path)")
        action = index[start : index.index("    const std::string canonical =", start)]
        start = index.index("          // Reconcile before a replayed engine snapshot")
        replay = index[start : index.index("          if (file.state !=", start)]
        window = (ROOT / "platforms/windows/chromium/window.cc").read_text()
        hide = window[
            window.index("  static bool MatchesDownloadTransfer(") : window.index("  uint64_t DownloadGesture(")
        ]
        fixture = r"""
#include <algorithm>
#include <array>
#include <bit>
#include <cassert>
#include <cstdint>
#include <filesystem>
#include <set>
#include <string>
#include <vector>
#include "core/Sources/AvenDownloadRepositoryABI/aven_download_repository_bridge.h"

using BYTE = unsigned char;
using LONGLONG = int64_t;
using DWORD = uint32_t;
struct FILE_ID_INFO { unsigned long long VolumeSerialNumber = 123; };
struct FILE_ID_128 { BYTE Identifier[16]; };
struct FILE_ID_DESCRIPTOR {
  DWORD dwSize;
  int Type;
  FILE_ID_128 ExtendedFileId;
  struct { LONGLONG QuadPart; } FileId;
};
enum { FileIdInfo, ExtendedFileIdType, FileIdType, FILE_READ_ATTRIBUTES,
       FILE_SHARE_READ, FILE_FLAG_OPEN_REPARSE_POINT, VOLUME_NAME_DOS };
constexpr int INVALID_HANDLE_VALUE = -1;
struct DownloadFileHandle {
  explicit DownloadFileHandle(int value) { assert(value == 1); }
  int get() const { return 1; }
};
enum class DownloadFileState { kUnverified, kPresent, kMissing };
enum { ERROR_INVALID_PARAMETER = 1, ERROR_NOT_SUPPORTED, ERROR_INVALID_FUNCTION,
       ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_ACCESS_DENIED, ERROR_SHARING_VIOLATION };
int last_error = 0, extended_error = ERROR_INVALID_PARAMETER, legacy_error = 0;
int GetLastError() { return last_error; }
struct InspectedDownloadPath {
  DownloadFileState state = DownloadFileState::kUnverified;
  std::filesystem::path canonical_path;
  std::string identity;
  std::vector<DownloadFileHandle> handles;
};
const std::string original = "windows:123:42:01000000000000000000000000000000";
std::string actual = original;
std::wstring located = L"\\\\?\\/owned/renamed.txt";
bool denied = false;
int lookups = 0;
bool GetFileInformationByHandleEx(int, int, FILE_ID_INFO*, size_t) { return true; }
int OpenFileById(int, FILE_ID_DESCRIPTOR* descriptor, int access, int share,
                 void*, int flags) {
  assert(access == FILE_READ_ATTRIBUTES && share == FILE_SHARE_READ);
  assert(flags == FILE_FLAG_OPEN_REPARSE_POINT);
  ++lookups;
  if (descriptor->Type == FileIdType) assert(descriptor->FileId.QuadPart == 1);
  last_error = descriptor->Type == ExtendedFileIdType ? extended_error : legacy_error;
  return last_error ? INVALID_HANDLE_VALUE : 1;
}
DWORD GetFinalPathNameByHandleW(int, wchar_t* out, DWORD size, int) {
  assert(size > located.size());
  std::copy(located.begin(), located.end(), out);
  return located.size();
}
InspectedDownloadPath InspectDownloadPath(const std::filesystem::path& path, bool directory) {
  if (!directory && denied) return {};
  return {DownloadFileState::kPresent, path, actual, {DownloadFileHandle(1)}};
}
namespace windows {
using ::DownloadFileState;
using ::InspectedDownloadPath;
using ::InspectDownloadPath;
RESOLVER
}
namespace base {
struct FilePath {
  std::string path;
  static FilePath FromUTF8Unsafe(std::string path) { return {path}; }
  bool IsNetwork() const { return false; }
  std::string value() const { return path; }
  std::string AsUTF8Unsafe() const { return path; }
  FilePath BaseName() const { return {std::filesystem::path(path).filename()}; }
};
}
const std::string old_path = "/owned/old.txt";
struct DesktopDownloadIndex {
  struct LibraryRow {
    std::string id, name, engine_name, engine_path;
    double started;
    uint32_t actions;
    int state;
  };
};
namespace download {
struct DownloadItem {
  enum State { IN_PROGRESS, COMPLETE };
  State state = COMPLETE;
  std::string name = "old.txt", target = old_path;
  State GetState() const { return state; }
  base::FilePath GetTargetFilePath() const { return {target}; }
  base::FilePath GetFileNameToReportUser() const { return {name}; }
  auto GetStartTime() const { return *this; }
  double InSecondsFSinceUnixEpoch() const { return 42; }
};
}
HIDE
std::string resolved = old_path;
int reference_status = AVEN_DOWNLOAD_REPOSITORY_OK;
int rename_status = AVEN_DOWNLOAD_REPOSITORY_OK;
struct Backend {
  const std::string profile = "profile", guid = "guid";
  AvenDownloadRepositoryHandle handle = this;
  bool VaultForProfile(const std::string&) { return false; }
  decltype(&aven_download_repository_file_reference) reference_ =
      [](void*, const char*, const char*, double, void* context, AvenDownloadFileReferenceVisitor visitor) {
        if (!reference_status) visitor(context, "old.txt", old_path.c_str(), resolved.c_str(), original.c_str());
        return reference_status;
      };
  decltype(&aven_download_repository_reconcile_rename) rename_ =
      [](void*, const char*, const char*, double, const char*, const char*, const char*, const char* identity) {
        assert(identity == original);
        return rename_status;
      };
  BACKEND
  struct Metadata { std::string path = old_path; double started = 42; };
  struct Result { bool renamed = false, checked_old_path = false; };
  Result action(const InspectedDownloadPath& file) {
    Result result;
    Metadata metadata;
    auto id = profile + ":" + guid;
    auto reference = Reference(handle, profile, id, metadata.started);
    ACTION
    result.checked_old_path = true;
    return result;
  }
  enum class Replay { kRetry, kRenamed, kUpsert, kVerified };
  Replay replay(const InspectedDownloadPath& file) {
    bool completed_changed = false, committed = true;
    std::set<std::string> skip_replay, verified;
    Metadata metadata;
    for (auto* snapshot : {&metadata}) {
      REPLAY
      return Replay::kUpsert;
    }
    assert(skip_replay.contains(guid));
    if (committed && !completed_changed) {
      assert(verified.contains(profile + ":" + guid));
      return Replay::kVerified;
    }
    assert(committed == completed_changed);
    return committed ? Replay::kRenamed : Replay::kRetry;
  }
};
int main() {
  using windows::FindRenamedDownload;
  DesktopDownloadIndex::LibraryRow row{"profile:guid", "renamed.txt", "old.txt", old_path, 42, 64, 1};
  // Unloaded history cannot be hidden. A fresh action after loading must
  // match the exact original transfer even when the displayed name changed.
  download::DownloadItem item;
  assert(!CanHideDownloadTransfer(nullptr, row));
  item.target = "/different/old.txt";
  assert(!CanHideDownloadTransfer(&item, row));
  item.target = old_path;
  item.state = download::DownloadItem::IN_PROGRESS;
  assert(!CanHideDownloadTransfer(&item, row));
  item.state = download::DownloadItem::COMPLETE;
  assert(CanHideDownloadTransfer(&item, row));
  row.id = "capture:guid";
  assert(CanHideDownloadTransfer(nullptr, row));
  const auto resolves = [](const std::string& id) {
    auto file = FindRenamedDownload("/owned/old.txt", id);
    return file.state == DownloadFileState::kPresent;
  };
  assert(!resolves("windows-remote:123:42:1:2:share"));
  assert(!resolves("windows:456:42:01000000000000000000000000000000"));
  assert(!resolves("windows:123:42:bad"));
  assert(lookups == 0);
  assert(resolves(original) && lookups == 2);
  Backend backend;
  for (auto state : {DownloadFileState::kMissing, DownloadFileState::kPresent}) {
    InspectedDownloadPath old{state, old_path, "replacement", {}};
    auto retry = [&] {
      const auto result = backend.action(old);
      assert(!result.renamed && !result.checked_old_path);
      assert(backend.replay(old) == Backend::Replay::kRetry);
    };
    extended_error = ERROR_ACCESS_DENIED;
    legacy_error = ERROR_FILE_NOT_FOUND;
    retry();
    extended_error = ERROR_INVALID_PARAMETER;
    assert(backend.action(old).checked_old_path);
    assert(backend.replay(old) == Backend::Replay::kUpsert);
    legacy_error = ERROR_SHARING_VIOLATION;
    retry();
    legacy_error = 0;
    denied = true;
    retry();
    denied = false;
    reference_status = AVEN_DOWNLOAD_REPOSITORY_STORAGE;
    retry();
    reference_status = AVEN_DOWNLOAD_REPOSITORY_OK;
    rename_status = AVEN_DOWNLOAD_REPOSITORY_BUSY;
    retry();
    rename_status = AVEN_DOWNLOAD_REPOSITORY_STORAGE;
    retry();
    rename_status = AVEN_DOWNLOAD_REPOSITORY_OK;
    assert(backend.action(old).renamed);
    assert(backend.replay(old) == Backend::Replay::kRenamed);
    resolved = "/owned/renamed.txt";
    assert(backend.replay(old) == Backend::Replay::kVerified);
    actual = "replacement";
    assert(backend.replay(old) == Backend::Replay::kRetry);
    actual = original;
    denied = true;
    assert(backend.replay(old) == Backend::Replay::kRetry);
    denied = false;
    resolved = old_path;
  }
  actual = "replacement";
  assert(!resolves(original));
  actual = original;
  denied = true;
  assert(!resolves(original));
  denied = false;
  for (auto other : {L"/other/renamed.txt", L"/owned/renamed.exe", L"/owned/old.txt"}) {
    located = std::wstring(L"\\\\?\\") + other;
    assert(!resolves(original));
  }
}
"""
        with tempfile.TemporaryDirectory(prefix="aven-download-rename-") as temp:
            path = Path(temp) / "test.cc"
            binary = Path(temp) / "test"
            path.write_text(
                fixture.replace("RESOLVER", resolver)
                .replace("BACKEND", backend)
                .replace("HIDE", hide)
                .replace("ACTION", action)
                .replace("REPLAY", replay)
            )
            subprocess.run(
                ["clang++", "-I", str(ROOT), "-std=c++20", "-Wall", "-Wextra", "-Werror", str(path), "-o", str(binary)],
                check=True,
            )
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
