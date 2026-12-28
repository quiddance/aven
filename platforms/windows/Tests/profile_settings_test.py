"""Run the production Settings routing, profile edit and publication paths with disposable host peers."""

import importlib.util
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("settings_peers", Path(__file__).with_name("links_settings_test.py"))
PEER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEER)


class ProfileSettingsTests(unittest.TestCase):
    def test_website_picker_refresh_waits_for_activation_and_keeps_authorized_order(self):
        settings = (SOURCE / "WinUI/SettingsWindow.h").read_text()
        source = (
            r"""
#include <algorithm>
#include <cassert>
#include <string>
#include <vector>
struct ProfileOption { std::string id; std::wstring name; };
struct SettingsProfileRow {
  std::string id;
  std::wstring name, icon;
  bool accessible = false;
};
struct Panel {
  std::vector<SettingsProfileRow> rows;
  bool readable() const { return true; }
  const auto& profiles() const { return rows; }
};
struct Window {
  Panel* profile_settings_;
  bool website_dialog_ = true;
  int pinned_hwnd_ = 3, foreground = 5, reads = 0;
  std::vector<SettingsProfileRow> shown;
  std::vector<ProfileOption> website_profile_options_;
  int GetForegroundWindow() const { return foreground; }
  bool CanRoutePinnedInput(int h) const { return h == foreground; }
  std::vector<ProfileOption> ReadWebsiteProfiles() {
    ++reads;
    return {{"work", L"Work"}, {"home", L"Home"}};
  }
  void RefreshWebsiteRules(const std::vector<ProfileOption>& rows) {
    website_profile_options_ = rows;
    shown = ProfileRows(rows);
  }
"""
            + PEER.method(settings, "  std::vector<SettingsProfileRow> ProfileRows(")
            + PEER.method(settings, "  void RefreshOpenWebsiteProfiles()")
            + r"""
};
int main() {
  Panel panel{{{"home", L"Home", L"", true}, {"extra", L"Extra", L"", true},
               {"work", L"Work", L"leaf.fill", true}}};
  Window w{};
  w.profile_settings_ = &panel;
  w.foreground = 3;
  w.RefreshOpenWebsiteProfiles();
  assert(w.reads == 1 && w.shown.size() == 2 && w.shown.front().icon == L"leaf.fill");
  panel.rows.back().icon = L"briefcase.fill";
  w.foreground = 5;
  w.RefreshOpenWebsiteProfiles();
  assert(w.reads == 1 && w.shown.front().icon == L"leaf.fill");
  w.foreground = 3;
  w.RefreshOpenWebsiteProfiles();
  assert(w.reads == 2 && w.shown.front().icon == L"briefcase.fill");
  panel.rows.back().accessible = false;
  panel.rows.back().name = L"Locked";
  w.foreground = 5;
  w.RefreshOpenWebsiteProfiles();
  assert(w.reads == 2 && w.shown.empty());
  w.foreground = 3;
  w.RefreshOpenWebsiteProfiles();
  assert(w.shown.front().icon.empty() && w.shown.front().name == L"Locked");
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)

    def test_import_read_and_forced_history_close(self):
        panel = (SOURCE / "WinUI/BrowserImport.h").read_text()
        source = (
            r"""
#include <cassert>
#include <initializer_list>
enum class Visibility { Collapsed, Visible };
enum class FocusState { Programmatic };
struct Control {
  bool IsDropDownOpen() const { return false; }
  void IsDropDownOpen(bool) {}
  Control Items() { return {}; }
  void Clear() {}
  void SelectedIndex(int) {}
  void Text(const wchar_t*) {}
  void Visibility(Visibility) {}
  void Focus(FocusState) {}
  void Stop() {}
  void clear() {}
  explicit operator bool() const { return false; }
};
struct Import {
  enum class Step { kClosed, kReading, kReview };
  Step step_ = Step::kClosed;
  bool picker_pending_ = false, applying_ = false, reset = false;
  int operation_ = 0;
  struct Cancellation { void store(bool) {} } *cancelled_ = nullptr;
  Control source_, spaces_, motion_, targets_, selected_, origin_, file_, editor_, landing_, launch_;
  struct DiaRow { Control menu; };
  std::initializer_list<DiaRow> dia_controls_{};
  void ClearSources() {}
  void ResetReview() { reset = true; }
"""
            + PEER.method(panel, "  bool busy()")
            + PEER.method(panel, "  bool Dismiss(bool focus")
            + r"""
};
int main() {
  Import panel;
  panel.step_ = Import::Step::kReading;
  assert(panel.busy() && panel.Dismiss() && !panel.busy());
  panel.step_ = Import::Step::kReview;
  panel.applying_ = true;
  panel.reset = false;
  assert(panel.Dismiss() && panel.busy() && !panel.reset);
  assert(panel.Dismiss(false) && panel.reset && !panel.busy());
  panel.picker_pending_ = true;
  assert(panel.busy());
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)

    def test_deep_links_and_profile_control_scope(self):
        settings = (SOURCE / "WinUI/SettingsWindow.h").read_text()
        parity = (SOURCE / "WinUI/SettingsParity.h").read_text()
        sections = parity[parity.index("enum class SettingsSection") : parity.index("struct SettingsCapabilities")]
        methods = (
            "  bool CanSelectCommandSection(",
            "  bool SelectCommandSection(",
            "  bool CanEditProfileControls(",
        )
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <string>
#include <string_view>
using HWND = int;
namespace winrt {
std::string to_string(std::wstring_view title) { return {title.begin(), title.end()}; }
}
"""
            + sections
            + r"""
using Section = SettingsSection;
struct ListViewItem {
  uint32_t key;
  bool enabled;
  explicit operator bool() const { return true; }
  uint32_t Tag() const { return key + 1; }
  bool IsEnabled() const { return enabled; }
  template<class T> T try_as() const { return *this; }
};
template<class T> T unbox_value(uint32_t tag) { return tag - 1; }
struct Sections {
  unsigned disabled = 99;
  explicit operator bool() const { return true; }
  const Sections& Items() const { return *this; }
  uint32_t Size() const { return 10; }
  ListViewItem GetAt(uint32_t index) const { return {index, disabled != index}; }
};
struct Header {
  int visits = 0;
  Section selected = Section::kGeneral;
  void Select(Section section) { selected = section; ++visits; }
};
struct Surface {
  bool blocked = false, readable = true;
  std::string id = "work";
  bool dialog_open() const { return blocked; }
  bool has_draft() const { return blocked; }
  bool busy() const { return blocked; }
  bool Picking() const { return blocked; }
  bool pending() const { return blocked; }
  bool accessible() const { return readable; }
  const std::string& selected() const { return id; }
};
struct Window {
  Sections sections_;
  Header header;
  Header* settings_header_ = &header;
  HWND pinned_owner_ = 11, pinned_hwnd_ = 22;
  void* context_ = this;
  bool showing = true, foreground = true;
  bool website_dialog_ = false, search_remove_dialog_ = false, traffic_ = false;
  Surface profile, styles, vpn, shortcuts, downloads, backup, import;
  Surface *profile_settings_ = &profile, *site_styles_ = &styles, *integrations_ = &vpn,
          *shortcuts_settings_ = &shortcuts, *profile_downloads_ = &downloads,
          *workspace_export_ = &backup, *browser_import_ = &import;
  Section active_section_ = Section::kProfiles;
  std::string search_profile_id_ = "work";
  bool open() const { return showing; }
  bool CanRoutePinnedInput(HWND settings) const { return settings == 22 && foreground; }
"""
            + "\n".join(PEER.method(settings, method) for method in methods)
            + r"""
};
int main() {
  Window w;
  assert(w.CanSelectCommandSection(11, &w));
  assert(!w.CanSelectCommandSection(21, &w) && !w.CanSelectCommandSection(11, nullptr));
  assert(!w.SelectCommandSection("Account") && !w.SelectCommandSection("Dock Icon"));
  unsigned index = 0;
  for (auto title : {"General", "Privacy", "Profiles", "Passwords & Autofill", "Links",
                     "Live Folders", "Dynamic Essentials", "Shortcuts", "App Icon", "Advanced"}) {
    assert(w.SelectCommandSection(title) && w.header.selected == static_cast<Section>(index++));
  }
  w.sections_.disabled = static_cast<unsigned>(Section::kProfiles);
  assert(!w.SelectCommandSection("Profiles"));
  w.sections_.disabled = 99;
  for (auto flag : {&w.website_dialog_, &w.search_remove_dialog_, &w.traffic_, &w.profile.blocked,
                    &w.styles.blocked, &w.vpn.blocked, &w.shortcuts.blocked, &w.downloads.blocked,
                    &w.backup.blocked, &w.import.blocked}) {
    *flag = true;
    assert(!w.CanSelectCommandSection(11, &w) && !w.SelectCommandSection("Profiles"));
    *flag = false;
  }
  w.foreground = false;
  assert(!w.SelectCommandSection("Profiles") && !w.CanEditProfileControls("work"));
  w.foreground = true;
  assert(w.header.visits == 10 && w.CanEditProfileControls("work"));
  assert(!w.CanEditProfileControls("other"));
  w.profile.blocked = true;
  assert(!w.CanEditProfileControls("work"));
  w.profile.blocked = false;
  w.profile.readable = false;
  assert(!w.CanEditProfileControls("work"));
  w.profile.readable = true;
  w.profile.id = "other";
  assert(!w.CanEditProfileControls("work"));
  w.profile.id = "work";
  w.active_section_ = Section::kGeneral;
  assert(!w.CanEditProfileControls("work"));
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)

    def test_ime_popup_cancel_and_save(self):
        panel = (SOURCE / "WinUI/ProfileSettings.h").read_text()
        source = (
            r"""
#include <cassert>
#include <memory>
#include <string>
#include <utility>
enum class Visibility { Collapsed, Visible };
enum { AVEN_PROFILE_CREATE, AVEN_PROFILE_EDIT };
struct Picker {
  bool open = true;
  std::string icon = "leaf.fill";
  std::string Value() const { return icon; }
  bool EmojiPopupOpen() const { return open; }
  bool DismissEmojiPopup() { return std::exchange(open, false); }
};
struct Dialog {
  bool open = true, enabled = true;
  explicit operator bool() const { return open; }
  void Hide() { open = false; }
  void IsPrimaryButtonEnabled(bool value) { enabled = value; }
};
struct Status {
  std::wstring text;
  void Text(const std::wstring& value) { text = value; }
  void Visibility(::Visibility) {}
};
std::string to_string(const std::string& text) { return text; }
struct Input {
  std::string name = "Work";
  std::string Text() const { return name; }
};
struct Callbacks {
  bool stale = true;
  int writes = 0, edits = 0;
  bool edit_draft(int, int, void*, const char* name, const char* icon,
                  void* sink, void(*copy)(void*, const char*, const char*, int32_t)) {
    ++edits;
    copy(sink, name, icon, *name && std::string(icon) == "leaf.fill");
    return true;
  }
  bool save_draft(int, int, void*, void* sink, void(*saved)(void*, const char*),
                  void(*error)(void*, const wchar_t*)) {
    if (stale) { error(sink, L"Stale"); return false; }
    ++writes;
    saved(sink, "chosen");
    return true;
  }
};
struct Panel {
  std::shared_ptr<int> dialog_lifetime_ = std::make_shared<int>();
  std::weak_ptr<int> owner_ = dialog_lifetime_;
  std::shared_ptr<Picker> icon_picker_ = std::make_shared<Picker>();
  Dialog dialog_;
  Input name_;
  Status dialog_error_;
  Callbacks callbacks_;
  void* draft_ = this;
  int context_ = 0, settings_ = 0, draft_kind_ = AVEN_PROFILE_EDIT;
  bool calling_ = false, draft_saved_ = false, composing_name_ = false, composing_icon_ = false;
  std::string saved_id_;
  bool CanAct() const { return !calling_; }
"""
            + panel[panel.index("  struct DraftValues {") : panel.index("  void OpenDraft(")]
            + PEER.method(panel, "  bool ValidateDraft()")
            + PEER.method(panel, "  bool composing()").splitlines()[0]
            + PEER.method(panel, "  void Dismiss()")
            + PEER.method(panel, "  bool SaveDraft()")
            + r"""
};
int main() {
  Panel p;
  for (auto composing : {&p.composing_name_, &p.composing_icon_}) {
    *composing = true;
    p.Dismiss();
    assert(p.dialog_ && p.icon_picker_->open && !p.SaveDraft());
    *composing = false;
  }
  assert(!p.SaveDraft() && p.dialog_error_.text.empty());
  p.Dismiss();
  assert(!p.icon_picker_->open && p.dialog_);
  p.name_.name = "";
  assert(!p.SaveDraft() && !p.dialog_.enabled && p.callbacks_.edits == 1);
  p.name_.name = std::string("a\0b", 3);
  assert(!p.SaveDraft() && p.callbacks_.edits == 1);
  p.name_.name = "Work";
  p.icon_picker_->icon = "unknown.fill";
  assert(!p.SaveDraft() && !p.dialog_.enabled && p.callbacks_.edits == 2);
  p.icon_picker_->icon = "leaf.fill";
  assert(!p.SaveDraft() && p.dialog_error_.text == L"Stale" && p.dialog_.enabled);
  p.Dismiss();
  assert(!p.dialog_ && !p.callbacks_.writes);
  Panel next;
  next.icon_picker_->open = false;
  next.callbacks_.stale = false;
  assert(next.SaveDraft() && next.saved_id_ == "chosen");
  assert(!next.SaveDraft() && next.callbacks_.writes == 1);
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)

    def test_only_successful_profile_save_republishes_local_spaces(self):
        native = (SOURCE / "chromium/window.cc").read_text()
        source = (
            r"""
#include <cassert>
#include <cstdint>
#include <memory>
#include <string>
using HWND = int;
constexpr int AVEN_WORKSPACE_INVALID = 1;
struct Core {
  void (*dispose)(char*) = [](char* value) { delete[] value; };
  char* draft_save(bool valid, int32_t* status, char**) {
    if (!valid) return nullptr;
    *status = 0;
    return new char[5]{'w','o','r','k',0};
  }
};
struct PinnedProfileDraft { Core core; bool value = false; };
struct Window {
  int peers = 0, settings = 0, spaces = 0, library = 0;
  bool retire_on_refresh = false;
  struct Weak {
    Window* ptr;
    Weak& GetWeakPtr() { return *this; }
    operator bool() const { return ptr->weak_factory_.ptr != nullptr; }
    Window* operator->() const { return ptr; }
  } weak_factory_{this};
  bool AdmitProfileDraft(HWND owner, PinnedProfileDraft* draft) { return owner == 1 && draft; }
  bool ProfileActionError(Core&, int32_t status, char*, void*, void(*)(void*, const wchar_t*)) {
    return !status;
  }
  void NotifyOtherWindowOfWorkspaceChange() { ++peers; }
  void PublishProfileSettings() {
    ++settings;
    if (retire_on_refresh) weak_factory_.ptr = nullptr;
  }
  void PublishNativeSpaces() { ++spaces; }
  void UpdatePinnedLibrary() { ++library; }
"""
            + PEER.method(native, "  bool SavePinnedProfileDraft(")
            + r"""
};
int main() {
  Window w;
  PinnedProfileDraft draft;
  std::string id;
  auto save = [&](int owner) {
    return w.SavePinnedProfileDraft(owner, &draft, &id,
        [](void* sink, const char* value) { *static_cast<std::string*>(sink) = value; }, nullptr);
  };
  assert(!save(1));
  draft.value = true;
  assert(!save(2) && id.empty() && !w.peers && !w.settings && !w.spaces && !w.library);
  assert(save(1) && id == "work" && w.peers == 1 && w.settings == 1 && w.spaces == 1 && w.library == 1);
  w.retire_on_refresh = true;
  assert(save(1) && w.peers == 2 && w.settings == 2 && w.spaces == 1 && w.library == 1);
}
"""
        )
        PEER.LinksSettingsTests.compile_run(self, source)


if __name__ == "__main__":
    unittest.main()
