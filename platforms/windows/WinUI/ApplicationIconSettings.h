#ifndef AVEN_WINDOWS_WINUI_APPLICATION_ICON_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_APPLICATION_ICON_SETTINGS_H_

#include <array>
#include <functional>
#include <memory>
#include <string>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "AppIcon.h"
#include "SettingsStyle.h"

namespace aven::winui {
class ApplicationIconSettings {
 public:
  ApplicationIconSettings(
      void* context,
      HWND settings,
      SettingsShortcutIconCallbacks callbacks,
      std::weak_ptr<int> owner,
      std::function<bool()> can_edit,
      std::function<bool(std::string_view)> available = ValidateApplicationIcon)
      : context_(context),
        settings_(settings),
        callbacks_(callbacks),
        owner_(owner),
        can_edit_(std::move(can_edit)),
        validate_(std::move(available)) {
    root_.Spacing(12);
    root_.Children().Append(
        SettingsText(L"Select an icon to preview, then choose Apply."));
    Name(grid_, L"App icon previews");
    Automation::AutomationProperties::SetAccessibilityView(
        grid_, Automation::Peers::AccessibilityView::Control);

    for (int index = 0; index < 2; ++index) {
      grid_.ColumnDefinitions().Append(ColumnDefinition());
      grid_.RowDefinitions().Append(RowDefinition());
    }
    grid_.ColumnSpacing(12);
    grid_.RowSpacing(12);
    const auto life = std::weak_ptr<int>(lifetime_);
    for (size_t index = 0; index < names_.size(); ++index) {
      auto& button = buttons_[index];
      button = Button();
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.Padding({0, 0, 0, 0});
      button.CornerRadius(Radius(8));
      Grid face;
      StackPanel content;
      content.Margin({12, 18, 12, 16});
      content.Spacing(10);
      content.HorizontalAlignment(HorizontalAlignment::Center);
      Image image;
      Grid artwork;
      artwork.Height(56);
      image.Width(56);
      image.Height(56);
      auto missing = SettingsText(L"Preview unavailable", 12, false, true);
      missing.Visibility(Visibility::Collapsed);
      missing.TextAlignment(TextAlignment::Center);
      missing.VerticalAlignment(VerticalAlignment::Center);
      image.ImageFailed([missing](auto&&, auto&&) {
        missing.Visibility(Visibility::Visible);
      });
      try {
        Microsoft::UI::Xaml::Media::Imaging::BitmapImage source;
        source.DecodePixelWidth(168);
        source.UriSource(Windows::Foundation::Uri(
            L"file:///" +
            ApplicationIconPath(names_[index], true).generic_wstring()));
        image.Source(source);
      } catch (...) {
        missing.Visibility(Visibility::Visible);
      }
      Automation::AutomationProperties::SetAccessibilityView(
          image, Automation::Peers::AccessibilityView::Raw);
      artwork.Children().Append(image);
      artwork.Children().Append(missing);
      content.Children().Append(artwork);
      auto title = SettingsText(titles_[index]);
      title.HorizontalAlignment(HorizontalAlignment::Center);
      content.Children().Append(title);
      face.Children().Append(content);

      // Keep the native button's focus and hover states, with a separate
      // non-interactive outline and check so selection never shifts the layout.
      auto outline =
          Markup::XamlReader::Load(
              LR"(<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" BorderBrush="{ThemeResource AccentFillColorDefaultBrush}" BorderThickness="2" CornerRadius="7" IsHitTestVisible="False"/>)")
              .as<Border>();
      auto check = NamedGlyph(L"checkmark.circle.fill", 18);
      check.HorizontalAlignment(HorizontalAlignment::Right);
      check.VerticalAlignment(VerticalAlignment::Top);
      check.Margin({0, 10, 10, 0});
      Automation::AutomationProperties::SetAccessibilityView(
          check, Automation::Peers::AccessibilityView::Raw);
      outline.Child(check);
      indicators_[index] = outline;
      face.Children().Append(outline);
      button.Content(face);
      Name(button, titles_[index]);
      button.Click([this, life, index](auto&&, auto&&) {
        if (!life.expired())
          Preview(index);
      });
      Grid::SetColumn(button, index % 2);
      Grid::SetRow(button, index / 2);
      grid_.Children().Append(button);
    }
    root_.Children().Append(grid_);
    Automation::AutomationProperties::SetLiveSetting(
        selection_, Automation::Peers::AutomationLiveSetting::Polite);
    selection_.TextWrapping(TextWrapping::Wrap);
    root_.Children().Append(selection_);
    StackPanel actions;
    actions.Orientation(Orientation::Horizontal);
    actions.Spacing(8);
    apply_.Content(box_value(L"Apply"));
    Name(apply_, L"Apply icon");
    apply_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Apply();
    });
    actions.Children().Append(apply_);
    reset_.Content(box_value(L"Reset to default"));
    Automation::AutomationProperties::SetHelpText(
        reset_, L"Preview Ivory. Choose Apply to save it.");
    reset_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Preview(0);
    });
    actions.Children().Append(reset_);
    root_.Children().Append(actions);
    root_.Children().Append(SettingsText(
        L"Changes apply to Aven windows and the running taskbar icon where "
        L"supported. Start and pinned shortcuts may keep their original icon.",
        13, false, true));
    for (const auto& label : {status_, error_}) {
      label.TextWrapping(TextWrapping::Wrap);
      Automation::AutomationProperties::SetLiveSetting(
          label, Automation::Peers::AutomationLiveSetting::Polite);
      root_.Children().Append(label);
    }
    Render();
  }
  ~ApplicationIconSettings() { lifetime_.reset(); }
  StackPanel root() const { return root_; }
  bool Refresh(std::wstring error = {}) {
    if (owner_.expired() || !callbacks_.read_icon || calling_)
      return false;
    struct Snapshot {
      std::string selected;
      std::wstring status;
      unsigned deliveries = 0;
    } snapshot;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool read = callbacks_.read_icon(
        context_, settings_, &snapshot,
        [](void* sink, const ApplicationIconDisplay& value) {
          auto& copy = *static_cast<Snapshot*>(sink);
          if (++copy.deliveries != 1 || !value.selected || !value.status ||
              !IsApplicationIcon(value.selected))
            return;
          copy.selected = value.selected;
          copy.status = value.status;
        });
    if (life.expired() || owner_.expired())
      return false;
    readable_ = read && snapshot.deliveries == 1 && !snapshot.selected.empty();
    error_text_ = std::move(error);
    for (size_t index = 0; index < names_.size(); ++index)
      available_[index] = validate_(names_[index]);
    if (readable_) {
      selected_ = std::move(snapshot.selected);
      status_text_ = std::move(snapshot.status);
      preview_ = selected_;
    } else {
      preview_.clear();
      status_text_ =
          L"Could not read the saved icon. Reopen App Icon to retry.";
    }
    Render();
    return readable_;
  }

 private:
  friend struct SidebarSpacesTest;
  bool CanEdit() const {
    return readable_ && !calling_ && !owner_.expired() && callbacks_.set_icon &&
           can_edit_ && can_edit_();
  }
  void Preview(size_t index) {
    if (index >= names_.size() || !available_[index] || !CanEdit())
      return;
    preview_ = names_[index];
    error_text_.clear();
    Render();
  }
  void Apply() {
    if (!CanEdit() || !apply_.IsEnabled())
      return;
    std::wstring error;
    const auto life = std::weak_ptr<int>(lifetime_);
    calling_ = true;
    const auto expected = selected_, choice = preview_;
    const bool saved = callbacks_.set_icon(
        context_, settings_, expected.c_str(), choice.c_str(), &error,
        [](void* sink, const wchar_t* text) {
          if (text)
            *static_cast<std::wstring*>(sink) = text;
        });
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    if (!saved && error.empty())
      error = L"Could not change the icon. Try again.";
    Refresh(saved ? std::wstring() : std::move(error));
  }
  void Render() {
    bool can_apply = false;
    unsigned visible = 0;
    std::wstring current, preview;
    for (size_t index = 0; index < names_.size(); ++index) {
      auto& button = buttons_[index];
      const bool selected = readable_ && preview_ == names_[index];
      if (selected) {
        preview = titles_[index];
        can_apply = available_[index];
      }
      if (selected_ == names_[index])
        current = titles_[index];
      if (available_[index]) {
        Grid::SetColumn(button, visible % 2);
        Grid::SetRow(button, visible / 2);
        ++visible;
      }
      button.Visibility(available_[index] ? Visibility::Visible
                                          : Visibility::Collapsed);
      button.IsEnabled(available_[index] && readable_ && !calling_);
      indicators_[index].Visibility(selected ? Visibility::Visible
                                             : Visibility::Collapsed);
      Automation::AutomationProperties::SetItemStatus(
          buttons_[index], selected ? L"Selected" : L"");
      const auto name =
          std::wstring(titles_[index]) + (selected ? L", selected" : L"");
      Name(buttons_[index], name.c_str());
    }
    apply_.IsEnabled(can_apply && readable_ && !calling_);
    reset_.Visibility(available_[0] ? Visibility::Visible
                                    : Visibility::Collapsed);
    reset_.IsEnabled(readable_ && available_[0] && !calling_);
    apply_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    grid_.Visibility(visible ? Visibility::Visible : Visibility::Collapsed);
    std::wstring summary;
    if (readable_) {
      summary = L"Current icon · " + current;
      if (preview_ != selected_)
        summary += L"   ·   Preview " + preview;
      if (!visible)
        summary += L". No icons are available. Reinstall Aven to restore them.";
    }
    selection_.Text(summary);
    status_.Text(status_text_);
    status_.Visibility(status_text_.empty() ? Visibility::Collapsed
                                            : Visibility::Visible);
    error_.Text(error_text_);
    error_.Visibility(error_text_.empty() ? Visibility::Collapsed
                                          : Visibility::Visible);
  }
  void* context_;
  HWND settings_;
  SettingsShortcutIconCallbacks callbacks_;
  std::weak_ptr<int> owner_;
  std::function<bool()> can_edit_;
  std::function<bool(std::string_view)> validate_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  StackPanel root_;
  Grid grid_;
  std::array<Button, 4> buttons_{nullptr, nullptr, nullptr, nullptr};
  std::array<Border, 4> indicators_{nullptr, nullptr, nullptr, nullptr};
  Button apply_, reset_;
  TextBlock selection_, status_, error_;
  std::array<bool, 4> available_{};
  std::string selected_, preview_;
  std::wstring status_text_, error_text_;
  bool readable_ = false, calling_ = false;
  inline static constexpr std::array<const char*, 4> names_{
      "ivory", "cobalt", "midnight", "ember"};
  inline static constexpr std::array<const wchar_t*, 4> titles_{
      L"Ivory", L"Cobalt", L"Midnight", L"Ember"};
};
}  // namespace aven::winui
#endif
