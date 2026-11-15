#ifndef AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_
#define AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_

#include <algorithm>
#include <array>
#include <ctime>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.Globalization.DateTimeFormatting.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.System.h>

#include "../chromium/download_library_bridge.h"
#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class LibraryView {
 public:
  explicit LibraryView(const SidebarStyle& style) : style_(style) {
    root_.Visibility(Visibility::Collapsed);
    Name(root_, L"Library");
    rail_column_.Width({80, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(rail_column_);
    root_.ColumnDefinitions().Append(archive_column_);
    root_.ColumnDefinitions().Append(ColumnDefinition());

    Grid rail;
    rail.Background(style_.address());
    rail.Padding({8, 8, 8, 8});
    StackPanel sections;
    sections.Spacing(14);
    downloads_section_ =
        MakeSection(LibrarySection::kDownloads, L"Downloads", L"\uE896");
    archive_section_ =
        MakeSection(LibrarySection::kArchive, L"Archived Tabs", L"\uE7B8");
    sections.Children().Append(downloads_section_);
    sections.Children().Append(archive_section_);
    ScrollViewer rail_scroll;
    rail_scroll.Content(sections);
    rail_scroll.Margin({0, 0, 0, 40});
    rail_scroll.VerticalAlignment(VerticalAlignment::Center);
    rail_scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    rail_scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    rail_scroll.IsTabStop(false);
    rail.Children().Append(rail_scroll);
    UpdateRail();
    auto back = style_.MakeButton(L"Back to Browser", true);
    back.Width(32);
    back.Height(32);
    back.Background(style_.address());
    back.Content(Glyph(L"\uE72B", 16));
    back.HorizontalAlignment(HorizontalAlignment::Center);
    back.VerticalAlignment(VerticalAlignment::Bottom);
    back.Click([this](auto&&, auto&&) { Dismiss(); });
    rail.Children().Append(back);
    root_.Children().Append(rail);

    Grid panel;
    panel.Padding({20, 16, 20, 12});
    for (int i = 0; i < 3; ++i) {
      RowDefinition row;
      if (i != 2)
        row.Height({1, GridUnitType::Auto});
      panel.RowDefinitions().Append(row);
    }
    search_.PlaceholderText(L"Search Archived Tabs…");
    Name(search_, L"Search Archived Tabs");
    search_.TextChanged([this](auto&&, auto&&) {
      if (setting_section_)
        return;
      if (downloads_open())
        SendDownload(DownloadLibraryAction::kSearch, search_.Text().c_str());
      else if (open())
        Send(ArchiveAction::kSearch, search_.Text().c_str());
    });
    panel.Children().Append(search_);
    status_.Foreground(style_.secondary());
    status_.TextWrapping(TextWrapping::Wrap);
    status_.Margin({0, 10, 0, 0});
    status_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    Grid::SetRow(status_, 1);
    panel.Children().Append(status_);
    list_.Margin({0, 12, 0, 0});
    list_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    list_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    rows_.Spacing(4);
    list_.Content(rows_);
    Name(list_, L"Archived tab results");
    Grid::SetRow(list_, 2);
    panel.Children().Append(list_);
    more_ = style_.MakeButton(L"Load More Downloads");
    more_.Content(box_value(L"Load More"));
    more_.MinHeight(36);
    more_.Click(
        [this](auto&&, auto&&) { SendDownload(DownloadLibraryAction::kMore); });
    Grid::SetColumn(panel, 1);
    root_.Children().Append(panel);

    prompt_.Margin({12, 20, 18, 20});
    prompt_.Spacing(10);
    prompt_.HorizontalAlignment(HorizontalAlignment::Center);
    prompt_.VerticalAlignment(VerticalAlignment::Center);
    auto archive_glyph = Glyph(L"\uE7B8", 30);
    archive_glyph.Foreground(style_.secondary());
    prompt_.Children().Append(archive_glyph);
    auto restore = Label(L"Restore an archived tab", 16, false);
    restore.TextAlignment(TextAlignment::Center);
    restore.TextWrapping(TextWrapping::Wrap);
    prompt_.Children().Append(restore);
    Grid::SetColumn(prompt_, 2);
    root_.Children().Append(prompt_);

    using namespace Microsoft::UI::Xaml::Input;
    KeyboardAccelerator escape;
    escape.Key(Windows::System::VirtualKey::Escape);
    escape.Invoked([this](auto&&, const auto& args) {
      args.Handled(true);
      Dismiss();
    });
    root_.KeyboardAccelerators().Append(escape);
  }

  Grid Root() const { return root_; }
  bool open() const { return root_.Visibility() == Visibility::Visible; }
  bool downloads_open() const { return open() && downloads_; }

  void Bind(void* context, ArchiveActionCallback action) {
    context_ = context;
    action_ = action;
  }

  void BindDownloads(void* context, DownloadLibraryCallback action) {
    download_context_ = context;
    download_action_ = action;
  }

  void BindRail(void* context, LibrarySectionCallback action) {
    rail_context_ = context;
    rail_action_ = action;
    UpdateRail();
  }

  void SetDownloadsAvailable(bool available) {
    downloads_available_ = available;
    UpdateRail();
  }

  void Open(bool downloads = false) {
    ApplySection(downloads, L"");
    root_.Visibility(Visibility::Visible);
    search_.Focus(FocusState::Programmatic);
  }

  void SelectSection(LibrarySection section, const wchar_t* query) {
    ApplySection(section == LibrarySection::kDownloads, query);
    search_.Focus(FocusState::Programmatic);
  }

  void Close() {
    ++archive_rows_revision_;
    root_.Visibility(Visibility::Collapsed);
    rows_.Children().Clear();
  }

  void Layout(double width, double top) {
    root_.Margin({0, top, 0, 0});
    const bool compact = width < 620;
    const double pane =
        std::min(540.0, compact ? width : std::max(360.0, width - 280));
    archive_column_.Width({std::max(0.0, pane - 80), GridUnitType::Pixel});
    prompt_.Visibility(compact || downloads_ ? Visibility::Collapsed
                                             : Visibility::Visible);
  }

  void Update(const ArchiveRowDisplay* rows,
              size_t count,
              const wchar_t* message,
              bool restoring) {
    if (!open() || downloads_)
      return;
    const auto revision = ++archive_rows_revision_;
    SetStatus(message);
    const auto focused =
        Microsoft::UI::Xaml::Input::FocusManager::GetFocusedElement(
            root_.XamlRoot())
            .try_as<Button>();
    const auto focused_id =
        focused ? unbox_value_or<hstring>(focused.Tag(), hstring()) : hstring();
    rows_.Children().Clear();
    if (!count) {
      auto empty = Label(L"No Archived Tabs", 16, false);
      empty.Margin({0, 54, 0, 2});
      rows_.Children().Append(empty);
      rows_.Children().Append(Label(
          L"Closed tabs appear here. Select one to restore it.", 12, true));
      return;
    }
    for (size_t i = 0; i < count; ++i) {
      const auto& row = rows[i];
      const std::wstring title = row.title;
      auto button = style_.MakeButton(hstring(L"Restore " + title));
      button.Tag(box_value(hstring(row.id)));
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.MinHeight(52);
      button.IsEnabled(row.enabled && !restoring);
      ToolTipService::SetToolTip(button, box_value(title));
      if (!row.enabled) {
        Automation::AutomationProperties::SetItemStatus(button, L"Unavailable");
        Automation::AutomationProperties::SetHelpText(
            button, L"This address or profile is unavailable.");
      }
      Grid item;
      item.ColumnSpacing(9);
      ColumnDefinition leading;
      leading.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(leading);
      item.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(trailing);
      auto globe = Glyph(L"\uE774", 14);
      globe.Foreground(style_.secondary());
      globe.VerticalAlignment(VerticalAlignment::Center);
      item.Children().Append(globe);
      StackPanel content;
      content.Spacing(3);
      content.Children().Append(Label(row.title, 13, false));
      std::wstring detail = row.origin;
      if (*row.date) {
        if (!detail.empty())
          detail.append(L"  ·  ");
        detail.append(row.date);
      }
      if (!row.enabled)
        detail.append(detail.empty() ? L"Unavailable" : L"  ·  Unavailable");
      content.Children().Append(Label(detail.c_str(), 11, true));
      Grid::SetColumn(content, 1);
      item.Children().Append(content);
      auto restore = Glyph(L"\uE777", 14);
      restore.Foreground(style_.secondary());
      restore.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(restore, 2);
      item.Children().Append(restore);
      button.Content(item);
      button.Click([this, id = hstring(row.id), revision](auto&&, auto&&) {
        if (open() && !downloads_ && revision == archive_rows_revision_)
          Send(ArchiveAction::kRestore, id.c_str());
      });
      rows_.Children().Append(button);
      if (row.enabled && !restoring && focused_id == row.id)
        button.Focus(FocusState::Programmatic);
    }
    if (restoring)
      search_.Focus(FocusState::Programmatic);
  }

  void UpdateDownloads(const CompletedDownloadDisplay* rows,
                       size_t count,
                       const wchar_t* message,
                       bool more,
                       const uint64_t* reveal_tokens = nullptr,
                       const double* started = nullptr) {
    if (!downloads_open())
      return;
    SetStatus(message);
    const bool more_focused = more_.FocusState() != FocusState::Unfocused;
    const auto focused =
        Input::FocusManager::GetFocusedElement(root_.XamlRoot())
            .try_as<Button>();
    const auto focused_token =
        focused ? unbox_value_or<hstring>(focused.Tag(), hstring()) : hstring();
    const auto headings = DownloadDayHeadings(started, count);
    bool focus_restored = false;
    rows_.Children().Clear();
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      if (!headings.empty() && !headings[index].empty()) {
        auto heading = Label(headings[index].c_str(), 12, true);
        heading.FontWeight(Windows::UI::Text::FontWeight{600});
        heading.Margin({10, 14, 0, 4});
        Automation::AutomationProperties::SetHeadingLevel(
            heading, Automation::Peers::AutomationHeadingLevel::Level2);
        rows_.Children().Append(heading);
      }
      Grid item;
      item.MinHeight(52);
      item.Padding({10, 7, 8, 7});
      item.ColumnSpacing(8);
      item.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(trailing);
      StackPanel text;
      text.Spacing(3);
      text.Children().Append(Label(row.name, 13, false));
      std::wstring detail = row.host;
      if (headings.empty() && *row.date) {
        if (!detail.empty())
          detail.append(L"  ·  ");
        detail.append(row.date);
      }
      if (!detail.empty())
        detail.append(L"  ·  ");
      detail.append(L"Completed");
      text.Children().Append(Label(detail.c_str(), 11, true));
      item.Children().Append(text);
      Button reveal{nullptr};
      hstring token;
      if (reveal_tokens && reveal_tokens[index]) {
        token = hstring(std::to_wstring(reveal_tokens[index]));
        reveal = style_.MakeButton(L"Show in File Explorer", true);
        Name(reveal,
             hstring(std::wstring(L"Show ") + row.name + L" in File Explorer"));
        reveal.Tag(box_value(token));
        reveal.Content(Glyph(L"\uE838", 15));
        reveal.VerticalAlignment(VerticalAlignment::Center);
        reveal.Click([this, token](auto&&, auto&&) {
          SendDownload(DownloadLibraryAction::kReveal, token.c_str());
        });
        Grid::SetColumn(reveal, 1);
        item.Children().Append(reveal);
      }
      rows_.Children().Append(item);
      if (reveal && token == focused_token)
        focus_restored = reveal.Focus(FocusState::Programmatic);
    }
    if (more)
      rows_.Children().Append(more_);
    if (more_focused)
      (more ? more_.as<Control>() : search_.as<Control>())
          .Focus(FocusState::Programmatic);
    else if (!focused_token.empty() && !focus_restored)
      search_.Focus(FocusState::Programmatic);
  }

 private:
  Button MakeSection(LibrarySection section,
                     const wchar_t* name,
                     const wchar_t* symbol) {
    const bool downloads = section == LibrarySection::kDownloads;
    auto button = style_.MakeButton(name);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.Height(74);
    button.CornerRadius(Radius(12));
    button.Padding(downloads ? Thickness{4, 0, 4, 0} : Thickness{10, 0, 10, 0});
    StackPanel icon;
    icon.Spacing(7);
    icon.Children().Append(Glyph(symbol, 22));
    auto caption = Label(name, 10, false);
    caption.TextWrapping(downloads ? TextWrapping::NoWrap : TextWrapping::Wrap);
    caption.TextAlignment(TextAlignment::Center);
    icon.Children().Append(caption);
    button.Content(icon);
    button.Click([this, section, downloads](auto&&, auto&&) {
      if (!open())
        return;
      if (downloads == downloads_)
        search_.Focus(FocusState::Programmatic);
      else if (rail_action_)
        rail_action_(rail_context_, section);
    });
    return button;
  }

  void UpdateRail() {
    downloads_section_.Visibility(
        downloads_ || (rail_action_ && download_action_ && downloads_available_)
            ? Visibility::Visible
            : Visibility::Collapsed);
    archive_section_.Visibility(!downloads_ || (rail_action_ && action_)
                                    ? Visibility::Visible
                                    : Visibility::Collapsed);
    downloads_section_.Background(downloads_ ? style_.selected() : clear_);
    archive_section_.Background(downloads_ ? clear_ : style_.selected());
    Automation::AutomationProperties::SetItemStatus(
        downloads_section_, downloads_ ? L"Selected" : L"");
    Automation::AutomationProperties::SetItemStatus(
        archive_section_, downloads_ ? L"" : L"Selected");
  }

  void ApplySection(bool downloads, const wchar_t* query) {
    setting_section_ = true;
    ++archive_rows_revision_;
    downloads_ = downloads;
    UpdateRail();
    rows_.Children().Clear();
    list_.ChangeView(nullptr, 0.0, nullptr, true);
    SetStatus(L"");
    const auto search =
        downloads ? L"Search Downloads" : L"Search Archived Tabs";
    Name(search_, search);
    search_.PlaceholderText(std::wstring(search) + L"…");
    Name(list_, downloads ? L"Download results" : L"Archived tab results");
    search_.Text(query);
    setting_section_ = false;
  }

  static std::vector<hstring> DownloadDayHeadings(const double* started,
                                                  size_t count) {
    if (!started || !count)
      return {};
    try {
      Windows::Globalization::Calendar calendar;
      const auto day = [&] {
        return std::array{calendar.Era(), calendar.Year(), calendar.Month(),
                          calendar.Day()};
      };
      const auto time_zone = calendar.GetTimeZone();
      const auto today = day();
      calendar.AddDays(-1);
      const auto yesterday = day();
      const Windows::Globalization::DateTimeFormatting::DateTimeFormatter
          formatter(L"year.full month.abbreviated day");
      std::vector<hstring> headings(count);
      auto previous = today;
      for (size_t index = 0; index < count; ++index) {
        if (!(started[index] >= 0 && started[index] <= 253402300799.0))
          return {};
        const auto timestamp =
            winrt::clock::from_time_t(static_cast<std::time_t>(started[index]));
        calendar.SetDateTime(timestamp);
        const auto current = day();
        if (index && current == previous)
          continue;
        if (current == today)
          headings[index] = L"Today";
        else if (current == yesterday)
          headings[index] = L"Yesterday";
        else {
          headings[index] = formatter.Format(timestamp, time_zone);
          if (headings[index].empty())
            return {};
        }
        previous = current;
      }
      return headings;
    } catch (const hresult_error&) {
      return {};
    }
  }

  TextBlock Label(const wchar_t* text, double size, bool secondary) const {
    TextBlock label;
    label.Text(text);
    label.Foreground(secondary ? style_.secondary() : style_.primary());
    label.FontSize(size);
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    return label;
  }

  void Send(ArchiveAction action, const wchar_t* value = L"") {
    if (action_)
      action_(context_, action, value);
  }

  void SendDownload(DownloadLibraryAction action, const wchar_t* value = L"") {
    if (downloads_open() && download_action_)
      download_action_(download_context_, action, value);
  }

  void Dismiss() {
    if (downloads_open())
      SendDownload(DownloadLibraryAction::kClose);
    else if (open())
      Send(ArchiveAction::kClose);
  }

  void SetStatus(const wchar_t* message) {
    status_.Text(message);
    status_.Visibility(*message ? Visibility::Visible : Visibility::Collapsed);
  }

  const SidebarStyle& style_;
  Grid root_;
  ColumnDefinition rail_column_, archive_column_;
  Button downloads_section_{nullptr}, archive_section_{nullptr}, more_{nullptr};
  SolidColorBrush clear_ = Brush(Windows::UI::Color{}, 0);
  TextBox search_;
  ScrollViewer list_;
  TextBlock status_;
  StackPanel rows_, prompt_;
  void* context_ = nullptr;
  ArchiveActionCallback action_ = nullptr;
  void* download_context_ = nullptr;
  DownloadLibraryCallback download_action_ = nullptr;
  void* rail_context_ = nullptr;
  LibrarySectionCallback rail_action_ = nullptr;
  uint64_t archive_rows_revision_ = 0;
  bool downloads_ = false;
  bool downloads_available_ = false;
  bool setting_section_ = false;
};

}  // namespace aven::winui

#endif
