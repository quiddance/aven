"""Run the Downloads PDF selection and presentation decisions against disposable peers."""

import unittest
from pathlib import Path

from platforms.windows.Tests import links_settings_test
from platforms.windows.Tests.glance_links_test import method

WINDOWS = Path(__file__).resolve().parents[1]


class DownloadPdfPreviewTests(unittest.TestCase):
    def test_preview_layout_including_bad_pages_and_large_documents(self):
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include "platforms/windows/WinUI/DownloadPdfLayout.h"
#include <cassert>
#include <climits>

using namespace aven::winui;
int main() {
  using Fit = DownloadPdfLayout::Fit;
  const DownloadPdfLayout page{600, 800};
  assert(page.valid());
  assert(page.Scale(450, 400, Fit::kPage, 1) == .5);
  assert(page.Scale(450, 400, Fit::kWidth, 1) == .75);
  assert(page.Scale(450, 400, Fit::kManual, 3) == 3);
  assert(page.Scale(450, 400, Fit::kManual, 9) == 5);
  assert(page.Turned(1).Scale(400, 600, Fit::kPage, .7) == .5);
  assert(page.Turned(2).height == page.height);
  assert(page.Turned(3).height == page.width);
  assert(page.Raster(160).width == 120);
  assert(page.Raster(2560).height == 2560);
  for (double edge : {0., -1., double(NAN), double(INFINITY), 100001.}) {
    assert((!DownloadPdfLayout{edge, 10}.valid()));
    assert((!DownloadPdfLayout{10, edge}.valid()));
  }
  assert((DownloadPdfLayout{1, 100000}.Raster(160).width == 1));
  assert(FirstDownloadThumbnail(1, 1) == 1);
  assert(FirstDownloadThumbnail(3, 4) == 1);
  assert(FirstDownloadThumbnail(50, 100) == 48);
  assert(FirstDownloadThumbnail(INT_MAX, INT_MAX) == INT_MAX - 4);
}
""",
        )

    def test_preview_keyboard_never_routes_save_or_a_loading_document(self):
        source = (WINDOWS / "WinUI/DownloadPdfPreview.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <string_view>
#include <utility>
enum class PdfAction { kIn, kOut, kZoom, kPrint, kDownload };
struct Preview {
  struct { int document = 21; } state_;
  struct Toolbar {
    bool editing = false;
    bool CancelPageEdit() { return std::exchange(editing, false); }
  } controls;
  Toolbar* toolbar_ = nullptr;
  int calls = 0;
  PdfAction last = PdfAction::kDownload;
  void Dispatch(Preview* owner, int document, PdfAction action, int value) {
    assert(owner == this && document == 21 && value == 100 && action != PdfAction::kDownload);
    last = action;
    ++calls;
  }
  #include "shortcut.inc"
};
int main() {
  Preview view;
  assert(view.Shortcut("printPage") && !view.calls);
  view.toolbar_ = &view.controls;
  assert(view.Shortcut("savePage") && !view.calls);
  assert(!view.Shortcut("unrelated"));
  assert(view.Shortcut("printPage") && view.last == PdfAction::kPrint);
  assert(view.Shortcut("zoomIn") && view.last == PdfAction::kIn);
  assert(view.Shortcut("zoomOut") && view.last == PdfAction::kOut);
  assert(view.Shortcut("resetZoom") && view.last == PdfAction::kZoom);
  view.controls.editing = true;
  assert(view.Shortcut("dismissFeature") && !view.controls.editing);
  assert(!view.Shortcut("dismissFeature"));
  assert(view.calls == 4);
}
""",
            {"shortcut.inc": method(source, "bool Shortcut(")},
        )

    def test_only_the_selected_print_dialog_can_hold_activation(self):
        preview = (WINDOWS / "WinUI/DownloadPdfPreview.h").read_text()
        bridge = (WINDOWS / "chromium/pinned_library_bridge.h").read_text()
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <memory>
#include <cstdint>
using HWND = void*;
using UINT_PTR = uintptr_t;
using UINT = unsigned;
using WPARAM = uintptr_t;
using LPARAM = intptr_t;
#define CALLBACK
enum { WM_INITDIALOG = 1, WM_ACTIVATE, WA_INACTIVE = 0, GW_OWNER = 4 };
int LOWORD(WPARAM wparam) { return wparam & 65535; }
struct PRINTDLGW { HWND hwndOwner; LPARAM lCustData; };
constexpr wchar_t kDownloadPrintDialog[] = L"test";
int windows[4];
HWND host = windows, chooser = windows + 1, other = windows + 2, current = nullptr;
HWND parent = host;
int thread = 1;
HWND GetPropW(HWND w, const wchar_t*) { return w == host ? current : nullptr; }
bool SetPropW(HWND w, const wchar_t*, HWND h) { assert(w == host); current = h; return true; }
void RemovePropW(HWND w, const wchar_t*) { assert(w == host); current = nullptr; }
HWND GetWindow(HWND w, int) { return w == chooser ? parent : nullptr; }
int GetWindowThreadProcessId(HWND, void*) { return thread; }
int GetCurrentThreadId() { return 1; }
#include "owner.inc"
struct DownloadPdfPreview {
  HWND owner_ = host, chooser_ = nullptr;
  #include "print_hook.inc"
  #include "forget.inc"
};
int main() {
  using Preview = DownloadPdfPreview;
  auto view = std::make_shared<Preview>();
  std::weak_ptr<Preview> weak = view;
  PRINTDLGW options{host, reinterpret_cast<LPARAM>(&weak)};
  auto init = [&] { Preview::PrintHook(chooser, WM_INITDIALOG, 0, reinterpret_cast<LPARAM>(&options)); };
  parent = other;
  init();
  assert(!current);
  parent = host;
  init();
  assert(current == chooser && IsDownloadPrintDialog(host, chooser));
  assert(!IsDownloadPrintDialog(host, other));
  thread = 2;
  assert(!IsDownloadPrintDialog(host, chooser));
  thread = 1;
  Preview::PrintHook(chooser, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(host));
  assert(IsDownloadPrintDialog(host, chooser));
  view->ForgetChooser();
  assert(!current && !view->chooser_);
  init();
  Preview::PrintHook(chooser, WM_ACTIVATE, WA_INACTIVE, reinterpret_cast<LPARAM>(other));
  assert(!current && !IsDownloadPrintDialog(host, chooser));
  view.reset();
  init();
  assert(!current);
}
""",
            {
                "owner.inc": method(bridge, "inline bool IsDownloadPrintDialog("),
                "print_hook.inc": method(preview, "static UINT_PTR CALLBACK PrintHook("),
                "forget.inc": method(preview, "void ForgetChooser("),
            },
        )

    def test_print_requires_the_selected_accessible_owner_and_enabled_policy(self):
        source = (WINDOWS / "chromium/window.cc").read_text()
        blocks = {}
        for scope in ("Pinned", "Private"):
            body = method(source, f"bool Run{scope}MediaLibrary(")
            blocks[f"{scope}.inc"] = method(body, "if (action == MediaLibraryAction::kCanPrintPreview)")
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include <cassert>
#include <set>
enum class LibrarySection { kDownloads, kMedia };
enum class MediaLibraryAction { kCanPrintPreview };
namespace prefs { constexpr int kPrintingEnabled = 42; }
struct Profile {
  bool allowed = true;
  Profile* GetPrefs() { return this; }
  bool GetBoolean(int key) { return key == prefs::kPrintingEnabled && allowed; }
} profile;
struct Session { Profile* profile; } session{&profile};
struct Filter {
  bool present = true;
  bool IncludesProfile(int id) { return id == 17 && present; }
};
struct {
  Filter filter;
  LibrarySection section = LibrarySection::kDownloads;
  std::set<int> identities{12}, unavailable;
  int selected = 12;
} state;
struct {
  int profile = 17, state = 1, flags = 0;
  bool blocked = false;
} row;
namespace download {
struct DownloadItem {
  enum { COMPLETE };
  int GetState() { return COMPLETE; }
  bool IsDangerous() { return false; }
  bool IsInsecure() { return false; }
};
}
bool accessible = true;
Profile* PinnedLibraryProfile(int id) { return id == 17 ? &profile : nullptr; }
bool IsWorkspaceProfileAccessible(int id) { return accessible && id == 17; }
bool permitted(bool regular, int token = 12) {
  auto action = MediaLibraryAction::kCanPrintPreview;
  if (regular) {
    #include "Pinned.inc"
  } else {
    auto* private_session_ = &session;
    download::DownloadItem actual;
    auto* item = &actual;
    #include "Private.inc"
  }
  return false;
}
int main() {
  for (bool regular : {true, false}) {
    assert(permitted(regular));
    assert(!permitted(regular, 13));
    profile.allowed = false;
    assert(!permitted(regular));
    profile.allowed = true;
    state.section = LibrarySection::kMedia;
    assert(!permitted(regular));
    state.section = LibrarySection::kDownloads;
    row.state = 0;
    assert(!permitted(regular));
    row.state = 1;
  }
  accessible = false;
  assert(!permitted(true));
  accessible = true;
  state.filter.present = false;
  assert(!permitted(true));
  state.filter.present = true;
  row.flags = 4;
  assert(!permitted(true));
  state.unavailable.insert(12);
  assert(!permitted(false));
  state.unavailable.clear();
  state.identities.clear();
  assert(!permitted(false));
}
""",
            blocks,
        )

    def test_toolbar_callbacks_stop_after_selection_change_lock_or_retirement(self):
        source = (WINDOWS / "WinUI/LibraryView.h").read_text()
        branch = method(source, "if (download_pdf) {")
        links_settings_test.LinksSettingsTests.compile_run(
            self,
            r"""
#include "platforms/windows/WinUI/DownloadPdfLayout.h"
#include <cassert>
#include <functional>
#include <memory>
using namespace aven::winui;

// The peer stands in for WinUI. Execute the actual native callback wiring.
enum class LibrarySection { kDownloads, kMedia };
enum class MediaLibraryAction { kCanPrintPreview, kReveal };
enum class Visibility { Collapsed };
enum class ScrollBarVisibility { Disabled };
enum class ScrollMode { Disabled };
enum class HorizontalAlignment { Stretch };
enum class VerticalAlignment { Stretch };
struct Widget {
  void Visibility(::Visibility) {}
  void VerticalScrollBarVisibility(ScrollBarVisibility) {}
  void VerticalScrollMode(ScrollMode) {}
  void HorizontalContentAlignment(HorizontalAlignment) {}
  void VerticalContentAlignment(VerticalAlignment) {}
  void Content(int value) { assert(value == 1); }
};
struct DownloadPdfPreview {
  int owner;
  uint64_t token;
  std::function<bool()> print;
  std::function<void()> reveal;
  std::function<void()> print_focus_lost;
  int Build(int stream, int name, bool allowed) {
    assert(stream == 7 && name == 8 && allowed && owner == 9 && token == 11);
    return 1;
  }
};
struct Library {
  Widget preview_header_, preview_scroll_;
  std::function<void()> print_focus_lost;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(1);
  uint64_t preview_revision_ = 2, content_generation_ = 3;
  uint64_t selected_token_ = 11, preview_token_ = 11;
  bool open = true;
  int calls = 0, selected_actions_ = 2, media_owner_ = 9, media_context_ = 10;
  LibrarySection section_ = LibrarySection::kDownloads;
  std::shared_ptr<DownloadPdfPreview> download_pdf_;
  bool CurrentMediaToken(uint64_t token) const { return open && token == 11; }
  bool (*media_action_)(int, MediaLibraryAction, uint64_t, const wchar_t*) =
      [](int context, MediaLibraryAction action, uint64_t token, const wchar_t*) {
        return context == 10 && token == 11 && action == MediaLibraryAction::kCanPrintPreview;
      };
  void SendMedia(MediaLibraryAction action, uint64_t token) {
    assert(action == MediaLibraryAction::kReveal && token == 11);
    ++calls;
  }
  void Mount(bool download_pdf, uint64_t token) {
    int random = 7, name = 8;
    #include "mount.inc"
  }
};
int main() {
  auto library = std::make_unique<Library>();
  library->Mount(false, 11);
  assert(!library->download_pdf_);
  library->Mount(true, 11);
  auto old = library->download_pdf_;
  old->reveal();
  assert(library->calls == 1 && old->print());
  library->selected_actions_ = 0;
  old->reveal();
  library->selected_actions_ = 2;
  library->selected_token_ = 22;
  old->reveal();
  assert(!old->print());
  library->selected_token_ = 11;
  library->preview_token_ = 22;
  old->reveal();
  library->preview_token_ = 11;
  library->open = false;
  old->reveal();
  assert(!old->print());
  library->open = true;
  library->section_ = LibrarySection::kMedia;
  old->reveal();
  library->section_ = LibrarySection::kDownloads;
  ++library->preview_revision_;
  library->Mount(true, 11);
  old->reveal();
  assert(!old->print() && library->calls == 1);
  auto current = library->download_pdf_;
  current->reveal();
  assert(current->print() && library->calls == 2);
  ++library->content_generation_;
  current->reveal();
  assert(!current->print() && library->calls == 2);
  library.reset();
  old->reveal();
  current->reveal();
  assert(!old->print() && !current->print());
}
""",
            {"mount.inc": branch},
        )


if __name__ == "__main__":
    unittest.main()
