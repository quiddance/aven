#ifndef AVEN_WINDOWS_WINUI_SHORTCUT_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_SHORTCUT_SETTINGS_H_

#include <functional>
#include <map>
#include <memory>
#include <string>
#include <stdexcept>
#include <vector>
#include <winrt/Windows.Data.Json.h>
#include "AvenPrompt.h"
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {
class ShortcutSettings {
 public:
  ShortcutSettings(void* context,
                   HWND settings,
                   SettingsShortcutIconCallbacks callbacks,
                   std::weak_ptr<int> owner,
                   std::function<bool()> can_edit)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(owner),
        can_edit_(std::move(can_edit)) {
    root_.Spacing(12);
    search_.PlaceholderText(L"Search shortcuts");
    Name(search_, L"Search shortcuts");
    root_.Children().Append(search_);
    viewport_.MaxHeight(360);
    viewport_.HorizontalScrollBarVisibility(
        ScrollingScrollBarVisibility::Hidden);
    viewport_.HorizontalScrollMode(ScrollingScrollMode::Disabled);
    viewport_.VerticalScrollChainMode(ScrollingChainMode::Never);
    viewport_.IgnoredInputKinds(ScrollingInputKinds::MouseWheel);
    viewport_.Content(rows_);
    list_.Children().Append(viewport_);
    sticky_.Padding({14, 8, 14, 8});
    sticky_.Background(Brush({255, 31, 38, 48}));
    sticky_.VerticalAlignment(VerticalAlignment::Top);
    sticky_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        sticky_, Automation::Peers::AccessibilityView::Raw);
    sticky_.Child(sticky_title_);
    sticky_title_.FontWeight({600});
    list_.Children().Append(sticky_);
    root_.Children().Append(list_);
    TextBlock hint;
    hint.Text(L"Click a binding to edit it. Escape cancels.");
    hint.TextWrapping(TextWrapping::Wrap);
    root_.Children().Append(hint);
    reset_all_.Content(box_value(L"Reset All Shortcuts…"));
    Name(reset_all_, L"Reset all shortcuts");
    root_.Children().Append(reset_all_);
    error_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        error_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(error_);
    const auto life = std::weak_ptr<int>(life_);
    search_.TextChanged([this, life](auto&&, auto&&) {
      if (!life.expired()) {
        Cancel();
        if (life.expired())
          return;
        SetFeedback("", L"");
        Refresh();
      }
    });
    reset_all_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        ConfirmReset();
    });
    viewport_.PointerWheelChanged(
        [this, life](auto&&, const Input::PointerRoutedEventArgs& event) {
          if (life.expired())
            return;
          const auto properties = event.GetCurrentPoint(viewport_).Properties();
          if (properties.IsHorizontalMouseWheel() ||
              event.KeyModifiers() !=
                  Windows::System::VirtualKeyModifiers::None)
            return;
          unsigned lines = 3;
          SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0, &lines, 0);
          // Match Chromium's DPI-scaled distance without another inertia tail.
          const double distance =
              lines == WHEEL_PAGESCROLL
                  ? viewport_.ViewportHeight()
                  : lines * (100.0 / 3.0) *
                        viewport_.XamlRoot().RasterizationScale();
          viewport_.ScrollBy(
              0, -properties.MouseWheelDelta() * distance / WHEEL_DELTA,
              ScrollingScrollOptions(ScrollingAnimationMode::Disabled,
                                     ScrollingSnapPointsMode::Ignore));
          event.Handled(true);
        });
    viewport_.ViewChanged([this, life](auto&&, auto&&) {
      if (!life.expired())
        UpdateSticky();
    });
    root_.Unloaded([this, life](auto&&, auto&&) {
      if (!life.expired())
        Cancel();
    });
  }
  ~ShortcutSettings() {
    life_.reset();
    if (!recording_.empty() && !owner_.expired() && callbacks_.cancel_recording)
      callbacks_.cancel_recording(context_, settings_);
  }
  StackPanel root() const { return root_; }
  bool dialog_open() const { return dialog_open_; }
  void Show(bool show) {
    const auto life = std::weak_ptr<int>(life_);
    if (!show)
      Cancel();
    if (life.expired())
      return;
    root_.Visibility(show ? Visibility::Visible : Visibility::Collapsed);
    if (show)
      Refresh();
  }
  bool RefreshFromPeer() {
    // A confirmation must still validate the token it originally presented.
    if (dialog_open_ || !recording_.empty())
      return false;
    SetFeedback("", L"");
    return Refresh();
  }
  bool Refresh() {
    if (owner_.expired() || calling_ || !callbacks_.read_shortcuts)
      return false;
    std::string json;
    unsigned calls = 0;
    struct Read {
      std::string* json;
      unsigned* calls;
    } state{&json, &calls};
    const auto life = std::weak_ptr<int>(life_);
    calling_ = true;
    const bool read = callbacks_.read_shortcuts(
        context_, settings_, to_string(search_.Text()).c_str(), &state,
        [](void* sink, const char* value) {
          auto& state = *static_cast<Read*>(sink);
          ++*state.calls;
          if (value)
            *state.json = value;
        });
    if (life.expired() || owner_.expired())
      return false;
    calling_ = false;
    readable_ = false;
    try {
      if (!read || calls != 1 || json.size() > 262144)
        throw std::runtime_error("unavailable");
      const auto catalog =
          Windows::Data::Json::JsonObject::Parse(to_hstring(json));
      token_ = to_string(catalog.GetNamedString(L"token"));
      customized_ = catalog.GetNamedBoolean(L"customized");
      std::vector<RowValue> values;
      for (const auto& item : catalog.GetNamedArray(L"rows")) {
        const auto row = item.GetObject();
        RowValue value;
        value.id = to_string(row.GetNamedString(L"id"));
        value.title = row.GetNamedString(L"title");
        value.category = row.GetNamedString(L"category");
        value.available = row.GetNamedBoolean(L"available");
        value.customized = row.GetNamedBoolean(L"customized");
        value.explanation = row.GetNamedString(L"explanation");
        for (const auto& item : row.GetNamedArray(L"bindings")) {
          if (!value.binding.empty())
            value.binding += L" / ";
          value.binding += item.GetObject().GetNamedString(L"display");
        }
        if (value.id.empty() || values.size() >= BrowserCommandLimit)
          throw std::runtime_error("invalid");
        values.push_back(std::move(value));
      }
      readable_ = true;
      values_ = std::move(values);
      Render();
    } catch (...) {
      error_.Text(L"Could not read shortcuts. Reopen Settings.");
      reset_all_.IsEnabled(false);
      for (auto& item : pool_) {
        item.second.record.IsEnabled(false);
        item.second.reset.IsEnabled(false);
        item.second.disable.IsEnabled(false);
      }
    }
    return readable_;
  }
  bool RecordState(const char* command, bool recording, const wchar_t* error) {
    if (!life_ || owner_.expired() || !command || !error)
      return false;
    recording_ = recording ? command : "";
    SetFeedback(command, error);
    RenderBindings();
    if (!recording) {
      const auto life = std::weak_ptr<int>(life_);
      const std::string previous(command);
      Refresh();
      if (life.expired())
        return false;
      FocusBinding(previous);
    }
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  static constexpr size_t BrowserCommandLimit = 160;
  struct RowValue {
    std::string id;
    std::wstring title, category, binding, explanation;
    bool customized = false, available = false;
  };
  struct Row {
    Grid root;
    TextBlock title, detail;
    Button record, reset, disable;
  };
  void SetFeedback(const std::string& id, const hstring& message) {
    feedback_id_ = message.empty() ? "" : id;
    feedback_ = message;
    error_.Text(id.empty() ? message : hstring());
  }
  void FocusBinding(const std::string& id) {
    const auto life = std::weak_ptr<int>(life_);
    const bool allowed = can_edit_ && can_edit_();
    if (life.expired() || owner_.expired() || !allowed || !readable_)
      return;
    // A search by chord can drop the edited row. Never focus its pooled
    // button after it leaves the visible result set.
    for (const auto& value : values_) {
      if (value.id == id && value.available) {
        pool_.at(id).record.Focus(FocusState::Keyboard);
        return;
      }
    }
    search_.Focus(FocusState::Keyboard);
  }
  void Cancel() {
    const auto life = std::weak_ptr<int>(life_);
    if (!recording_.empty() && !owner_.expired() && callbacks_.cancel_recording)
      callbacks_.cancel_recording(context_, settings_);
    if (!life.expired())
      recording_.clear();
  }
  void Record(const std::string& id) {
    if (!readable_ || owner_.expired() || !callbacks_.record_shortcut)
      return;
    const auto life = std::weak_ptr<int>(life_);
    const bool allowed = can_edit_ && can_edit_();
    if (life.expired() || owner_.expired() || !allowed)
      return;
    Cancel();
    if (life.expired())
      return;
    callbacks_.record_shortcut(context_, settings_, token_.c_str(), id.c_str());
  }
  void Apply(const std::string& id, int32_t action) {
    if (!readable_ || owner_.expired() || !callbacks_.set_shortcut)
      return;
    const auto life = std::weak_ptr<int>(life_);
    const bool allowed = can_edit_ && can_edit_();
    if (life.expired() || owner_.expired() || !allowed)
      return;
    Cancel();
    if (life.expired())
      return;
    std::wstring error;
    const bool saved = callbacks_.set_shortcut(
        context_, settings_, token_.c_str(), action, id.c_str(), "", 0, &error,
        [](void* sink, const wchar_t* text) {
          if (text)
            *static_cast<std::wstring*>(sink) = text;
        });
    if (life.expired() || owner_.expired())
      return;
    SetFeedback(id, saved ? hstring()
                    : error.empty()
                        ? hstring(L"Could not save shortcuts. Try again.")
                        : hstring(error));
    if (Refresh() && !life.expired() && !id.empty())
      FocusBinding(id);
  }
  void ConfirmReset() {
    if (!readable_ || !customized_ || dialog_open_ || owner_.expired())
      return;
    const auto before_cancel = std::weak_ptr<int>(life_);
    const bool allowed = can_edit_ && can_edit_();
    if (before_cancel.expired() || owner_.expired() || !allowed)
      return;
    Cancel();
    if (before_cancel.expired())
      return;
    ContentDialog dialog;
    dialog.XamlRoot(root_.XamlRoot());
    dialog.Title(box_value(L"Reset all shortcuts?"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kDestructive);
    dialog.Content(
        box_value(L"Your custom keyboard bindings will be replaced with Aven’s "
                  L"defaults."));
    dialog.PrimaryButtonText(L"Reset Shortcuts");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Close);
    dialog_open_ = true;
    const auto life = std::weak_ptr<int>(life_);
    try {
      dialog.ShowAsync().Completed([this, life](const auto& operation, auto) {
        if (life.expired() || owner_.expired())
          return;
        dialog_open_ = false;
        try {
          if (operation.GetResults() == ContentDialogResult::Primary)
            Apply("", 3);
          else
            RefreshFromPeer();
        } catch (...) {
          error_.Text(L"Could not reset shortcuts. Try again.");
        }
      });
    } catch (...) {
      dialog_open_ = false;
      error_.Text(L"Could not show confirmation. Try again.");
    }
  }
  Row MakeRow(const std::string& id) {
    Row row;
    row.root.ColumnSpacing(8);
    row.root.Padding({14, 8, 14, 8});
    row.root.ColumnDefinitions().Append(ColumnDefinition());
    for (double width : {142, 28, 28}) {
      ColumnDefinition column;
      column.Width({width, GridUnitType::Pixel});
      row.root.ColumnDefinitions().Append(column);
    }
    StackPanel label;
    label.Spacing(3);
    row.title.TextWrapping(TextWrapping::Wrap);
    row.detail.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        row.detail, Automation::Peers::AutomationLiveSetting::Polite);
    label.Children().Append(row.title);
    label.Children().Append(row.detail);
    row.root.Children().Append(label);
    row.record.MinHeight(28);
    row.record.HorizontalAlignment(HorizontalAlignment::Stretch);
    row.reset.Padding({0, 0, 0, 0});
    row.disable.Padding({0, 0, 0, 0});
    row.reset.Content(NamedGlyph(L"arrow.counterclockwise", 14));
    row.disable.Content(NamedGlyph(L"xmark", 10));
    Grid::SetColumn(row.record, 1);
    Grid::SetColumn(row.reset, 2);
    Grid::SetColumn(row.disable, 3);
    for (const auto& control : {row.record, row.reset, row.disable})
      row.root.Children().Append(control);
    const auto life = std::weak_ptr<int>(life_);
    row.record.Click([this, life, id](auto&&, auto&&) {
      if (!life.expired())
        Record(id);
    });
    row.reset.Click([this, life, id](auto&&, auto&&) {
      if (!life.expired())
        Apply(id, 2);
    });
    row.disable.Click([this, life, id](auto&&, auto&&) {
      if (!life.expired())
        Apply(id, 1);
    });
    return row;
  }
  void RenderBindings() {
    bool feedback_visible = false;
    for (const auto& value : values_) {
      auto& row = pool_.at(value.id);
      const bool recording = recording_ == value.id;
      const auto message = feedback_id_ == value.id ? feedback_ : hstring();
      feedback_visible |= !message.empty();
      row.detail.Text(!message.empty()             ? message
                      : !value.explanation.empty() ? hstring(value.explanation)
                      : value.customized           ? hstring(L"Customized")
                                                   : hstring());
      row.detail.Visibility(row.detail.Text().empty() ? Visibility::Collapsed
                                                      : Visibility::Visible);
      Automation::AutomationProperties::SetHelpText(row.record, message);
      row.record.Content(box_value(recording               ? L"Type shortcut…"
                                   : value.binding.empty() ? L"Record Shortcut"
                                                           : value.binding));
      Name(row.record,
           hstring(recording ? L"Recording shortcut for " + value.title
                             : L"Shortcut: " + value.title + L", " +
                                   (value.binding.empty() ? L"unassigned"
                                                          : value.binding)));
      row.record.IsEnabled(readable_ && value.available);
      row.reset.IsEnabled(readable_ && value.available && value.customized);
      row.disable.IsEnabled(readable_ && value.available);
      Name(row.reset, hstring(L"Reset " + value.title));
      Name(row.disable, hstring(L"Disable " + value.title));
    }
    if (!feedback_id_.empty())
      error_.Text(feedback_visible ? hstring() : feedback_);
    reset_all_.IsEnabled(readable_ && customized_);
  }
  void Render() {
    std::vector<UIElement> order;
    headers_.clear();
    std::wstring category;
    for (const auto& value : values_) {
      if (category != value.category) {
        category = value.category;
        auto found = headings_.find(category);
        if (found == headings_.end()) {
          TextBlock title;
          title.Text(category);
          title.Padding({14, 8, 14, 8});
          title.FontWeight({600});
          Automation::AutomationProperties::SetHeadingLevel(
              title, Automation::Peers::AutomationHeadingLevel::Level3);
          found = headings_.emplace(category, title).first;
        }
        order.push_back(found->second);
        headers_.push_back({found->second, category});
      }
      auto found = pool_.find(value.id);
      if (found == pool_.end())
        found = pool_.emplace(value.id, MakeRow(value.id)).first;
      auto& row = found->second;
      row.title.Text(value.title);
      order.push_back(row.root);
    }
    if (order.empty()) {
      empty_.Text(L"No matching shortcuts");
      empty_.Margin({14, 20, 14, 20});
      order.push_back(empty_);
    }
    auto children = rows_.Children();
    for (uint32_t index = 0; index < order.size(); ++index) {
      uint32_t position = 0;
      if (children.IndexOf(order[index], position)) {
        if (position == index)
          continue;
        children.RemoveAt(position);
      }
      children.InsertAt(index, order[index]);
    }
    while (children.Size() > order.size())
      children.RemoveAtEnd();
    RenderBindings();
    UpdateSticky();
  }
  void UpdateSticky() {
    std::wstring category;
    for (const auto& header : headers_) {
      if (!header.first.IsLoaded())
        continue;
      const auto point =
          header.first.TransformToVisual(rows_).TransformPoint({0, 0});
      if (point.Y <= viewport_.VerticalOffset() + 0.5)
        category = header.second;
    }
    const auto dark = root_.ActualTheme() == ElementTheme::Dark;
    const auto high_contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    sticky_.Background(
        Brush(high_contrast
                  ? Windows::UI::ViewManagement::UISettings().GetColorValue(
                        Windows::UI::ViewManagement::UIColorType::Background)
              : dark ? Windows::UI::Color{255, 31, 38, 48}
                     : Windows::UI::Color{255, 237, 237, 237}));
    sticky_title_.Text(category);
    sticky_.Visibility(category.empty() ? Visibility::Collapsed
                                        : Visibility::Visible);
  }
  void* context_;
  HWND settings_;
  SettingsShortcutIconCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> can_edit_;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
  StackPanel root_, rows_;
  TextBox search_;
  Grid list_;
  ScrollView viewport_;
  Border sticky_;
  TextBlock sticky_title_, error_, empty_;
  Button reset_all_;
  std::string token_, recording_, feedback_id_;
  hstring feedback_;
  std::vector<RowValue> values_;
  std::map<std::string, Row> pool_;
  std::map<std::wstring, TextBlock> headings_;
  std::vector<std::pair<TextBlock, std::wstring>> headers_;
  bool readable_ = false, customized_ = false, calling_ = false,
       dialog_open_ = false;
};
}  // namespace aven::winui
#endif
