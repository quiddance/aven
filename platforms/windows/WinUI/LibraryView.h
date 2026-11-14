#ifndef AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_
#define AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_

#include <algorithm>
#include <string>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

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
    auto archive = style_.MakeButton(L"Archived Tabs");
    archive.VerticalAlignment(VerticalAlignment::Center);
    archive.HorizontalAlignment(HorizontalAlignment::Stretch);
    archive.Height(74);
    archive.Background(style_.selected());
    archive.CornerRadius(Radius(12));
    Automation::AutomationProperties::SetItemStatus(archive, L"Selected");
    StackPanel icon;
    icon.Spacing(7);
    icon.Children().Append(Glyph(L"\uE7B8", 22));
    auto caption = Label(L"Archived Tabs", 10, false);
    caption.TextWrapping(TextWrapping::Wrap);
    caption.TextAlignment(TextAlignment::Center);
    icon.Children().Append(caption);
    archive.Content(icon);
    archive.Click(
        [this](auto&&, auto&&) { search_.Focus(FocusState::Programmatic); });
    rail.Children().Append(archive);
    auto back = style_.MakeButton(L"Back to Browser", true);
    back.Width(32);
    back.Height(32);
    back.Background(style_.address());
    back.Content(Glyph(L"\uE72B", 16));
    back.HorizontalAlignment(HorizontalAlignment::Center);
    back.VerticalAlignment(VerticalAlignment::Bottom);
    back.Click([this](auto&&, auto&&) { Send(ArchiveAction::kClose); });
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
      if (open())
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
    ScrollViewer list;
    list.Margin({0, 12, 0, 0});
    list.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    list.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    rows_.Spacing(4);
    list.Content(rows_);
    Name(list, L"Archived tab results");
    Grid::SetRow(list, 2);
    panel.Children().Append(list);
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
      Send(ArchiveAction::kClose);
    });
    root_.KeyboardAccelerators().Append(escape);
  }

  Grid Root() const { return root_; }
  bool open() const { return root_.Visibility() == Visibility::Visible; }

  void Bind(void* context, ArchiveActionCallback action) {
    context_ = context;
    action_ = action;
  }

  void Open() {
    search_.Text(L"");
    root_.Visibility(Visibility::Visible);
    search_.Focus(FocusState::Programmatic);
  }

  void Close() {
    root_.Visibility(Visibility::Collapsed);
    rows_.Children().Clear();
  }

  void Layout(double width, double top) {
    root_.Margin({0, top, 0, 0});
    const bool compact = width < 620;
    const double pane =
        std::min(540.0, compact ? width : std::max(360.0, width - 280));
    archive_column_.Width({std::max(0.0, pane - 80), GridUnitType::Pixel});
    prompt_.Visibility(compact ? Visibility::Collapsed : Visibility::Visible);
  }

  void Update(const ArchiveRowDisplay* rows,
              size_t count,
              const wchar_t* message,
              bool restoring) {
    if (!open())
      return;
    status_.Text(message);
    status_.Visibility(*message ? Visibility::Visible : Visibility::Collapsed);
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
      button.Click([this, id = hstring(row.id)](auto&&, auto&&) {
        Send(ArchiveAction::kRestore, id.c_str());
      });
      rows_.Children().Append(button);
      if (row.enabled && !restoring && focused_id == row.id)
        button.Focus(FocusState::Programmatic);
    }
    if (restoring)
      search_.Focus(FocusState::Programmatic);
  }

 private:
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

  const SidebarStyle& style_;
  Grid root_;
  ColumnDefinition rail_column_, archive_column_;
  TextBox search_;
  TextBlock status_;
  StackPanel rows_, prompt_;
  void* context_ = nullptr;
  ArchiveActionCallback action_ = nullptr;
};

}  // namespace aven::winui

#endif
