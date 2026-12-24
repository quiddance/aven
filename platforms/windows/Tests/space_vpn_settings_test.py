"""Exercise the WinUI VPN assignment with disposable XAML and Core peers."""

import importlib.util
import unittest
from pathlib import Path

WINUI = Path(__file__).resolve().parents[1] / "WinUI"
SPEC = importlib.util.spec_from_file_location("peers", Path(__file__).with_name("glance_links_test.py"))
PEERS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PEERS)


class SpaceVPNSettingsTests(unittest.TestCase):
    def test_fixed_space_and_privacy_assignments(self):
        view = (WINUI / "IntegrationView.h").read_text()
        vpn = (WINUI / "SpaceVPNSettings.h").read_text()
        fixture = r"""
#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cwctype>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>
using hstring = std::wstring;
constexpr int TRUE = 1, CSTR_EQUAL = 2;
int CompareStringOrdinal(const wchar_t* a, int n, const wchar_t* b, int m, int fold) {
  assert(fold);
  return n == m && std::equal(a, a+n, b, [](auto x, auto y) {
    return std::towupper(x) == std::towupper(y);
  }) ? CSTR_EQUAL : 0;
}
struct Value {
  static hstring CreateBooleanValue(bool b) { return b ? L"1" : L"0"; }
  static hstring CreateStringValue(hstring v) { return v; }
};
struct hresult_error {};
struct Object {
  using Fields = std::map<hstring, hstring>;
  std::shared_ptr<Fields> fields = std::make_shared<Fields>();
  std::map<hstring, std::vector<Object>> rows;
  bool HasKey(hstring k) const { return fields->contains(k) || rows.contains(k); }
  void SetNamedValue(hstring k, hstring v) const { (*fields)[k] = v; }
  hstring GetNamedString(hstring k, hstring fallback) const {
    return fields->contains(k) ? fields->at(k) : fallback;
  }
  hstring GetNamedString(hstring k) const {
    if (!fields->contains(k)) throw hresult_error{};
    return fields->at(k);
  }
  bool GetNamedBoolean(hstring k) const { return GetNamedString(k) == L"1"; }
  bool GetNamedBoolean(hstring k, bool) const { return GetNamedString(k, L"") == L"1"; }
  int GetNamedNumber(hstring, int fallback) const { return fallback; }
  const auto& GetNamedArray(hstring k) const { return rows.at(k); }
  Object GetObject() const { return *this; }
};
VIEW
enum class HorizontalAlignment { Stretch };
struct Options {
  bool enabled = true, on = false, open = false;
  int index = -1;
  std::vector<hstring> values;
  uint32_t Size() const { return static_cast<uint32_t>(values.size()); }
  void Append(hstring value) { values.push_back(value); }
};
std::map<hstring, std::shared_ptr<Options>> controls;
struct Control {
  std::shared_ptr<Options> state = std::make_shared<Options>();
  void IsEnabled(bool b) const { state->enabled = b; }
};
void Name(const Control& c, hstring name) { controls[name] = c.state; }
hstring box_value(hstring v) { return v; }
struct ComboBox : Control {
  ComboBox() = default;
  ComboBox(std::nullptr_t) { state.reset(); }
  operator bool() const { return !!state; }
  Options& Items() const { return *state; }
  void SelectedIndex(int i) { state->index = i; }
  int SelectedIndex() const { return state->index; }
  bool IsDropDownOpen() const { return state->open; }
  void HorizontalAlignment(::HorizontalAlignment) {}
  void HorizontalContentAlignment(::HorizontalAlignment) {}
  void PlaceholderText(hstring) {}
};
struct Button : Control {
  void Content(hstring text) { Name(*this, text); }
};
struct ToggleSwitch : Control {
  bool IsOn() const { return state->on; }
  void IsOn(bool value) { state->on = value; }
  void MinWidth(int) {}
  void OffContent(hstring) {}
  void OnContent(hstring) {}
  void Toggled(auto) {}
};
std::vector<hstring> labels;
bool shown(hstring value) { return std::ranges::find(labels, value) != labels.end(); }
struct TextBlock {
  TextBlock(hstring value) { Text(value); }
  void Text(hstring value) const { labels.push_back(value); }
};
TextBlock SettingsText(hstring text, int=14, bool=false, bool=false) { return text; }
struct StackPanel {
  void Spacing(int) {}
  StackPanel Children() const { return {}; }
  void Append(const auto&) {}
  void Header(const auto&) {}
};
struct Form {
  StackPanel rows;
  std::vector<std::function<void(const Object&)>> values;
  READ
};
struct VPNForm {
  Form form_;
  ComboBox picker_{nullptr};
  HELPERS
  static StackPanel Row(const auto&, const auto&) { return {}; }
  static StackPanel Disclosure(hstring, StackPanel) { return {}; }
};
ASSIGNMENT
Object response() {
  Object data;
  Put(data, L"space", L"CAFE");
  Put(data, L"profile", L"ABCD");
  Put(data, L"name", L"Work");
  auto other = Choice(L"BEEF", L"Selected Space");
  Put(other, L"profile", L"AAAA");
  auto target = Choice(L"CAFE", L"Inactive Space");
  Put(target, L"profile", L"ABCD");
  Put(target, L"selected", L"two");
  target.SetNamedValue(L"direct", Value::CreateBooleanValue(true));
  data.rows[L"spaces"] = {other, target};
  auto first = Choice(L"one", L"First");
  auto second = Choice(L"two", L"Second");
  Put(first, L"revision", L"R1");
  Put(second, L"revision", L"R2");
  data.rows[L"connections"] = {first, second};
  return data;
}
int main() {
  Object data = response();
  std::vector<Object> writes;
  Object reply;
  int reads = 0;
  Query query = [&](const Object& input) {
    if (Text(input, L"op") == L"settings") {
      ++reads;
      assert(Text(input, L"section") == L"vpn");
      assert(LiveSpace::Same(Text(input, L"space"), L"cafe"));
      assert(LiveSpace::Same(Text(input, L"profile"), L"abcd"));
      return data;
    }
    assert(Text(input, L"op") == L"assign");
    assert(Text(input, L"space") == L"CAFE" && Text(input, L"profile") == L"ABCD");
    assert(Text(input, L"expectedId") == L"two" && Flag(input, L"expectedDirect"));
    assert(!input.HasKey(L"enabled"));
    writes.push_back(input);
    return reply;
  };
  assert(!VPNAssignment(query, L"", L"abcd").Ready());
  assert(!VPNAssignment(query, L"cafe", L"").Ready());
  assert(reads == 0);
  VPNAssignment panel(query, L"cafe", L"abcd");
  assert(panel.Ready() && reads == 1 && panel.Commit() && !panel.Saved() && writes.empty());
  assert(shown(L"Inactive Space") && !shown(L"Selected Space"));
  assert(shown(L"VPN off · Normal internet"));
  const auto vpn = controls.at(L"Use VPN in this Space");
  assert(!vpn->enabled && !vpn->on && !controls.at(L"Connect")->enabled);
  const auto box = controls.at(L"Connection");
  assert(box->enabled && box->index == 2 && box->values.at(2) == L"Second");
  box->open = true;
  assert(panel.PickerOpen());
  box->open = false;
  assert(!panel.PickerOpen());
  // A lost picker selection must never implicitly clear a saved connection.
  for (int invalid : {-1, 3}) {
    box->index = invalid;
    assert(!panel.Commit() && writes.empty());
  }
  box->index = 1;
  controls.at(L"Allow direct traffic when disconnected")->on = false;
  assert(!panel.Commit() && !panel.Saved() && !panel.Error().empty() && writes.size() == 1);
  Put(reply, L"error", L"Profile locked");
  assert(!panel.Commit() && !panel.Saved() && panel.Error() == L"Profile locked" && writes.size() == 2);
  reply = Object();
  reply.SetNamedValue(L"changed", Value::CreateBooleanValue(true));
  assert(panel.Commit() && panel.Saved() && writes.size() == 3);
  assert(Text(writes.back(), L"id") == L"one" && Text(writes.back(), L"revision") == L"R1");
  assert(!writes.back().GetNamedBoolean(L"direct"));

  // A second window updates the assignment while Privacy retains the old card.
  // Cancel after rejection and reopen the original row against fresh settings.
  auto card = response();
  Put(card, L"space", L"BEEF");
  Put(card, L"profile", L"AAAA");
  auto row = card.rows.at(L"spaces").back();
  VPNAssignment stale_privacy(query, row);
  controls.at(L"Connection")->index = 1;
  Put(data.rows.at(L"spaces").back(), L"selected", L"one");
  Put(data.rows.at(L"spaces").back(), L"name", L"Renamed Space");
  Put(reply, L"error", L"Assignment changed");
  assert(!stale_privacy.Commit() && !stale_privacy.Error().empty());
  VPNAssignment reopen(query, row);
  assert(reopen.DialogName() == L"VPN · Renamed Space" && shown(L"Renamed Space"));
  assert(reopen.Ready() && reads == 3 && controls.at(L"Connection")->index == 1);
  assert(reopen.Commit() && !reopen.Saved());
  data = response();
  reply = Object();
  reply.SetNamedValue(L"changed", Value::CreateBooleanValue(true));
  VPNAssignment privacy(query, row);
  assert(privacy.Ready() && reads == 4);
  controls.at(L"Connection")->index = 0;
  assert(privacy.Commit() && writes.size() == 5);
  assert(writes.back().GetNamedString(L"id").empty() && Flag(writes.back(), L"direct"));
  assert(writes.back().GetNamedString(L"revision").empty());
  row.fields->erase(L"profile");
  assert(!VPNAssignment(query, row).Ready());

  for (int change = 0; change < 11; ++change) {
    data = response();
    auto& rows = data.rows[L"spaces"];
    if (change == 0) Put(data, L"space", L"BEEF");
    if (change == 1) Put(data, L"profile", L"AAAA");
    if (change == 2) rows.pop_back();
    if (change == 3) Put(rows.back(), L"profile", L"AAAA");
    if (change == 4) Put(data, L"error", L"Locked");
    if (change == 5) rows.back().fields->erase(L"selected");
    if (change == 6) rows.back().fields->erase(L"direct");
    if (change == 7) data.rows.erase(L"connections");
    if (change == 8) Put(rows.back(), L"selected", L"missing");
    if (change == 9) data.rows[L"connections"].back().fields->erase(L"revision");
    if (change == 10) rows.push_back(rows.back());
    controls.clear();
    labels.clear();
    VPNAssignment stale(query, L"cafe", L"abcd");
    assert(!stale.Ready() && !stale.Commit() && controls.empty());
    assert(stale.DialogName() == L"Space VPN");
    assert(shown(L"VPN settings are unavailable for this Space."));
  }
  data = response();
  data.rows[L"connections"].clear();
  Put(data.rows[L"spaces"].back(), L"selected", L"");
  VPNAssignment empty(query, L"cafe", L"abcd");
  assert(empty.Ready() && !controls.at(L"Connection")->enabled);
  assert(shown(L"Add a VPN connection in Privacy to choose one here."));
  assert(empty.Commit() && writes.size() == 5);
}
"""
        view_methods = view[view.index("using Items =") : view.index("inline Object Call(")]
        source = fixture.replace("VIEW", view_methods + PEERS.method(view, "inline Object Choice("))
        source = source.replace("READ", PEERS.method(view, "  void Read("))
        helpers = (
            "  static TextBlock Detail(",
            "  static StackPanel Labels(",
            "  static ToggleSwitch Switch(",
            "  ComboBox Select(",
        )
        source = source.replace("HELPERS", "\n".join(PEERS.method(vpn, name) for name in helpers))
        source = source.replace("ASSIGNMENT", PEERS.method(vpn, "class VPNAssignment") + ";")
        PEERS.GlanceLinksTests.compile_run(self, source)
