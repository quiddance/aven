"""Exercise selected Firefox folders with a synthetic Win32 directory and Core callback."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

WINDOWS = Path(__file__).resolve().parents[1]

# Keep the production path checks, callback layout and reader. No host profile
# files are consulted. The Swift suite tests decoding and destination policy.
FIXTURE = r"""
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cwchar>
#include <map>
#include <memory>
#include <string>
#include <vector>
#include "settings_profiles_bridge.h"

namespace winrt {
std::string to_string(const std::wstring& s) { return {s.begin(), s.end()}; }
}

using Path = std::wstring;
const Path root = L"C:\\Firefox", base = root + L"\\Profiles";
const Path first = base + L"\\alpha", second = base + L"\\beta";
const Path saved = L"\\sessionstore.jsonlz4";
const Path recovery = L"\\sessionstore-backups\\recovery.jsonlz4";
const Path labels = L"\\containers.json";
const auto cancelled = std::make_shared<std::atomic_bool>(false);

#define _wcsicmp wcscasecmp
using HANDLE = int;
enum { INVALID_HANDLE_VALUE = -1, ERROR_FILE_NOT_FOUND, ERROR_NO_MORE_FILES };
enum { DRIVE_FIXED = 3, DRIVE_REMOVABLE };
enum { INVALID_FILE_ATTRIBUTES = -1, FILE_ATTRIBUTE_DIRECTORY = 1,
       FILE_ATTRIBUTE_REPARSE_POINT = 2, FILE_ATTRIBUTE_OFFLINE = 4 };
struct WIN32_FIND_DATAW { int dwFileAttributes; Path cFileName; };
std::vector<WIN32_FIND_DATAW> entries;
size_t position = 0;
int active_handles = 0, end_error = ERROR_NO_MORE_FILES;
bool FindNextFileW(HANDLE, WIN32_FIND_DATAW* item) {
  if (position == entries.size()) return false;
  *item = entries[position++];
  return true;
}
HANDLE FindFirstFileW(const wchar_t* path, WIN32_FIND_DATAW* item) {
  assert(path == base + L"\\*");
  ++active_handles;
  position = 0;
  assert(FindNextFileW(1, item));
  return 1;
}
int GetLastError() { return end_error; }
void FindClose(HANDLE) { --active_handles; }
int GetDriveTypeW(const wchar_t* drive) { return Path(drive) == L"C:\\" ? DRIVE_FIXED : 0; }
std::map<Path, int> folders;
std::map<Path, int> files;
int GetFileAttributesW(const wchar_t* path) {
  if (folders.contains(path)) return folders.at(path);
  return files.contains(path) ? 0 : INVALID_FILE_ATTRIBUTES;
}
bool ImportFilePresent(const Path& path) { return files.contains(path); }
"""

CHECKS = r"""
std::vector<Path> reads;
bool cancel_read = false, cancel_add = false;
std::vector<uint8_t> ReadLocalImport(const Path& path, size_t limit, bool& oversized) {
  if (!LocalBookmarkPath(path)) return {};
  assert(limit == (path.ends_with(labels) ? 1u : 16u) * 1024 * 1024);
  reads.push_back(path);
  if (cancel_read) *cancelled = true;
  if (files.at(path) == -1) {
    oversized = true;
    return {};
  }
  return {static_cast<uint8_t>(files.at(path))};
}

#define AVEN_WINDOWS_WINUI_BROWSER_PROFILE_SOURCES_H_
namespace aven::winui {
struct BrowserExtras { std::vector<Path> warnings; };
}
#include "FirefoxProfileSources.h"
using namespace aven;
using namespace aven::winui;

int releases = 0;
int32_t Add(void** draft, int32_t format, const char* name,
            const uint8_t* data, int32_t size, const uint8_t* prefs, int32_t prefs_size,
            const uint8_t* containers, int32_t length, void* gecko) {
  assert(format == AVEN_BROWSER_FIREFOX && std::string(name).starts_with("Firefox"));
  assert(!prefs && !prefs_size && !gecko && size == 1);
  if (*data == 0) return AVEN_BROWSER_INVALID;
  if (*data == 2)
    assert(containers && length == 1 && *containers == 8);
  else
    assert(!containers && !length);
  if (!*draft) *draft = new int(0);
  ++*static_cast<int*>(*draft);
  if (cancel_add) *cancelled = true;
  return AVEN_BROWSER_ADDED;
}

int main() {
  BookmarkImportCallbacks callbacks{};
  callbacks.candidate = [](const char* name, int32_t) -> int32_t {
    return std::string(name) != "Guest Profile";
  };
  callbacks.add = Add;
  callbacks.release = [](void* plan) { delete static_cast<int*>(plan); ++releases; };
  const int dir = FILE_ATTRIBUTE_DIRECTORY;
  folders = {{root, dir}, {base, dir}, {first, dir}, {second, dir},
             {first + L"\\sessionstore-backups", dir}, {base + L"\\Guest Profile", dir},
             {L"C:\\other", dir}};
  entries = {{dir, L"beta"}, {dir, L"alpha"}, {dir, L"Guest Profile"},
             {dir | FILE_ATTRIBUTE_REPARSE_POINT, L"link"},
             {dir | FILE_ATTRIBUTE_OFFLINE, L"offline"}};
  files = {{first + saved, 2}, {first + labels, 8}, {first + recovery, 2},
           {second + saved, 1}, {base + L"\\Guest Profile" + saved, 1}};
  for (auto name : {L"link", L"offline"}) {
    const auto dir_path = base + L"\\" + name;
    folders[dir_path] = dir;
    files[dir_path + saved] = 1;
  }
  const auto find = [&](Path path, bool backup = false) {
    return FindFirefoxProfiles(path, backup, callbacks, cancelled);
  };
  const auto rows = find(root).rows;
  assert(rows.size() == 2 && rows[0].directory == first && rows[1].directory == second);
  assert(rows[0].path == first + saved && !rows[0].has_history && !rows[0].has_bookmarks);
  const auto backups = find(base, true).rows;
  assert(backups.size() == 1 && backups.front().path == first + recovery);
  assert(find(first).rows.size() == 1 && find(second, true).rows.empty());
  assert(find(L"C:\\other").rows.empty() && find(L"\\\\remote\\Profiles").rows.empty());
  assert(find(first + Path(1, 0) + L"extra").rows.empty());
  folders[base] |= FILE_ATTRIBUTE_REPARSE_POINT;
  assert(find(root).rows.empty() && find(first).rows.empty());
  folders[base] = dir;
  assert(reads.empty() && active_handles == 0);

  BrowserExtras extras;
  const auto read = [&](std::vector<BrowserProfileSource> selected) {
    reads.clear();
    extras.warnings.clear();
    return ReadFirefoxProfiles(extras, selected, callbacks, cancelled);
  };
  {
    auto result = read(rows);
    assert(result.draft && *static_cast<int*>(result.draft.get()) == 2);
    assert(reads == std::vector<Path>({first + saved, first + labels, second + saved}));
    assert(extras.warnings.empty());
  }
  assert(releases == 1);
  assert(read(backups).draft && reads == std::vector<Path>({first + recovery, first + labels}));
  files.erase(first + recovery);
  assert(!read(backups).draft && reads.empty() && extras.warnings.size() == 1);
  auto bad = rows.front();
  bad.path = second + saved;
  auto other = rows.back();
  other.format = AVEN_BROWSER_ZEN;
  assert(!read({bad, other}).draft && reads.empty() && extras.warnings.size() == 2);

  files[first + saved] = -1;
  assert(read(rows).draft && extras.warnings.front().find(L"16 MiB") != Path::npos);
  files[first + saved] = 0;
  assert(read({rows[1], rows[0]}).draft && extras.warnings.size() == 1);
  files[first + saved] = 1;
  files[first + labels] = -1;
  assert(read(rows).draft && extras.warnings.front().find(L"1 MiB") != Path::npos);
  cancel_read = true;
  assert(!read(rows).draft && reads.size() == 1);
  assert(!read(rows).draft && reads.empty() && find(root).rows.empty());
  cancel_read = false;
  *cancelled = false;
  cancel_add = true;
  const auto before = releases;
  assert(!read(rows).draft && releases == before + 1 && reads.size() == 2);
  *cancelled = false;
  end_error = 5;
  assert(!find(root).error.empty() && active_handles == 0);
  end_error = ERROR_NO_MORE_FILES;
  entries.resize(4097, {0, L"ignored"});
  auto too_many = find(root);
  assert(too_many.rows.empty() && !too_many.error.empty() && active_handles == 0);
  entries.clear();
  for (int index = 0; index < 257; ++index) {
    const auto name = std::to_wstring(index);
    entries.push_back({dir, name});
    folders[base + L"\\" + name] = dir;
    files[base + L"\\" + name + saved] = 1;
  }
  auto too_many_profiles = find(base);
  assert(too_many_profiles.rows.empty() && !too_many_profiles.error.empty() && active_handles == 0);
}
"""


class FirefoxSourcesTest(unittest.TestCase):
    def test_selected_folder_discovery_and_read(self):
        compiler = os.getenv("CXX") or shutil.which("clang++") or shutil.which("g++")
        if not compiler:
            self.skipTest("Requires a C++ compiler")
        ui = WINDOWS / "WinUI"
        profiles = (ui / "BrowserProfileSources.h").read_text()
        rows = profiles[
            profiles.index("struct BrowserProfileSource {") : profiles.index(
                "inline BrowserSources FindBrowserProfiles"
            )
        ]
        bookmarks = (ui / "BookmarkSources.h").read_text()
        guard = bookmarks[
            bookmarks.index("inline bool LocalBookmarkPath") : bookmarks.index("inline HRESULT PickImportPath")
        ]
        result = bookmarks[
            bookmarks.index("struct BookmarkRead {") : bookmarks.index("inline winrt::handle OpenLocalImport")
        ]
        with tempfile.TemporaryDirectory() as folder:
            source = Path(folder) / "test.cc"
            (source.parent / "windows.h").write_text("using HWND = void*;\n")
            source.write_text(FIXTURE + rows + guard + result + CHECKS)
            binary = source.with_suffix("")
            subprocess.run(
                [
                    compiler,
                    "-std=c++20",
                    "-Wall",
                    "-Wextra",
                    "-Werror",
                    "-I",
                    folder,
                    "-I",
                    ui,
                    "-I",
                    WINDOWS / "chromium",
                    source,
                    "-o",
                    binary,
                ],
                check=True,
            )
            subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
