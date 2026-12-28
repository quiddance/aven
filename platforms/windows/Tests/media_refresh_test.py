"""Exercise Media publication with controlled index and scan replies, no browser or files."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method


class MediaRefreshTests(unittest.TestCase):
    def test_draft_stale_replies_and_unavailable_sources(self):
        native = (Path(__file__).resolve().parents[1] / "chromium/media_panel_native.h").read_text()
        methods = (
            "void RetireNativeMedia(",
            "void PublishNativeMedia(",
            "bool CanFinishNativeMediaRefresh(",
            "void CompleteNativeMediaDownloads(",
            "void ReadNativeMediaDownloads(",
            "void FinishNativeMediaScan(",
            "void RefreshNativeMedia(",
            "void PollNativeMediaRefresh(",
        )
        source = r"""
#include <algorithm>
#include <atomic>
#include <cassert>
#include <filesystem>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

namespace windows {
struct MediaRecord {
  uint64_t token = 0;
  std::wstring title, source, kind, text;
  std::string path, identity, profile;
  double created = 0, expires = 0;
  bool clipboard = false;
};
struct MediaScanResult {std::vector<MediaRecord> files; std::wstring notice;};
uint64_t NextMediaToken(){static uint64_t next=1; return next++;}
double MediaNow(){return 10;}
bool MediaMatches(std::wstring value, std::wstring query){return value.find(query)!=value.npos;}
auto MergeMediaFiles(auto downloads, const auto& files) {
  downloads.insert(downloads.end(), files.begin(), files.end());
  return downloads;
}
using Roots = std::vector<std::pair<std::filesystem::path, std::wstring>>;
Roots MediaKnownFolders(){std::abort();}
MediaScanResult ScanMediaFolders(Roots, bool){std::abort();}
}

#define FROM_HERE 0
namespace base {
struct FilePath {
  std::string value() const {return "fixture";}
  static FilePath FromUTF8Unsafe(std::string){return {};}
  FilePath AppendASCII(const char*) const {return {};}
  bool empty() const {return false;}
};
std::wstring UTF8ToWide(std::string s){return {s.begin(),s.end()};}
template<class T> using WeakPtr=T*;
auto BindOnce(auto fn, auto... args){return std::bind_front(fn, args...);}
int MayBlock(){return 0;}
namespace TaskPriority {constexpr int USER_VISIBLE=1;}
namespace TaskShutdownBehavior {constexpr int SKIP_ON_SHUTDOWN=2;}
namespace ThreadPool {
struct Runner {
  bool accept = true;
  std::function<void(windows::MediaScanResult)> finish;
  bool PostTaskAndReplyWithResult(int, auto, auto reply) {
    if (accept) finish = reply;
    return accept;
  }
} runner;
auto* CreateCOMSTATaskRunner(std::initializer_list<int>){return &runner;}
}
}
struct DesktopDownloadIndex {
  using Cursor=int;
  struct LibraryFilter {bool media; int state; std::vector<std::string> profiles;};
  struct LibraryRow {
    std::string profile="profile", id="id", name="download", kind="image";
    int state=1, flags=0;
    double started=0;
  };
  struct LibraryFileResult {bool stream; std::string identity, path;};
  struct LibraryPage {int status; std::vector<LibraryRow> rows; std::optional<Cursor> next;};
  std::function<void(LibraryPage)> reply;
  std::function<void(LibraryFileResult)> file_reply;
  bool delay_file = false;
  bool ready = true;
  bool library_ready(){return ready;}
  void ReadLibrary(LibraryFilter, std::optional<Cursor>, auto fn){reply=fn;}
  void OpenLibraryFile(std::string, std::string, std::string, std::string, double, auto fn) {
    if (delay_file) { file_reply=fn; return; }
    fn(LibraryFileResult{false, {}, {}});
  }
};
struct MediaPanelRow {
  uint64_t token;
  const wchar_t *title, *source, *kind;
  double created, expires;
  bool clipboard, file;
};
struct WindowsWindow {
  BATCH;
  struct State {
    std::vector<windows::MediaRecord> files, downloads;
    std::wstring query, notice, folder_notice, download_notice;
    std::shared_ptr<std::atomic_bool> canceled;
    std::shared_ptr<NativeMediaDownloadBatch> download_batch;
    bool loading=false, refresh_on_resume=false;
    uint64_t generation=0,published=0,validating_preview=0;
    double refreshed=0;
  } native_media_, private_media;
  struct Export{bool is_private;} *native_private_media_export_=nullptr;
  struct Clipboard {
    std::vector<windows::MediaRecord> entries;
    int revision=0;
    bool paused=false;
  } clipboard, *native_clipboard_=&clipboard;
  struct UI {
    int updates=0;
    bool busy=false;
    size_t count=0;
    std::wstring notice;
    void update(int,int,MediaPanelRow*,size_t n,bool loading,bool,bool,bool,const wchar_t* text) {
      ++updates; busy=loading; count=n; notice=text;
    }
  } ui, *media_panel_api_=&ui;
  struct Factory {WindowsWindow* self; auto GetWeakPtr(){return self;}} weak_factory_{this};
  DesktopDownloadIndex index;
  struct Profile{std::string id;};
  std::vector<Profile> profiles{{"profile"}};
  auto PinnedLibraryProfiles(){return profiles;}
  auto* PinnedLibraryDownloadIndex(){return &index;}
  bool NativeMediaProfileAccessible(std::string){return true;}
  bool current=true;
  bool NativeMediaCurrent(bool){return current;}
  int NativeMediaOwner(bool){return 1;}
  int NativeMediaContext(bool){return 1;}
  State& NativeMedia(bool priv){return priv ? private_media : native_media_;}
  void CancelNativePrivateMediaExport(){std::abort();}
  void CloseNativeMediaPreview(bool,bool){}
  void RefreshNativePrivateDownloads(){}
  bool NativeMediaFixture(){return true;}
  base::FilePath NativeMediaFixtureRoot(){return {};}
  METHODS
};
int main() {
  WindowsWindow window;
  auto& state=window.native_media_;
  auto& ui=window.ui;
  auto& runner=base::ThreadPool::runner;
  windows::MediaRecord photo, audio;
  photo.title=L"picture"; photo.path="image"; photo.identity="first";
  audio.title=L"music"; audio.path="audio";
  window.RefreshNativeMedia(false);
  assert(ui.busy);
  auto old=runner.finish;
  auto page=window.index.reply;
  auto canceled=state.canceled;
  state.notice=L"obsolete";
  window.RetireNativeMedia(false);
  assert(*canceled && !state.loading && !state.download_batch && state.notice.empty());
  window.RefreshNativeMedia(false);
  state.query=L"pic";
  int before=ui.updates;
  old({{audio}, L"stale"});
  page({-1, {}, {}});
  assert(before==ui.updates && state.files.empty() && state.loading);
  runner.finish({{photo,audio}, L"Couldn’t read Videos."});
  assert(ui.busy && ui.count==1 && state.query==L"pic");
  auto token=state.files[0].token;
  window.index.reply({-1, {}, {}});
  assert(!ui.busy && ui.notice==L"Couldn’t read Videos. Couldn’t read Aven Downloads.");
  window.RefreshNativeMedia(false);
  assert(ui.notice.empty());
  window.index.reply({0, std::vector<DesktopDownloadIndex::LibraryRow>(501), {}});
  assert(ui.busy);
  runner.finish({{photo}, L""});
  assert(!ui.busy && ui.notice.find(L"500")!=ui.notice.npos &&
         ui.notice.find(L"Couldn’t read")!=ui.notice.npos && state.files[0].token==token);
  window.index.ready=false;
  window.RefreshNativeMedia(false);
  assert(!state.download_batch);
  photo.identity="replacement";
  runner.finish({{photo}, L""});
  assert(!ui.busy && ui.notice==L"Couldn’t read Aven Downloads." &&
         state.files[0].token!=token && ui.count==1);
  runner.accept=false;
  window.index.ready=true;
  window.profiles.clear();
  window.RefreshNativeMedia(false);
  assert(!ui.busy && ui.count==0 && !state.download_batch && state.query==L"pic" &&
         ui.notice==L"Couldn’t scan media folders. Try Refresh. Couldn’t read Aven Downloads.");
  window.RefreshNativeMedia(true);
  assert(!ui.busy && ui.notice==L"Couldn’t scan media folders. Try Refresh.");

  runner.accept=true;
  window.profiles.push_back({"profile"});
  for (bool priv : {false, true}) {
    auto& panel=window.NativeMedia(priv);
    panel.query=L"pic";
    window.RefreshNativeMedia(priv);
    auto suspended=runner.finish;
    auto stale_page=window.index.reply;
    window.current=false;
    before=ui.updates;
    suspended({{audio}, L"hidden"});
    assert(!panel.loading && !panel.download_batch && panel.refresh_on_resume);
    window.PollNativeMediaRefresh(priv, 11);
    assert(ui.updates==before && !panel.loading && panel.refresh_on_resume);
    window.current=true;
    window.PollNativeMediaRefresh(priv, 12);
    assert(panel.loading && ui.busy && !panel.refresh_on_resume);
    const auto generation=panel.generation;
    window.current=false;
    suspended({{audio}, L"retired"});
    if(!priv) stale_page({-1, {}, {}});
    assert(panel.loading && !panel.refresh_on_resume);
    window.current=true;
    window.PollNativeMediaRefresh(priv, 13);
    assert(panel.generation==generation);
    if(!priv) window.index.reply({0, {}, {}});
    runner.finish({{photo}, L""});
    assert(!ui.busy && ui.count==1 && ui.notice.empty() && panel.query==L"pic");

    window.RefreshNativeMedia(priv);
    window.current=false;
    runner.finish({{}, L"discard"});
    assert(panel.refresh_on_resume);
    window.RetireNativeMedia(priv);
    window.current=true;
    before=ui.updates;
    window.PollNativeMediaRefresh(priv, 14);
    assert(ui.updates==before && !panel.loading && !panel.refresh_on_resume);
  }
  for (bool awaiting_file : {false, true}) {
    window.RefreshNativeMedia(false);
    runner.finish({{photo}, L""});
    assert(ui.busy && !state.loading && state.download_batch);
    auto suspended_page=window.index.reply;
    window.index.delay_file=awaiting_file;
    if(awaiting_file) suspended_page({0, {{}}, {}});
    auto suspended_file=window.index.file_reply;
    window.current=false;
    before=ui.updates;
    if(awaiting_file) suspended_file({true, "old", "stale"});
    else suspended_page({0, {{}}, {}});
    assert(!state.download_batch && state.refresh_on_resume && ui.updates==before);
    window.current=true;
    window.PollNativeMediaRefresh(false, 15);
    assert(ui.busy && state.loading && state.download_batch && !state.refresh_on_resume);
    window.current=false;
    if(awaiting_file) suspended_file({true, "old", "stale"});
    else suspended_page({-1, {}, {}});
    assert(state.loading && state.download_batch && !state.refresh_on_resume);
    window.current=true;
    window.index.reply({0, {}, {}});
    runner.finish({{photo}, L""});
    assert(!ui.busy && ui.count==1 && ui.notice.empty());
  }
  // A slow indexed result can arrive after multiple periodic folder scans.
  window.RefreshNativeMedia(false);
  auto original=state.download_batch;
  auto slow_page=window.index.reply;
  runner.finish({{photo}, L""});
  window.PollNativeMediaRefresh(false, 41);
  assert(state.loading && state.download_batch==original);
  slow_page({0, {{}}, {}});
  auto slow_file=window.index.file_reply;
  runner.finish({{photo}, L""});
  window.PollNativeMediaRefresh(false, 72);
  assert(state.loading && state.download_batch==original);
  runner.finish({{photo}, L""});
  assert(ui.busy && ui.count==1);
  slow_file({true, "verified", "slow"});
  assert(!ui.busy && !state.download_batch && state.downloads.size()==1);
}
"""
        actual = "\n".join(method(native, signature) for signature in methods)
        source = source.replace("BATCH", method(native, "struct NativeMediaDownloadBatch {"))
        links_settings_test.LinksSettingsTests.compile_run(self, source.replace("METHODS", actual))
