#ifndef AVEN_WINDOWS_WINUI_LINKS_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_LINKS_SETTINGS_H_
#include <algorithm>
#include <array>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include "../chromium/settings_links_bridge.h"
#include "SidebarStyle.h"
namespace aven::winui {
class LinksSettings {
 public:
  static bool Available(const LinksSettingsCallbacks& c) {
    return c.read && c.set && c.set_archive && c.open_glance &&
           c.read_websites && c.can_assign_website && c.assign_website;
  }
  LinksSettings(void* context,
                HWND settings,
                LinksSettingsCallbacks callbacks,
                std::weak_ptr<int> owner,
                std::function<bool()> can_edit)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(std::move(owner)),
        can_edit_(std::move(can_edit)) {
    glance_.Spacing(12);
    glance_.Children().Append(Label(L"Glance", 15, true));
    glance_.Children().Append(Label(
        L"A small window for quick lookups. Move it into a Space to keep it."));
    open_.Content(box_value(L"Open Glance"));
    Name(open_, L"Open Glance");
    glance_.Children().Append(open_);
    const std::array<const wchar_t*, 4> labels{
        L"Use the Glance shortcut in any app",
        L"Open Glance when clicking links with Control + Alt held",
        L"Links from other apps open in Glance",
        L"Preview new-tab or window links from pinned tabs"};
    const auto life = std::weak_ptr<int>(lifetime_);
    for (size_t index = 0; index < toggles_.size(); ++index) {
      toggles_[index].Header(box_value(labels[index]));
      Name(toggles_[index], labels[index]);
      toggles_[index].Toggled([this, life, index](auto&&, auto&&) {
        if (!life.expired() && !updating_)
          Set(int32_t(index), toggles_[index].IsOn());
      });
      (index == 3 ? pinned_ : glance_).Children().Append(toggles_[index]);
    }
    archive_.Header(box_value(L"Archive inactive Glance windows after"));
    Name(archive_, L"Archive inactive Glance windows after");
    for (const auto* label : {L"Never", L"1 hour", L"6 hours", L"12 hours",
                              L"24 hours", L"7 days", L"30 days"})
      archive_.Items().Append(box_value(label));
    glance_.Children().Append(archive_);
    status_ = Label(L"");
    error_ = Label(L"");
    for (const auto& text : {status_, error_}) {
      Automation::AutomationProperties::SetLiveSetting(
          text, Automation::Peers::AutomationLiveSetting::Polite);
      glance_.Children().Append(text);
    }
    archive_.SelectionChanged([this, life](auto&&, auto&&) {
      if (life.expired() || updating_ || !CanEdit())
        return;
      const auto index = archive_.SelectedIndex();
      if (index < 0 || index >= 7)
        return;
      std::wstring error;
      calling_ = true;
      const bool saved = callbacks_.set_archive(
          context_, settings_, hours_, Hours()[index], &error, CopyError);
      if (life.expired() || owner_.expired())
        return;
      calling_ = false;
      local_error_ = saved           ? L""
                     : error.empty() ? L"Could not save this preference. Its "
                                       L"current value has been refreshed."
                                     : error;
      Refresh();
      Render();
    });
    open_.Click([this, life](auto&&, auto&&) {
      if (life.expired() || !CanEdit() || !can_open_)
        return;
      std::wstring error;
      calling_ = true;
      const bool opened =
          callbacks_.open_glance(context_, settings_, &error, CopyError);
      if (life.expired() || owner_.expired())
        return;
      calling_ = false;
      local_error_ = opened          ? L""
                     : error.empty() ? L"Could not open Glance. Try again."
                                     : error;
      if (!opened) {
        Refresh();
        Render();
      }
    });
  }
  ~LinksSettings() { lifetime_.reset(); }
  StackPanel glance() const { return glance_; }
  StackPanel pinned() const { return pinned_; }
  bool Refresh() {
    if (calling_ || owner_.expired())
      return false;
    struct Read {
      unsigned calls = 0;
      bool valid = true;
      std::array<bool, 4> flags{};
      int32_t hours = 6;
      bool open = false, global = false;
      std::wstring label, status;
    } read;
    const auto life = std::weak_ptr<int>(lifetime_);
    calling_ = true;
    const bool accepted = callbacks_.read(
        context_, settings_, &read,
        [](void* sink, const LinksSettingsDisplay& value) {
          auto& read = *static_cast<Read*>(sink);
          ++read.calls;
          read.flags = {value.global_glance, value.modifier_glance,
                        value.external_glance, value.pinned_quick_view};
          read.hours = value.archive_hours;
          const auto hours = Hours();
          read.valid =
              std::ranges::find(hours, value.archive_hours) != hours.end();
          read.open = value.can_open_glance;
          read.global = value.can_use_global;
          read.label = value.shortcut_label ? value.shortcut_label : L"";
          read.status = value.status ? value.status : L"";
        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    readable_ = accepted && read.calls == 1 && read.valid;
    if (readable_) {
      values_ = read.flags;
      hours_ = read.hours;
      can_open_ = read.open;
      can_global_ = read.global;
      shortcut_ = std::move(read.label);
      status_text_ = std::move(read.status);
    } else {
      values_ = {};
      can_open_ = false;
      can_global_ = false;
      shortcut_.clear();
      status_text_.clear();
      local_error_ =
          L"Could not read Links settings. Reopen Settings and try again.";
    }
    Render();
    return readable_;
  }

 private:
  friend struct SidebarSpacesTest;
  static TextBlock Label(const wchar_t* text,
                         double size = 13,
                         bool heading = false) {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.TextWrapping(TextWrapping::Wrap);
    if (heading) {
      label.FontWeight(Windows::UI::Text::FontWeight{600});
      Automation::AutomationProperties::SetHeadingLevel(
          label, Automation::Peers::AutomationHeadingLevel::Level2);
    }
    return label;
  }
  static std::array<int32_t, 7> Hours() { return {0, 1, 6, 12, 24, 168, 720}; }
  static void CopyError(void* sink, const wchar_t* value) {
    if (value)
      *static_cast<std::wstring*>(sink) = value;
  }
  bool CanEdit() const {
    return readable_ && !calling_ && !owner_.expired() && can_edit_();
  }
  void Set(int32_t key, bool value) {
    if (!CanEdit() || key < 0 || key >= 4 ||
        (key == 0 && !can_global_ && value)) {
      Render();
      return;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    std::wstring error;
    calling_ = true;
    const bool saved = callbacks_.set(context_, settings_, key, values_[key],
                                      value, &error, CopyError);
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    local_error_ = saved           ? L""
                   : error.empty() ? L"Could not save this preference. Its "
                                     L"current value has been refreshed."
                                   : error;
    Refresh();
    Render();
  }
  void Render() {
    updating_ = true;
    for (size_t i = 0; i < toggles_.size(); ++i) {
      toggles_[i].IsOn(readable_ && values_[i]);
      toggles_[i].IsEnabled(readable_ && (i != 0 || can_global_ || values_[0]));
    }
    const hstring label(
        shortcut_.empty() ? L"Use the Glance shortcut in any app"
                          : L"Open Glance with " + shortcut_ + L" in any app");
    toggles_[0].Header(box_value(label));
    Name(toggles_[0], label);
    const auto hours = Hours();
    const auto found = std::ranges::find(hours, hours_);
    archive_.SelectedIndex(
        found == hours.end() ? -1 : int32_t(found - hours.begin()));
    archive_.IsEnabled(readable_);
    open_.IsEnabled(readable_ && can_open_);
    status_.Text(status_text_);
    error_.Text(local_error_);
    updating_ = false;
  }
  void* context_;
  HWND settings_;
  LinksSettingsCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> can_edit_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  StackPanel glance_, pinned_;
  Button open_;
  std::array<ToggleSwitch, 4> toggles_;
  ComboBox archive_;
  TextBlock status_{nullptr}, error_{nullptr};
  std::array<bool, 4> values_{};
  int32_t hours_ = 6;
  bool readable_ = false, calling_ = false, updating_ = false,
       can_open_ = false, can_global_ = false;
  std::wstring shortcut_, status_text_, local_error_;
};
}  // namespace aven::winui
#endif
