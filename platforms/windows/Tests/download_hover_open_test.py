"""Exercise actual native hover transfer actions with inert download peers."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]


def method(source, name):
    # Match the definition, not its declaration.
    start = source.rfind("inline ", 0, source.index("PinnedDownloads::" + name))
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


class DownloadHoverOpenTests(unittest.TestCase):
    def test_explicit_open_requires_current_visible_safe_completed_transfer(self):
        path = Path(os.environ.get("AVEN_DOWNLOADS_SOURCE", ROOT / "platforms/windows/chromium/pinned_downloads.h"))
        source = path.read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <map>
#include <string>
#include <vector>
struct Profile {};
enum class DownloadAction { kPause, kResume, kCancel, kOpen, kInspect, kVerify, kDrag };
struct Item {
  enum State { IN_PROGRESS, COMPLETE, CANCELLED, INTERRUPTED, MAX_DOWNLOAD_STATE };
  State state = COMPLETE;
  std::string full = "target", target = "target";
  bool web = true;
  const std::string& GetFullPath() const {return full;}
  const std::string& GetTargetFilePath() const {return target;}
  const Item& GetURL() const {return *this;}
  bool SchemeIsHTTPOrHTTPS() const {return web;}
  bool has_username() const {return false;}
  bool has_password() const {return false;}
  std::string spec() const {return "https://example.test/a";}
  bool included = true, removed = false, can_open = true, paused = false;
  int opens = 0, pauses = 0, resumes = 0, cancels = 0;
  State GetState() const { return state; }
  bool GetFileExternallyRemoved() const { return removed; }
  bool CanOpenDownload() { return can_open; }
  bool IsPaused() const { return paused; }
  bool CanResume() { return state == INTERRUPTED || paused; }
  void OpenDownload() { ++opens; }
  void Pause() { ++pauses; paused = true; }
  void Resume(bool) { ++resumes; paused = false; }
  void Cancel(bool) { ++cancels; state = CANCELLED; }
};
namespace download {using DownloadItem = Item;}
struct Manager {
  Profile* profile;
  Item* item;
  Profile* GetBrowserContext() { return profile; }
  Item* GetDownloadByGuid(const std::string& guid) { return guid == "visible" ? item : nullptr; }
};
struct PinnedDownloads {
  using Item = ::Item;
  ::Manager* manager;
  std::map<std::string, uint64_t> visible_tokens_{{"visible", 7}};
  bool Allows(Profile* profile) const { return profile != nullptr; }
  ::Manager* Manager() const { return manager; }
  static bool Includes(const Item& item) { return item.included; }
  static const wchar_t* Status(const Item&);
  enum class Scope { kRegular, kPrivate };
  Scope scope_ = Scope::kRegular;
  bool CanOpen(Item&) const;
  Item* Openable(Profile*, uint64_t) const;
  void Act(Profile*, DownloadAction, uint64_t);
};
METHODS
int main() {
  Profile current, other; Item item; Manager manager{&current, &item};
  PinnedDownloads downloads{&manager};
  assert(std::wstring(downloads.Status(item)) == L"Completed");
  assert(downloads.Openable(&current, 7) == &item);
  assert(!downloads.Openable(&other, 7) && !downloads.Openable(&current, 8));
  item.full = "replacement";
  downloads.Act(&current, DownloadAction::kOpen, 7);
  assert(!downloads.Openable(&current, 7) && item.opens == 0);
  item.full = item.target;
  item.web = false;
  downloads.Act(&current, DownloadAction::kOpen, 7);
  assert(!downloads.Openable(&current, 7) && item.opens == 0);
  downloads.scope_ = PinnedDownloads::Scope::kPrivate;
  assert(downloads.Openable(&current, 7));
  downloads.scope_ = PinnedDownloads::Scope::kRegular;
  item.web = true;
  downloads.Act(&current, DownloadAction::kOpen, 7); assert(item.opens == 1);
  downloads.Act(&other, DownloadAction::kOpen, 7);
  downloads.Act(nullptr, DownloadAction::kOpen, 7);
  downloads.Act(&current, DownloadAction::kOpen, 99); assert(item.opens == 1);
  for (auto state : {Item::IN_PROGRESS, Item::CANCELLED, Item::INTERRUPTED}) {
    item.state = state; assert(!downloads.Openable(&current, 7));
    downloads.Act(&current, DownloadAction::kOpen, 7); assert(item.opens == 1);
  }
  item.state = Item::COMPLETE;
  for (bool* gate : {&item.included, &item.can_open}) {
    *gate = false; assert(!downloads.Openable(&current, 7));
    downloads.Act(&current, DownloadAction::kOpen, 7); assert(item.opens == 1); *gate = true;
  }
  item.removed = true; downloads.Act(&current, DownloadAction::kOpen, 7);
  assert(std::wstring(downloads.Status(item)) == L"File missing");
  assert(!downloads.Openable(&current, 7));
  item.state = Item::INTERRUPTED;
  assert(std::wstring(downloads.Status(item)) == L"Interrupted");
  item.state = Item::COMPLETE;
  assert(item.opens == 1 && !downloads.Openable(&current, 7));
  item.removed = false;
  assert(std::wstring(downloads.Status(item)) == L"Completed");
  downloads.visible_tokens_.clear();
  downloads.Act(&current, DownloadAction::kOpen, 7); assert(item.opens == 1);
  downloads.visible_tokens_["visible"] = 8; item.state = Item::IN_PROGRESS;
  downloads.Act(&current, DownloadAction::kPause, 8); assert(item.pauses == 1);
  downloads.Act(&current, DownloadAction::kResume, 8); assert(item.resumes == 1);
  downloads.Act(&current, DownloadAction::kCancel, 8); assert(item.cancels == 1);
  manager.item = nullptr; downloads.Act(&current, DownloadAction::kOpen, 8);
  assert(!downloads.Openable(&current, 8));
}
"""
        fixture = fixture.replace(
            "METHODS",
            "\n".join(method(source, name) for name in ("Status", "CanOpen", "Openable", "Act")),
        )
        with tempfile.TemporaryDirectory(prefix="aven-hover-open-") as temp:
            source_file = Path(temp) / "test.cc"
            binary = Path(temp) / "test"
            source_file.write_text(fixture)
            subprocess.run(
                ["clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror", str(source_file), "-o", str(binary)],
                check=True,
            )
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
