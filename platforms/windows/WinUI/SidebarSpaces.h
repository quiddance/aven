#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_

#include <algorithm>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>

#include "../chromium/ui_bridge.h"
#include "SpaceEditor.h"

namespace aven::winui {

class SidebarSpaces {
 public:
  using Send =
      std::function<void(WorkspaceCommand, const char*, const wchar_t*)>;
  using OpenNewTab = std::function<void()>;
  using ModalVisibility = std::function<void(bool)>;
  using OpenSpaceEditor = std::function<void(const Button&)>;

  SidebarSpaces(const SidebarStyle& style,
                Send send,
                OpenNewTab new_tab,
                std::function<bool()> prepare_create_menu,
                ModalVisibility modal_visibility,
                OpenSpaceEditor edit_space,
                Button downloads)
      : style_(style),
        send_(std::move(send)),
        new_tab_(std::move(new_tab)),
        modal_visibility_(std::move(modal_visibility)),
        edit_space_(std::move(edit_space)),
        downloads_(std::move(downloads)) {
    Root().Visibility(Visibility::Collapsed);
    Footer().Visibility(Visibility::Collapsed);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    Name(scroll_, L"Space tabs");
    content_.Spacing(8);
    scroll_.Content(content_);
    essentials_.ColumnSpacing(8);
    essentials_.RowSpacing(8);
    content_.Children().Append(essentials_);
    heading_.Height(28);
    heading_.HorizontalAlignment(HorizontalAlignment::Stretch);
    heading_.HorizontalContentAlignment(HorizontalAlignment::Left);
    heading_.Margin({0, 14, 0, 0});
    heading_.Foreground(style_.secondary());
    heading_.Click([this](auto&&, auto&&) {
      send_(WorkspaceCommand::kTogglePins, "", L"");
    });
    if (edit_space_) {
      MenuFlyout menu;
      MenuFlyoutItem edit;
      edit.Text(L"Edit Space…");
      edit.Click([this](auto&&, auto&&) { edit_after_menu_ = true; });
      menu.Closed([this](auto&&, auto&&) {
        if (std::exchange(edit_after_menu_, false) && !name_dialog_)
          edit_space_(heading_);
      });
      menu.Items().Append(edit);
      heading_.ContextFlyout(menu);
    }
    content_.Children().Append(heading_);
    status_.Foreground(style_.secondary());
    status_.FontSize(12);
    status_.TextWrapping(TextWrapping::Wrap);
    status_.Margin({10, 0, 10, 0});
    status_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    content_.Children().Append(status_);
    rows_.Spacing(3);
    content_.Children().Append(rows_);

    footer_.Height(36);
    footer_.Margin({12, 0, 12, 8});
    for (int index = 0; index < 3; ++index) {
      ColumnDefinition column;
      if (index != 1)
        column.Width({28, GridUnitType::Pixel});
      footer_.ColumnDefinitions().Append(column);
    }
    space_list_.Orientation(Orientation::Horizontal);
    space_list_.HorizontalAlignment(HorizontalAlignment::Center);
    space_list_.VerticalAlignment(VerticalAlignment::Center);
    space_list_.Spacing(8);
    Grid::SetColumn(space_list_, 1);
    footer_.Children().Append(space_list_);
    create_ = style_.MakeButton(L"Create New", true);
    const auto& create = create_;
    create.Content(Glyph(L"\uE710", 15));
    create.VerticalAlignment(VerticalAlignment::Center);
    MenuFlyout menu;
    auto item = [&](const wchar_t* title, auto action) {
      MenuFlyoutItem row;
      row.Text(title);
      row.Click(std::move(action));
      menu.Items().Append(row);
    };
    item(L"New Tab", [this](auto&&, auto&&) { new_tab_(); });
    split_command_.Text(L"Add a Tab to Split View…");
    split_command_.Click([this](auto&&, auto&&) {
      pending_split_tab_ = SelectedSplitTab(last_);
    });
    menu.Closed([this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                 auto&&) {
      if (lifetime.expired())
        return;
      const auto tab = std::exchange(pending_split_tab_, {});
      if (std::exchange(private_after_menu_, false) && open_private_) {
        open_private_();
        return;
      }
      if (std::exchange(archive_after_menu_, false) && open_archive_) {
        open_archive_();
        return;
      }
      if (!tab.empty() && tab == SelectedSplitTab(last_))
        send_(WorkspaceCommand::kAddTabToSplit, "", to_hstring(tab).c_str());
    });
    split_command_.Visibility(Visibility::Collapsed);
    menu.Items().Append(split_command_);
    item(L"New Folder…", [this](auto&&, auto&&) {
      AskName(L"New Folder", WorkspaceCommand::kAddFolder, "");
    });
    item(L"New Space…", [this](auto&&, auto&&) {
      AskName(L"New Space", WorkspaceCommand::kAddSpace, "");
    });
    item(L"New Profile…", [this](auto&&, auto&&) {
      AskName(L"New Profile", WorkspaceCommand::kAddProfile, "");
    });
    private_.Text(L"New Private Window");
    private_.Visibility(Visibility::Collapsed);
    private_.Click([this](auto&&, auto&&) { private_after_menu_ = true; });
    menu.Items().Append(private_);
    settings_.Text(L"Settings");
    settings_.Visibility(Visibility::Collapsed);
    settings_.Click([this](auto&&, auto&&) {
      if (open_settings_)
        open_settings_();
    });
    menu.Items().Append(settings_);
    archive_.Text(L"Archived Tabs");
    archive_.Visibility(Visibility::Collapsed);
    archive_.Click([this](auto&&, auto&&) { archive_after_menu_ = true; });
    menu.Items().Append(archive_);
    create.Click([create = make_weak(create), menu,
                  prepare = std::move(prepare_create_menu)](auto&&, auto&&) {
      if (const auto anchor = create.get(); anchor && prepare())
        menu.ShowAt(anchor);
    });
    footer_.Children().Append(create);
    if (downloads_) {
      downloads_.VerticalAlignment(VerticalAlignment::Center);
      footer_.Children().Append(downloads_);
    }
    SetLeft(true);
  }

  ~SidebarSpaces() {
    lifetime_.reset();
    if (name_dialog_)
      name_dialog_.Hide();
  }

  ScrollViewer Root() const { return scroll_; }
  Grid Footer() const { return footer_; }

  void BindSettings(std::function<void()> open) {
    open_settings_ = std::move(open);
    settings_.Visibility(open_settings_ ? Visibility::Visible
                                        : Visibility::Collapsed);
  }

  void BindPrivate(std::function<void()> open) {
    open_private_ = std::move(open);
    private_.Visibility(open_private_ ? Visibility::Visible
                                      : Visibility::Collapsed);
  }

  void BindArchive(std::function<void()> open) {
    open_archive_ = std::move(open);
    archive_.Visibility(Visibility::Visible);
  }

  void BindShowTabInWindow(std::function<bool(const char*)> can_show) {
    can_show_tab_in_window_ = std::move(can_show);
  }

  bool active() const { return active_; }
  void SetLeft(bool left) {
    Grid::SetColumn(create_, left ? 2 : 0);
    if (downloads_)
      Grid::SetColumn(downloads_, left ? 0 : 2);
  }

  void ShowStatus(const wchar_t* message) {
    if (status_.Text() == message)
      return;
    status_.Text(message);
    status_.Visibility(*message ? Visibility::Visible : Visibility::Collapsed);
    if (*message) {
      using Automation::Peers::AutomationEvents;
      if (auto peer =
              Automation::Peers::FrameworkElementAutomationPeer::FromElement(
                  status_))
        peer.RaiseAutomationEvent(AutomationEvents::LiveRegionChanged);
    }
  }

  void Update(std::span<const SidebarRowDisplay> display) {
    active_ = !display.empty();
    scroll_.Visibility(active_ ? Visibility::Visible : Visibility::Collapsed);
    footer_.Visibility(active_ ? Visibility::Visible : Visibility::Collapsed);
    std::vector<Row> next;
    next.reserve(display.size());
    for (const auto& row : display) {
      auto& copy = next.emplace_back(Row{row.kind,
                                         row.id,
                                         row.profile_id,
                                         row.title,
                                         row.icon,
                                         row.selected,
                                         row.collapsed,
                                         row.pinned,
                                         row.can_add_to_split,
                                         row.split_id ? row.split_id : "",
                                         {}});
      for (size_t index = 0; index < row.split_pane_count; ++index) {
        const auto& pane = row.split_panes[index];
        copy.panes.push_back({pane.id, pane.title, pane.selected});
      }
    }
    if (next == last_)
      return;
    split_command_.Visibility(SelectedSplitTab(next).empty()
                                  ? Visibility::Collapsed
                                  : Visibility::Visible);
    if (std::ranges::equal(last_, next, SameStructure)) {
      last_ = std::move(next);
      for (size_t i = 0; i < last_.size(); ++i)
        Refresh(last_[i], controls_[i]);
      return;
    }
    last_ = std::move(next);
    controls_.clear();
    controls_.resize(last_.size());
    essentials_.Children().Clear();
    essentials_.ColumnDefinitions().Clear();
    essentials_.RowDefinitions().Clear();
    rows_.Children().Clear();
    space_list_.Children().Clear();
    const size_t essential_count =
        std::ranges::count(last_, SidebarRowKind::kEssential, &Row::kind);
    const size_t columns = std::clamp(essential_count, size_t{1}, size_t{4});
    for (size_t column = 0; column < columns; ++column)
      essentials_.ColumnDefinitions().Append(ColumnDefinition());
    for (size_t start = 0; start < essential_count; start += columns)
      essentials_.RowDefinitions().Append(RowDefinition());
    size_t essential_index = 0;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      auto& control = controls_[i];
      switch (row.kind) {
        case SidebarRowKind::kSidebar:
        case SidebarRowKind::kProfile:
          break;
        case SidebarRowKind::kSpace: {
          control.button = SpaceButton(row);
          space_list_.Children().Append(control.button);
          break;
        }
        case SidebarRowKind::kEssential: {
          control.button = TabButton(row);
          control.button.Height(52);
          Grid::SetColumn(control.button,
                          static_cast<int>(essential_index % columns));
          Grid::SetRow(control.button,
                       static_cast<int>(essential_index / columns));
          essentials_.Children().Append(control.button);
          ++essential_index;
          break;
        }
        case SidebarRowKind::kDivider: {
          Border line;
          line.Height(0.5);
          line.Margin({8, 5, 8, 5});
          line.Background(style_.divider());
          rows_.Children().Append(line);
          break;
        }
        case SidebarRowKind::kNewTab: {
          auto button = style_.MakeButton(L"New Tab");
          button.Height(36);
          button.Foreground(style_.secondary());
          button.HorizontalAlignment(HorizontalAlignment::Stretch);
          button.HorizontalContentAlignment(HorizontalAlignment::Left);
          button.Content(Label(L"\uE710", L"New Tab"));
          button.Click([this](auto&&, auto&&) { new_tab_(); });
          rows_.Children().Append(button);
          break;
        }
        case SidebarRowKind::kFolder:
          control.button = FolderButton(row);
          rows_.Children().Append(control.button);
          break;
        case SidebarRowKind::kPin:
        case SidebarRowKind::kFolderTab:
        case SidebarRowKind::kRegular:
          rows_.Children().Append(TabRow(row, control));
          break;
        case SidebarRowKind::kSplit:
          rows_.Children().Append(SplitRow(row, control));
          break;
      }
      Refresh(row, control);
    }
    essentials_.Visibility(essential_count ? Visibility::Visible
                                           : Visibility::Collapsed);
  }

 private:
  struct Pane {
    std::string id;
    std::wstring title;
    bool selected;
    bool operator==(const Pane&) const = default;
  };

  struct Row {
    SidebarRowKind kind;
    std::string id, profile_id;
    std::wstring title, icon;
    bool selected, collapsed, pinned;
    bool can_add_to_split;
    std::string split_id;
    std::vector<Pane> panes;
    bool operator==(const Row&) const = default;
  };

  struct RowControls {
    Button button{nullptr};
    Button close{nullptr};
    std::vector<Button> pane_buttons;
  };

  static bool SameStructure(const Row& left, const Row& right) {
    return left.kind == right.kind && left.id == right.id &&
           left.pinned == right.pinned &&
           left.can_add_to_split == right.can_add_to_split &&
           left.split_id == right.split_id &&
           std::ranges::equal(left.panes, right.panes, {}, &Pane::id,
                              &Pane::id) &&
           (left.kind != SidebarRowKind::kFolder || left.title == right.title);
  }

  void Refresh(const Row& row, const RowControls& control) {
    if (row.kind == SidebarRowKind::kSplit) {
      for (size_t index = 0; index < row.panes.size(); ++index) {
        const auto& pane = row.panes[index];
        const auto& button = control.pane_buttons[index];
        const auto label = hstring(L"Split pane " + pane.title);
        Name(button, label);
        ToolTipService::SetToolTip(button, box_value(label));
        button.Content(Label(L"\uE7C4", pane.title));
        button.Background(pane.selected ? style_.selected() : style_.clear());
        Automation::AutomationProperties::SetItemStatus(
            button, pane.selected ? L"Selected" : L"");
      }
      return;
    }
    if (!control.button)
      return;
    const auto& button = control.button;
    switch (row.kind) {
      case SidebarRowKind::kSpace:
        Name(button, hstring(L"Space " + row.title));
        button.Content(SpaceIcon(row.icon, style_.secondary(), 13));
        button.Background(row.selected ? style_.result() : style_.clear());
        if (row.selected) {
          heading_.Content(Label(L"", row.title, row.icon));
          Name(heading_, hstring(row.title));
          Automation::AutomationProperties::SetHelpText(
              heading_,
              row.collapsed ? L"Show pinned tabs" : L"Hide pinned tabs");
        }
        break;
      case SidebarRowKind::kFolder:
        button.Content(
            Label(row.collapsed ? L"\uE8B7" : L"\uE838", row.title, row.icon));
        Automation::AutomationProperties::SetItemStatus(
            button, row.collapsed ? L"Collapsed" : L"Expanded");
        return;
      case SidebarRowKind::kEssential: {
        Name(button, hstring(L"Essential " + row.title));
        ToolTipService::SetToolTip(button, box_value(hstring(row.title)));
        button.CornerRadius(Radius(12));
        button.HorizontalContentAlignment(HorizontalAlignment::Center);
        button.VerticalContentAlignment(VerticalAlignment::Center);
        if (row.icon.empty()) {
          button.Content(Glyph(L"\uE774", 24));
        } else {
          TextBlock icon;
          icon.Text(row.icon);
          icon.FontSize(24);
          button.Content(icon);
        }
        button.Background(row.selected ? style_.essential_selected()
                                       : style_.row_hover());
        break;
      }
      default:
        Name(button,
             hstring(row.selected ? row.title + L", selected" : row.title));
        button.Content(Label(L"\uE774", row.title, row.icon));
        button.Background(row.selected ? style_.selected() : style_.clear());
        if (control.close)
          Name(control.close, hstring(L"Close " + row.title));
        break;
    }
    Automation::AutomationProperties::SetItemStatus(
        button, row.selected ? L"Selected" : L"");
  }

  FrameworkElement Label(const wchar_t* glyph,
                         const std::wstring& title,
                         const std::wstring& custom = L"") const {
    Grid label;
    ColumnDefinition icon_column;
    icon_column.Width({27, GridUnitType::Pixel});
    label.ColumnDefinitions().Append(icon_column);
    label.ColumnDefinitions().Append(ColumnDefinition());
    if (!*glyph) {
      label.Children().Append(SpaceIcon(custom, style_.secondary(), 15));
    } else if (custom.empty()) {
      auto icon = Glyph(glyph, 15);
      icon.Foreground(style_.secondary());
      icon.HorizontalAlignment(HorizontalAlignment::Left);
      label.Children().Append(icon);
    } else {
      TextBlock icon;
      icon.Text(custom);
      icon.FontSize(15);
      label.Children().Append(icon);
    }
    TextBlock text;
    text.Text(title);
    text.FontSize(13);
    text.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(text, 1);
    label.Children().Append(text);
    return label;
  }

  Button SpaceButton(const Row& row) {
    auto button = style_.MakeButton(hstring(L"Space " + row.title), true);
    button.CornerRadius(Radius(7));
    button.Click([this, id = row.id](auto&&, auto&&) {
      send_(WorkspaceCommand::kSelectSpace, id.c_str(), L"");
    });
    return button;
  }

  Button FolderButton(const Row& row) {
    auto button = style_.MakeButton(hstring(row.title));
    button.Height(37);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button.Click([this, id = row.id](auto&&, auto&&) {
      send_(WorkspaceCommand::kToggleFolder, id.c_str(), L"");
    });
    return button;
  }

  Button TabButton(const Row& row) {
    auto button = style_.MakeButton(
        row.selected ? hstring(row.title + L", selected") : hstring(row.title));
    button.Height(appearance::kTabRowHeight);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    button.Click([this, id = row.id](auto&&, auto&&) {
      send_(WorkspaceCommand::kSelectTab, id.c_str(), L"");
    });
    MenuFlyout menu;
    const auto append = [&](const wchar_t* title, WorkspaceCommand action,
                            const std::wstring& value = L"") {
      MenuFlyoutItem item;
      item.Text(title);
      item.Click([this, id = row.id, action, value](auto&&, auto&&) {
        send_(action, id.c_str(), value.c_str());
      });
      menu.Items().Append(item);
    };
    if (row.can_add_to_split)
      append(L"Open in Split View", WorkspaceCommand::kAddTabToSplit);
    if (can_show_tab_in_window_) {
      MenuFlyoutItem show;
      show.Text(L"Show in New Window");
      show.Click([this, id = row.id](auto&&, auto&&) {
        send_(WorkspaceCommand::kShowTabInWindow, id.c_str(), L"");
      });
      menu.Opening([this, id = row.id, item = make_weak(show),
                    lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
        if (lifetime.expired())
          return;
        if (const auto entry = item.get()) {
          entry.Visibility(can_show_tab_in_window_(id.c_str())
                               ? Visibility::Visible
                               : Visibility::Collapsed);
        }
      });
      menu.Items().Append(show);
    }
    append(
        row.pinned ? L"Unpin Tab" : L"Pin Tab",
        row.pinned ? WorkspaceCommand::kUnpinTab : WorkspaceCommand::kPinTab);
    if (row.kind != SidebarRowKind::kEssential)
      append(L"Add to Essentials", WorkspaceCommand::kMakeEssential);
    else
      append(L"Move to Pins", WorkspaceCommand::kPinTab);
    if (row.pinned)
      append(L"Return to Pinned URL", WorkspaceCommand::kReturnToPinnedURL);
    for (const auto& folder : last_) {
      if (folder.kind == SidebarRowKind::kFolder)
        append((L"Move to " + folder.title).c_str(),
               WorkspaceCommand::kMoveTabToFolder,
               std::wstring(folder.id.begin(), folder.id.end()));
    }
    MenuFlyoutItem rename;
    rename.Text(L"Rename Tab…");
    rename.Click([this, id = row.id](auto&&, auto&&) {
      const auto row = std::ranges::find(last_, id, &Row::id);
      if (row != last_.end())
        AskName(L"Rename Tab", WorkspaceCommand::kRenameTab, id, row->title);
    });
    menu.Items().Append(rename);
    append(L"Close Tab", WorkspaceCommand::kCloseTab);
    button.ContextFlyout(menu);
    return button;
  }

  Grid SplitRow(const Row& row, RowControls& control) {
    Grid group;
    group.Height(appearance::kTabRowHeight);
    group.ColumnSpacing(3);
    group.Background(style_.row_hover());
    group.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    Name(group, L"Split View");
    for (const auto& pane : row.panes) {
      const auto index = static_cast<int>(control.pane_buttons.size());
      group.ColumnDefinitions().Append(ColumnDefinition());
      auto button = style_.MakeButton(L"Split pane");
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.Click([this, id = pane.id](auto&&, auto&&) {
        send_(WorkspaceCommand::kSelectTab, id.c_str(), L"");
      });
      MenuFlyout menu;
      const auto item = [&](const wchar_t* title, WorkspaceCommand action,
                            const std::string& id, const wchar_t* value) {
        MenuFlyoutItem entry;
        entry.Text(title);
        entry.Click([this, action, id, value](auto&&, auto&&) {
          send_(action, id.c_str(), value);
        });
        menu.Items().Append(entry);
      };
      if (row.panes.size() == 2) {
        item(L"Side by Side", WorkspaceCommand::kSetSplitLayout, row.split_id,
             L"sideBySide");
        item(L"Stacked", WorkspaceCommand::kSetSplitLayout, row.split_id,
             L"stacked");
      }
      item(L"Unsplit Tile", WorkspaceCommand::kDetachSplitPane, pane.id, L"");
      item(L"Close Tile", WorkspaceCommand::kCloseTab, pane.id, L"");
      item(L"Unsplit All", WorkspaceCommand::kDissolveSplit, row.split_id, L"");
      button.ContextFlyout(menu);
      Grid::SetColumn(button, index);
      group.Children().Append(button);
      control.pane_buttons.push_back(button);
    }
    return group;
  }

  Grid TabRow(const Row& row, RowControls& control) {
    Grid root;
    root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition trailing;
    trailing.Width({34, GridUnitType::Pixel});
    root.ColumnDefinitions().Append(trailing);
    root.Height(appearance::kTabRowHeight);
    if (row.kind == SidebarRowKind::kFolderTab)
      root.Margin({16, 0, 0, 0});
    auto button = TabButton(row);
    control.button = button;
    button.Padding({10, 0, 34, 0});
    Grid::SetColumnSpan(button, 2);
    root.Children().Append(button);
    auto close = style_.MakeButton(hstring(L"Close " + row.title), true);
    control.close = close;
    close.Content(Glyph(L"\uE711", 11));
    close.Width(24);
    close.Height(24);
    close.VerticalAlignment(VerticalAlignment::Center);
    close.HorizontalAlignment(HorizontalAlignment::Center);
    close.Click([this, id = row.id](auto&&, auto&&) {
      send_(WorkspaceCommand::kCloseTab, id.c_str(), L"");
    });
    close.Opacity(0);
    Grid::SetColumn(close, 1);
    root.Children().Append(close);
    const auto weak = make_weak(close);
    root.PointerEntered([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        close.Opacity(1);
    });
    root.PointerExited([weak](auto&&, auto&&) {
      if (auto close = weak.get();
          close && close.FocusState() == FocusState::Unfocused)
        close.Opacity(0);
    });
    close.GotFocus([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        close.Opacity(1);
    });
    close.LostFocus([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        close.Opacity(0);
    });
    return root;
  }

  void AskName(const wchar_t* title,
               WorkspaceCommand action,
               std::string id,
               const std::wstring& initial = L"") {
    if (!scroll_.XamlRoot() || name_dialog_)
      return;
    ContentDialog dialog;
    dialog.XamlRoot(scroll_.XamlRoot());
    dialog.Title(box_value(title));
    TextBox input;
    Name(input, L"Name");
    input.Text(initial);
    StackPanel form;
    form.Spacing(8);
    form.Children().Append(input);
    ComboBox profile;
    std::vector<std::string> profile_ids;
    if (action == WorkspaceCommand::kAddSpace) {
      Name(profile, L"Profile");
      profile.Header(box_value(L"Profile"));
      for (const auto& row : last_) {
        if (row.kind == SidebarRowKind::kProfile) {
          profile_ids.push_back(row.id);
          profile.Items().Append(box_value(hstring(row.title)));
        }
      }
      if (!profile_ids.empty()) {
        int selected = 0;
        const auto space = std::ranges::find_if(last_, [](const auto& row) {
          return row.kind == SidebarRowKind::kSpace && row.selected;
        });
        if (space != last_.end()) {
          const auto owner = std::ranges::find(profile_ids, space->profile_id);
          if (owner != profile_ids.end())
            selected = static_cast<int>(owner - profile_ids.begin());
        }
        profile.SelectedIndex(selected);
        form.Children().Append(profile);
      }
    }
    dialog.Content(form);
    dialog.PrimaryButtonText(L"Save");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Primary);
    name_dialog_ = dialog;
    modal_visibility_(true);
    try {
      dialog.ShowAsync().Completed(
          [this, lifetime = std::weak_ptr<int>(lifetime_), action,
           id = std::move(id), input, profile,
           profile_ids = std::move(profile_ids)](const auto& operation,
                                                 const auto status) {
            if (lifetime.expired())
              return;
            name_dialog_ = nullptr;
            modal_visibility_(false);
            if (status == Windows::Foundation::AsyncStatus::Completed &&
                operation.GetResults() == ContentDialogResult::Primary) {
              const int selected = profile.SelectedIndex();
              const auto& owner =
                  selected >= 0 &&
                          static_cast<size_t>(selected) < profile_ids.size()
                      ? profile_ids[selected]
                      : id;
              send_(action, owner.c_str(), input.Text().c_str());
            }
          });
    } catch (const hresult_error&) {
      name_dialog_ = nullptr;
      modal_visibility_(false);
    }
  }

  static std::string_view SelectedSplitTab(std::span<const Row> rows) {
    for (const auto& row : rows) {
      if (row.kind == SidebarRowKind::kSplit && row.panes.size() < 4) {
        const auto pane = std::ranges::find_if(row.panes, &Pane::selected);
        if (pane != row.panes.end())
          return pane->id;
      } else if (row.selected && row.can_add_to_split) {
        return row.id;
      }
    }
    return {};
  }

  const SidebarStyle& style_;
  Send send_;
  OpenNewTab new_tab_;
  std::function<void()> open_settings_;
  std::function<void()> open_archive_;
  std::function<bool(const char*)> can_show_tab_in_window_;
  MenuFlyoutItem settings_;
  MenuFlyoutItem private_;
  std::function<void()> open_private_;
  bool private_after_menu_ = false;
  MenuFlyoutItem archive_;
  bool archive_after_menu_ = false;
  ModalVisibility modal_visibility_;
  OpenSpaceEditor edit_space_;
  ScrollViewer scroll_;
  StackPanel content_, rows_, space_list_;
  Grid essentials_, footer_;
  Button create_{nullptr}, downloads_{nullptr};
  MenuFlyoutItem split_command_;
  std::string pending_split_tab_;
  TextBlock status_;
  Button heading_ = style_.MakeButton(L"Space");
  std::vector<Row> last_;
  std::vector<RowControls> controls_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  ContentDialog name_dialog_{nullptr};
  bool edit_after_menu_ = false;
  bool active_ = false;
};

}  // namespace aven::winui

#endif
