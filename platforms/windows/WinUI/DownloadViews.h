#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_

#include <algorithm>
#include <functional>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

class DownloadViews {
 public:
  using Act = std::function<void(DownloadAction, uint64_t)>;

  DownloadViews(const SidebarStyle& style, Act act)
      : style_(style),
        act_(std::move(act)),
        button_(style.MakeButton(L"Downloads", true)) {
    auto arrow = Glyph(L"\uE896", 15);
    arrow.Foreground(style_.secondary());
    indicator_.Children().Append(arrow);
    progress_ring_.Width(23);
    progress_ring_.Height(23);
    progress_ring_.Foreground(style_.primary());
    progress_ring_.Visibility(Visibility::Collapsed);
    progress_ring_.IsHitTestVisible(false);
    indicator_.Children().Append(progress_ring_);
    button_.Content(indicator_);

    StackPanel stack;
    stack.Spacing(6);
    Grid header;
    header.Margin({10, 6, 10, 0});
    TextBlock title;
    title.Text(L"Downloads");
    title.FontSize(13);
    title.Foreground(style_.primary());
    title.VerticalAlignment(VerticalAlignment::Center);
    header.Children().Append(title);
    close_ = style_.MakeButton(L"Close Downloads", true);
    close_.Content(Glyph(L"\uE711", 12));
    close_.HorizontalAlignment(HorizontalAlignment::Right);
    close_.Click([this](auto&&, auto&&) { Close(true); });
    header.Children().Append(close_);
    stack.Children().Append(header);
    rows_.Spacing(4);
    rows_.Margin({8, 0, 8, 8});
    ScrollViewer scroll;
    scroll.MaxHeight(320);
    scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll.Content(rows_);
    stack.Children().Append(scroll);
    library_ = style_.MakeButton(L"Open Downloads Library");
    library_.Content(box_value(L"Open Downloads Library"));
    library_.Margin({8, 0, 8, 8});
    library_.HorizontalAlignment(HorizontalAlignment::Stretch);
    library_.Visibility(Visibility::Collapsed);
    library_.Click([this](auto&&, auto&&) {
      if (popup_.IsOpen() && prepare_library_ && prepare_library_()) {
        open_library_requested_ = true;
        popup_.IsOpen(false);
      }
    });
    stack.Children().Append(library_);
    panel_.Width(300);
    panel_.CornerRadius(Radius(16));
    panel_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    panel_.BorderBrush(style_.address());
    panel_.Shadow(ThemeShadow());
    panel_.Translation({0, 0, 16});
    panel_.Child(stack);
    panel_.KeyDown(
        [this](auto&&,
               const Microsoft::UI::Xaml::Input::KeyRoutedEventArgs& args) {
          if (args.Key() == Windows::System::VirtualKey::Escape) {
            Close(true);
            args.Handled(true);
          }
        });
    popup_.ShouldConstrainToRootBounds(false);
    popup_.IsLightDismissEnabled(true);
    popup_.PlacementTarget(button_);
    popup_.DesiredPlacement(Microsoft::UI::Xaml::Controls::Primitives::
                                PopupPlacementMode::TopEdgeAlignedLeft);
    popup_.Child(panel_);
    popup_.Opened(
        [this](auto&&, auto&&) { close_.Focus(FocusState::Programmatic); });
    popup_.Closed([this](auto&&, auto&&) {
      if (std::exchange(open_library_requested_, false) && open_library_)
        open_library_();
    });
    button_.Click([this](auto&&, auto&&) { Toggle(); });
    Update({}, 0, -1);
  }

  ~DownloadViews() { Close(); }

  Button Control() const { return button_; }
  void BindLibrary(std::function<bool()> prepare, std::function<void()> open) {
    prepare_library_ = std::move(prepare);
    open_library_ = std::move(open);
  }

  void SetLibraryAvailable(bool available) {
    library_.Visibility(available ? Visibility::Visible
                                  : Visibility::Collapsed);
  }

  void ApplyTheme(Windows::UI::Color color) { panel_.Background(Brush(color)); }
  void SetLeft(bool left) {
    using Microsoft::UI::Xaml::Controls::Primitives::PopupPlacementMode;
    popup_.DesiredPlacement(left ? PopupPlacementMode::TopEdgeAlignedLeft
                                 : PopupPlacementMode::TopEdgeAlignedRight);
  }

  void Toggle() {
    if (popup_.IsOpen()) {
      Close(true);
      return;
    }
    if (button_.XamlRoot()) {
      popup_.XamlRoot(button_.XamlRoot());
      popup_.IsOpen(true);
    }
  }

  void Close(bool focus = false) {
    open_library_requested_ = false;
    if (!popup_.IsOpen())
      return;
    popup_.IsOpen(false);
    if (focus)
      button_.Focus(FocusState::Programmatic);
  }

  void Update(std::span<const DownloadDisplay> rows,
              size_t active,
              double overall_progress) {
    const auto label = active
                           ? hstring(L"Downloads, " + std::to_wstring(active) +
                                     L" in progress")
                           : hstring(L"Downloads");
    Name(button_, label);
    const bool indeterminate = active && overall_progress < 0;
    progress_ring_.Visibility(active ? Visibility::Visible
                                     : Visibility::Collapsed);
    progress_ring_.IsIndeterminate(indeterminate);
    progress_ring_.IsActive(active != 0);
    if (active && !indeterminate)
      progress_ring_.Value(overall_progress * 100);

    std::vector<uint64_t> ids;
    for (const auto& row : rows)
      ids.push_back(row.transfer_id);
    if (ids != ids_ || (ids.empty() && rows_.Children().Size() == 0)) {
      rows_.Children().Clear();
      controls_.clear();
      ids_ = std::move(ids);
      if (rows.empty()) {
        TextBlock empty;
        empty.Text(L"No recent downloads");
        empty.Foreground(style_.secondary());
        empty.Margin({10, 12, 10, 12});
        rows_.Children().Append(empty);
      }
      for (const auto& row : rows) {
        controls_.emplace_back();
        Append(controls_.back(), row.transfer_id);
      }
    }
    for (size_t index = 0; index < rows.size(); ++index)
      Refresh(controls_[index], rows[index]);
  }

 private:
  struct Row {
    TextBlock title, status;
    ProgressBar progress;
    Button pause{nullptr}, resume{nullptr}, cancel{nullptr};
  };

  void Append(Row& row, uint64_t id) {
    Grid grid;
    grid.MinHeight(55);
    grid.Padding({9, 6, 9, 6});
    grid.ColumnSpacing(8);
    ColumnDefinition icon_column;
    icon_column.Width({27, GridUnitType::Pixel});
    grid.ColumnDefinitions().Append(icon_column);
    grid.ColumnDefinitions().Append(ColumnDefinition());
    for (int index = 0; index < 2; ++index) {
      ColumnDefinition column;
      column.Width({0, GridUnitType::Auto});
      grid.ColumnDefinitions().Append(column);
    }
    auto icon = Glyph(L"\uE8A5", 24);
    icon.Foreground(style_.secondary());
    grid.Children().Append(icon);
    StackPanel labels;
    labels.Spacing(3);
    labels.VerticalAlignment(VerticalAlignment::Center);
    row.title.FontSize(12);
    row.title.Foreground(style_.primary());
    row.title.TextTrimming(TextTrimming::CharacterEllipsis);
    row.status.FontSize(11);
    row.status.Foreground(style_.secondary());
    row.status.TextTrimming(TextTrimming::CharacterEllipsis);
    labels.Children().Append(row.title);
    labels.Children().Append(row.status);
    labels.Children().Append(row.progress);
    Grid::SetColumn(labels, 1);
    grid.Children().Append(labels);
    row.pause = style_.MakeButton(L"Pause", true);
    row.pause.Content(Glyph(L"\uE769", 12));
    row.pause.Click(
        [this, id](auto&&, auto&&) { act_(DownloadAction::kPause, id); });
    row.resume = style_.MakeButton(L"Resume", true);
    row.resume.Content(Glyph(L"\uE768", 12));
    row.resume.Click(
        [this, id](auto&&, auto&&) { act_(DownloadAction::kResume, id); });
    row.cancel = style_.MakeButton(L"Cancel Download", true);
    row.cancel.Content(Glyph(L"\uE711", 12));
    row.cancel.Click(
        [this, id](auto&&, auto&&) { act_(DownloadAction::kCancel, id); });
    Grid::SetColumn(row.pause, 2);
    Grid::SetColumn(row.resume, 2);
    Grid::SetColumn(row.cancel, 3);
    grid.Children().Append(row.pause);
    grid.Children().Append(row.resume);
    grid.Children().Append(row.cancel);
    rows_.Children().Append(grid);
  }

  void Refresh(const Row& row, const DownloadDisplay& item) {
    row.title.Text(item.name);
    row.status.Text(item.status);
    row.progress.Visibility(item.running ? Visibility::Visible
                                         : Visibility::Collapsed);
    row.progress.IsIndeterminate(item.progress < 0);
    if (item.progress >= 0)
      row.progress.Value(item.progress * 100);
    row.pause.Visibility(item.can_pause ? Visibility::Visible
                                        : Visibility::Collapsed);
    row.resume.Visibility(item.can_resume ? Visibility::Visible
                                          : Visibility::Collapsed);
    SetActionName(row.pause, L"Pause ", item.name);
    SetActionName(row.resume, L"Resume ", item.name);
    row.cancel.Visibility(item.can_cancel ? Visibility::Visible
                                          : Visibility::Collapsed);
    SetActionName(row.cancel, L"Cancel ", item.name);
  }

  static void SetActionName(const Button& button,
                            const wchar_t* verb,
                            const wchar_t* name) {
    const auto label = hstring(std::wstring(verb) + name);
    Name(button, label);
    ToolTipService::SetToolTip(button, box_value(label));
  }

  const SidebarStyle& style_;
  Act act_;
  Button button_;
  Button close_{nullptr}, library_{nullptr};
  std::function<bool()> prepare_library_;
  std::function<void()> open_library_;
  bool open_library_requested_ = false;
  Grid indicator_;
  ProgressRing progress_ring_;
  Border panel_;
  StackPanel rows_;
  Microsoft::UI::Xaml::Controls::Primitives::Popup popup_;
  std::vector<uint64_t> ids_;
  std::vector<Row> controls_;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_DOWNLOAD_VIEWS_H_
