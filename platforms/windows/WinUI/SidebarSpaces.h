#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <iterator>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "../chromium/inline_tab_rename_bridge.h"
#include "../chromium/ordinary_tab_reorder_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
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
  using PinnedAction = std::function<void(PinnedSidebarAction, uint64_t)>;

  SidebarSpaces(const SidebarStyle& style,
                Send send,
                OpenNewTab new_tab,
                std::function<bool()> prepare_create_menu,
                ModalVisibility modal_visibility,
                OpenSpaceEditor edit_space,
                bool legacy_edit_space,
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
    viewport_.Children().Append(scroll_);
    content_.Spacing(8);
    scroll_.Content(content_);
    essentials_.ColumnSpacing(8);
    essentials_.RowSpacing(8);
    content_.Children().Append(essentials_);
    StyleHeading(heading_);
    heading_.Click([this](auto&&, auto&&) {
      send_(WorkspaceCommand::kTogglePins, "", L"");
    });
    if (edit_space_ && legacy_edit_space) {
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

  Grid Root() const { return viewport_; }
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

  void BindInlineTabRename(InlineTabRenameCallbacks callbacks,
                           std::function<bool()> can_edit) {
    inline_rename_callbacks_ = callbacks;
    can_inline_rename_ = std::move(can_edit);
  }

  void CancelInlineTabRename() {
    if (inline_rename_)
      FinishInlineRename(inline_rename_->token, false, false);
  }

  bool InlineTabRenameActive() const { return inline_rename_.has_value(); }

  void UpdatePinnedReturns(std::span<const PinnedReturnDisplay> display,
                           void* context,
                           RequestPinnedReturn request,
                           std::function<bool()> can_invoke) {
    std::vector<std::pair<std::string, uint64_t>> next;
    next.reserve(display.size());
    for (const auto& row : display)
      next.emplace_back(row.tab, row.token);
    pinned_returns_ = std::move(next);
    pinned_return_context_ = context;
    request_pinned_return_ = request;
    can_invoke_pinned_return_ = std::move(can_invoke);
    for (size_t index = 0; index < last_.size(); ++index) {
      if (IsReturnPin(last_[index]))
        Refresh(last_[index], controls_[index]);
    }
  }

  void BindOrdinaryTabReorder(OrdinaryTabReorderCallbacks callbacks,
                              std::function<bool()> can_move,
                              std::function<Windows::UI::Color()> surface) {
    reorder_ = callbacks;
    can_reorder_ = std::move(can_move);
    drag_surface_ = std::move(surface);
    drag_overlay_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        drag_overlay_, Automation::Peers::AccessibilityView::Raw);
    Automation::AutomationProperties::SetAccessibilityView(
        preview_, Automation::Peers::AccessibilityView::Raw);
    drag_overlay_.Clip(drag_clip_);
    drag_overlay_.Children().Append(insertion_);
    drag_overlay_.Children().Append(preview_);
    insertion_.Background(style_.primary());
    insertion_.Height(2);
    preview_.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    preview_.BorderThickness({1, 1, 1, 1});
    preview_.BorderBrush(style_.secondary());
    preview_.Padding({10, 0, 10, 0});
    drag_overlay_.Visibility(Visibility::Collapsed);
    viewport_.Children().Append(drag_overlay_);
    viewport_.SizeChanged([this](auto&&, const SizeChangedEventArgs& args) {
      const auto size = args.NewSize();
      drag_clip_.Rect({0, 0, size.Width, size.Height});
      CancelDrag();
    });
    viewport_.ActualThemeChanged([this](auto&&, auto&&) { CancelDrag(); });
    scroll_.ViewChanged([this](auto&&, auto&&) { CancelDrag(); });
    using namespace Input;
    viewport_.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(PointerEventHandler(
            [this](auto&&, const auto& args) { TrackDrag(args); })),
        true);
    viewport_.AddHandler(
        UIElement::PointerReleasedEvent(),
        box_value(PointerEventHandler(
            [this](auto&&, const auto& args) { ReleaseDrag(args); })),
        true);
    viewport_.AddHandler(
        UIElement::PointerCanceledEvent(),
        box_value(PointerEventHandler([this](auto&&, const auto& args) {
          if (drag_ && drag_->pointer == args.Pointer().PointerId()) {
            CancelDrag();
            EndDrag();
          }
        })),
        true);
    viewport_.AddHandler(
        UIElement::PointerCaptureLostEvent(),
        box_value(PointerEventHandler([this](auto&&, const auto& args) {
          if (!drag_ || drag_->pointer != args.Pointer().PointerId())
            return;
          // Button can release its own capture during the routed release event.
          viewport_.DispatcherQueue().TryEnqueue(
              [this, serial = drag_->serial,
               lifetime = std::weak_ptr<int>(lifetime_)] {
                if (!lifetime.expired() && drag_ && drag_->serial == serial) {
                  CancelDrag();
                  EndDrag();
                }
              });
        })),
        true);
  }

  bool CancelDrag() {
    if (!drag_ || drag_->canceled)
      return false;
    drag_->canceled = true;
    HideDrag();
    return drag_->started;
  }

  bool active() const { return active_; }
  bool pinned() const { return !!pinned_action_; }

  void BindPinnedSpaceEditor(std::function<bool(const std::string&)> can_edit) {
    can_edit_pinned_space_ = std::move(can_edit);
    UpdatePinnedSpaceEditorMenu();
  }
  void SetLeft(bool left) {
    if (left_ != left) {
      left_ = left;
      CancelDrag();
      CancelInlineTabRename();
    }
    Grid::SetColumn(create_, left ? 2 : 0);
    if (downloads_)
      Grid::SetColumn(downloads_, left ? 0 : 2);
  }

  void ShowStatus(const wchar_t* message) {
    if (status_.Text() == message)
      return;
    CancelDrag();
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

  void Update(std::span<const SidebarRowDisplay> display,
              std::span<const PinnedSidebarTarget> targets = {},
              PinnedAction pinned_action = {},
              HWND pinned_owner = nullptr) {
    const bool mode_changed = pinned() != !!pinned_action;
    pinned_action_ = std::move(pinned_action);
    if (mode_changed && !pinned()) {
      content_.Children().SetAt(1, heading_);
      pinned_heading_ = nullptr;
      pinned_heading_id_.clear();
    }
    active_ = !display.empty();
    viewport_.Visibility(active_ ? Visibility::Visible : Visibility::Collapsed);
    footer_.Visibility(active_ ? Visibility::Visible : Visibility::Collapsed);
    const auto ticket = [targets](std::string_view id) -> uint64_t {
      const auto target = std::ranges::find_if(
          targets, [id](const auto& row) { return id == row.id; });
      return target == targets.end() ? 0 : target->ticket;
    };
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
                                         {},
                                         ticket(row.id)});
      for (size_t index = 0; index < row.split_pane_count; ++index) {
        const auto& pane = row.split_panes[index];
        copy.panes.push_back(
            {pane.id, pane.title, pane.selected, ticket(pane.id)});
      }
    }
    if (!mode_changed && next == last_)
      return;
    CancelDrag();
    if (!std::ranges::equal(last_, next, SameReorderRows)) {
      CancelInlineTabRename();
      ++reorder_revision_;
    }
    split_command_.Visibility(pinned() || SelectedSplitTab(next).empty()
                                  ? Visibility::Collapsed
                                  : Visibility::Visible);
    if (!mode_changed && std::ranges::equal(last_, next, SameStructure)) {
      last_ = std::move(next);
      for (size_t i = 0; i < last_.size(); ++i)
        Refresh(last_[i], controls_[i]);
      return;
    }
    EndDrag();
    std::string focused_folder;
    Button focused_folder_button{nullptr};
    const auto old_space =
        std::ranges::find(last_, SidebarRowKind::kSpace, &Row::kind);
    const auto new_space =
        std::ranges::find(next, SidebarRowKind::kSpace, &Row::kind);
    if (pinned() && !mode_changed && old_space != last_.end() &&
        new_space != next.end() && old_space->id == new_space->id &&
        pinned_owner && GetForegroundWindow() == pinned_owner &&
        viewport_.XamlRoot()) {
      const auto focus =
          Input::FocusManager::GetFocusedElement(viewport_.XamlRoot());
      for (size_t i = 0; i < last_.size(); ++i) {
        if (last_[i].kind == SidebarRowKind::kFolder && controls_[i].button &&
            controls_[i].button == focus) {
          const auto row = std::ranges::find(next, last_[i].id, &Row::id);
          if (row != next.end() && row->kind == SidebarRowKind::kFolder &&
              row->title == last_[i].title) {
            focused_folder = row->id;
            focused_folder_button = controls_[i].button;
          }
          break;
        }
      }
    }
    const auto rows = rows_.Children();
    uint32_t position = 0;
    if (focused_folder_button &&
        rows.IndexOf(focused_folder_button, position)) {
      // The focused disclosure remains mounted while its siblings change.
      while (rows.Size() > position + 1)
        rows.RemoveAtEnd();
      for (uint32_t i = 0; i < position; ++i)
        rows.RemoveAt(0);
    } else {
      rows.Clear();
      focused_folder_button = nullptr;
    }
    uint32_t before_folder = 0;
    bool insert_before_folder = !!focused_folder_button;
    const auto append_row = [&](const UIElement& row) {
      if (insert_before_folder)
        rows.InsertAt(before_folder++, row);
      else
        rows.Append(row);
    };
    last_ = std::move(next);
    controls_.clear();
    controls_.resize(last_.size());
    essentials_.Children().Clear();
    essentials_.ColumnDefinitions().Clear();
    essentials_.RowDefinitions().Clear();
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
          control.button = pinned() ? PinnedHeading(row.id) : SpaceButton(row);
          if (!pinned())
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
          append_row(line);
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
          append_row(button);
          break;
        }
        case SidebarRowKind::kFolder:
          if (focused_folder_button && row.id == focused_folder) {
            control.button = focused_folder_button;
            insert_before_folder = false;
          } else {
            control.button = FolderButton(row);
            append_row(control.button);
          }
          break;
        case SidebarRowKind::kPin:
        case SidebarRowKind::kFolderTab:
        case SidebarRowKind::kRegular:
          append_row(TabRow(row, control));
          break;
        case SidebarRowKind::kSplit:
          append_row(SplitRow(row, control));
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
    uint64_t ticket;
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
    uint64_t ticket;
    bool operator==(const Row&) const = default;
  };

  struct RowControls {
    Grid root{nullptr};
    Button button{nullptr};
    Button close{nullptr};
    Button pin_return{nullptr};
    uint64_t return_ticket = 0;
    std::vector<Button> pane_buttons;
    std::vector<Button> pane_closes;
  };

  struct InlineRename {
    std::string id;
    uint64_t token;
    Grid root;
    Button button;
    Button close;
    TextBox input;
    bool composing = false;
    bool finishing = false;
  };

  static constexpr wchar_t kInlineRenameSaveError[] =
      L"Could not rename this tab. Press Enter to retry.";

  struct Drag {
    std::string id;
    uint32_t pointer;
    Windows::Foundation::Point origin;
    Windows::Foundation::Rect bounds;
    uint64_t generation, serial;
    bool started = false;
    bool canceled = false;
    size_t first_shifted_row = 0;
    std::vector<Windows::Foundation::Rect> targets;
  };

  struct MoveIntent {
    std::string space, tab, profile, anchor, anchor_profile;
    uint64_t generation, revision;
    bool after;
  };

  struct MoveMenu {
    std::optional<MoveIntent> up, down, chosen;
  };

  static bool Ordinary(const Row& row) {
    return row.kind == SidebarRowKind::kRegular && !row.pinned &&
           row.split_id.empty() && !row.profile_id.empty();
  }

  static bool CanRenameInline(const Row& row) {
    return row.kind == SidebarRowKind::kRegular ||
           row.kind == SidebarRowKind::kPin ||
           row.kind == SidebarRowKind::kFolderTab;
  }

  bool Renaming(std::string_view id) const {
    return inline_rename_ && inline_rename_->id == id;
  }

  void BeginInlineRename(const std::string& id, const Button& button) {
    if (!can_inline_rename_() || name_dialog_ || inline_rename_)
      return;
    const auto row = std::ranges::find(last_, id, &Row::id);
    if (row == last_.end() || !CanRenameInline(*row))
      return;
    auto& control = controls_[row - last_.begin()];
    if (control.button != button || !control.root.XamlRoot())
      return;
    const auto token = inline_rename_callbacks_.begin(
        inline_rename_callbacks_.context, id.c_str(), row->title.c_str());
    if (!token)
      return;
    CancelDrag();
    EndDrag();
    TextBox input;
    Name(input, hstring(L"Rename " + row->title));
    input.Text(row->title);
    input.FontSize(13);
    input.MinWidth(0);
    input.MinHeight(0);
    input.Margin({37, 3, 1, 3});
    input.Padding({0, 2, 3, 2});
    input.VerticalContentAlignment(VerticalAlignment::Center);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    input.Loaded([this, lifetime, token](auto&&, auto&&) {
      if (!lifetime.expired() && inline_rename_ &&
          inline_rename_->token == token) {
        if (!can_inline_rename_() ||
            !inline_rename_->input.Focus(FocusState::Programmatic)) {
          FinishInlineRename(token, false, false);
        }
      }
    });
    input.TextCompositionStarted([this, lifetime, token](auto&&, auto&&) {
      if (!lifetime.expired() && inline_rename_ &&
          inline_rename_->token == token)
        inline_rename_->composing = true;
    });
    input.TextCompositionEnded([this, lifetime, token](auto&&, auto&&) {
      if (!lifetime.expired() && inline_rename_ &&
          inline_rename_->token == token)
        inline_rename_->composing = false;
    });
    input.PreviewKeyDown([this, lifetime, token](auto&&, const auto& args) {
      if (lifetime.expired() || !inline_rename_ ||
          inline_rename_->token != token || inline_rename_->composing) {
        return;
      }
      using Windows::System::VirtualKey;
      if (args.Key() == VirtualKey::Enter || args.Key() == VirtualKey::Escape) {
        args.Handled(true);
        FinishInlineRename(token, args.Key() == VirtualKey::Enter, true);
      }
    });
    input.LostFocus([this, lifetime, token](auto&&, auto&&) {
      if (lifetime.expired() || !inline_rename_ ||
          inline_rename_->token != token || inline_rename_->finishing) {
        return;
      }
      // The queued turn sees the destination after native focus settles.
      viewport_.DispatcherQueue().TryEnqueue([this, lifetime, token] {
        if (!lifetime.expired() && inline_rename_ &&
            inline_rename_->token == token &&
            inline_rename_->input.FocusState() == FocusState::Unfocused) {
          FinishInlineRename(token, !inline_rename_->composing, false);
        }
      });
    });
    inline_rename_.emplace(
        InlineRename{id, token, control.root, button, control.close, input});
    Automation::AutomationProperties::SetAccessibilityView(
        button, Automation::Peers::AccessibilityView::Raw);
    button.IsTabStop(false);
    button.IsHitTestVisible(false);
    control.close.Visibility(Visibility::Collapsed);
    Refresh(*row, control);
    control.root.Children().Append(input);
  }

  void FinishInlineRename(uint64_t token, bool commit, bool restore_focus) {
    if (!inline_rename_ || inline_rename_->token != token ||
        inline_rename_->finishing) {
      return;
    }
    inline_rename_->finishing = true;
    const auto draft = inline_rename_->input.Text();
    const auto result = inline_rename_callbacks_.finish(
        inline_rename_callbacks_.context, token,
        commit && can_inline_rename_() ? draft.c_str() : nullptr);
    if (result == InlineTabRenameResult::kRetry) {
      inline_rename_->finishing = false;
      ShowStatus(kInlineRenameSaveError);
      return;
    }
    const auto edit = std::exchange(inline_rename_, std::nullopt).value();
    uint32_t index;
    if (edit.root.Children().IndexOf(edit.input, index))
      edit.root.Children().RemoveAt(index);
    Automation::AutomationProperties::SetAccessibilityView(
        edit.button, Automation::Peers::AccessibilityView::Content);
    edit.button.IsTabStop(true);
    edit.button.IsHitTestVisible(true);
    edit.close.Opacity(0);
    edit.close.Visibility(Visibility::Visible);
    if (status_.Text() == kInlineRenameSaveError)
      ShowStatus(L"");
    const auto row = std::ranges::find(last_, edit.id, &Row::id);
    if (row != last_.end()) {
      auto& control = controls_[row - last_.begin()];
      if (control.button == edit.button) {
        Refresh(*row, control);
        if (restore_focus && result != InlineTabRenameResult::kStale &&
            can_inline_rename_()) {
          edit.button.Focus(FocusState::Programmatic);
        }
      }
    }
  }

  static bool SameReorderRows(const Row& left, const Row& right) {
    return SameStructure(left, right) && left.profile_id == right.profile_id &&
           left.selected == right.selected;
  }

  static bool SameStructure(const Row& left, const Row& right) {
    return left.kind == right.kind && left.id == right.id &&
           left.pinned == right.pinned &&
           left.can_add_to_split == right.can_add_to_split &&
           left.split_id == right.split_id &&
           std::ranges::equal(left.panes, right.panes,
                              [](const Pane& a, const Pane& b) {
                                return a.id == b.id && a.ticket == b.ticket;
                              }) &&
           (left.ticket == right.ticket ||
            left.kind == SidebarRowKind::kSpace ||
            left.kind == SidebarRowKind::kFolder) &&
           (left.kind != SidebarRowKind::kFolder || left.title == right.title);
  }

  void StyleHeading(const Button& heading) const {
    heading.Height(28);
    heading.HorizontalAlignment(HorizontalAlignment::Stretch);
    heading.HorizontalContentAlignment(HorizontalAlignment::Left);
    heading.Margin({0, 14, 0, 0});
    heading.Foreground(style_.secondary());
  }

  Button PinnedHeading(const std::string& id) {
    if (pinned_heading_ && pinned_heading_id_ == id)
      return pinned_heading_;
    pinned_heading_id_ = id;
    pinned_heading_ = style_.MakeButton(L"Space");
    StyleHeading(pinned_heading_);
    pinned_heading_.Click([this, id](const auto& sender, auto&&) {
      InvokePinnedRow(sender.template as<Button>(), id,
                      PinnedSidebarAction::kTogglePins);
    });
    UpdatePinnedSpaceEditorMenu();
    content_.Children().SetAt(1, pinned_heading_);
    return pinned_heading_;
  }

  void UpdatePinnedSpaceEditorMenu() {
    if (!pinned_heading_)
      return;
    if (!can_edit_pinned_space_ || !edit_space_) {
      pinned_heading_.ContextFlyout(nullptr);
      return;
    }
    MenuFlyout menu;
    MenuFlyoutItem edit;
    edit.Text(L"Edit Space…");
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto id = pinned_heading_id_;
    const auto heading = make_weak(pinned_heading_);
    const auto current = [this, lifetime, id, heading] {
      const auto anchor = heading.get();
      return !lifetime.expired() && anchor && anchor == pinned_heading_ &&
             pinned_heading_id_ == id && pinned() && can_edit_pinned_space_ &&
             can_edit_pinned_space_(id);
    };
    const auto chosen = std::make_shared<bool>(false);
    menu.Opening([current, item = make_weak(edit)](auto&&, auto&&) {
      if (const auto control = item.get())
        control.IsEnabled(current());
    });
    edit.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed([this, lifetime, chosen, current, heading](auto&&, auto&&) {
      if (lifetime.expired() || !std::exchange(*chosen, false))
        return;
      viewport_.DispatcherQueue().TryEnqueue([this, current, heading] {
        if (current()) {
          if (auto anchor = heading.get())
            edit_space_(anchor);
        }
      });
    });
    menu.Items().Append(edit);
    pinned_heading_.ContextFlyout(menu);
  }

  Grid RowRoot(std::string_view id) const {
    const auto row = std::ranges::find(last_, id, &Row::id);
    return row == last_.end() ? nullptr : controls_[row - last_.begin()].root;
  }

  Windows::Foundation::Rect RowBounds(const Grid& row) const {
    return row.TransformToVisual(viewport_).TransformBounds(
        {0, 0, static_cast<float>(row.ActualWidth()),
         static_cast<float>(row.ActualHeight())});
  }

  void LiftRow(size_t source) {
    auto& drag = *drag_;
    drag.targets.resize(last_.size());
    drag.first_shifted_row = source + 1;
    float pitch = 0;
    for (size_t i = 0; i < last_.size(); ++i) {
      if (i == source || !controls_[i].root)
        continue;
      auto frame = RowBounds(controls_[i].root);
      if (i > source) {
        if (pitch == 0)
          pitch = frame.Y - drag.bounds.Y;
        frame.Y -= pitch;
      }
      if (Ordinary(last_[i]))
        drag.targets[i] = frame;
    }
    controls_[source].root.Opacity(0);
    Vector3Transition transition{nullptr};
    if (Windows::UI::ViewManagement::UISettings().AnimationsEnabled()) {
      transition = Vector3Transition();
      transition.Duration(std::chrono::milliseconds(140));
    }
    for (size_t i = drag.first_shifted_row; i < controls_.size(); ++i) {
      if (const auto& row = controls_[i].root) {
        row.TranslationTransition(transition);
        row.Translation({0, -pitch, 0});
      }
    }
  }

  std::optional<MoveIntent> MakeMove(const Row& source,
                                     const Row& anchor,
                                     bool after,
                                     uint64_t generation) const {
    const auto space = std::ranges::find_if(last_, [](const auto& row) {
      return row.kind == SidebarRowKind::kSpace && row.selected;
    });
    if (space == last_.end() || !Ordinary(source) || !Ordinary(anchor) ||
        source.id == anchor.id) {
      return std::nullopt;
    }
    return MoveIntent{
        space->id,         source.id,  source.profile_id, anchor.id,
        anchor.profile_id, generation, reorder_revision_, after};
  }

  void QueueMove(MoveIntent move, bool restore_focus) {
    viewport_.DispatcherQueue().TryEnqueue([this, move = std::move(move),
                                            restore_focus,
                                            lifetime =
                                                std::weak_ptr<int>(lifetime_)] {
      if (lifetime.expired() || move.revision != reorder_revision_ ||
          !can_reorder_()) {
        return;
      }
      if (!reorder_.move(
              reorder_.context,
              {move.space.c_str(), move.tab.c_str(), move.profile.c_str(),
               move.anchor.c_str(), move.anchor_profile.c_str(),
               move.generation, move.after}) ||
          !restore_focus) {
        return;
      }
      const auto row = std::ranges::find(last_, move.tab, &Row::id);
      if (row != last_.end() && can_reorder_()) {
        viewport_.UpdateLayout();
        controls_[row - last_.begin()].button.Focus(FocusState::Programmatic);
      }
    });
  }

  void AddMoveMenu(const MenuFlyout& menu, const Row& row) {
    const auto choices = std::make_shared<MoveMenu>();
    MenuFlyoutItem up, down;
    up.Text(L"Move Up");
    down.Text(L"Move Down");
    menu.Opening([this, id = row.id, choices, up = make_weak(up),
                  down = make_weak(down),
                  lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *choices = {};
      const auto current = std::ranges::find(last_, id, &Row::id);
      if (current != last_.end() && Ordinary(*current)) {
        const auto generation = reorder_.generation(reorder_.context);
        if (current != last_.begin())
          choices->up =
              MakeMove(*current, *std::prev(current), false, generation);
        if (std::next(current) != last_.end())
          choices->down =
              MakeMove(*current, *std::next(current), true, generation);
      }
      if (const auto item = up.get())
        item.IsEnabled(choices->up.has_value());
      if (const auto item = down.get())
        item.IsEnabled(choices->down.has_value());
    });
    up.Click([choices](auto&&, auto&&) { choices->chosen = choices->up; });
    down.Click([choices](auto&&, auto&&) { choices->chosen = choices->down; });
    menu.Closed([this, choices, lifetime = std::weak_ptr<int>(lifetime_)](
                    auto&&, auto&&) {
      if (!lifetime.expired() && choices->chosen)
        QueueMove(std::move(*choices->chosen), true);
      choices->chosen.reset();
    });
    menu.Items().Append(up);
    menu.Items().Append(down);
  }

  void BeginDrag(std::string_view id,
                 const Button& button,
                 const Input::PointerRoutedEventArgs& args) {
    const auto pointer = args.Pointer();
    if (drag_ ||
        pointer.PointerDeviceType() !=
            Microsoft::UI::Input::PointerDeviceType::Mouse ||
        args.KeyModifiers() != Windows::System::VirtualKeyModifiers::None ||
        !can_reorder_()) {
      return;
    }
    const auto point = args.GetCurrentPoint(viewport_);
    if (!point.Properties().IsLeftButtonPressed())
      return;
    const auto row = RowRoot(id);
    if (!row)
      return;
    bool captured = false;
    if (const auto captures = button.PointerCaptures()) {
      for (const auto& current : captures)
        captured |= current.PointerId() == pointer.PointerId();
    }
    if (!captured && !button.CapturePointer(pointer)) {
      return;
    }
    drag_ = Drag{std::string(id),
                 pointer.PointerId(),
                 point.Position(),
                 RowBounds(row),
                 reorder_.generation(reorder_.context),
                 ++pointer_serial_};
  }

  const Row* DropRow(Windows::Foundation::Point point,
                     Windows::Foundation::Rect& bounds) const {
    if (point.X < 0 || point.Y < 0 || point.X >= viewport_.ActualWidth() ||
        point.Y >= viewport_.ActualHeight()) {
      return nullptr;
    }
    // The pointer and cue use the settled positions throughout the transition.
    for (size_t i = 0; i < drag_->targets.size(); ++i) {
      const auto& frame = drag_->targets[i];
      if (point.X >= frame.X && point.X < frame.X + frame.Width &&
          point.Y >= frame.Y - 1.5 && point.Y < frame.Y + frame.Height + 1.5) {
        bounds = frame;
        return &last_[i];
      }
    }
    return nullptr;
  }

  void TrackDrag(const Input::PointerRoutedEventArgs& args) {
    if (!drag_ || drag_->canceled ||
        drag_->pointer != args.Pointer().PointerId())
      return;
    const auto current = args.GetCurrentPoint(viewport_);
    if (!current.Properties().IsLeftButtonPressed() || !can_reorder_()) {
      CancelDrag();
      return;
    }
    const auto point = current.Position();
    const double dx = point.X - drag_->origin.X;
    const double dy = point.Y - drag_->origin.Y;
    if (!drag_->started) {
      constexpr double kDragThreshold = 5;
      if (dx * dx + dy * dy < kDragThreshold * kDragThreshold)
        return;
      const auto source = std::ranges::find(last_, drag_->id, &Row::id);
      if (source == last_.end() || !Ordinary(*source)) {
        CancelDrag();
        return;
      }
      drag_->started = true;
      LiftRow(source - last_.begin());
      preview_.Background(SolidColorBrush(drag_surface_()));
      const auto label = Label(L"\uE774", source->title, source->icon);
      Automation::AutomationProperties::SetAccessibilityView(
          label, Automation::Peers::AccessibilityView::Raw);
      for (const auto& child : label.as<Grid>().Children()) {
        Automation::AutomationProperties::SetAccessibilityView(
            child, Automation::Peers::AccessibilityView::Raw);
      }
      preview_.Child(label);
      preview_.Width(drag_->bounds.Width);
      preview_.Height(drag_->bounds.Height);
      drag_overlay_.Visibility(Visibility::Visible);
    }
    Canvas::SetLeft(preview_, drag_->bounds.X + dx);
    Canvas::SetTop(preview_, drag_->bounds.Y + dy);
    Windows::Foundation::Rect target{};
    const bool valid = DropRow(point, target) != nullptr;
    insertion_.Visibility(valid ? Visibility::Visible : Visibility::Collapsed);
    if (valid) {
      const bool after = point.Y >= target.Y + target.Height / 2;
      insertion_.Width(target.Width);
      Canvas::SetLeft(insertion_, target.X);
      Canvas::SetTop(insertion_, target.Y + (after ? target.Height : 0) - 1);
    }
    args.Handled(true);
  }

  void ReleaseDrag(const Input::PointerRoutedEventArgs& args) {
    if (!drag_ || drag_->pointer != args.Pointer().PointerId() ||
        args.GetCurrentPoint(viewport_).Properties().IsLeftButtonPressed()) {
      return;
    }
    std::optional<MoveIntent> move;
    bool restore_focus = false;
    if (drag_->started && !drag_->canceled && can_reorder_()) {
      const auto point = args.GetCurrentPoint(viewport_).Position();
      Windows::Foundation::Rect target{};
      const auto anchor = DropRow(point, target);
      const auto source = std::ranges::find(last_, drag_->id, &Row::id);
      if (anchor && source != last_.end()) {
        move =
            MakeMove(*source, *anchor, point.Y >= target.Y + target.Height / 2,
                     drag_->generation);
        restore_focus = controls_[source - last_.begin()].button.FocusState() !=
                        FocusState::Unfocused;
      }
      args.Handled(true);
    }
    EndDrag();
    if (move)
      QueueMove(std::move(*move), restore_focus);
  }

  void HideDrag() {
    if (drag_->started) {
      if (!drag_->targets.empty()) {
        for (size_t i = drag_->first_shifted_row; i < controls_.size(); ++i) {
          if (const auto& row = controls_[i].root) {
            row.TranslationTransition(nullptr);
            row.Translation({0, 0, 0});
          }
        }
        drag_->targets.clear();
      }
      if (const auto row = RowRoot(drag_->id))
        row.Opacity(1);
      drag_overlay_.Visibility(Visibility::Collapsed);
      preview_.Child(nullptr);
    }
  }

  void EndDrag() {
    if (!drag_)
      return;
    HideDrag();
    if (drag_->started || drag_->canceled) {
      suppressed_click_ = drag_->id;
      viewport_.DispatcherQueue().TryEnqueue(
          [this, lifetime = std::weak_ptr<int>(lifetime_)] {
            if (!lifetime.expired())
              suppressed_click_.clear();
          });
    }
    drag_.reset();
  }

  static bool IsReturnPin(const Row& row) {
    return row.kind == SidebarRowKind::kPin ||
           row.kind == SidebarRowKind::kFolderTab;
  }

  void Refresh(const Row& row, RowControls& control) {
    if (row.kind == SidebarRowKind::kSplit) {
      for (size_t index = 0; index < row.panes.size(); ++index) {
        const auto& pane = row.panes[index];
        const auto& button = control.pane_buttons[index];
        auto text = L"Split pane " + pane.title;
        if (pinned()) {
          text += L", pane " + std::to_wstring(index + 1) + L" of " +
                  std::to_wstring(row.panes.size());
          button.IsEnabled(pane.ticket != 0);
          const auto& close = control.pane_closes[index];
          close.IsEnabled(pane.ticket != 0);
          Name(close, hstring(L"Close " + text));
        }
        const auto label = hstring(text);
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
    if (pinned()) {
      button.IsEnabled(row.ticket != 0);
      if (control.close)
        control.close.IsEnabled(row.ticket != 0);
    }
    switch (row.kind) {
      case SidebarRowKind::kSpace:
        Name(button, hstring(L"Space " + row.title));
        button.Content(SpaceIcon(row.icon, style_.secondary(), 13));
        button.Background(row.selected ? style_.result() : style_.clear());
        if (row.selected) {
          const auto& heading = pinned() ? pinned_heading_ : heading_;
          heading.Content(Label(
              L"", row.title, row.icon, true,
              pinned() ? (row.collapsed ? L"\uE76C" : L"\uE70D") : nullptr));
          Name(heading, hstring(row.title));
          Automation::AutomationProperties::SetHelpText(
              heading,
              row.collapsed ? L"Show pinned tabs" : L"Hide pinned tabs");
          if (pinned()) {
            Automation::AutomationProperties::SetItemStatus(
                heading, row.collapsed ? L"Collapsed" : L"Expanded");
            return;
          }
        }
        break;
      case SidebarRowKind::kFolder:
        button.Content(Label(
            row.collapsed ? L"\uE8B7" : L"\uE838", row.title, row.icon, true,
            pinned() ? (row.collapsed ? L"\uE76C" : L"\uE70D") : nullptr));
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
        const auto return_ticket = IsReturnPin(row) && !Renaming(row.id)
                                       ? PinnedReturnToken(row.id)
                                       : 0;
        if (pinned() && IsReturnPin(row))
          UpdatePinnedReturnControl(row.id, control, return_ticket);
        const bool pin_return = control.pin_return && return_ticket;
        button.Content(Label(L"\uE774", Renaming(row.id) ? L"" : row.title,
                             row.icon, !pin_return));
        if (!pinned() && control.pin_return) {
          control.pin_return.Visibility(pin_return ? Visibility::Visible
                                                   : Visibility::Collapsed);
        }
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
                         const std::wstring& custom = L"",
                         bool show_icon = true,
                         const wchar_t* disclosure = nullptr) const {
    Grid label;
    ColumnDefinition icon_column;
    icon_column.Width({27, GridUnitType::Pixel});
    label.ColumnDefinitions().Append(icon_column);
    label.ColumnDefinitions().Append(ColumnDefinition());
    if (show_icon) {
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
    }
    TextBlock text;
    text.Text(title);
    text.FontSize(13);
    text.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(text, 1);
    label.Children().Append(text);
    if (disclosure) {
      ColumnDefinition trailing;
      trailing.Width({24, GridUnitType::Pixel});
      label.ColumnDefinitions().Append(trailing);
      auto indicator = Glyph(disclosure, 10);
      indicator.Foreground(style_.secondary());
      indicator.HorizontalAlignment(HorizontalAlignment::Center);
      Grid::SetColumn(indicator, 2);
      label.Children().Append(indicator);
    }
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
    button.Click(
        [this, id = row.id, pinned_row = pinned()](const auto& sender, auto&&) {
          if (pinned_row)
            InvokePinnedRow(sender.template as<Button>(), id,
                            PinnedSidebarAction::kToggleFolder);
          else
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
    if (pinned()) {
      button.Click([this, id = row.id](const auto& sender, auto&&) {
        InvokePinnedRow(sender.template as<Button>(), id,
                        PinnedSidebarAction::kSelect);
      });
      return button;
    }
    button.Click([this, id = row.id](auto&&, auto&&) {
      if (Renaming(id) ||
          (drag_ && drag_->id == id && (drag_->started || drag_->canceled)) ||
          suppressed_click_ == id) {
        return;
      }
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
    if (IsReturnPin(row)) {
      AddPinnedReturnItem(menu, row.id, button);
    }
    for (const auto& folder : last_) {
      if (folder.kind == SidebarRowKind::kFolder)
        append((L"Move to " + folder.title).c_str(),
               WorkspaceCommand::kMoveTabToFolder,
               std::wstring(folder.id.begin(), folder.id.end()));
    }
    MenuFlyoutItem rename;
    if (inline_rename_callbacks_.begin && CanRenameInline(row)) {
      rename.Text(L"Rename…");
      const auto chosen = std::make_shared<bool>(false);
      rename.Click([chosen](auto&&, auto&&) { *chosen = true; });
      menu.Closed([this, id = row.id, chosen, button = make_weak(button),
                   lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
        if (lifetime.expired() || !std::exchange(*chosen, false))
          return;
        viewport_.DispatcherQueue().TryEnqueue([this, id, button, lifetime] {
          if (!lifetime.expired()) {
            if (const auto row_button = button.get())
              BeginInlineRename(id, row_button);
          }
        });
      });
    } else {
      rename.Text(L"Rename Tab…");
      rename.Click([this, id = row.id](auto&&, auto&&) {
        const auto row = std::ranges::find(last_, id, &Row::id);
        if (row != last_.end())
          AskName(L"Rename Tab", WorkspaceCommand::kRenameTab, id, row->title);
      });
    }
    menu.Items().Append(rename);
    if (reorder_.move && Ordinary(row)) {
      using namespace Input;
      button.AddHandler(
          UIElement::PointerPressedEvent(),
          box_value(PointerEventHandler(
              [this, id = row.id](const auto& sender, const auto& args) {
                BeginDrag(id, sender.template as<Button>(), args);
              })),
          true);
      AddMoveMenu(menu, row);
    }
    append(L"Close Tab", WorkspaceCommand::kCloseTab);
    button.ContextFlyout(menu);
    return button;
  }

  Grid SplitRow(const Row& row, RowControls& control) {
    Grid group;
    control.root = group;
    group.Height(appearance::kTabRowHeight);
    group.ColumnSpacing(3);
    group.Background(style_.row_hover());
    group.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    Name(group, L"Split View");
    if (pinned()) {
      group.ColumnSpacing(4);
      group.Padding({4, 4, 4, 4});
    }
    for (const auto& pane : row.panes) {
      const auto index = static_cast<int>(control.pane_buttons.size());
      group.ColumnDefinitions().Append(ColumnDefinition());
      auto button = style_.MakeButton(L"Split pane");
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      if (pinned()) {
        button.Click([this, id = pane.id](const auto& sender, auto&&) {
          InvokePinnedRow(sender.template as<Button>(), id,
                          PinnedSidebarAction::kSelect);
        });
        Grid tile;
        tile.ColumnDefinitions().Append(ColumnDefinition());
        tile.ColumnDefinitions().Append(ColumnDefinition());
        tile.ColumnDefinitions().GetAt(1).Width({28, GridUnitType::Pixel});
        Grid::SetColumnSpan(button, 2);
        button.Padding({4, 0, 28, 0});
        tile.Children().Append(button);
        control.pane_closes.push_back(
            AddCloseButton(tile, pane.title, pane.id));
        Grid::SetColumn(tile, index);
        group.Children().Append(tile);
        control.pane_buttons.push_back(button);
        continue;
      }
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
    control.root = root;
    root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition trailing;
    const bool close_available =
        !pinned() || row.kind == SidebarRowKind::kRegular;
    trailing.Width({close_available ? 34.0 : 0.0, GridUnitType::Pixel});
    root.ColumnDefinitions().Append(trailing);
    root.Height(appearance::kTabRowHeight);
    if (row.kind == SidebarRowKind::kFolderTab)
      root.Margin({16, 0, 0, 0});
    auto button = TabButton(row);
    control.button = button;
    button.Padding({10, 0, close_available ? 34.0 : 10.0, 0});
    Grid::SetColumnSpan(button, 2);
    root.Children().Append(button);
    if (!pinned() && IsReturnPin(row)) {
      control.pin_return = MakePinnedReturnButton(row.id, 0);
      control.pin_return.Visibility(Visibility::Collapsed);
      root.Children().Append(control.pin_return);
    }
    if (close_available)
      control.close = AddCloseButton(root, row.title, row.id);
    return root;
  }

  Button AddCloseButton(const Grid& root,
                        const std::wstring& title,
                        const std::string& id) {
    auto close = style_.MakeButton(hstring(L"Close " + title), true);
    close.Content(Glyph(L"\uE711", 11));
    close.Width(24);
    close.Height(24);
    close.VerticalAlignment(VerticalAlignment::Center);
    close.HorizontalAlignment(HorizontalAlignment::Center);
    close.Click([this, id, pinned_row = pinned()](const auto& sender, auto&&) {
      if (pinned_row)
        InvokePinnedRow(sender.template as<Button>(), id,
                        PinnedSidebarAction::kClose);
      else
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
    return close;
  }

  void InvokePinnedRow(const Button& button,
                       std::string_view id,
                       PinnedSidebarAction action) {
    if (!pinned() || !button.IsEnabled())
      return;
    const bool close = action == PinnedSidebarAction::kClose;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.id == id && button == (close ? control.close : control.button)) {
        pinned_action_(action, row.ticket);
        return;
      }
      for (size_t pane = 0; pane < row.panes.size(); ++pane) {
        if (row.panes[pane].id == id &&
            button == (close ? control.pane_closes[pane]
                             : control.pane_buttons[pane])) {
          pinned_action_(action, row.panes[pane].ticket);
          return;
        }
      }
    }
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
  PinnedAction pinned_action_;
  OpenNewTab new_tab_;
  std::function<void()> open_settings_;
  std::function<void()> open_archive_;
  std::function<bool(const char*)> can_show_tab_in_window_;

  bool IsCurrentPinnedReturnControl(std::string_view id,
                                    const Button& button,
                                    bool leading) const {
    if (!pinned() || !button || !button.IsEnabled() ||
        button.Visibility() != Visibility::Visible) {
      return false;
    }
    const auto row = std::ranges::find(last_, id, &Row::id);
    if (row == last_.end())
      return false;
    const auto& control = controls_[row - last_.begin()];
    return control.pin_return &&
           button == (leading ? control.pin_return : control.button);
  }

  Button MakePinnedReturnButton(const std::string& id, uint64_t return_ticket) {
    auto button = style_.MakeButton(L"Back to pinned URL", true);
    button.Content(Glyph(L"\uE72B", 15));
    button.Width(30);
    button.Height(30);
    button.Margin({3, 0, 0, 0});
    button.HorizontalAlignment(HorizontalAlignment::Left);
    button.VerticalAlignment(VerticalAlignment::Center);
    Name(button, L"Back to pinned URL");
    ToolTipService::SetToolTip(button,
                               box_value(hstring(L"Back to pinned URL")));
    if (return_ticket) {
      button.Click([this, id, return_ticket](const auto& sender, auto&&) {
        if (IsCurrentPinnedReturnControl(id, sender.template as<Button>(),
                                         true)) {
          InvokePinnedReturn(id, return_ticket);
        }
      });
    } else {
      button.Click([this, id](auto&&, auto&&) {
        InvokePinnedReturn(id, PinnedReturnToken(id));
      });
    }
    return button;
  }

  void UpdatePinnedReturnControl(const std::string& id,
                                 RowControls& control,
                                 uint64_t return_ticket) {
    if (control.return_ticket == return_ticket)
      return;
    control.return_ticket = return_ticket;
    const auto& button = control.button;
    const auto children = control.root.Children();
    if (control.pin_return) {
      if (control.pin_return.FocusState() != FocusState::Unfocused &&
          can_invoke_pinned_return_ && can_invoke_pinned_return_()) {
        button.Focus(FocusState::Programmatic);
      }
      uint32_t index = 0;
      if (children.IndexOf(control.pin_return, index))
        children.RemoveAt(index);
      control.pin_return = nullptr;
    }
    if (return_ticket) {
      control.pin_return = MakePinnedReturnButton(id, return_ticket);
      children.Append(control.pin_return);
      if (!button.ContextFlyout()) {
        MenuFlyout menu;
        AddPinnedReturnItem(menu, id, button);
        button.ContextFlyout(menu);
      }
    } else {
      button.ContextFlyout(nullptr);
    }
  }

  void AddPinnedReturnItem(const MenuFlyout& menu,
                           const std::string& id,
                           const Button& button) {
    MenuFlyoutItem pin_return;
    pin_return.Text(L"Return to Pinned URL");
    const auto token = std::make_shared<uint64_t>(0);
    const auto chosen = std::make_shared<bool>(false);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto current = [this, id, button = make_weak(button),
                          rich_row = pinned()] {
      return !rich_row || IsCurrentPinnedReturnControl(id, button.get(), false);
    };
    menu.Opening([this, id, item = make_weak(pin_return), token, chosen,
                  lifetime, current](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *chosen = false;
      *token = current() && !Renaming(id) ? PinnedReturnToken(id) : 0;
      if (const auto entry = item.get()) {
        entry.Visibility(*token ? Visibility::Visible : Visibility::Collapsed);
      }
    });
    pin_return.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed([this, id, token, chosen, lifetime, current](auto&&, auto&&) {
      if (lifetime.expired() || !std::exchange(*chosen, false))
        return;
      viewport_.DispatcherQueue().TryEnqueue(
          [this, id, expected = *token, lifetime, current] {
            if (!lifetime.expired() && current())
              InvokePinnedReturn(id, expected);
          });
    });
    menu.Items().Append(pin_return);
  }

  uint64_t PinnedReturnToken(std::string_view id) const {
    const auto row = std::ranges::find_if(
        pinned_returns_, [&](const auto& row) { return row.first == id; });
    return row != pinned_returns_.end() ? row->second : 0;
  }

  void InvokePinnedReturn(const std::string& id, uint64_t token) {
    if (token && token == PinnedReturnToken(id) && !inline_rename_ && !drag_ &&
        request_pinned_return_ && can_invoke_pinned_return_()) {
      request_pinned_return_(pinned_return_context_, id.c_str(), token);
    }
  }

  std::vector<std::pair<std::string, uint64_t>> pinned_returns_;
  void* pinned_return_context_ = nullptr;
  RequestPinnedReturn request_pinned_return_ = nullptr;
  std::function<bool()> can_invoke_pinned_return_;
  InlineTabRenameCallbacks inline_rename_callbacks_{};
  std::function<bool()> can_inline_rename_;
  std::optional<InlineRename> inline_rename_;
  OrdinaryTabReorderCallbacks reorder_{};
  std::function<bool()> can_reorder_;
  std::function<Windows::UI::Color()> drag_surface_;
  std::optional<Drag> drag_;
  std::string suppressed_click_;
  uint64_t reorder_revision_ = 0;
  uint64_t pointer_serial_ = 0;
  MenuFlyoutItem settings_;
  MenuFlyoutItem private_;
  std::function<void()> open_private_;
  bool private_after_menu_ = false;
  MenuFlyoutItem archive_;
  bool archive_after_menu_ = false;
  ModalVisibility modal_visibility_;
  OpenSpaceEditor edit_space_;
  std::function<bool(const std::string&)> can_edit_pinned_space_;
  ScrollViewer scroll_;
  Grid viewport_;
  Canvas drag_overlay_;
  Media::RectangleGeometry drag_clip_;
  Border insertion_, preview_;
  StackPanel content_, rows_, space_list_;
  Grid essentials_, footer_;
  Button create_{nullptr}, downloads_{nullptr};
  MenuFlyoutItem split_command_;
  std::string pending_split_tab_;
  TextBlock status_;
  Button heading_ = style_.MakeButton(L"Space");
  Button pinned_heading_{nullptr};
  std::string pinned_heading_id_;
  std::vector<Row> last_;
  std::vector<RowControls> controls_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  ContentDialog name_dialog_{nullptr};
  bool edit_after_menu_ = false;
  bool active_ = false;
  bool left_ = true;
};

}  // namespace aven::winui

#endif
