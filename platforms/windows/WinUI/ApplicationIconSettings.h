#ifndef AVEN_WINDOWS_WINUI_APPLICATION_ICON_SETTINGS_H_
#define AVEN_WINDOWS_WINUI_APPLICATION_ICON_SETTINGS_H_

#include <array>
#include <functional>
#include <memory>
#include <string>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include "../chromium/settings_shortcut_icon_bridge.h"
#include "AppIcon.h"
#include "SidebarStyle.h"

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
      button.Padding({14, 14, 14, 14});
      button.CornerRadius(Radius(12));
      Grid face;
      face.ColumnSpacing(14);
      ColumnDefinition artwork;
      artwork.Width({56, GridUnitType::Pixel});
      face.ColumnDefinitions().Append(artwork);
      face.ColumnDefinitions().Append(ColumnDefinition());
      Image image;
      image.Width(56);
      image.Height(56);
      try {
        Microsoft::UI::Xaml::Media::Imaging::BitmapImage source;
        source.UriSource(Windows::Foundation::Uri(
            L"file:///" +
            ApplicationIconPath(names_[index], true).generic_wstring()));
        image.Source(source);
      } catch (...) {
      }
      Automation::AutomationProperties::SetAccessibilityView(
          image, Automation::Peers::AccessibilityView::Raw);
      face.Children().Append(image);
      TextBlock title;
      title.Text(titles_[index]);
      title.FontSize(15);
      title.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(title, 1);
      face.Children().Append(title);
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
      buttons_[index].BorderThickness(selected ? Thickness{2, 2, 2, 2}
                                               : Thickness{1, 1, 1, 1});
      Automation::AutomationProperties::SetItemStatus(
          buttons_[index], selected ? L"Selected" : L"");
      Name(buttons_[index],
           std::wstring(titles_[index]) + (selected ? L", selected" : L""));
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
