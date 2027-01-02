#ifndef AVEN_WINDOWS_WINUI_SETTINGS_HEADER_H_
#define AVEN_WINDOWS_WINUI_SETTINGS_HEADER_H_

#include <winrt/Microsoft.UI.Input.h>

#include <algorithm>
#include <cmath>
#include <cwctype>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "SettingsParity.h"

namespace aven::winui {

// The title bar belongs to a single Settings window. Only static setting
// names are searchable. Never inspect profile names, URLs or editor values.
class SettingsHeader {
 public:
  using Section = SettingsSection;

  SettingsHeader(const Grid& root,
                 const ListView& sections,
                 const ScrollViewer& scroll,
                 std::function<void()> leave_detail,
                 std::function<SettingsCapabilities()> capabilities)
      : sections_(sections),
        scroll_(scroll),
        leave_detail_(std::move(leave_detail)),
        capabilities_(std::move(capabilities)) {
    const auto weak = std::weak_ptr<int>(life_);
    bar_.Height(48);
    for (int i = 0; i < 3; ++i) {
      ColumnDefinition column;
      if (i != 1)
        column.Width({156, GridUnitType::Pixel});
      bar_.ColumnDefinitions().Append(column);
    }
    StackPanel navigation;
    navigation.Orientation(Orientation::Horizontal);
    navigation.VerticalAlignment(VerticalAlignment::Center);
    navigation.Margin({10, 0, 0, 0});
    navigation.Spacing(10);
    back_ =
        Markup::XamlReader::Load(
            LR"(<Button xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Style="{StaticResource SubtleButtonStyle}" Width="34" Height="32" Padding="0"/>)")
            .as<Button>();
    back_.Content(NamedGlyph(L"arrow.left", 16));
    Name(back_, L"Back");
    back_.IsEnabled(false);
    back_.Click([this, weak](auto&&, auto&&) {
      if (!weak.expired())
        Back();
    });
    navigation.Children().Append(back_);
    title_.Text(L"Settings");
    title_.FontSize(13);
    title_.VerticalAlignment(VerticalAlignment::Center);
    title_.Visibility(Visibility::Collapsed);
    navigation.Children().Append(title_);
    bar_.Children().Append(navigation);
    search_.PlaceholderText(L"Find a setting");
    Name(search_, L"Find a setting");
    Automation::AutomationProperties::SetAutomationId(search_,
                                                      L"SettingsSearch");
    search_.CornerRadius(Radius(18));
    search_.HorizontalAlignment(HorizontalAlignment::Stretch);
    search_.VerticalAlignment(VerticalAlignment::Center);
    search_.MaxWidth(448);
    search_.MaxSuggestionListHeight(320);
    search_.QueryIcon(NamedGlyph(L"magnifyingglass", 15));
    search_.UpdateTextOnSelect(false);
    search_.TextChanged([this, weak](auto&&, const auto& args) {
      if (!weak.expired() &&
          args.Reason() != AutoSuggestionBoxTextChangeReason::SuggestionChosen)
        Suggest();
    });
    search_.QuerySubmitted([this, weak](auto&&, const auto& args) {
      if (weak.expired() || matches_.empty())
        return;
      auto chosen = args.ChosenSuggestion();
      auto selection = matches_.begin();
      if (chosen) {
        const auto text = unbox_value<hstring>(chosen);
        selection = std::find_if(
            matches_.begin(), matches_.end(),
            [&](const auto& entry) { return entry.text == text.c_str(); });
      }
      if (selection != matches_.end()) {
        const auto match = *selection;
        Clear();
        Visit(match.section, match.heading);
      }
    });
    Grid::SetColumn(search_, 1);
    bar_.Children().Append(search_);
    Grid::SetColumnSpan(bar_, 2);
    root.Children().Append(bar_);
  }

  void Attach(const Window& window, const Grid& root) {
    using namespace Microsoft::UI::Windowing;
    try {
      if (!AppWindowTitleBar::IsCustomizationSupported())
        return;
      const auto app = window.AppWindow();
      input_ =
          Microsoft::UI::Input::InputNonClientPointerSource::GetForWindowId(
              app.Id());
      if (!input_)
        return;
      // WinUI owns dragging across the whole header. Keep the native
      // caption buttons at their normal height, independent of the search row.
      window_ = make_weak(window);
      window.ExtendsContentIntoTitleBar(true);
      window.SetTitleBar(bar_);
      app.TitleBar().PreferredHeightOption(TitleBarHeightOption::Standard);
      title_.Visibility(Visibility::Visible);
      if (!Windows::UI::ViewManagement::AccessibilitySettings()
               .HighContrast()) {
        try {
          window.SystemBackdrop(MicaBackdrop());
          root.Background(Brush({0, 0, 0, 0}, 0));
        } catch (const hresult_error&) {
          // Keep the solid theme background on systems without a backdrop.
        }
      }
      bar_.LayoutUpdated(
          [this, weak = std::weak_ptr<int>(life_)](auto&&, auto&&) {
            if (!weak.expired() && input_ && bar_.XamlRoot())
              UpdateRegions();
          });
    } catch (const hresult_error&) {
      UseSystemCaption();
    }
  }

  void Select(Section section) {
    Clear();
    Visit(section, nullptr);
  }

  void Selected(Section section) {
    if (section != current_) {
      if (!returning_) {
        if (history_.size() == 64)
          history_.erase(history_.begin());
        history_.push_back(current_);
      }
      current_ = section;
    }
    Clear();
    UpdateBack();
  }

  void Detail(bool open) {
    detail_ = open;
    UpdateBack();
  }

  bool DismissSearch() {
    if (!search_.IsSuggestionListOpen() &&
        (search_.Text().empty() ||
         search_.FocusState() == FocusState::Unfocused))
      return false;
    Clear();
    return true;
  }

 private:
  void UseSystemCaption() {
    using Microsoft::UI::Input::NonClientRegionKind;
    title_.Visibility(Visibility::Collapsed);
    if (auto input = std::exchange(input_, nullptr)) {
      try {
        input.ClearRegionRects(NonClientRegionKind::Passthrough);
      } catch (const hresult_error&) {
      }
    }
    if (auto window = window_.get()) {
      window.SetTitleBar(nullptr);
      window.ExtendsContentIntoTitleBar(false);
    }
  }

  // Only the two interactive controls opt out of native title-bar gestures.
  // Passthrough bounds are client pixels, including after a DPI change.
  void UpdateRegions() {
    using Microsoft::UI::Input::NonClientRegionKind;
    using Windows::Graphics::RectInt32;
    try {
      const double scale = bar_.XamlRoot().RasterizationScale();
      std::vector<RectInt32> targets;
      for (const auto& item :
           {FrameworkElement(back_), FrameworkElement(search_)}) {
        const auto rect = item.TransformToVisual(bar_).TransformBounds(
            {0, 0, static_cast<float>(item.ActualWidth()),
             static_cast<float>(item.ActualHeight())});
        const int x = static_cast<int>(std::floor(rect.X * scale));
        const int y = static_cast<int>(std::floor(rect.Y * scale));
        const int end =
            static_cast<int>(std::ceil((rect.X + rect.Width) * scale));
        const int bottom =
            static_cast<int>(std::ceil((rect.Y + rect.Height) * scale));
        if (end <= x || bottom <= y)
          return;
        targets.push_back({x, y, end - x, bottom - y});
      }
      if (targets == targets_)
        return;
      input_.SetRegionRects(NonClientRegionKind::Passthrough, targets);
      targets_ = std::move(targets);
    } catch (const hresult_error&) {
      UseSystemCaption();
    }
  }

  struct Match {
    Section section;
    const wchar_t* heading;
    std::wstring text;
  };

  void Clear() {
    search_.IsSuggestionListOpen(false);
    if (!search_.Text().empty())
      search_.Text(L"");
    matches_.clear();
  }

  void UpdateBack() { back_.IsEnabled(detail_ || !history_.empty()); }

  void Back() {
    Clear();
    if (detail_) {
      leave_detail_();
      return;
    }
    if (history_.empty())
      return;
    const auto section = history_.back();
    history_.pop_back();
    const auto weak = std::weak_ptr<int>(life_);
    returning_ = true;
    Visit(section, nullptr);
    if (weak.expired())
      return;
    returning_ = false;
    UpdateBack();
  }

  // Locate a heading in the new section after its controls are mounted.
  // Only follow visible layout containers, never editor or list contents.
  static TextBlock Heading(const UIElement& element, const wchar_t* title) {
    if (!element || element.Visibility() != Visibility::Visible)
      return nullptr;
    if (const auto text = element.try_as<TextBlock>()) {
      if (text.Text() == title)
        return text;
    } else if (const auto panel = element.try_as<Panel>()) {
      for (const auto& child : panel.Children()) {
        if (auto target = Heading(child, title))
          return target;
      }
    } else if (const auto border = element.try_as<Border>()) {
      return Heading(border.Child(), title);
    }
    return nullptr;
  }

  void Visit(Section section, const wchar_t* heading) {
    for (const auto& value : sections_.Items()) {
      const auto row = value.try_as<ListViewItem>();
      if (!row || !row.Tag() ||
          unbox_value<int32_t>(row.Tag()) != static_cast<int32_t>(section))
        continue;
      const auto weak = std::weak_ptr<int>(life_);
      if (detail_)
        leave_detail_();
      if (weak.expired())
        return;
      sections_.SelectedItem(row);
      if (weak.expired())
        return;
      sections_.ScrollIntoView(row);
      row.Focus(FocusState::Programmatic);
      scroll_.ChangeView(nullptr, 0.0, nullptr, true);
      if (heading) {
        // The destination may still have its collapsed dimensions, especially
        // when leaving a section that also changes the fixed profile header.
        scroll_.DispatcherQueue().TryEnqueue(
            Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
            [this, weak, section, heading] {
              if (weak.expired() || current_ != section || detail_)
                return;
              const auto scroll = scroll_;
              scroll.UpdateLayout();
              if (weak.expired() || current_ != section || detail_)
                return;
              const auto pane = scroll.Content().try_as<UIElement>();
              if (auto target = Heading(pane, heading)) {
                const auto position =
                    target.TransformToVisual(pane).TransformPoint({0, 0});
                const double offset =
                    std::clamp(static_cast<double>(position.Y), 0.0,
                               scroll.ScrollableHeight());
                scroll.ChangeView(nullptr, offset, nullptr, true);
              }
            });
      }
      return;
    }
  }

  static std::wstring Fold(std::wstring value) {
    for (auto& c : value)
      c = static_cast<wchar_t>(std::towlower(c));
    return value;
  }

  void Suggest() {
    matches_.clear();

    auto query = Fold(std::wstring(search_.Text().c_str()));
    auto first = query.find_first_not_of(L" \t");
    if (first == std::wstring::npos) {
      search_.IsSuggestionListOpen(false);
      search_.ItemsSource(nullptr);
      return;
    }
    query = query.substr(first, query.find_last_not_of(L" \t") - first + 1);
    const auto add = [&](Section section, const wchar_t* heading,
                         const wchar_t* aliases) {
      std::wstring label = SettingsSectionTitle(section);
      if (heading)
        label = std::wstring(heading) + L"  ·  " + label;
      const auto terms = Fold(label + L" " + aliases);
      for (size_t start = 0; start < query.size();) {
        const auto end = query.find_first_of(L" \t", start);
        if (terms.find(query.substr(start, end - start)) == std::wstring::npos)
          return;
        if (end == std::wstring::npos)
          break;
        start = end + 1;
      }
      matches_.push_back({section, heading, std::move(label)});
    };

    for (const auto& value : sections_.Items()) {
      const auto item = value.as<ListViewItem>();
      if (item.Tag())
        add(static_cast<Section>(unbox_value<int32_t>(item.Tag())), nullptr,
            L"");
    }
    const auto c = capabilities_();
    if (c.general)
      add(Section::kGeneral, L"Startup",
          L"restore windows warn before quitting");
    if (c.default_apps)
      add(Section::kGeneral, L"Default browser", L"make default web links");
    add(Section::kGeneral, L"Sidebar and address bar", L"position full URL");
    if (c.styles)
      add(Section::kGeneral, L"Web transparency",
          L"site transparent styles css");
    if (c.updates)
      add(Section::kGeneral, L"Updates", L"automatic download");
    if (c.integrations)
      add(Section::kPrivacy, L"Space VPN",
          L"connections server gateway protocol");
    if (c.blocking) {
      add(Section::kPrivacy, L"Aven Armour",
          L"block ads trackers content blocking site protection armor");
      add(Section::kPrivacy, L"Site exceptions", L"allow ads trackers");
    }
    if (c.search)
      add(Section::kProfiles, L"Search", L"engine suggestions");
    if (c.providers)
      add(Section::kProfiles, L"Command bar search providers", L"keywords");
    if (c.downloads)
      add(Section::kProfiles, L"Downloads", L"folder location save files");
    if (c.profile_pages)
      add(Section::kProfiles, L"Streaming playback",
          L"video protected Widevine candidate sites");
    if (c.autofill)
      add(Section::kAutofill, L"Form autofill", L"addresses payment cards");
    if (c.shift_click)
      add(Section::kLinks, L"Quick View", L"shift click");
    if (c.glance_open)
      add(Section::kLinks, L"Glance", L"external archive shortcut");
    if (c.hover)
      add(Section::kLinks, L"Hover previews", L"preview modifier");
    if (c.traffic)
      add(Section::kLinks, L"Traffic Control", L"rules routing external links");
    if (c.websites)
      add(Section::kLinks, L"Website Profiles", L"rules sites");
    if (c.debugging)
      add(Section::kAdvanced, L"Developer tools", L"remote debugging");
    if (c.chromium_settings)
      add(Section::kAdvanced, L"Chromium settings",
          L"site permissions languages");
    if (c.workspace_export || c.browser_import)
      add(Section::kAdvanced, L"Workspace data",
          L"import export backup restore recovery");

    // Prefer direct name matches over synonyms and parent section names.
    std::stable_partition(
        matches_.begin(), matches_.end(),
        [&](const auto& entry) { return Fold(entry.text).starts_with(query); });
    auto results = single_threaded_vector<Windows::Foundation::IInspectable>();
    for (const auto& result : matches_)
      results.Append(box_value(hstring(result.text)));
    if (matches_.empty())
      results.Append(box_value(L"No matching settings"));
    search_.ItemsSource(results);
    search_.IsSuggestionListOpen(true);
  }

  ListView sections_;
  ScrollViewer scroll_;
  std::function<void()> leave_detail_;
  std::function<SettingsCapabilities()> capabilities_;
  Grid bar_;
  TextBlock title_;
  Button back_{nullptr};
  Microsoft::UI::Input::InputNonClientPointerSource input_{nullptr};
  weak_ref<Window> window_;
  std::vector<Windows::Graphics::RectInt32> targets_;
  AutoSuggestBox search_;
  Section current_ = Section::kGeneral;
  bool detail_ = false;
  bool returning_ = false;
  std::vector<Section> history_;
  std::vector<Match> matches_;
  std::shared_ptr<int> life_ = std::make_shared<int>(0);
};

}  // namespace aven::winui
#endif
