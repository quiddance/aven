#ifndef AVEN_WINDOWS_WINUI_TAB_SIDEBAR_H_
#define AVEN_WINDOWS_WINUI_TAB_SIDEBAR_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <span>
#include <string>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Input.h>

#include "../chromium/ui_bridge.h"
#include "SidebarStyle.h"
#include "SidebarIcons.h"
#include "TabMiddleClick.h"

namespace aven::winui {

class TabSidebar {
 public:
  TabSidebar(const SidebarStyle& style,
             std::function<void(Action, size_t)> perform)
      : style_(style), perform_(std::move(perform)) {
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    Name(scroll_, L"Tabs");
    list_.Spacing(3);
    scroll_.Content(list_);
  }

  ScrollViewer Root() const { return scroll_; }
  void SetCloseAvailable(bool available) { close_available_ = available; }
  size_t SelectedIndex() const {
    if (split_projection_) {
      for (const auto& group : split_rows_) {
        for (const auto& pane : group.panes) {
          if (pane->selected)
            return pane->index;
        }
      }
      return split_tab_count_;
    }
    for (size_t index = 0; index < rows_.size(); ++index) {
      if (rows_[index]->selected)
        return index;
    }
    return rows_.size();
  }

  void Update(const TabDisplay* tabs, size_t count) {
    if (split_projection_)
      return;
    SidebarRowTransitions(list_);
    for (size_t index = rows_.size(); index > 0; --index) {
      const auto id = rows_[index - 1]->id;
      if (id &&
          (!count || std::none_of(tabs, tabs + count, [id](const auto& tab) {
            return tab.id == id;
          }))) {
        list_.Children().RemoveAt(static_cast<uint32_t>(index - 1));
        rows_.erase(rows_.begin() + index - 1);
      }
    }
    while (rows_.size() > count) {
      list_.Children().RemoveAt(static_cast<uint32_t>(rows_.size() - 1));
      rows_.pop_back();
    }
    while (rows_.size() < count)
      Append();
    for (size_t index = 0; index < count; ++index)
      UpdateRow(*rows_[index], tabs[index], index);
  }

  void UpdateSplits(const TabDisplay* tabs,
                    size_t count,
                    const TabSplitDisplay* groups,
                    size_t group_count,
                    void* context,
                    SplitTabAction action) {
    SidebarRowTransitions(list_);
    split_context_ = context;
    split_action_ = action;
    split_tab_count_ = count;
    const auto focused =
        scroll_.XamlRoot()
            ? Input::FocusManager::GetFocusedElement(scroll_.XamlRoot())
            : nullptr;
    bool focus_was_in_rows = false;
    for (const auto& group : split_rows_) {
      for (const auto& pane : group.panes) {
        focus_was_in_rows |=
            focused && (pane->select == focused || pane->close == focused);
      }
    }
    if (!split_projection_) {
      split_projection_ = true;
      list_.Children().Clear();
      rows_.clear();
    }
    std::vector<const TabSplitDisplay*> membership(count);
    for (size_t i = 0; i < group_count; ++i) {
      const auto& group = groups[i];
      if (group.anchor >= count || group.pane_count < 2 ||
          group.pane_count > 4 || !group.panes) {
        continue;
      }
      const auto panes = std::span(group.panes, group.pane_count);
      if (std::ranges::find(panes, group.anchor) == panes.end() ||
          std::ranges::any_of(panes, [&](size_t index) {
            return index >= count || membership[index] ||
                   std::ranges::count(panes, index) != 1;
          })) {
        continue;
      }
      for (auto index : panes)
        membership[index] = &group;
    }
    std::vector<std::vector<size_t>> next;
    for (size_t i = 0; i < count; ++i) {
      const auto* group = membership[i];
      if (!group)
        next.push_back({i});
      else if (group->anchor == i)
        next.emplace_back(group->panes, group->panes + group->pane_count);
    }
    auto previous = std::move(split_rows_);
    split_rows_.clear();
    split_rows_.reserve(next.size());
    for (const auto& members : next) {
      auto old = std::ranges::find_if(previous, [&](const SplitRow& row) {
        return row.root && std::ranges::equal(
                               row.panes, members, {},
                               [](const auto& pane) { return pane->id; },
                               [&](size_t index) { return tabs[index].id; });
      });
      if (old == previous.end()) {
        split_rows_.push_back(CreateSplitRow(members.size()));
      } else {
        split_rows_.push_back(std::move(*old));
        old->root = nullptr;
      }
      auto& row = split_rows_.back();
      bool selected = false;
      for (size_t i = 0; i < members.size(); ++i) {
        const auto index = members[i];
        UpdateRow(*row.panes[i], tabs[index], index, i, members.size());
        selected |= tabs[index].selected;
      }
      if (members.size() > 1)
        row.root.Background(selected ? style_.selected() : style_.row_hover());
    }
    auto children = list_.Children();
    for (const auto& row : previous) {
      uint32_t index = 0;
      if (row.root && children.IndexOf(row.root, index))
        children.RemoveAt(index);
    }
    for (uint32_t i = 0; i < split_rows_.size(); ++i) {
      const auto& root = split_rows_[i].root;
      uint32_t current = 0;
      if (children.IndexOf(root, current)) {
        if (current == i)
          continue;
        children.RemoveAt(current);
      }
      children.InsertAt(i, root);
    }
    if (focus_was_in_rows && scroll_.XamlRoot() &&
        Input::FocusManager::GetFocusedElement(scroll_.XamlRoot()) != focused) {
      for (const auto& group : split_rows_) {
        for (const auto& pane : group.panes) {
          if (pane->selected) {
            pane->select.Focus(FocusState::Programmatic);
            return;
          }
        }
      }
    }
  }

  bool SetFavicons(std::span<const SidebarFaviconDisplay> rows) {
    auto owns = [this](uintptr_t id) {
      for (const auto& row : rows_)
        if (row->id == id)
          return true;
      for (const auto& group : split_rows_)
        for (const auto& row : group.panes)
          if (row->id == id)
            return true;
      return false;
    };
    if (!icons_.Replace(rows, [&](const auto& icon) {
          return !*icon.id && !icon.ticket && icon.tab_token &&
                 owns(icon.tab_token);
        }))
      return false;
    auto refresh = [this](Row& row) {
      row.icon.Children().Clear();
      row.icon.Children().Append(icons_.Make("", row.id, 0, L"", 16));
    };
    for (const auto& row : rows_)
      refresh(*row);
    for (const auto& group : split_rows_)
      for (const auto& row : group.panes)
        refresh(*row);
    return true;
  }

 private:
  struct Row {
    Grid root;
    Button select{nullptr};
    Button close{nullptr};
    TextBlock title;
    Grid icon;
    size_t index = 0;
    uintptr_t id = 0;
    bool selected = false;
    bool hovered = false;
  };

  struct SplitRow {
    Grid root{nullptr};
    std::vector<std::shared_ptr<Row>> panes;
  };

  void UpdateRow(Row& row,
                 const TabDisplay& tab,
                 size_t index,
                 size_t pane = 0,
                 size_t panes = 1) const {
    const hstring title(tab.title);
    row.index = index;
    row.id = tab.id;
    row.selected = tab.selected;
    row.icon.Children().Clear();
    row.icon.Children().Append(icons_.Make("", row.id, 0, L"", 16));
    row.title.Text(title);
    row.title.FontWeight(Windows::UI::Text::FontWeight{
        static_cast<uint16_t>(row.selected ? 500 : 400)});
    auto name = std::wstring(title);
    if (panes > 1) {
      name += L", pane " + std::to_wstring(pane + 1) + L" of " +
              std::to_wstring(panes);
    }
    Name(row.close, hstring(L"Close " + name));
    if (row.selected)
      name += L", selected";
    Name(row.select, hstring(name));
    ToolTipService::SetToolTip(row.select, box_value(hstring(name)));
    Automation::AutomationProperties::SetItemStatus(
        row.select, row.selected ? L"Selected" : L"");
    Refresh(row);
  }

  SplitRow CreateSplitRow(size_t count) {
    if (count == 1) {
      auto pane = MakeRow(false);
      return {pane->root, {std::move(pane)}};
    }
    SplitRow row{Grid(), {}};
    row.root.Height(appearance::kTabRowHeight);
    row.root.ColumnSpacing(4);
    row.root.Padding({4, 4, 4, 4});
    row.root.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    Name(row.root, L"Split View");
    for (size_t i = 0; i < count; ++i) {
      row.root.ColumnDefinitions().Append(ColumnDefinition());
      auto pane = MakeRow(true);
      Grid::SetColumn(pane->root, static_cast<int>(i));
      row.root.Children().Append(pane->root);
      row.panes.push_back(std::move(pane));
    }
    return row;
  }

  void Refresh(Row& row) const {
    const bool reveal =
        row.hovered || row.close.FocusState() != FocusState::Unfocused;
    SidebarHoverTransition(row.root);
    row.root.Background(row.selected  ? style_.selected()
                        : row.hovered ? style_.row_hover()
                                      : style_.clear());
    SidebarOpacity(row.close, reveal ? 1 : 0);
  }

  friend struct SidebarSpacesTest;

  TabMiddleClick MiddleClickFor(std::weak_ptr<Row> weak) {
    return TabMiddleClick(
        [this, weak]() -> uint64_t {
          const auto row = weak.lock();
          return row && close_available_ && row->select.IsEnabled() ? row->id
                                                                    : 0;
        },
        [this, weak](uint64_t) {
          if (const auto row = weak.lock())
            Perform(Action::kClose, *row);
        });
  }

  std::shared_ptr<Row> MakeRow(bool segment) {
    auto row = std::make_shared<Row>();
    row->root.Height(segment ? appearance::kTabRowHeight - 8
                             : appearance::kTabRowHeight);
    row->root.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    row->root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition close_column;
    close_column.Width(
        {close_available_ ? (segment ? 22.0 : 34.0) : 0, GridUnitType::Pixel});
    row->root.ColumnDefinitions().Append(close_column);
    row->select = style_.MakeButton(L"New Tab");
    auto resources = row->select.Resources();
    resources.Insert(box_value(L"ButtonBackgroundPointerOver"), style_.clear());
    resources.Insert(box_value(L"ButtonBackgroundPressed"), style_.clear());
    row->select.HorizontalAlignment(HorizontalAlignment::Stretch);
    row->select.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    row->select.Padding(segment ? Thickness{4, 0, 22, 0}
                                : Thickness{10, 0, 34, 0});
    Grid::SetColumnSpan(row->select, 2);
    Grid label;
    ColumnDefinition icon_column;
    icon_column.Width({segment ? 20.0 : 27.0, GridUnitType::Pixel});
    label.ColumnDefinitions().Append(icon_column);
    label.ColumnDefinitions().Append(ColumnDefinition());
    row->icon.Width(16);
    row->icon.Height(16);
    row->icon.HorizontalAlignment(HorizontalAlignment::Left);
    label.Children().Append(row->icon);
    row->title.TextTrimming(TextTrimming::CharacterEllipsis);
    row->title.FontSize(13);
    Grid::SetColumn(row->title, 1);
    label.Children().Append(row->title);
    row->select.Content(label);
    row->close = style_.MakeButton(L"Close tab", true);
    if (!close_available_)
      row->close.Visibility(Visibility::Collapsed);
    row->close.Content(Glyph(L"\uE711", 11));
    row->close.CornerRadius(Radius(6));
    row->close.Width(segment ? 20 : 24);
    row->close.Height(24);
    row->close.VerticalAlignment(VerticalAlignment::Center);
    row->close.HorizontalAlignment(HorizontalAlignment::Center);
    Grid::SetColumn(row->close, 1);
    row->root.Children().Append(row->select);
    row->root.Children().Append(row->close);

    const auto weak = std::weak_ptr<Row>(row);
    MiddleClickFor(weak).Attach(row->root);
    row->select.Click([this, weak](auto&&, auto&&) {
      if (auto row = weak.lock())
        Perform(Action::kSelect, *row);
    });
    row->close.Click([this, weak](auto&&, auto&&) {
      if (auto row = weak.lock())
        Perform(Action::kClose, *row);
    });
    row->root.PointerEntered([this, weak](auto&&, auto&&) {
      if (auto row = weak.lock()) {
        row->hovered = true;
        Refresh(*row);
      }
    });
    row->root.PointerExited([this, weak](auto&&, auto&&) {
      if (auto row = weak.lock()) {
        row->hovered = false;
        Refresh(*row);
      }
    });
    const auto focus = [this, weak](auto&&, auto&&) {
      if (auto row = weak.lock())
        Refresh(*row);
    };
    row->close.GotFocus(focus);
    row->close.LostFocus(focus);
    Refresh(*row);
    return row;
  }

  void Perform(Action action, const Row& row) {
    if (split_projection_ && split_action_)
      split_action_(split_context_, action, row.id);
    else
      perform_(action, row.index);
  }

  void Append() {
    auto row = MakeRow(false);
    list_.Children().Append(row->root);
    rows_.push_back(std::move(row));
  }

  SidebarIcons icons_;
  const SidebarStyle& style_;
  std::function<void(Action, size_t)> perform_;
  ScrollViewer scroll_;
  StackPanel list_;
  std::vector<std::shared_ptr<Row>> rows_;
  std::vector<SplitRow> split_rows_;
  void* split_context_ = nullptr;
  SplitTabAction split_action_ = nullptr;
  bool close_available_ = true;
  size_t split_tab_count_ = 0;
  bool split_projection_ = false;
};

}  // namespace aven::winui

#endif
