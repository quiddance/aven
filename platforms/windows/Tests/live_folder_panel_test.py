"""Drive the WinUI Live Folders panel against disposable XAML and Core peers."""

import importlib.util
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("links_peer", Path(__file__).with_name("links_settings_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class LiveFolderPanelTests(unittest.TestCase):
    def test_fixed_context_edits_status_and_retired_callbacks(self):
        view = (WINUI / "IntegrationView.h").read_text()
        settings = (WINUI / "IntegrationSettings.h").read_text()
        methods = [
            view[view.index("using Items =") : view.index("inline Object Call(")],
            view[view.index("inline Object Choice(") : view.index("inline Button Click(")],
            view[view.index("struct Form {") : view.index("}  // namespace")],
            settings[settings.index("class Panel {") : settings.index("}  // namespace")],
        ]
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cwctype>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>
using hstring = std::wstring;
using std::to_wstring;
hstring to_hstring(int n) { return to_wstring(n); }
int _wtoi(const wchar_t* text) { return std::stoi(text); }
constexpr int TRUE = 1, CSTR_EQUAL = 2;
int CompareStringOrdinal(const wchar_t* a, int n, const wchar_t* b, int m, int fold) {
  assert(fold);
  return n == m && std::equal(a, a+n, b, [](auto c, auto d) {
    return std::towupper(c) == std::towupper(d);
  }) ? CSTR_EQUAL : 0;
}
struct Value {
  static hstring CreateBooleanValue(bool b) { return b ? L"1" : L"0"; }
  static hstring CreateNumberValue(int n) { return to_wstring(n); }
  static hstring CreateStringValue(hstring text) { return text; }
};
struct Object {
  using Fields = std::map<hstring, hstring>;
  using Arrays = std::map<hstring, std::vector<Object>>;
  std::shared_ptr<Fields> fields = std::make_shared<Fields>();
  std::shared_ptr<Arrays> rows = std::make_shared<Arrays>();
  bool HasKey(hstring k) const { return fields->contains(k) || rows->contains(k); }
  void SetNamedValue(hstring k, hstring v) const { (*fields)[k] = v; }
  void Remove(hstring k) const { fields->erase(k); }
  hstring GetNamedString(hstring k, hstring fallback) const {
    return fields->contains(k) ? fields->at(k) : fallback;
  }
  bool GetNamedBoolean(hstring k, bool) const { return GetNamedString(k, L"") == L"1"; }
  int GetNamedNumber(hstring k, int fallback) const {
    return fields->contains(k) ? std::stoi(fields->at(k)) : fallback;
  }
  auto GetNamedArray(hstring k) const { return rows->at(k); }
  Object GetObject() const { return *this; }
};
enum class Visibility { Visible, Collapsed };
enum class TextWrapping { Wrap };
enum class SettingsSection { kPrivacy, kLiveFolders, kEssentials, kGeneral };
struct Thickness { int a,b,c,d; };
struct Button { hstring name; };
std::map<hstring, std::function<void()>> buttons;
Button Click(hstring label, std::function<void()> run) {
  buttons[label] = std::move(run);
  return {label};
}
void click(hstring label) { auto run = buttons.at(label); run(); }
std::vector<std::shared_ptr<hstring>> texts;
bool shown(hstring name) {
  return std::any_of(texts.begin(), texts.end(), [&](auto t){ return *t == name; });
}
struct TextBlock {
  std::shared_ptr<hstring> text;
  TextBlock(std::nullptr_t) {}
  TextBlock(hstring value) : text(std::make_shared<hstring>(value)) { texts.push_back(text); }
  void Text(hstring value) { *text = value; }
  void Visibility(::Visibility) {}
  void Margin(Thickness) {}
};
TextBlock SettingsText(hstring text, int=14, bool=false, bool=false) { return text; }
struct FrameworkElement {};
struct ToggleSwitch : FrameworkElement {
  struct State {
    bool on = false;
    bool enabled = true;
    hstring hint;
    std::function<void(const ToggleSwitch&)> toggled;
  };
  std::shared_ptr<State> state = std::make_shared<State>();
  ToggleSwitch() = default;
  ToggleSwitch(std::nullptr_t) : state(nullptr) {}
  operator bool() const { return !!state; }
  void IsOn(bool value) const {
    if (state->on == value) return;
    state->on=value;
    if (state->toggled) state->toggled(*this);
  }
  bool IsOn() const { return state->on; }
  template<class T> const T& as() const { return *this; }
  void IsEnabled(bool enabled) const { state->enabled = enabled; }
  void Toggled(auto callback) const {
    state->toggled = [callback](const ToggleSwitch& toggle){ callback(toggle,0); };
  }
};
ToggleSwitch sharing(nullptr);
struct TextBox : FrameworkElement {
  mutable hstring value;
  void Text(hstring text) const { value=text; }
  hstring Text() const { return value; }
  void Width(int) {}
  void AcceptsReturn(bool) {}
  void MinHeight(int) {}
  void MaxHeight(int) {}
  void TextWrapping(::TextWrapping) {}
  void IsEnabled(bool) const {}
  void PlaceholderText(const wchar_t*) {}
};
struct PasswordBox : FrameworkElement {
  void Width(int) {}
  void MaxLength(int) {}
  hstring Password() const { return {}; }
};
hstring box_value(hstring value) { return value; }
struct ComboBox : FrameworkElement {
  struct Options {
    std::vector<hstring> values;
    bool open = false;
    int selected = -1;
    int Size() const { return values.size(); }
    void Append(hstring value) { values.push_back(value); }
  };
  static inline std::vector<std::shared_ptr<Options>> controls;
  std::shared_ptr<Options> opts = std::make_shared<Options>();
  ComboBox() = default;
  ComboBox(std::nullptr_t) : opts(nullptr) {}
  operator bool() const { return !!opts; }
  Options& Items() const { return *opts; }
  void MaxWidth(int) {}
  void SelectedIndex(int i) { opts->selected=i; controls.push_back(opts); }
  int SelectedIndex() const { return opts->selected; }
  bool IsDropDownOpen() const { return opts->open; }
  void SelectionChanged(auto) {}
};
namespace Automation {
namespace Peers { enum class AutomationLiveSetting { Polite }; }
namespace AutomationProperties {
void SetLiveSetting(const TextBlock&, Peers::AutomationLiveSetting) {}
void SetName(const Button& button, hstring name) {
  auto callback = buttons.extract(button.name);
  callback.key() = std::move(name);
  assert(buttons.insert(std::move(callback)).inserted);
}
void SetName(const auto&, hstring) {}
void SetName(const ToggleSwitch& toggle, const wchar_t* name) {
  if (hstring(name) == L"Share Essentials across Spaces") sharing = toggle;
}
void SetHelpText(const ToggleSwitch& toggle, hstring hint) { toggle.state->hint = hint; }
}
}
std::function<void()> tick;
namespace Microsoft::UI::Dispatching {
struct DispatcherQueueTimer {
  bool active;
  DispatcherQueueTimer(std::nullptr_t) : active(false) {}
  DispatcherQueueTimer() : active(true) {}
  operator bool() const { return active; }
  void Stop() { tick = {}; }
  void IsRepeating(bool) {}
  void Interval(std::chrono::seconds) {}
  void Tick(auto run) { tick = [run]{ run(0,0); }; }
  void Start() {}
};
}
struct Queue {
  Microsoft::UI::Dispatching::DispatcherQueueTimer CreateTimer() { return {}; }
};
struct StackPanel {
  bool active = true;
  StackPanel() = default;
  StackPanel(std::nullptr_t) : active(false) {}
  operator bool() const { return active; }
  void Visibility(::Visibility) const {}
  void Spacing(int) {}
  StackPanel Children() const { return {}; }
  void Append(const auto&) {}
  void Clear() { buttons.clear(); texts.clear(); ComboBox::controls.clear(); }
  Queue DispatcherQueue() { return {}; }
};
StackPanel SettingsCard(StackPanel p) { return p; }
StackPanel Bar() { return {}; }
void AppendSettingsRow(StackPanel, const wchar_t* title, const auto&) { SettingsText(title); }
struct SpaceVPNSettings {
  SpaceVPNSettings(auto,auto,auto) {}
  void Show(StackPanel, hstring) {}
  bool Dismiss() { return false; }
  bool dialog_open() const { return false; }
};
METHODS
Object response(hstring profile = L"ABCD", bool attached = false) {
  Object data;
  Put(data,L"space",L"CAFE");
  Put(data,L"profile",profile);
  Put(data,L"name",L"Work profile");
  Put(data,L"defaultPeriod",L"month");
  Put(data,L"minutes",L"15");
  auto space = Choice(L"CAFE",L"Inactive workspace");
  Put(space,L"profile",profile);
  (*data.rows)[L"spaces"] = {Choice(L"BEEF",L"Selected workspace"),space};
  (*data.rows)[L"services"] = {Choice(L"GitHub",L"GitHub")};
  (*data.rows)[L"periods"] = {Choice(L"all",L"All time"),Choice(L"month",L"Month"),Choice(L"week",L"Week")};
  if (attached) {
    Object row;
    Put(row,L"id",L"1234");
    Put(row,L"revision",L"77");
    Put(row,L"service",L"GitHub");
    Put(row,L"attached",L"1");
    Put(row,L"status",L"Refreshing…");
    Put(row,L"period",L"week");
    (*data.rows)[L"connections"] = {row};
  }
  return data;
}
int main() {
  Object current = response();
  Object failure;
  Put(failure,L"error",L"Profile locked");
  std::vector<Object> requests;
  bool reject = false;
  std::function<void()> interrupt;
  auto panel = std::make_shared<Panel>([&](const Object& request) {
    requests.push_back(request);
    assert(Text(request,L"space") == L"cafe" && Text(request,L"profile") == L"abcd");
    if (interrupt)
      std::exchange(interrupt,{})();
    if (Text(request,L"op") == L"settings") {
      assert(Text(request,L"section") == L"live");
      return current;
    }
    if (reject) return failure;
    Object ok;
    Put(ok,L"changed",L"1");
    return ok;
  });
  auto open = [&] { panel->ShowLiveSpace(L"cafe",L"abcd"); };
  panel->ShowLiveSpace(L"",L"abcd");
  panel->ShowLiveSpace(L"cafe",L"");
  assert(requests.empty() && buttons.empty());
  open();
  assert(requests.size() == 1 && shown(L"Inactive workspace") && shown(L"Work profile"));
  assert(!shown(L"Selected workspace") && buttons.contains(L"Connect"));
  // No Space picker appears in this dialog. Escape belongs to an open interval or period picker.
  auto& controls = ComboBox::controls;
  assert(controls.size() == 1 && !panel->PickerOpen());
  auto interval = controls.front();
  interval->open = true;
  assert(panel->PickerOpen());
  interval->open = false;
  auto save_preferences = buttons.at(L"Save preferences");
  click(L"Save preferences");
  assert(requests.size() == 3 && Text(requests[1],L"op") == L"liveSettings");
  assert(Number(requests[1],L"minutes") == 15);
  save_preferences();
  assert(requests.size() == 3);
  click(L"Connect");
  assert(shown(L"Inactive workspace") && shown(L"Work profile"));
  assert(controls.size()==1 && controls.front() != interval);
  controls.front()->open = true;
  assert(panel->PickerOpen());
  controls.front()->open = false;
  reject = true;
  click(L"Save");
  assert(shown(L"Profile locked") && requests.size() == 4 && buttons.contains(L"Save"));
  assert(Text(requests.back(),L"op") == L"liveSave" && Text(requests.back(),L"period") == L"month");
  reject = false;
  current = response(L"ABCD",true);
  click(L"Save");
  assert(shown(L"Refreshing…") && tick);
  auto old_tick = tick;
  auto row = Rows(current,L"connections").front();
  Put(row,L"status",L"Up to date");
  old_tick();
  assert(shown(L"Up to date") && !shown(L"Refreshing…"));
  click(L"Manage");
  assert(!tick && shown(L"GitHub"));
  click(L"Save");
  assert(Text(requests[requests.size()-2],L"period") == L"week");
  assert(Text(requests[requests.size()-2],L"revision") == L"77");
  auto stale_refresh = buttons.at(L"Refresh");
  auto before = requests.size();
  current = response(L"F00D",true);
  panel->RefreshStatus();
  assert(buttons.empty() && !shown(L"Work profile") && !tick);
  stale_refresh();
  old_tick();
  assert(requests.size() == before+1);
  current = response();
  Put(current,L"space",L"BEEF");
  open();
  assert(buttons.empty());
  current = response();
  Put(Rows(current,L"spaces").back(),L"profile",L"DEAD");
  open();
  assert(buttons.empty());
  current = failure;
  before = requests.size();
  open();
  assert(requests.size() == before+1 && shown(L"Profile locked") && buttons.empty());
  // Core can offer more than one connection to the same service in this Space.
  current = response();
  (*current.rows)[L"services"] = {Choice(L"Feeds",L"Feeds")};
  for (const auto& n : {L"1",L"2"}) {
    auto feed = Choice(hstring(L"id-")+n, L"");
    Put(feed,L"label",hstring(L"Feeds ")+n);
    Put(feed,L"service",L"Feeds");
    Put(feed,L"revision",hstring(L"rev-")+n);
    (*current.rows)[L"connections"].push_back(feed);
  }
  open();
  assert(shown(L"Feeds 1") && shown(L"Feeds 2") && !buttons.contains(L"Connect"));
  for (const auto& n : {L"1",L"2"}) {
    auto check_target = [&](hstring operation) {
      const auto& sent = requests.at(requests.size()-2);
      assert(Text(sent,L"op")==operation && Text(sent,L"service")==L"Feeds");
      assert(Text(sent,L"id")==hstring(L"id-")+n && Text(sent,L"revision")==hstring(L"rev-")+n);
    };
    click(hstring(L"Add to Space, Feeds ")+n);
    check_target(L"addExisting");
    click(hstring(L"Manage, Feeds ")+n);
    assert(shown(hstring(L"Feeds ")+n) && shown(L"Feed URLs") && !shown(L"Mentions"));
    click(L"Save");
    check_target(L"liveSave");
  }
  for (const hstring service : {L"GitHub",L"GitLab",L"Linear",L"Jira"}) {
    current = response();
    (*current.rows)[L"services"] = {Choice(service,service)};
    open();
    click(L"Connect");
    const bool supports_mentions = service==L"GitHub" || service==L"GitLab";
    assert(shown(L"Mentions")==supports_mentions && shown(L"Assigned to me"));
    click(L"Save");
    assert(requests.at(requests.size()-2).HasKey(L"mentions")==supports_mentions);
  }
  current = response();
  open();
  interrupt = [&] { current = failure; open(); };
  click(L"Save preferences");
  assert(shown(L"Profile locked") && buttons.empty());
  current = response();
  open();
  interrupt = [&] { panel.reset(); };
  click(L"Save preferences");
  assert(!panel);
  // General Settings keeps its existing editable picker and selected-Space fallback.
  int reads = 0;
  Panel general([&](const Object& request){
    assert(!request.HasKey(L"profile"));
    ++reads;
    if (reads == 2) {
      assert(Text(request,L"space") == L"CAFE");
      return failure;
    }
    assert(Text(request,L"space").empty());
    return response();
  });
  general.Show(SettingsSection::kLiveFolders);
  general.Show(SettingsSection::kLiveFolders);
  assert(reads == 3 && controls.size() == 2 && buttons.contains(L"Connect"));

  // The opening browser supplies BEEF. The preview picker independently returns CAFE.
  bool enabled = false, available = true, refuse = false;
  int writes = 0;
  Panel dynamic([&](const Object& request){
    if (Text(request,L"op") == L"settings") {
      assert(Text(request,L"section") == L"essential");
      assert(Text(request,L"space") == (writes ? L"CAFE" : L"BEEF"));
      return response();
    }
    assert(Text(request,L"op") == L"sharedEssentials");
    Object state;
    if (request.HasKey(L"enabled")) {
      ++writes;
      assert(Text(request,L"id") == L"BEEF" && !request.HasKey(L"space"));
      if (refuse) Put(state,L"error",L"Save failed");
      else enabled = Flag(request,L"enabled");
    }
    Put(state,L"source",L"BEEF");
    Put(state,L"name",L"My Space");
    Put(state,L"enabled",Value::CreateBooleanValue(enabled));
    Put(state,L"available",Value::CreateBooleanValue(available));
    return state;
  });
  dynamic.Show(SettingsSection::kEssentials);
  assert(sharing && !sharing.IsOn() && sharing.state->enabled);
  assert(sharing.state->hint.find(L"My Space") != hstring::npos);
  auto switch_before = sharing;
  sharing.IsOn(true);
  assert(writes == 1 && enabled && sharing.IsOn() && sharing.state == switch_before.state);
  refuse = true;
  sharing.IsOn(false);
  assert(writes == 2 && enabled && sharing.IsOn());
  enabled = false;
  available = false;
  dynamic.RefreshStatus();
  assert(!sharing.IsOn() && !sharing.state->enabled && writes == 2);
  assert(sharing.state->hint.find(L"Reopen Settings") != hstring::npos);
  dynamic.Show(SettingsSection::kGeneral);
  switch_before.IsOn(true);
  assert(writes == 2);
}
"""
        PEERS.LinksSettingsTests.compile_run(self, fixture.replace("METHODS", "\n".join(methods)))
