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
  ApplicationIconSettings(void* context,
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
    root_.Children().Append(
        SettingsText(L"Choose an icon for Aven windows and the taskbar."));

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
      image.Width(56);
      image.Height(56);
      auto missing = SettingsText(L"Preview unavailable", 12, false, true);
      missing.Visibility(Visibility::Collapsed);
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
      content.Children().Append(image);
      content.Children().Append(missing);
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
          Choose(names_[index]);
      });
      Grid::SetColumn(button, index % 2);
      Grid::SetRow(button, index / 2);
      grid_.Children().Append(button);
    }
    root_.Children().Append(grid_);
    root_.Children().Append(SettingsText(
        L"Pinned shortcuts may keep their original icon.", 13, false, true));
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
  bool Refresh() {
    if (owner_.expired() || !callbacks_.read_icon || calling_)
      return false;
    struct Snapshot {
      std::string selected;
      std::wstring status;
      bool delivered = false;
    } snapshot;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool read = callbacks_.read_icon(
        context_, settings_, &snapshot,
        [](void* sink, const ApplicationIconDisplay& value) {
          auto& copy = *static_cast<Snapshot*>(sink);
          if (copy.delivered || !value.selected || !value.status ||
              !IsApplicationIcon(value.selected))
            return;
          copy.selected = value.selected;
          copy.status = value.status;
          copy.delivered = true;
        });
    if (life.expired() || owner_.expired())
      return false;
    readable_ = read && snapshot.delivered;
    if (readable_) {
      selected_ = std::move(snapshot.selected);
      status_text_ = std::move(snapshot.status);
    }
    Render();
    return readable_;
  }

 private:
  friend struct SidebarSpacesTest;
  void Choose(std::string_view choice) {
    if (!readable_ || calling_ || owner_.expired() || !can_edit_ ||
        !can_edit_() || !callbacks_.set_icon)
      return;
    std::wstring error;
    const auto life = std::weak_ptr<int>(lifetime_);
    calling_ = true;
    const bool saved = callbacks_.set_icon(
        context_, settings_, selected_.c_str(), std::string(choice).c_str(),
        &error, [](void* sink, const wchar_t* text) {
          if (text)
            *static_cast<std::wstring*>(sink) = text;
        });
    if (life.expired() || owner_.expired())
      return;
    calling_ = false;
    error_text_ = saved           ? L""
                  : error.empty() ? L"Could not change the icon. Try again."
                                  : std::move(error);
    Refresh();
  }
  void Render() {
    for (size_t index = 0; index < names_.size(); ++index) {
      const bool selected = readable_ && selected_ == names_[index];
      buttons_[index].IsEnabled(readable_ && !calling_);
      indicators_[index].Visibility(selected ? Visibility::Visible
                                             : Visibility::Collapsed);
      Automation::AutomationProperties::SetItemStatus(
          buttons_[index], selected ? L"Selected" : L"");
      const auto name =
          std::wstring(titles_[index]) + (selected ? L", selected" : L"");
      Name(buttons_[index], name.c_str());
    }
    if (!readable_) {
      status_text_.clear();
      error_text_.clear();
    }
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
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  StackPanel root_;
  Grid grid_;
  std::array<Button, 4> buttons_{nullptr, nullptr, nullptr, nullptr};
  std::array<Border, 4> indicators_{nullptr, nullptr, nullptr, nullptr};
  TextBlock status_, error_;
  std::string selected_;
  std::wstring status_text_, error_text_;
  bool readable_ = false, calling_ = false;
  inline static constexpr std::array<const char*, 4> names_{
      "ivory", "cobalt", "midnight", "ember"};
  inline static constexpr std::array<const wchar_t*, 4> titles_{
      L"Ivory", L"Cobalt", L"Midnight", L"Ember"};
};
}  // namespace aven::winui
#endif
