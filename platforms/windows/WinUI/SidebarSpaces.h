#ifndef AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_
#define AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <functional>
#include <iterator>
#include <map>
#include <memory>
#include <set>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Microsoft.UI.Xaml.Shapes.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.UI.ViewManagement.h>

#include "AvenPrompt.h"
#include "../chromium/inline_tab_rename_bridge.h"
#include "../chromium/ordinary_tab_reorder_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "../chromium/spaces_manager_bridge.h"
#include "../chromium/ui_bridge.h"
#include "../chromium/tab_window_drag_bridge.h"
#include "SpaceEditor.h"
#include "SplitBoard.h"
#include "SidebarIcons.h"
#include "TabMiddleClick.h"
#include "SidebarScroll.h"
#include "SpaceSwipe.h"
#include "FolderPreview.h"
#include "EssentialPreview.h"
#include "TitleBar.h"

namespace aven::winui {

class SidebarSpaces {
 public:
  void SetDeveloperMode(bool enabled) {
    if (developer_mode_ == enabled)
      return;
    developer_mode_ = enabled;
    RefreshDeveloperStripe(true);
  }

  void SetNewTabShortcut(const hstring& label) {
    new_tab_shortcut_ = label;
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      if (last_[i].kind == SidebarRowKind::kNewTab && controls_[i].drop_target)
        SetButtonShortcutHint(controls_[i].drop_target.as<Button>(), L"New Tab",
                              label);
    }
  }

  void BindIntegrations(integrations::Query query) {
    integration_query_ = std::move(query);
  }

  using Send =
      std::function<void(WorkspaceCommand, const char*, const wchar_t*)>;
  using OpenNewTab = std::function<void()>;
  using ModalVisibility = std::function<void(bool)>;
  using OpenSpaceEditor = std::function<void(const Button&)>;
  using SpaceSettings = std::function<
      MenuFlyout(const Button&, const std::string&, std::function<bool()>)>;
  using BatchCommand = std::function<bool(const SpacesManagerRequest&)>;
  using PinnedAction = std::function<void(PinnedSidebarAction, uint64_t)>;
  using DragOverlay =
      std::function<bool(const FrameworkElement&,
                         const FrameworkElement&,
                         Windows::Foundation::Point,
                         const FrameworkElement&,
                         std::optional<Windows::Foundation::Rect>,
                         const Button&,
                         uint32_t,
                         uint64_t)>;
  using DuplicateTab = std::function<
      bool(const std::string&, uint64_t, PinnedDuplicateTabAction)>;
  using ManagerMenu =
      std::function<MenuFlyout(const std::string&, const Button&)>;

  // A manager column presents an explicitly addressed Space. It never changes
  // the browser's selected Space to render or edit an inactive column.
  void SetManagerScope(
      std::string space,
      const ScrollViewer& clip,
      ManagerMenu menu,
      std::function<bool(std::string_view)> blocked = {},
      std::function<bool(const std::string&, uint64_t, const wchar_t*)> rename =
          {},
      std::function<void(PinnedSidebarAction, std::string_view, uint64_t)>
          action = {}) {
    manager_space_ = std::move(space);
    manager_clip_ = make_weak(clip);
    manager_menu_ = std::move(menu);
    manager_blocked_ = std::move(blocked);
    manager_rename_ = std::move(rename);
    manager_action_ = std::move(action);
    if (manager_rename_) {
      inline_rename_callbacks_ = {
          this,
          [](void* context, const char* id, const wchar_t*) {
            const auto& owner = *static_cast<SidebarSpaces*>(context);
            const auto row = std::ranges::find(owner.last_, id, &Row::id);
            return row == owner.last_.end() ? uint64_t{0} : row->ticket;
          },
          [](void* context, uint64_t token, const wchar_t* text) {
            auto& owner = *static_cast<SidebarSpaces*>(context);
            if (!text)
              return InlineTabRenameResult::kDone;
            if (!owner.inline_rename_ || owner.inline_rename_->token != token)
              return InlineTabRenameResult::kStale;
            const auto id = owner.inline_rename_->id;
            return owner.manager_rename_(id, token, text)
                       ? InlineTabRenameResult::kDone
                       : InlineTabRenameResult::kRetry;
          }};
      can_inline_rename_ = [this] { return active_ && !drag_; };
      validate_pinned_rename_ = [](void* context, uint64_t token, uint64_t ticket) {
        const auto& owner = *static_cast<SidebarSpaces*>(context);
        return token == ticket && std::ranges::any_of(owner.last_,
            [ticket](const Row& row) { return row.ticket == ticket; });
      };
    }
    if (!manager_space_.empty())
      drag_surface_ = [this] { return style_.address().Color(); };
    const bool manager = !manager_space_.empty();
    heading_row_.Visibility(manager ? Visibility::Collapsed
                                    : Visibility::Visible);
    list_viewport_.Margin({0, manager ? 8.0 : 0.0, 0, 0});
    list_content_.Padding({0, 0, 0, manager ? 30.0 : 0.0});
    footer_.Visibility(manager ? Visibility::Collapsed
                               : active_ ? Visibility::Visible
                                         : Visibility::Collapsed);
    QueueScrollRefresh();
  }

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
        legacy_edit_space_(legacy_edit_space),
        downloads_(std::move(downloads)) {
    folder_preview_ = std::make_unique<FolderPreview>(
        style_, [this](std::string_view id) { return FolderSource(id); },
        [this](const wchar_t* message) { ShowStatus(message); },
        [this] {
          if (folder_preview_) {
            if (branch_drag_ &&
                branch_drag_->session != folder_preview_->BranchSession())
              ClearBranchDrag();
            RefreshFolderBrushes();
            RefreshClearAvailability();
            QueueScrollRefresh();
          }
        });
    folder_preview_->first_child = [this](const std::string& parent) {
      const auto child = std::ranges::find(last_, parent, &Row::parent);
      return child != last_.end() && child->kind == SidebarRowKind::kFolder
                 ? child->id
                 : std::string();
    };
    folder_preview_->rename_child = [this](const std::string& id) {
      // Creation inserts the new child first. Recheck the exact published
      // identity and ticket after the native save and XAML layout unwind.
      const auto child = FolderSource(id);
      if (!child)
        return;
      viewport_.DispatcherQueue().TryEnqueue(
          [this, life = std::weak_ptr<int>(lifetime_), id,
           ticket = child->ticket, space = SelectedSpaceID()] {
            if (life.expired() || drag_ || inline_rename_ ||
                space != SelectedSpaceID() || folder_preview_->active())
              return;
            const auto source = FolderSource(id);
            if (source && source->ticket == ticket)
              folder_preview_->RenameCreated(*source);
          });
    };
    folder_preview_->SetTargets(
        [this](const std::string& id, Windows::Foundation::Point point) {
          return PreviewMemberTarget(id, point);
        },
        [this](const auto& target) { ShowMemberCue(target); });
    group_template_ = Markup::XamlReader::Load(
                          LR"(
<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                 xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
                 TargetType="GroupItem">
  <Border HorizontalAlignment="Stretch" VerticalAlignment="Stretch"
      Background="{TemplateBinding Background}"
      BorderBrush="{TemplateBinding BorderBrush}"
      BorderThickness="{TemplateBinding BorderThickness}"
      CornerRadius="{TemplateBinding CornerRadius}"
      Padding="{TemplateBinding Padding}">
    <ContentControl x:Name="HeaderContent"
        HorizontalAlignment="Stretch" VerticalAlignment="Stretch"
        Content="{TemplateBinding Content}"
        ContentTemplate="{TemplateBinding ContentTemplate}"
        HorizontalContentAlignment="{TemplateBinding HorizontalContentAlignment}"
        VerticalContentAlignment="{TemplateBinding VerticalContentAlignment}"
        IsTabStop="False"/>
  </Border>
</ControlTemplate>)")
                          .as<ControlTemplate>();
    Root().Visibility(Visibility::Collapsed);
    Footer().Visibility(Visibility::Collapsed);
    scroll_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    Name(scroll_, L"Space tabs");
    for (int index = 0; index < 3; ++index) {
      RowDefinition row;
      row.Height(index < 2 ? GridLength{1, GridUnitType::Auto}
                           : GridLength{1, GridUnitType::Star});
      content_.RowDefinitions().Append(row);
    }
    viewport_.Children().Append(content_);
    Grid::SetRow(list_viewport_, 2);
    content_.Children().Append(list_viewport_);
    list_viewport_.Children().Append(scroll_);
    list_content_.Spacing(8);
    list_content_.Margin({8, 0, 8, 0});
    scroll_.Content(list_content_);
    outgoing_space_.IsHitTestVisible(false);
    outgoing_space_.RenderTransform(outgoing_offset_);
    outgoing_space_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetAccessibilityView(
        outgoing_space_, Automation::Peers::AccessibilityView::Raw);
    viewport_.Children().Append(outgoing_space_);
    pins_end_layer_.IsHitTestVisible(false);
    pins_end_layer_.Clip(pins_end_clip_);
    viewport_.Children().Append(pins_end_layer_);
    for (const auto& edge : {scroll_above_, scroll_below_}) {
      edge.Height(0.5);
      edge.Margin({8, 0, 8, 0});
      edge.Background(style_.divider());
      edge.IsHitTestVisible(false);
      edge.Visibility(Visibility::Collapsed);
      Automation::AutomationProperties::SetAccessibilityView(
          edge, Automation::Peers::AccessibilityView::Raw);
      list_viewport_.Children().Append(edge);
    }
    scroll_above_.VerticalAlignment(VerticalAlignment::Top);
    scroll_below_.VerticalAlignment(VerticalAlignment::Bottom);
    reveal_ = style_.MakeButton(L"Scroll to Selected Tab", true);
    reveal_.Width(26);
    reveal_.Height(26);
    reveal_.TabIndex(0);
    reveal_.Margin({0, 2, 0, 2});
    reveal_.HorizontalAlignment(HorizontalAlignment::Center);
    reveal_.Visibility(Visibility::Collapsed);
    reveal_.Click(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            RevealSelectedTab();
        });
    reveal_.LostFocus(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired() && reveal_scroll_)
            reveal_scroll_->focus_site = nullptr;
        });
    reveal_surface_.Width(26);
    reveal_surface_.Height(26);
    reveal_surface_.Margin({0, 2, 0, 2});
    reveal_surface_.HorizontalAlignment(HorizontalAlignment::Center);
    reveal_surface_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    reveal_surface_.BorderBrush(style_.secondary());
    reveal_surface_.CornerRadius(
        Radius(appearance::kSidebarButtonCornerRadius));
    reveal_surface_.IsHitTestVisible(false);
    reveal_surface_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetAccessibilityView(
        reveal_surface_, Automation::Peers::AccessibilityView::Raw);
    list_viewport_.Children().Append(reveal_surface_);
    list_viewport_.Children().Append(reveal_);
    const auto refresh = [this, lifetime = std::weak_ptr<int>(lifetime_)](
                             auto&&, auto&&) {
      if (!lifetime.expired())
        QueueScrollRefresh();
    };
    viewport_.Tapped([this, life = std::weak_ptr<int>(lifetime_)](
                         auto&&, const Input::TappedRoutedEventArgs& args) {
      if (life.expired() || batch_ids_.empty() || drag_ || args.Handled())
        return;
      auto node = args.OriginalSource().try_as<DependencyObject>();
      while (node && node != viewport_) {
        if (node.try_as<Controls::Primitives::ButtonBase>() ||
            node.try_as<TextBox>() ||
            node.try_as<Controls::Primitives::ScrollBar>())
          return;
        node = Media::VisualTreeHelper::GetParent(node);
      }
      if (node)
        DeselectTabs();
    });
    viewport_.LayoutUpdated(refresh);
    viewport_.LayoutUpdated([this, life = std::weak_ptr<int>(lifetime_)](
                                auto&&, auto&&) {
      if (!life.expired() && scroll_pending_)
        RestoreScrollAfterLayout();
      if (!life.expired() && restore_row_motion_ && !space_motion_ && !swipe_) {
        restore_row_motion_ = false;
        ApplyRowMotion();
      }
    });
    viewport_.SizeChanged(refresh);
    scroll_.SizeChanged(refresh);
    const auto interrupt = Input::PointerEventHandler(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired()) {
            if (scroll_restored_)
              retired_scroll_offset_.reset();
            InterruptReveal();
          }
        });
    scroll_.PreviewKeyDown(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          // A deliberate scroll can revisit the cancelled offset, including
          // zero.
          if (!life.expired() && scroll_restored_)
            retired_scroll_offset_.reset();
        });
    viewport_.AddHandler(UIElement::PointerPressedEvent(), box_value(interrupt),
                         true);
    viewport_.AddHandler(UIElement::PointerWheelChangedEvent(),
                         box_value(interrupt), true);
    viewport_.ActualThemeChanged(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (lifetime.expired())
            return;
          scroll_above_.Background(style_.divider());
          scroll_below_.Background(style_.divider());
          QueueScrollRefresh();
        });
    scroll_.Loaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired() && scroll_pending_)
            RestoreScrollAfterLayout();
        });
    scroll_.ViewChanged(
        [this, life = std::weak_ptr<int>(lifetime_)](
            auto&&, const ScrollViewerViewChangedEventArgs& args) {
          if (life.expired())
            return;
          ScrollViewChanged(!args.IsIntermediate());
          QueueScrollRefresh();
        });
    icons_.OnDecoded([this, lifetime = std::weak_ptr<int>(lifetime_)] {
      if (lifetime.expired())
        return;
      for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i)
        if (last_[i].kind == SidebarRowKind::kEssential)
          UpdateEssentialBrushes(last_[i], controls_[i]);
    });
    essentials_.ColumnSpacing(8);
    essentials_.RowSpacing(8);
    essentials_group_.Template(group_template_);
    essentials_group_.Margin({8, 0, 8, 0});
    essentials_group_.IsTabStop(false);
    essentials_group_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    essentials_group_.VerticalContentAlignment(VerticalAlignment::Stretch);
    Name(essentials_group_, L"Essentials");
    essentials_group_.Content(essentials_);
    content_.Children().Append(essentials_group_);
    StyleHeading(heading_);
    BindSpaceHeading(heading_);
    heading_.Click([this](auto&&, auto&&) {
      send_(WorkspaceCommand::kTogglePins, "", L"");
    });
    heading_row_.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition settings_column;
    settings_column.Width({28, GridUnitType::Pixel});
    heading_row_.ColumnDefinitions().Append(settings_column);
    heading_row_.Children().Append(heading_);
    space_settings_ = style_.MakeButton(L"Space Settings", true);
    space_settings_.Content(Glyph(L"\uE712", 14));
    space_settings_.VerticalAlignment(VerticalAlignment::Bottom);
    BindSpaceContext(space_settings_);
    space_settings_.Click([this, lifetime = std::weak_ptr<int>(lifetime_)](
                              auto&&, auto&&) {
      if (lifetime.expired())
        return;
      UpdateSpaceSettingsMenu();
      if (lifetime.expired())
        return;
      const auto scope = space_settings_scope_;
      if (!CurrentSpaceSettingsScope(scope))
        return;
      const auto edit = edit_space_;
      const auto anchor = space_settings_;
      if (space_settings_menu_) {
        if (const auto menu = PrepareSpaceSettingsMenu(anchor))
          menu.ShowAt(anchor);
      } else if (edit) {
        const auto can_edit = can_edit_pinned_space_;
        const bool allowed =
            !scope->pinned || (can_edit && can_edit(scope->id));
        if (!lifetime.expired() && CurrentSpaceSettingsScope(scope) && allowed)
          edit(anchor);
      }
    });
    Grid::SetColumn(space_settings_, 1);
    heading_row_.Children().Append(space_settings_);
    heading_row_.Margin({8, 22, 8, 3});
    Grid::SetRow(heading_row_, 1);
    content_.Children().Append(heading_row_);
    status_.Foreground(style_.secondary());
    status_.FontSize(12);
    status_.TextWrapping(TextWrapping::Wrap);
    status_.Margin({10, 0, 10, 0});
    status_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    list_content_.Children().Append(status_);
    rows_.Spacing(3);
    list_content_.Children().Append(rows_);
    clear_ = style_.MakeButton(L"Clear");
    clear_.MinHeight(20);
    clear_.Padding({10, 0, 10, 0});
    clear_.Foreground(style_.secondary());
    clear_.Content(Label(L"\uE74B", L"Clear"));
    clear_.Content().as<Grid>().Children().GetAt(1).as<TextBlock>().FontSize(
        10);
    ToolTipService::SetToolTip(clear_, box_value(L"Archive Tabs"));
    clear_.HorizontalAlignment(HorizontalAlignment::Right);
    clear_.VerticalAlignment(VerticalAlignment::Center);
    clear_.Opacity(0);
    clear_.IsHitTestVisible(false);
    clear_.IsEnabled(false);
    clear_.Click(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            InvokeClear();
        });
    const auto refresh_clear = [this, lifetime = std::weak_ptr<int>(lifetime_)](
                                   auto&&, auto&&) {
      if (!lifetime.expired())
        RefreshClear(true);
    };
    clear_.GotFocus(refresh_clear);
    clear_.LostFocus(refresh_clear);
    clear_.SizeChanged(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            RefreshClear(false);
        });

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
    content_.RenderTransform(space_offset_);
    viewport_.Background(style_.clear());
    viewport_.ContextRequested(
        [this, life = std::weak_ptr<int>(lifetime_)](
            auto&&, const Input::ContextRequestedEventArgs& args) {
          if (life.expired() || !space_settings_menu_ || args.Handled())
            return;
          Windows::Foundation::Point point;
          if (!args.TryGetPosition(viewport_, point))
            return;
          // Leave row, folder, text and scrollbar commands to their owners.
          auto node = args.OriginalSource().try_as<DependencyObject>();
          while (node && node != viewport_) {
            if ((node.try_as<Control>() && node != scroll_) ||
                node.try_as<TextBlock>() || node.try_as<Controls::Image>())
              return;
            node = VisualTreeHelper::GetParent(node);
          }
          if (!node)
            return;
          if (const auto menu = PrepareSpaceSettingsMenu(space_settings_)) {
            args.Handled(true);
            menu.ShowAt(viewport_, point);
          }
        });
    viewport_.Clip(space_clip_);
    viewport_.SizeChanged([this, lifetime = std::weak_ptr<int>(lifetime_)](
                              auto&&, const SizeChangedEventArgs& args) {
      if (lifetime.expired())
        return;
      const auto size = args.NewSize();
      space_clip_.Rect({0, 0, size.Width, size.Height});
      StopSpaceMotion();
    });
    viewport_.Unloaded(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired()) {
            SaveScroll();
            PrepareScrollRestore(/*unloaded=*/true);
            CancelRevealScroll();
            if (committed_preview_)
              HideGhost();
            StopSpaceMotion();
            SettleSpaceHeading(true);
            SettleFolderIcons();
            RefreshClear(false);
          }
        });
    if (Windows::Foundation::Metadata::ApiInformation::IsEventPresent(
            L"Windows.UI.ViewManagement.UISettings",
            L"AnimationsEnabledChanged"))
      animations_changed_ = motion_settings_.AnimationsEnabledChanged(
          auto_revoke, [this, lifetime = std::weak_ptr<int>(lifetime_),
                        queue = viewport_.DispatcherQueue()](auto&&, auto&&) {
            queue.TryEnqueue([this, lifetime] {
              if (!lifetime.expired()) {
                CancelDrag();
                StopSpaceMotion();
                SettleSpaceHeading();
                SettleFolderIcons();
                RefreshClear(false);
                ApplyRowMotion();
                if (reveal_timer_ && !motion_settings_.AnimationsEnabled())
                  AdvanceReveal(1);
              }
            });
          });
    ApplyRowMotion();
    SetLeft(true);
    UpdateSpaceSettingsMenu();
  }

  ~SidebarSpaces() {
    StopScrollDeadline();
    StopDragScroll();
    CancelRevealScroll();
    space_settings_binding_.reset();
    RetireSpaceSettingsMenu();
    can_clear_ = {};
    folder_preview_.reset();
    EndDrag(false);
    StopReturningMotion();
    SettleFolderIcons();
    HideGhost();
    if (auto cancel = std::exchange(cancel_window_menu_, {}))
      cancel();
    lifetime_.reset();
    if (clear_motion_) {
      try {
        clear_motion_.Stop();
      } catch (const hresult_error&) {
      }
      clear_motion_ = nullptr;
    }
    SettleSpaceHeading(true);
    StopSpaceMotion();
    animations_changed_.revoke();
    if (name_dialog_)
      name_dialog_.Hide();
  }

  void BindClearAvailability(std::function<bool()> available) {
    can_clear_ = std::move(available);
    RefreshClearAvailability();
  }
  void RefreshClearAvailability() { RefreshClear(false); }

  // A collapsed ancestor does not unmount the WinUI ScrollViewer.
  void SetScrollPresented(bool shown) {
    if (scroll_presented_ == shown)
      return;
    SaveScroll();
    scroll_presented_ = shown;
    PrepareScrollRestore();
  }

  void SetControlsHovered(bool hovered) {
    if (sidebar_hovered_ != hovered) {
      sidebar_hovered_ = hovered;
      RefreshClear(true);
    }
  }

  void SetPrivateMode() {
    private_mode_ = true;
    heading_row_.Visibility(Visibility::Collapsed);
    footer_.Visibility(Visibility::Collapsed);
    essentials_.Visibility(Visibility::Collapsed);
    Name(scroll_, L"Private tabs");
  }

  Grid Root() const { return viewport_; }
  Grid Footer() const { return footer_; }

  void ApplyTheme(Windows::UI::Color surface) {
    reveal_surface_.Background(Brush(surface));
    folder_surface_ = surface;
    folder_preview_->ApplyTheme(surface, viewport_.ActualTheme());
    if (developer_mode_ || developer_stripe_)
      RefreshDeveloperStripe(true);
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      if (controls_[i].folder_icon)
        controls_[i].folder_icon->Palette(style_.primary(), surface);
      if (controls_[i].preview)
        controls_[i].preview->ApplyTheme(surface, viewport_.ActualTheme());
      if (last_[i].kind == SidebarRowKind::kEssential)
        UpdateEssentialBrushes(last_[i], controls_[i]);
      else if (last_[i].kind == SidebarRowKind::kFolder)
        UpdateFolderBrushes(last_[i], controls_[i]);
      else if (last_[i].kind == SidebarRowKind::kSplit && pinned())
        RefreshSplitVisual(last_[i], controls_[i]);
      else
        UpdateTabBodyBrushes(controls_[i], RowAway(last_[i]) &&
                                               !last_[i].selected &&
                                               !InBatch(last_[i].id));
    }
  }

  bool BindFolderDrop(HWND owner,
                      void* context,
                      PreparePinnedFolderDrop prepare) {
    return folder_preview_->BindDrop(owner, context, prepare);
  }
  bool BindFolder(HWND owner,
                  const PinnedFolderCallbacks& callbacks,
                  FolderPreview::Available available) {
    return folder_preview_->Bind(owner, callbacks, std::move(available));
  }
  bool FolderCanPresent(const char* folder,
                        uint64_t ticket,
                        uint64_t session) const {
    return folder && folder_preview_->CanPresent(folder, ticket, session);
  }
  bool FolderCanInvoke(uint64_t session) const {
    return folder_preview_->CanInvoke(session);
  }
  bool TabMenuOwnsPopup(const UIElement& child) const {
    const auto menu = open_tab_menu_.get();
    if (!child || !menu || !menu.IsOpen())
      return false;
    const auto contains = [&](auto&& self, const auto& items) -> bool {
      for (const auto& item : items) {
        for (DependencyObject node = item; node;
             node =
                 Microsoft::UI::Xaml::Media::VisualTreeHelper::GetParent(node))
          if (node == child)
            return true;
        const auto submenu = item.template try_as<MenuFlyoutSubItem>();
        if (submenu && self(self, submenu.Items()))
          return true;
      }
      return false;
    };
    return contains(contains, menu.Items());
  }

  bool FolderDwellPresented() const {
    return drag_ && !drag_->canceled && folder_preview_->DwellPresented();
  }
  bool EscapeMemberDrag() {
    return !private_mode_ &&
           (CancelBranchPress() || folder_preview_->EscapeMemberDrag());
  }
  bool FolderOwnsPopup(const UIElement& child) const {
    return folder_preview_->OwnsPopup(child);
  }
  bool FolderOwnsFocusedPopup(HWND foreground) const {
    return folder_preview_->OwnsFocusedPopup(foreground);
  }
  bool FolderEditing() const { return folder_preview_->editing(); }
  const FolderPreview* FolderEditor() const {
    return folder_preview_ && FolderEditing() ? folder_preview_.get() : nullptr;
  }
  bool FolderRetire(uint64_t token) { return folder_preview_->Retire(token); }
  bool FolderRefresh(uint64_t old,
                     uint64_t replacement,
                     std::span<const PinnedFolderRow> rows) {
    return folder_preview_->Refresh(old, replacement, rows);
  }
  void FolderObserveOutside(const MSG& message) {
    if (message.wParam == VK_MENU || message.wParam == VK_LMENU ||
        message.wParam == VK_RMENU) {
      if (message.message == WM_SYSKEYDOWN || message.message == WM_KEYDOWN ||
          message.message == WM_SYSKEYUP || message.message == WM_KEYUP) {
        UpdateDragAlt(message.message == WM_SYSKEYDOWN ||
                      message.message == WM_KEYDOWN);
        return;
      }
    }
    // WinUI may deliver Click after key-up. Retain only the press packet.
    if (message.message == WM_LBUTTONDOWN ||
        message.message == WM_POINTERDOWN) {
      mouse_press_time_ = message.time;
      mouse_modifiers_ = 0;
      if (message.message == WM_LBUTTONDOWN) {
        mouse_modifiers_ = message.wParam & (MK_CONTROL | MK_SHIFT);
      } else {
        POINTER_INFO info{};
        if (GetPointerInfo(GET_POINTERID_WPARAM(message.wParam), &info))
          mouse_modifiers_ = info.dwKeyStates & (MK_CONTROL | MK_SHIFT);
      }
    }
    folder_preview_->ObserveOutside(message);
  }
  bool FolderYieldsToClick() const {
    return folder_preview_ && folder_preview_->CanYieldToClick();
  }
  bool FolderComposing() const {
    return folder_preview_ && folder_preview_->composing();
  }
  bool DismissFolderPreview() {
    return folder_preview_ && folder_preview_->DismissPreview();
  }
  bool DismissEssentialPreview() {
    for (const auto& control : controls_) {
      if (auto preview = control.preview; preview && preview->DismissHover())
        return true;
    }
    return false;
  }
  bool FolderHoverCanYield() const {
    return folder_preview_->CanYieldToSwipe();
  }
  void FolderDismiss() { folder_preview_->Dismiss(); }
  void FolderResize(double width, double height, bool left) {
    folder_preview_->Resize(width, height, left);
  }
  bool FolderInputAvailable(bool interactive) const {
    if (inline_rename_)
      return false;
    if (!drag_)
      return true;
    if (interactive || drag_->canceled || drag_->finishing || !drag_->started)
      return false;
    const auto source = CurrentDragSourceControl();
    return source && HasDragPointerCapture(source, drag_->pointer);
  }

  using TabActionsMenu = std::function<void(const MenuFlyout&,
                                            const Button&,
                                            const std::string&,
                                            std::optional<size_t>)>;
  void BindTabActionsMenu(TabActionsMenu menu) {
    tab_actions_menu_ = std::move(menu);
  }

  void BindSpaceSettings(SpaceSettings menu) {
    space_settings_binding_ = std::make_shared<int>(0);
    space_settings_menu_ = std::move(menu);
    UpdateSpaceSettingsMenu();
  }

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

  void BindPinnedInlineTabRename(InlineTabRenameCallbacks callbacks,
                                 ValidatePinnedInlineTabRename validate,
                                 std::function<bool()> can_prepare,
                                 std::function<bool()> can_edit,
                                 PinnedInlineRenameText text = nullptr) {
    CancelInlineTabRename();
    inline_rename_callbacks_ = callbacks;
    validate_pinned_rename_ = validate;
    pinned_rename_text_ = text;
    can_prepare_pinned_rename_ = std::move(can_prepare);
    can_inline_rename_ = std::move(can_edit);
    if (pinned()) {
      for (size_t i = 0; i < last_.size(); ++i) {
        if (CanRenameInline(last_[i]))
          Refresh(last_[i], controls_[i]);
      }
    }
  }

  void CancelInlineTabRename() {
    if (inline_rename_)
      FinishInlineRename(inline_rename_->token, false, false);
  }

  bool InlineTabRenameActive() const { return inline_rename_.has_value(); }

  bool PinnedReturnInputAvailable() const { return !inline_rename_ && !drag_; }

  void BindPinnedDuplicateTab(DuplicateTab action) {
    duplicate_tab_ = std::move(action);
    if (pinned()) {
      for (size_t i = 0; i < last_.size(); ++i)
        Refresh(last_[i], controls_[i]);
    }
  }

  std::function<void()> PrepareSelectedDuplicate() {
    const auto target = SelectedDuplicate();
    if (!duplicate_tab_ || !target.second ||
        !duplicate_tab_(target.first, target.second,
                        PinnedDuplicateTabAction::kAvailable))
      return {};
    return [this, target, lifetime = std::weak_ptr<int>(lifetime_)] {
      if (!lifetime.expired() && target == SelectedDuplicate() &&
          duplicate_tab_)
        duplicate_tab_(target.first, target.second,
                       PinnedDuplicateTabAction::kDuplicate);
    };
  }

  void BindPinnedSidebarPin(
      std::function<uint64_t(const std::string&, uint64_t)> prepare,
      std::function<bool(uint64_t)> commit,
      std::function<bool()> can_commit) {
    prepare_pinned_pin_ = std::move(prepare);
    commit_pinned_pin_ = std::move(commit);
    can_commit_pinned_pin_ = std::move(can_commit);
    if (pinned()) {
      for (size_t i = 0; i < last_.size(); ++i) {
        if (IsPinnedPinRow(last_[i]))
          Refresh(last_[i], controls_[i]);
      }
    }
  }

  void BindPinnedSidebarPlacement(
      std::function<std::optional<
          std::vector<std::pair<std::string, std::wstring>>>(const std::string&,
                                                             uint64_t)> query,
      std::function<uint64_t(const std::string&,
                             uint64_t,
                             PinnedTabPlacement,
                             const std::string&)> prepare,
      std::function<bool(uint64_t)> commit,
      std::function<bool()> can_commit) {
    query_pinned_placement_ = std::move(query);
    prepare_pinned_placement_ = std::move(prepare);
    commit_pinned_placement_ = std::move(commit);
    can_commit_pinned_placement_ = std::move(can_commit);
    if (pinned()) {
      for (size_t i = 0; i < last_.size(); ++i) {
        controls_[i].placement_menu = !prepare_pinned_placement_;
        Refresh(last_[i], controls_[i]);
      }
    }
  }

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

  void BindDragOverlay(DragOverlay present, std::function<void()> hide) {
    CancelDrag();
    EndDrag();
    if (hide_drag_overlay_)
      hide_drag_overlay_();
    present_drag_overlay_ = std::move(present);
    hide_drag_overlay_ = std::move(hide);
  }

  void BindPinnedOrdinaryTabReorder(
      OrdinaryTabReorderCallbacks callbacks,
      std::function<bool()> can_move,
      std::function<Windows::UI::Color()> surface) {
    CancelDrag();
    EndDrag();
    ++reorder_revision_;
    pinned_reorder_ = callbacks.move != nullptr;
    // Keep the pinned insertion line visible when the preview overlaps it.
    Canvas::SetZIndex(insertion_, pinned_reorder_ ? 1 : -1);
    if (pinned_reorder_) {
      BindOrdinaryTabReorder(callbacks, std::move(can_move),
                             std::move(surface));
    } else {
      reorder_ = {};
      can_reorder_ = {};
    }
    if (pinned()) {
      for (size_t i = 0; i < last_.size(); ++i) {
        if (last_[i].kind == SidebarRowKind::kRegular)
          Refresh(last_[i], controls_[i]);
      }
    }
  }

  void BindOrdinaryTabReorder(OrdinaryTabReorderCallbacks callbacks,
                              std::function<bool()> can_move,
                              std::function<Windows::UI::Color()> surface) {
    reorder_ = callbacks;
    can_reorder_ = std::move(can_move);
    drag_surface_ = std::move(surface);
    if (reorder_events_installed_)
      return;
    reorder_events_installed_ = true;
    drag_overlay_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        drag_overlay_, Automation::Peers::AccessibilityView::Raw);
    MakeDragVisualInert(preview_);
    drag_overlay_.Clip(drag_clip_);
    drag_overlay_.Children().Append(insertion_);
    essential_slot_.StrokeThickness(1.5);
    essential_slot_.Stroke(style_.drop_dash());
    essential_slot_.StrokeDashArray().Append(3);
    essential_slot_.StrokeDashArray().Append(4);
    essential_slot_.RadiusX(12);
    essential_slot_.RadiusY(12);
    essential_slot_.Visibility(Visibility::Collapsed);
    MakeDragVisualInert(essential_slot_);
    drag_overlay_.Children().Append(essential_slot_);
    split_join_.Visibility(Visibility::Collapsed);
    split_join_.CornerRadius(Radius(11));
    split_join_.Background(style_.clear());
    MakeDragVisualInert(split_join_);
    drag_overlay_.Children().Append(split_join_);
    drag_overlay_.Children().Append(preview_);
    insertion_.Background(style_.primary());
    insertion_.Height(2);
    preview_.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    preview_.BorderThickness({0, 0, 0, 0});
    preview_.Padding({0, 0, 0, 0});
    preview_.HorizontalAlignment(HorizontalAlignment::Left);
    preview_.VerticalAlignment(VerticalAlignment::Top);
    preview_.Shadow(ThemeShadow());
    preview_.Translation({0, 0, 16});
    drag_overlay_.Visibility(Visibility::Collapsed);
    viewport_.Children().Append(drag_overlay_);
    viewport_.SizeChanged([this, lifetime = std::weak_ptr<int>(lifetime_)](
                              auto&&, const SizeChangedEventArgs& args) {
      if (lifetime.expired())
        return;
      const auto size = args.NewSize();
      drag_clip_.Rect({0, 0, size.Width, size.Height});
      CancelDrag();
    });
    viewport_.ActualThemeChanged(
        [this, lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!lifetime.expired())
            CancelDrag();
        });
    using namespace Input;
    viewport_.AddHandler(UIElement::PointerPressedEvent(),
                         box_value(PointerEventHandler(
                             [this, lifetime = std::weak_ptr<int>(lifetime_)](
                                 auto&&, const auto& args) {
                               if (lifetime.expired())
                                 return;
                               if (!drag_) {
                                 TraceSidebarPublish(
                                     410, space_motion_hit_test_ ? 1 : 0);
                                 TraceUnclaimedPress(args);
                               }
                             })),
                         true);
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
          if (!drag_ || drag_->finishing || drag_->released ||
              drag_->pointer != args.Pointer().PointerId())
            return;
          OnDragCaptureLost(args);
        })),
        true);
  }

  bool CancelDrag() {
    if (CancelBranchPress())
      return true;
    if (committed_preview_)
      HideGhost();
    if (!drag_ || drag_->canceled)
      return false;
    const bool started = drag_->started;
    const bool from_split = drag_->split_source.has_value();
    drag_->canceled = true;
    HideDrag();
    if (from_split)
      EndDrag();  // Return the delegated capture/focus immediately on Escape.
    return started;
  }

  bool DragActive() const {
    return drag_ && drag_->started && !drag_->canceled && !drag_->finishing;
  }

  void SetTabsOnly(bool value) {
    CancelDrag();
    tabs_only_ = value;
    heading_row_.Visibility(value ? Visibility::Collapsed
                                  : Visibility::Visible);
    footer_.Visibility(Visibility::Collapsed);
    essentials_group_.Visibility(value ? Visibility::Collapsed
                                       : Visibility::Visible);
  }

  void BindTabWindowDrag(
      HWND owner,
      TabWindowDragCallbacks callbacks,
      std::function<std::optional<POINT>(const UIElement&,
                                         Windows::Foundation::Point)> screen) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    if (auto cancel = std::exchange(cancel_window_menu_, {}))
      cancel();
    if (lifetime.expired())
      return;
    CancelDrag();
    if (lifetime.expired())
      return;
    window_drag_owner_ = owner;
    window_drag_callbacks_ = callbacks;
    window_drag_screen_ = std::move(screen);
    for (size_t index = 0; index < last_.size(); ++index) {
      controls_[index].pinned_menu_kind.reset();
      Refresh(last_[index], controls_[index]);
      if (lifetime.expired())
        return;
    }
  }

  bool TabWindowMenuIdle() const { return !drag_; }

  bool OwnsTabWindowDrag(uint64_t serial, HWND capture, bool released) const {
    const auto row = DragSourceRow();
    return !private_mode_ && row && row->kind == SidebarRowKind::kRegular &&
           !row->pinned && !drag_->split_source &&
           window_drag_callbacks_.preview &&
           OwnsSplitDropCapture(serial, capture, released);
  }

  bool TabWindowDragOutside() const {
    return drag_ && !drag_->canceled &&
           (window_drag_decision_.mode == TabWindowDragMode::kOutside ||
            window_drag_decision_.mode == TabWindowDragMode::kForeignWindow ||
            window_drag_decision_.mode == TabWindowDragMode::kRefused);
  }

  bool InvalidateTabWindowDrag(uint64_t serial, bool capture_lost = false) {
    if (!serial) {
      // Escape can arrive through the page even when a pin or a selection
      // owns the pointer. These gestures have no native transfer ticket.
      return !private_mode_ && DragActive() && !drag_->released &&
             !drag_->committing &&
             HasDragPointerCapture(CurrentDragSourceControl(),
                                   drag_->pointer) &&
             CancelDrag();
    }
    if (!drag_ || drag_->serial != serial || drag_->committing ||
        !window_drag_callbacks_.preview)
      return false;
    // Escape hides the preview immediately, but the button may still own
    // this press. Keep its canceled drag through the routed click/release.
    const bool captured =
        !capture_lost && !drag_->released &&
        HasDragPointerCapture(CurrentDragSourceControl(), drag_->pointer);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    CancelDrag();
    if (!captured && !lifetime.expired() && drag_ && drag_->serial == serial)
      EndDrag();
    return true;
  }

  bool SetTabWindowSnapshot(uint64_t serial,
                            const TabWindowDragSnapshot* snapshot) {
    if (!drag_ || drag_->serial != serial || drag_->released ||
        drag_->canceled || !OwnsTabWindowDrag(serial, GetCapture(), false))
      return false;
    EnsureWindowPreview();
    if (!snapshot || !snapshot->bgra) {
      window_preview_->image.ImageSource(nullptr);
      window_preview_->fallback.Visibility(Visibility::Visible);
      return true;
    }
    if (!snapshot->width || !snapshot->height || snapshot->width > 2048 ||
        snapshot->height > 2048 || snapshot->stride < snapshot->width * 4 ||
        snapshot->stride > 8192 || snapshot->bytes > 16 * 1024 * 1024 ||
        snapshot->bytes < size_t(snapshot->stride) * (snapshot->height - 1) +
                              size_t(snapshot->width) * 4)
      return false;
    Microsoft::UI::Xaml::Media::Imaging::WriteableBitmap bitmap(
        snapshot->width, snapshot->height);
    auto* pixels = bitmap.PixelBuffer().data();
    for (uint32_t row = 0; row < snapshot->height; ++row)
      std::memcpy(pixels + size_t(row) * snapshot->width * 4,
                  snapshot->bgra + size_t(row) * snapshot->stride,
                  size_t(snapshot->width) * 4);
    bitmap.Invalidate();
    window_preview_->image.ImageSource(bitmap);
    window_preview_->fallback.Visibility(Visibility::Collapsed);
    return true;
  }

  bool PickTabWindowDrop(Windows::Foundation::Point point,
                         std::string& before,
                         uint64_t& ticket,
                         Windows::Foundation::Rect& cue) const {
    if (private_mode_ || !pinned() || DragActive() || InlineTabRenameActive() ||
        viewport_.ActualWidth() <= 0 || viewport_.ActualHeight() <= 0)
      return false;
    before.clear();
    ticket = 0;
    auto empty_frame = DragListBounds(rows_);
    for (size_t index = 0; index < last_.size(); ++index) {
      if (last_[index].kind == SidebarRowKind::kNewTab &&
          controls_[index].drop_target) {
        empty_frame = DragListBounds(controls_[index].drop_target);
        break;
      }
    }
    cue = {empty_frame.X, empty_frame.Y + empty_frame.Height, empty_frame.Width,
           2};
    if (cue.Width <= 0)
      return false;
    for (size_t index = 0; index < last_.size(); ++index) {
      const auto& row = last_[index];
      // A row owned by another window has a selection ticket but no
      // reorder profile. Keep looking for a local insertion point.
      if (row.kind == SidebarRowKind::kSplit ? row.pinned
                                             : !row.ticket || !Ordinary(row))
        continue;
      const auto frame = DragListBounds(controls_[index].root);
      if (frame.Width <= 0 || frame.Height <= 0)
        continue;
      cue = {frame.X, frame.Y + frame.Height, frame.Width, 2};
      if (point.Y < frame.Y + frame.Height / 2) {
        before = row.id;
        ticket = row.ticket;
        cue.Y = frame.Y;
        break;
      }
    }
    // A partly scrolled first or last row can extend beyond the list.
    // Clamp both insertion and append cues to the actual scrolling region.
    const auto clip = DragListBounds(scroll_);
    const auto top = std::max(0.0f, clip.Y);
    const auto bottom =
        std::min(float(viewport_.ActualHeight()), clip.Y + clip.Height);
    if (bottom - top < cue.Height)
      return false;
    cue.Y = std::clamp(cue.Y, top, bottom - cue.Height);
    return true;
  }

  void BindPinnedSplit(SplitActions actions) {
    split_actions_ = std::move(actions);
    for (size_t index = 0; index < last_.size(); ++index) {
      controls_[index].pane_menu_bound = false;
      controls_[index].split_menu = !split_actions_.query;
      Refresh(last_[index], controls_[index]);
    }
  }

  bool BeginSplitGrip(const std::string& tab,
                      const SplitDragSource& info,
                      const Button& source,
                      const Input::PointerRoutedEventArgs& args,
                      uint64_t serial) {
    if (drag_ || !pinned() || !split_drop_.sidebar || !source || !serial ||
        info.key.empty() || info.profile.empty() || !info.ticket ||
        !can_reorder_ || !can_reorder_() ||
        !HasDragPointerCapture(source, args.Pointer().PointerId()))
      return false;
    for (size_t row = 0; row < last_.size(); ++row) {
      if (last_[row].kind != SidebarRowKind::kSplit)
        continue;
      for (size_t pane = 0; pane < last_[row].panes.size(); ++pane) {
        const auto& member = last_[row].panes[pane];
        if (member.id != info.key || member.ticket != info.ticket ||
            pane >= controls_[row].pane_buttons.size())
          continue;
        const auto button = controls_[row].pane_buttons[pane];
        if (!button.CapturePointer(args.Pointer()))
          return false;
        const auto point = args.GetCurrentPoint(viewport_).Position();
        drag_ = Drag{info.key, args.Pointer().PointerId(),
                     point,    {point.X - 110, point.Y - 18, 220, 37},
                     0,        serial};
        drag_->split_source = Row{SidebarRowKind::kRegular,
                                  info.key,
                                  info.profile,
                                  member.title,
                                  L"",
                                  false,
                                  false,
                                  false,
                                  false,
                                  "",
                                  {},
                                  info.ticket};
        drag_->split_tab = tab;
        if (InBatch(info.key))
          drag_->batch_epoch = batch_generation_;
        drag_->split_face = make_weak(controls_[row].pane_buttons[pane]);
        drag_->source_control = make_weak(button);
        drag_->source_kind = SidebarRowKind::kRegular;
        drag_->source_ticket = info.ticket;
        drag_->threshold_crossed = true;
        drag_->location = point;
        drag_->placements = {{PinnedTabPlacement::kPins, "", 1},
                             {PinnedTabPlacement::kEssentials, "", 1},
                             {PinnedTabPlacement::kTabs, "", 1}};
        StartDragRow(last_.size());
        return DragActive();
      }
    }
    return false;
  }

  void TrackSplitGrip(const Input::PointerRoutedEventArgs& args) {
    TrackDrag(args);
  }
  void ReleaseSplitGrip(const Input::PointerRoutedEventArgs& args) {
    ReleaseDrag(args);
  }
  void CancelSplitGrip() {
    if (drag_ && drag_->split_source) {
      CancelDrag();
      EndDrag();
    }
  }

  void BindSplitDrop(SplitDropActions actions) {
    CancelDrag();
    split_drop_ = std::move(actions);
  }

  bool OwnsSplitDropCapture(uint64_t serial,
                            HWND capture,
                            bool released) const {
    if (!drag_ || drag_->batch_epoch || drag_->serial != serial ||
        !drag_->started || drag_->canceled || drag_->released != released ||
        GetCapture() != capture)
      return false;
    const auto source = CurrentDragSourceControl();
    return source &&
           (released ? !capture || HasDragPointerCapture(source, drag_->pointer)
                     : (capture || !private_mode_) &&
                           HasDragPointerCapture(source, drag_->pointer));
  }

  void InterruptReveal() {
    if (reveal_scroll_) {
      CancelRevealScroll();
      QueueScrollRefresh();
    }
  }

  void CancelMotion() {
    InterruptReveal();
    folder_preview_->SettleMotion();
    StopReturningMotion();
    for (auto& control : controls_) {
      if (control.away_visual)
        PresentAwayHint(control.away_visual, control.away_visual->hint, false);
    }
    SettleSpaceHeading();
    SettleFolderIcons();
    RefreshClear(false);
    StopSpaceMotion();
    ApplyRowMotion();
  }

  void SetSpaceOrder(std::span<const SidebarRowDisplay> display) {
    std::vector<std::string> order, collapsed;
    if (!tabs_only_) {
      for (const auto& row : display) {
        if (row.kind != SidebarRowKind::kSpace || !row.id)
          continue;
        order.emplace_back(row.id);
        if (row.collapsed)
          collapsed.emplace_back(row.id);
      }
    }
    if (order != space_order_ || collapsed != collapsed_pins_) {
      CancelSpaceSwipe();
      space_order_ = std::move(order);
      collapsed_pins_ = std::move(collapsed);
    }
  }

  void BindSwipeTheme(std::function<void(const std::string&)> preview,
                      std::function<void(double, bool)> drawer) {
    preview_drawer_ = std::move(drawer);
    swipe_theme_ = std::move(preview);
  }

  bool Swiping() const { return swipe_.has_value(); }

  bool AcceptSwipeInput(bool across, int delta) {
    const bool accepted =
        swipe_axis_.Accept(across, delta, SpaceSwipe::Clock::now(), Swiping());
    if (swipe_axis_.blocked && swipe_ && !swipe_->dispatched)
      CancelSpaceSwipe();
    return accepted;
  }

  void RejectSwipeInput() {
    swipe_axis_.Reject(SpaceSwipe::Clock::now());
    CancelSpaceSwipe();
  }

  bool CancelSpaceSwipe() {
    if (!swipe_)
      return false;
    StopSpaceMotion();
    return true;
  }

  void CheckSwipeProtection(const std::vector<std::string>& locked) {
    if ((!snapshot_space_.empty() &&
         std::ranges::find(locked, snapshot_space_) != locked.end()) ||
        (swipe_ && (std::ranges::find(locked, swipe_->source) != locked.end() ||
                    std::ranges::find(locked, swipe_->Target(space_order_)) !=
                        locked.end()))) {
      StopSpaceMotion();
      ApplyRowMotion();
    }
  }

  // Opening the real Library would take focus before the user commits.
  // Keep the cue centered in just the part of the drawer exposed so far.
  UIElement DownloadsPreview(Windows::UI::Color surface) {
    Border panel;
    panel.Background(Brush(surface));
    panel.CornerRadius(Radius(12));
    StackPanel cue;
    cue.VerticalAlignment(VerticalAlignment::Center);
    cue.Spacing(8);
    auto icon = NamedGlyph(L"arrow.down.circle", 24);
    icon.Foreground(style_.secondary());
    icon.HorizontalAlignment(HorizontalAlignment::Center);
    cue.Children().Append(icon);
    TextBlock label;
    label.Text(L"Downloads");
    label.FontSize(14);
    label.FontWeight(Windows::UI::Text::FontWeight{600});
    label.Foreground(style_.primary());
    label.HorizontalAlignment(HorizontalAlignment::Center);
    cue.Children().Append(label);
    panel.Child(cue);
    MakeDragVisualInert(panel);
    return panel;
  }

  bool SwipeSpace(
      int delta,
      bool downloads,
      const std::function<bool(const std::string&)>& can_preview,
      const std::function<UIElement(const std::string&)>& preview,
      std::function<void(std::string, std::string, double)> commit) {
    if (!delta || drag_ || !active_ || tabs_only_ ||
        (space_order_.size() < 2 && !downloads) ||
        viewport_.ActualWidth() <= 0 || viewport_.ActualHeight() <= 0)
      return false;
    const auto now = SpaceSwipe::Clock::now();
    if (!swipe_ && now < momentum_until_ &&
        (delta > 0 ? 1 : -1) == momentum_direction_) {
      momentum_until_ = now + SpaceSwipe::idle;
      return true;
    }
    if (swipe_ && (swipe_->dispatched || swipe_->AtLimit(delta))) {
      momentum_until_ = now + SpaceSwipe::idle;
      return true;
    }
    try {
      if (!swipe_) {
        // A new gesture can interrupt a return or button transition, even
        // when the compositor hasn't delivered its completion callback.
        if (space_motion_) {
          StopSpaceMotion();
          ApplyRowMotion();
        }
        momentum_until_ = {};
        const auto source = SelectedSpaceID();
        if (std::ranges::find(space_order_, source) == space_order_.end())
          return false;
        if (FolderHoverCanYield())
          FolderDismiss();
        swipe_.emplace(SpaceSwipe{source, viewport_.ActualWidth()});
      }
      const int before = swipe_->Direction();
      swipe_->Advance(space_order_, delta, now, downloads);
      const int direction = swipe_->Direction();
      momentum_direction_ = direction;
      if (!direction)
        return CancelSpaceSwipe();
      const bool drawer = swipe_->OpensDownloads(space_order_);
      const auto target = swipe_->Target(space_order_);
      if (!drawer && !can_preview(target))
        return CancelSpaceSwipe();
      if (SidebarAnimationsEnabled()) {
        if (direction != before) {
          if (before && preview_drawer_)
            preview_drawer_(0, false);
          if (swipe_theme_)
            swipe_theme_(target);
          if (!swipe_)
            return true;
          if (drawer) {
            outgoing_space_.Visibility(Visibility::Collapsed);
            outgoing_space_.Child(nullptr);
          } else {
            const auto neighbor = preview(target);
            if (!neighbor)
              return CancelSpaceSwipe();
            ShowSpaceSnapshot(neighbor, target);
          }
          BlockSpacePointerInput();
        }
        space_offset_.X(drawer ? 0 : -swipe_->distance);
        outgoing_offset_.X(direction * swipe_->width - swipe_->distance);
        if (drawer && preview_drawer_)
          preview_drawer_(swipe_->Progress(), false);
        if (!swipe_)
          return true;
      }
      if (!swipe_timer_) {
        swipe_timer_ = viewport_.DispatcherQueue().CreateTimer();
        swipe_timer_.IsRepeating(false);
        swipe_timer_.Interval(SpaceSwipe::idle);
        swipe_timer_.Tick(
            [this, lifetime = std::weak_ptr<int>(lifetime_),
             commit = std::move(commit)](
                const Microsoft::UI::Dispatching::DispatcherQueueTimer& timer,
                auto&&) {
              if (lifetime.expired() || timer != swipe_timer_ || !swipe_)
                return;
              const auto direction = swipe_->Direction();
              const auto progress = swipe_->Progress();
              const bool drawer = swipe_->OpensDownloads(space_order_);
              if (!swipe_->dispatched && commit_swipe_) {
                auto source = swipe_->source;
                auto target = swipe_->Target(space_order_);
                swipe_->dispatched = true;
                momentum_until_ = SpaceSwipe::Clock::now() + SpaceSwipe::idle;
                if (drawer) {
                  StopSpaceMotion();
                } else {
                  // Start native selection at acceptance. The preview keeps
                  // moving while its live rows and page are being published.
                  timer.Interval(std::chrono::milliseconds(600));
                  timer.Start();
                  if (progress < 1 && SidebarAnimationsEnabled())
                    AnimateSpace(direction, progress, SpaceSlide::kAccept);
                }
                if (!lifetime.expired())
                  commit(std::move(source), std::move(target), progress);
                return;
              }
              const double from = space_motion_ ? 1 : progress;
              StopSpaceAnimation();
              ResetSwipe(drawer, false);
              if (drawer)
                StopSpaceMotion();
              else
                AnimateSpace(direction, from, SpaceSlide::kReturn);
            });
      }
      commit_swipe_ = swipe_->ShouldCommit(now);
      swipe_timer_.Stop();
      swipe_timer_.Start();
      return true;
    } catch (const hresult_error&) {
      CancelSpaceSwipe();
      return false;
    }
  }

  bool active() const { return active_; }
  bool pinned() const { return !!pinned_action_; }

  bool IsFocusedTab(const Button& button) const {
    if (!button || !active_ || !pinned() || private_mode_ || drag_ ||
        space_motion_hit_test_ || !manager_space_.empty() ||
        button.FocusState() == FocusState::Unfocused ||
        last_.size() != controls_.size())
      return false;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kSplit) {
        if (row.panes.size() != control.pane_buttons.size())
          continue;
        for (size_t j = 0; j < row.panes.size(); ++j) {
          if (row.panes[j].ticket && control.pane_buttons[j] == button)
            return true;
        }
      } else if (row.ticket && control.button == button &&
                 (IsPinnedPinRow(row) ||
                  row.kind == SidebarRowKind::kEssential)) {
        return true;
      }
    }
    return false;
  }

  void BindPinnedSpaceEditor(std::function<bool(const std::string&)> can_edit) {
    space_settings_binding_ = std::make_shared<int>(0);
    can_edit_pinned_space_ = std::move(can_edit);
    UpdateSpaceSettingsMenu();
  }
  void SetLeft(bool left) {
    if (left_ != left) {
      left_ = left;
      folder_preview_->Dismiss();
      CancelMotion();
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
    QueueScrollRefresh();
    if (!*message)
      return;
    using namespace Automation::Peers;
    try {
      auto peer = FrameworkElementAutomationPeer::FromElement(status_);
      if (!peer)
        peer = FrameworkElementAutomationPeer::CreatePeerForElement(status_);
      if (peer)
        peer.RaiseAutomationEvent(AutomationEvents::LiveRegionChanged);
    } catch (const hresult_error&) {
      // Keep the visible retry message if assistive technology disconnects.
    }
  }

  Button SpaceEditorAnchor() const { return space_settings_; }

  void TraceSidebarPublish(unsigned stage,
                           unsigned kind = 0,
                           double index = 0,
                           double count = 0) const {
    // Temporary host-hit operands replace the prior admission/refusal probes.
    if ((stage != 400 &&
         (stage < 410 || stage > 441 || stage == 415 || stage == 418 ||
          stage == 424 || stage == 425 || (stage >= 430 && stage <= 433))) ||
        !publish_trace_remaining_)
      return;
    if (!--publish_trace_remaining_) {
      stage = 99;
      kind = 0;
      index = count = 0;
    }
    const double scale = stage == 411 || stage == 413 || stage == 414 ||
                                 stage == 416 || stage == 417 || stage == 422 ||
                                 (stage >= 426 && stage <= 429) || stage == 438
                             ? 1024
                             : 1;
    index *= scale;
    count *= scale;
    if (!std::isfinite(index) || !std::isfinite(count) ||
        std::abs(index) > 2147483647.0 || std::abs(count) > 2147483647.0) {
      kind |= 0x80000000u;
      index = count = 0;
    }
    std::fprintf(stderr,
                 "AVEN_SIDEBAR_PUBLISH stage=%u kind=%u index=%d count=%d\n",
                 stage, kind, static_cast<int>(index), static_cast<int>(count));
    std::fflush(stderr);
  }

  void TraceUnclaimedPress(const Input::PointerRoutedEventArgs& args) const {
    if (!publish_trace_remaining_)
      return;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto emit = [this, lifetime](unsigned stage, unsigned kind = 0,
                                       double index = 0, double count = 0) {
      if (!lifetime.expired() && publish_trace_remaining_)
        TraceSidebarPublish(stage, kind, index, count);
    };
    const auto viewport = viewport_;
    const unsigned sidebar = (active_ ? 1u : 0u) | (pinned() ? 2u : 0u);
    const FrameworkElement observed_content = content_,
                           observed_list_viewport = list_viewport_,
                           observed_scroll = scroll_,
                           observed_list_content = list_content_,
                           observed_rows = rows_;
    unsigned result = 0, hits = 0, sampled = 0;
    std::optional<Windows::Foundation::Point> host_point;
    Microsoft::UI::Xaml::XamlRoot observed_root{nullptr};
    struct PressRow {
      Grid root;
      Button button;
      Windows::Foundation::Rect bounds;
      unsigned row;
    };
    std::vector<PressRow> press_rows;
    const auto role = [this](const DependencyObject& element) {
      if (!element)
        return std::pair<unsigned, unsigned>{0, 0};
      const std::pair<DependencyObject, unsigned> fixed[] = {
          {viewport_, 1},        {content_, 2},         {list_viewport_, 3},
          {scroll_, 4},          {list_content_, 5},    {rows_, 6},
          {essentials_, 7},      {heading_row_, 8},     {drag_overlay_, 9},
          {preview_, 10},        {outgoing_space_, 11}, {pins_end_layer_, 12},
          {reveal_surface_, 13}, {reveal_, 14},         {status_, 15}};
      for (const auto& [candidate, kind] : fixed)
        if (element == candidate)
          return std::pair<unsigned, unsigned>{kind, 0};
      const auto limit = std::min({last_.size(), controls_.size(), size_t{64}});
      for (size_t index = 0; index < limit; ++index) {
        const auto& control = controls_[index];
        const DependencyObject candidates[] = {
            control.root, control.button, control.close, control.pin_return};
        for (unsigned kind = 0; kind < 4; ++kind)
          if (element == candidates[kind])
            return std::pair<unsigned, unsigned>{
                16 + kind, static_cast<unsigned>(index + 1)};
      }
      return std::pair<unsigned, unsigned>{0, 0};
    };
    const auto state = [&](const DependencyObject& element, unsigned depth,
                           unsigned stage = 412) {
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      const auto [identity, row] = role(element);
      unsigned flags = identity;
      if (const auto view = element.try_as<UIElement>()) {
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        try {
          flags |= (static_cast<unsigned>(view.Visibility()) & 3) << 5;
        } catch (const hresult_error&) {
          flags |= 1u << 21;
        }
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        try {
          flags |= view.IsHitTestVisible() ? 1u << 7 : 0;
        } catch (const hresult_error&) {
          flags |= 1u << 22;
        }
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        try {
          const auto opacity = view.Opacity();
          if (std::isfinite(opacity) && opacity >= 0 && opacity <= 1)
            flags |= static_cast<unsigned>(opacity * 1024) << 10;
          else
            flags |= 1u << 23;
        } catch (const hresult_error&) {
          flags |= 1u << 23;
        }
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        if (const auto control = element.try_as<Control>()) {
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          flags |= 1u << 8;
          try {
            flags |= control.IsEnabled() ? 1u << 9 : 0;
          } catch (const hresult_error&) {
            flags |= 1u << 24;
          }
        }
      } else {
        flags |= 1u << 25;
      }
      emit(stage, flags, row, depth);
    };
    const auto rectangle = [&](unsigned stage, unsigned kind,
                               Windows::Foundation::Rect bounds) {
      emit(stage, kind, bounds.X, bounds.Y);
      emit(stage + 1, kind, bounds.Width, bounds.Height);
    };
    const auto geometry =
        [&](const FrameworkElement& element, unsigned kind,
            unsigned first_stage) -> std::optional<Windows::Foundation::Rect> {
      if (lifetime.expired() || !publish_trace_remaining_)
        return {};
      if (!element) {
        result |= 64;
        emit(first_stage, kind | (1u << 28));
        return {};
      }
      try {
        const auto width = element.ActualWidth();
        if (lifetime.expired() || !publish_trace_remaining_)
          return {};
        const auto height = element.ActualHeight();
        if (lifetime.expired() || !publish_trace_remaining_)
          return {};
        const auto transform = element.TransformToVisual(nullptr);
        if (lifetime.expired() || !publish_trace_remaining_)
          return {};
        const auto bounds = transform.TransformBounds(
            {0, 0, static_cast<float>(width), static_cast<float>(height)});
        rectangle(first_stage, kind, bounds);
        return bounds;
      } catch (const hresult_error&) {
        result |= 64;
        emit(first_stage, kind | (1u << 28));
      }
      return {};
    };
    const auto inspect = [&](const FrameworkElement& element, unsigned scope,
                             const FrameworkElement& expected_parent) {
      state(element, scope);
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      if (!element) {
        result |= 16384;
        emit(435, scope | (1u << 26), 0, scope);
        return;
      }
      unsigned flags = scope;
      uint32_t membership_index = 0;
      bool member = false;
      try {
        if (element.IsLoaded())
          flags |= 1u << 5;
      } catch (const hresult_error&) {
        flags |= 1u << 21;
        result |= 16384;
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto root = element.XamlRoot();
        if (root && root == observed_root)
          flags |= 1u << 6;
      } catch (const hresult_error&) {
        flags |= 1u << 22;
        result |= 16384;
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto parent = VisualTreeHelper::GetParent(element);
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto [identity, row] = role(parent);
        if (parent == expected_parent)
          flags |= 1u << 7;
        emit(436, identity, row, scope);
      } catch (const hresult_error&) {
        flags |= 1u << 23;
        result |= 16384;
        emit(436, 1u << 28, 0, scope);
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto parent = element.Parent();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto [identity, row] = role(parent);
        if (parent == expected_parent)
          flags |= 1u << 8;
        emit(437, identity, row, scope);
      } catch (const hresult_error&) {
        flags |= 1u << 24;
        result |= 16384;
        emit(437, 1u << 28, 0, scope);
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto panel = expected_parent.as<Panel>();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto children = panel.Children();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        member = children.IndexOf(element, membership_index);
        if (member)
          flags |= 1u << 9;
      } catch (const hresult_error&) {
        flags |= 1u << 25;
        result |= 16384;
      }
      emit(435, flags, member ? membership_index + 1 : 0, scope);
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        rectangle(
            426, scope,
            Controls::Primitives::LayoutInformation::GetLayoutSlot(element));
      } catch (const hresult_error&) {
        result |= 1024;
        emit(426, scope | (1u << 28));
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto clip = element.Clip();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        if (clip) {
          const unsigned transformed = clip.Transform() ? 1u << 29 : 0;
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          rectangle(428, scope | transformed, clip.Rect());
        } else {
          emit(428, scope | (1u << 26));
        }
      } catch (const hresult_error&) {
        result |= 2048;
        emit(428, scope | (1u << 28));
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto translation = element.Translation();
        emit(438, scope, translation.x, translation.y);
      } catch (const hresult_error&) {
        result |= 16384;
        emit(438, scope | (1u << 28));
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      try {
        const auto stack = VisualTreeHelper::FindElementsInHostCoordinates(
            *host_point, element, false);
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto current = stack.First();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const bool any = current.HasCurrent();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        if (any) {
          const auto first = current.Current();
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          const auto [identity, row] = role(first);
          emit(439, scope | (1u << 5) | (first == element ? 1u << 6 : 0),
               identity, row);
        } else {
          emit(439, scope);
        }
      } catch (const hresult_error&) {
        result |= 512;
        emit(439, scope | (1u << 28));
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      unsigned material = scope;
      Control control{nullptr};
      try {
        const auto panel = element.try_as<Panel>();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        control = element.try_as<Control>();
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        if (panel || control) {
          const auto background =
              panel ? panel.Background() : control.Background();
          material |= 1u << 5;
          if (background)
            material |= 1u << 6;
        } else {
          material |= 1u << 7;
          result |= 16384;
        }
      } catch (const hresult_error&) {
        material |= 1u << 8;
        result |= 16384;
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      if (control) {
        material |= 1u << 9;
        try {
          const auto target = control.Template();
          material |= 1u << 10;
          if (target)
            material |= 1u << 11;
        } catch (const hresult_error&) {
          material |= 1u << 12;
          result |= 16384;
        }
      }
      emit(440, material);
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      unsigned all = scope, all_count = 0, first_identity = 0,
               last_identity = 0;
      try {
        if (!host_point) {
          all |= 1u << 13;
          result |= 512;
        } else {
          const auto stack = VisualTreeHelper::FindElementsInHostCoordinates(
              *host_point, element, true);
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          auto current = stack.First();
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          bool more = current.HasCurrent();
          while (more && all_count < 8) {
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            const auto candidate = current.Current();
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            const auto [identity, row] = role(candidate);
            const unsigned encoded = identity | (row << 5);
            if (!all_count)
              first_identity = encoded;
            last_identity = encoded;
            if (candidate == element)
              all |= 1u << 9;
            ++all_count;
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            more = current.MoveNext();
          }
          all |= more ? 1u << 11 : 1u << 10;
        }
      } catch (const hresult_error&) {
        all |= 1u << 12;
        result |= 512;
      }
      emit(441, all | (all_count << 5), first_identity, last_identity);
    };

    try {
      try {
        const auto pointer = args.GetCurrentPoint(viewport);
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto point = pointer.Position();
        emit(411, sidebar, point.X, point.Y);
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        try {
          observed_root = viewport.XamlRoot();
          if (lifetime.expired() || !publish_trace_remaining_)
            return;
          if (!observed_root) {
            result |= 8192;
          } else {
            // This API takes host/root coordinates, not subtree coordinates.
            const auto transform = viewport.TransformToVisual(nullptr);
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            host_point = transform.TransformPoint(point);
            emit(422, 0, host_point->X, host_point->Y);
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            try {
              const auto stack =
                  VisualTreeHelper::FindElementsInHostCoordinates(
                      *host_point, viewport, false);
              if (lifetime.expired() || !publish_trace_remaining_)
                return;
              auto current = stack.First();
              if (lifetime.expired() || !publish_trace_remaining_)
                return;
              bool more = current.HasCurrent();
              for (; more && hits < 8; ++hits) {
                if (lifetime.expired() || !publish_trace_remaining_)
                  return;
                state(current.Current(), hits, 423);
                if (lifetime.expired() || !publish_trace_remaining_)
                  return;
                more = current.MoveNext();
              }
              if (more)
                result |= 8;
            } catch (const hresult_error&) {
              result |= 512;
            }
          }
        } catch (const hresult_error&) {
          result |= 4;
        }
      } catch (const hresult_error&) {
        result |= 2;
      }
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      const auto source = args.OriginalSource();
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      const auto original = source.try_as<DependencyObject>();
      if (!original)
        result |= 1;
      state(original, 0);
      state(observed_content, 10);
      state(observed_list_viewport, 10);
      state(observed_scroll, 10);
      state(observed_list_content, 10);
      state(observed_rows, 10);
      for (size_t index = 0;; ++index) {
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        const auto limit =
            std::min({last_.size(), controls_.size(), size_t{64}});
        if (last_.size() > 64 || controls_.size() > 64)
          result |= 32;
        if (index >= limit)
          break;
        if (!Ordinary(last_[index]))
          continue;
        if (sampled == 3) {
          result |= 16;
          break;
        }
        const auto root = controls_[index].root;
        const auto button = controls_[index].button;
        const auto bounds =
            geometry(root, static_cast<unsigned>(index + 1), 413);
        if (bounds)
          press_rows.push_back(
              {root, button, *bounds, static_cast<unsigned>(index + 1)});
        ++sampled;
      }
      unsigned matches = 0;
      const PressRow* selected = nullptr;
      if (host_point) {
        for (const auto& row : press_rows) {
          const auto& bounds = row.bounds;
          if (std::isfinite(host_point->X) && std::isfinite(host_point->Y) &&
              std::isfinite(bounds.X) && std::isfinite(bounds.Y) &&
              std::isfinite(bounds.Width) && std::isfinite(bounds.Height) &&
              bounds.Width > 0 && bounds.Height > 0 &&
              host_point->X >= bounds.X &&
              host_point->X < bounds.X + bounds.Width &&
              host_point->Y >= bounds.Y &&
              host_point->Y < bounds.Y + bounds.Height) {
            selected = &row;
            ++matches;
          }
        }
      }
      if (matches != 1)
        selected = nullptr;
      emit(434,
           matches == 1  ? 1
           : matches > 1 ? 2
                         : 0,
           selected ? selected->row : 0, matches);
      if (lifetime.expired() || !publish_trace_remaining_)
        return;
      if (selected) {
        inspect(selected->root, 16, observed_rows);
        inspect(selected->button, 17, selected->root);
        geometry(selected->button, selected->row, 416);
        if (lifetime.expired() || !publish_trace_remaining_)
          return;
        if (host_point) {
          const auto cached_root = selected->root;
          const auto cached_point = *host_point;
          try {
            const auto stack = VisualTreeHelper::FindElementsInHostCoordinates(
                cached_point, cached_root, false);
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            const auto first = stack.First();
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            const bool any = first.HasCurrent();
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            result |= 1u << 15;
            if (any)
              result |= 1u << 16;
          } catch (const hresult_error&) {
            if (lifetime.expired() || !publish_trace_remaining_)
              return;
            result |= 1u << 17;
          }
        }
      }
    } catch (const hresult_error&) {
      result |= 128;
    } catch (...) {
      result |= 256;
    }
    emit(419, result, hits, sampled);
  }

  void Update(std::span<const SidebarRowDisplay> display,
              std::span<const PinnedSidebarTarget> targets = {},
              PinnedAction pinned_action = {},
              HWND pinned_owner = nullptr) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const bool same_owner = pinned_owner_ == pinned_owner;
    pinned_owner_ = pinned_owner;
    std::vector<std::pair<std::string, uint64_t>> next_targets;
    next_targets.reserve(targets.size());
    const auto clear_space = std::ranges::find_if(display, [this](const auto& row) {
      return IsScopeSpace(row);
    });
    const auto clear_key = PinnedSidebarClearID(
        clear_space == display.end() ? "" : clear_space->id);
    clear_ticket_ = 0;
    for (const auto& target : targets) {
      if (clear_space != display.end() && *clear_space->id &&
          clear_key == target.id)
        clear_ticket_ = target.ticket;
      else
        next_targets.emplace_back(target.id, target.ticket);
    }
    const bool same_targets = next_targets == pinned_targets_;
    pinned_targets_ = std::move(next_targets);
    QueueScrollRefresh();
    const bool mode_changed = pinned() != !!pinned_action;
    const bool remember = !private_mode_ && !tabs_only_ &&
                          manager_space_.empty() &&
                          clear_space != display.end();
    SelectScrollSpace(remember ? clear_space->id : "",
                      !same_owner || mode_changed);
    pinned_action_ = std::move(pinned_action);
    // The native owner publishes new tickets only after Update returns.
    // Recheck inactive groups once, without waiting for pointer or focus.
    if (pinned() && split_actions_.query &&
        (!same_owner || !same_targets || mode_changed)) {
      viewport_.DispatcherQueue().TryEnqueue([this, lifetime, pinned_owner] {
        if (lifetime.expired() || pinned_owner_ != pinned_owner || !pinned() ||
            !split_actions_.query)
          return;
        for (size_t i = 0;
             !lifetime.expired() && i < last_.size() && i < controls_.size();
             ++i) {
          if (last_[i].kind == SidebarRowKind::kSplit &&
              controls_[i].split_close &&
              std::ranges::none_of(last_[i].panes, &Pane::selected))
            RefreshSplitVisual(last_[i], controls_[i]);
        }
      });
    }
    if (mode_changed && !pinned()) {
      heading_row_.Children().SetAt(0, heading_);
      pinned_heading_ = nullptr;
      pinned_heading_id_.clear();
    }
    active_ = !display.empty();
    if (mode_changed || !active_) {
      SettleSpaceHeading(true);
      space_heading_visual_.reset();
    }
    viewport_.Visibility(active_ ? Visibility::Visible : Visibility::Collapsed);
    footer_.Visibility(active_ && !private_mode_ && !tabs_only_ &&
                               manager_space_.empty()
                           ? Visibility::Visible
                           : Visibility::Collapsed);
    const auto ticket = [targets](std::string_view id) -> uint64_t {
      const auto target = std::ranges::find_if(
          targets, [id](const auto& row) { return id == row.id; });
      return target == targets.end() ? 0 : target->ticket;
    };
    std::map<std::string, std::pair<std::string, uint64_t>> parents;
    constexpr std::string_view prefix = "aven:parent:";
    for (const auto& target : targets) {
      std::string_view key(target.id);
      if (!key.starts_with(prefix))
        continue;
      key.remove_prefix(prefix.size());
      if (key.size() == 73 && key[36] == ':')
        parents.emplace(
            std::string(key.substr(37)),
            std::pair(std::string(key.substr(0, 36)), target.ticket));
    }
    std::vector<Row> next;
    next.reserve(display.size());
    for (const auto& row : display) {
      if (tabs_only_ && (row.pinned || (row.kind != SidebarRowKind::kRegular &&
                                        row.kind != SidebarRowKind::kSplit &&
                                        row.kind != SidebarRowKind::kSidebar)))
        continue;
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
      if (!manager_space_.empty() && copy.kind == SidebarRowKind::kSpace)
        copy.collapsed = false;
      const auto parent = parents.find(copy.id);
      if (parent != parents.end() && copy.ticket == parent->second.second)
        copy.parent = parent->second.first;
      copy.away =
          copy.ticket && ticket(PinnedSidebarPinAwayID(row.id)) == copy.ticket;
      copy.quick_view = copy.ticket &&
                        ticket(PinnedSidebarQuickViewID(row.id)) == copy.ticket;
      copy.shared_essential =
          copy.ticket &&
          ticket(PinnedSidebarSharedEssentialID(row.id)) == copy.ticket;
      copy.metadata =
          copy.ticket && ticket(PinnedSidebarMetadataID(row.id)) == copy.ticket;
      copy.pin_close_ticket = ticket(PinnedSidebarPinCloseID(row.id, false));
      if (!copy.pin_close_ticket) {
        copy.pin_close_ticket = ticket(PinnedSidebarPinCloseID(row.id, true));
        copy.remove_pin = copy.pin_close_ticket != 0;
      }
      for (size_t index = 0; index < row.split_pane_count; ++index) {
        const auto& pane = row.split_panes[index];
        copy.panes.push_back(
            {pane.id, pane.title, pane.selected, ticket(pane.id),
             ticket(pane.id) &&
                 ticket(PinnedSidebarQuickViewID(pane.id)) == ticket(pane.id)});
      }
    }
    CountFolderChildren(next);
    // A transfer, disclosure or changed pane can reuse the same outer row.
    // Retire the old cue and scroll before publishing its successor, even
    // if another update restores the old selection before the next frame.
    if ((reveal_direction_ || reveal_scroll_) &&
        (!same_owner || mode_changed ||
         !std::ranges::equal(last_, next, SameDragRows))) {
      reveal_button_ = {};
      CancelRevealScroll();
    }
    if (!batch_ids_.empty() &&
        (!same_owner || mode_changed || clear_space == display.end() ||
         batch_space_ != clear_space->id || BatchActiveChanged(next)))
      DeselectTabs();
    if (committed_preview_ &&
        (mode_changed || !same_owner || !MatchesCommittedPreview(next)))
      HideGhost();
    if (inline_rename_ && validate_pinned_rename_ &&
        !inline_rename_->finishing &&
        (!pinned() || !validate_pinned_rename_(inline_rename_callbacks_.context,
                                               inline_rename_->token,
                                               inline_rename_->row_ticket))) {
      CancelInlineTabRename();
    }
    if (!mode_changed && same_owner && next == last_ &&
        (!drag_ || (same_owner && same_targets))) {
      RefreshClear(false);
      return;
    }
    const bool settling_drag = drag_ && drag_->finishing && drag_->committing;
    const bool preserve_drag = drag_ && !drag_->canceled && !drag_->finishing &&
                               !mode_changed && same_owner && same_targets &&
                               std::ranges::equal(last_, next, SameDragRows) &&
                               can_reorder_ && can_reorder_();
    struct PreviewPublication {
      SidebarSpaces* owner;
      std::weak_ptr<int> lifetime;
      uint64_t serial = 0;
      ~PreviewPublication() {
        if (!lifetime.expired() && serial && owner->committed_preview_ &&
            owner->committed_preview_->serial == serial)
          owner->HideGhost();
      }
    } preview_publication{this, lifetime};
    if (drag_ && !preserve_drag) {
      bool keep_preview = false;
      if (settling_drag && !mode_changed && same_owner && drag_->started &&
          drag_->released && !drag_->canceled &&
          drag_->source_kind == SidebarRowKind::kRegular &&
          drag_->preview_tile.has_value() && ghost_face_ &&
          preview_.Visibility() == Visibility::Visible && preview_.IsLoaded() &&
          preview_.ActualWidth() > 0 && preview_.ActualHeight() > 0) {
        const auto row = std::ranges::find(next, drag_->id, &Row::id);
        const auto space = std::ranges::find_if(next, [this](const Row& row) {
          return IsScopeSpace(row);
        });
        if (row != next.end() &&
            ((row->kind == SidebarRowKind::kEssential &&
              *drag_->preview_tile) ||
             (row->kind == SidebarRowKind::kPin && !*drag_->preview_tile)) &&
            row->ticket && space != next.end() &&
            space->id == SelectedSpaceID() && pinned_owner_ &&
            IsWindowVisible(pinned_owner_) && IsWindowEnabled(pinned_owner_) &&
            GetForegroundWindow() == pinned_owner_) {
          const auto container = row->kind == SidebarRowKind::kEssential
                                     ? essentials_.as<Panel>()
                                     : rows_.as<Panel>();
          committed_preview_ = CommittedPreview{
              row->id,       space->id,     row->ticket,
              drag_->serial, pinned_owner_, {},
              false,         row->kind,     make_weak(container)};
          preview_publication.serial = drag_->serial;
          keep_preview = true;
        }
      }
      if (!settling_drag || mode_changed || !same_owner)
        CancelDrag();
      EndDrag(false, keep_preview);
    }
    if (!preserve_drag)
      StopReturningMotion();
    if (!preserve_drag && !std::ranges::equal(last_, next, SameReorderRows)) {
      CancelInlineTabRename();
      ++reorder_revision_;
    }
    split_command_.Visibility(pinned() || SelectedSplitTab(next).empty()
                                  ? Visibility::Collapsed
                                  : Visibility::Visible);
    const auto old_selected_space = SelectedSpaceID();
    const auto new_selected_space =
        std::ranges::find_if(next, [this](const Row& row) {
          return IsScopeSpace(row);
        });
    const auto selected_space = new_selected_space == next.end()
                                    ? std::string()
                                    : new_selected_space->id;
    if (!mode_changed && same_owner && old_selected_space == selected_space &&
        (preserve_drag || std::ranges::equal(last_, next, SameStructure))) {
      last_ = std::move(next);
      for (size_t i = 0; i < last_.size(); ++i) {
        Refresh(last_[i], controls_[i]);
      }
      RefreshDeveloperStripe();
      if (!batch_ids_.empty())
        PaintBatch();
      if (preserve_drag && drag_->started) {
        if (const auto source = RowRoot(drag_->id)) {
          source.Opacity(drag_->source_opacity * 0.35);
          MaskDragSource(source);
        }
        UpdatePinsEndGeometry();
      }
      UpdateSpaceSettingsMenu();
      RefreshClear(false);
      folder_preview_->SourceChanged();
      return;
    }
    FinishFolderRows();
    EndDrag(false);
    const bool settled_swipe = swipe_ && swipe_->dispatched &&
                               old_selected_space == swipe_->source &&
                               selected_space == swipe_->Target(space_order_);
    const double settled_progress =
        settled_swipe
            ? std::clamp(1 - std::abs(outgoing_offset_.X()) / swipe_->width,
                         0.0, 1.0)
            : 0;
    StopSpaceMotion();
    if (settling_drag || settled_swipe) {
      SidebarRowTransitions(rows_, false);
      SidebarRowTransitions(essentials_, false);
      SidebarRowTransitions(content_, false);
    } else {
      ApplyRowMotion();
    }
    const auto previous_space = SelectedSpaceID();
    const auto selected = std::ranges::find_if(next, [this](const Row& row) {
      return IsScopeSpace(row);
    });
    const auto next_space =
        selected == next.end() ? std::string() : selected->id;
    int direction = 0;
    if (!mode_changed && !previous_space.empty() && !next_space.empty() &&
        previous_space != next_space) {
      const auto from = std::ranges::find(next, previous_space, &Row::id);
      direction = from != next.end() && from > selected ? -1 : 1;
      if (from == next.end()) {
        const auto old_index = std::ranges::find(space_order_, previous_space);
        const auto new_index = std::ranges::find(space_order_, next_space);
        if (old_index != space_order_.end() && new_index != space_order_.end())
          direction = old_index > new_index ? -1 : 1;
      }
    }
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
    // A swipe has already presented its destination. Ordinary selections
    // still need an outgoing snapshot and a full-width transition.
    if (settled_swipe) {
      momentum_until_ = SpaceSwipe::Clock::now() + SpaceSwipe::idle;
      if (settled_progress >= 1)
        direction = 0;
    }
    if (direction) {
      SnapshotSpace();
      SidebarRowTransitions(rows_, false);
      SidebarRowTransitions(essentials_, false);
      SidebarRowTransitions(content_, false);
    }
    std::vector<UIElement> next_rows, next_essentials, next_spaces;
    const auto append_row = [&](const UIElement& row) {
      next_rows.push_back(row);
    };
    auto previous_rows = std::move(last_);
    auto previous_controls = std::move(controls_);
    const auto folders = [](const std::vector<Row>& rows) {
      std::vector<std::pair<std::string, std::wstring>> result;
      for (const auto& row : rows) {
        if (row.kind == SidebarRowKind::kFolder)
          result.emplace_back(row.id, row.title);
      }
      return result;
    };
    const bool reuse_menus =
        same_owner && previous_space == next_space &&
        (pinned() || folders(previous_rows) == folders(next));
    if (mode_changed || !same_owner)
      icons_.Clear();
    last_ = std::move(next);
    controls_.clear();
    controls_.resize(last_.size());
    const size_t essential_count =
        std::ranges::count(last_, SidebarRowKind::kEssential, &Row::kind);
    const size_t columns = std::clamp(essential_count, size_t{1}, size_t{4});
    const size_t row_count =
        std::max(size_t{1}, (essential_count + columns - 1) / columns);
    const auto column_definitions = essentials_.ColumnDefinitions();
    while (column_definitions.Size() > columns)
      column_definitions.RemoveAtEnd();
    while (column_definitions.Size() < columns)
      column_definitions.Append(ColumnDefinition());
    const auto row_definitions = essentials_.RowDefinitions();
    while (row_definitions.Size() > row_count)
      row_definitions.RemoveAtEnd();
    while (row_definitions.Size() < row_count)
      row_definitions.Append(RowDefinition());
    for (const auto& row : row_definitions) {
      const GridLength height = essential_count
                                    ? GridLength{52, GridUnitType::Pixel}
                                    : GridLength{1, GridUnitType::Auto};
      if (row.Height() != height)
        row.Height(height);
    }
    size_t essential_index = 0;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      auto& control = controls_[i];
      const auto previous =
          std::ranges::find_if(previous_rows, [&](const Row& old) {
            return SameVisual(old, row, pinned()) &&
                   (pinned() || (old.can_add_to_split == row.can_add_to_split &&
                                 old.pin_close_ticket == row.pin_close_ticket &&
                                 old.remove_pin == row.remove_pin));
          });
      if (!mode_changed && reuse_menus && previous != previous_rows.end())
        control =
            std::move(previous_controls[previous - previous_rows.begin()]);
      switch (row.kind) {
        case SidebarRowKind::kSidebar:
        case SidebarRowKind::kProfile:
          break;
        case SidebarRowKind::kSpace: {
          if (!control.button)
            control.button =
                pinned() ? PinnedHeading(row.id) : SpaceButton(row);
          if (!pinned())
            next_spaces.push_back(control.button);
          break;
        }
        case SidebarRowKind::kEssential: {
          if (!control.root) {
            control.root = Grid();
            control.root.Height(52);
            control.button = TabButton(row);
            if (pinned())
              MiddleClickFor(control.button, row.id).Attach(control.root);
            InitializeTabBodyBrushes(control);
            control.root.Children().Append(control.button);
            if (row.quick_view) {
              auto preview = style_.MakeButton(
                  hstring(L"Show Quick View for " + row.title), true);
              control.quick_view = preview;
              preview.Width(20);
              preview.Height(20);
              preview.HorizontalAlignment(HorizontalAlignment::Right);
              preview.VerticalAlignment(VerticalAlignment::Top);
              preview.Margin({0, 3, 3, 0});
              preview.MinWidth(0);
              preview.MinHeight(0);
              preview.CornerRadius(Radius(5));
              preview.Background(style_.address());
              preview.Foreground(style_.primary());
              preview.BorderBrush(style_.divider());
              preview.BorderThickness({1, 1, 1, 1});
              ToolTipService::SetToolTip(preview,
                                         box_value(L"Show Quick View"));
              preview.Click([this, id = row.id](const auto& sender, auto&&) {
                InvokePinnedRow(sender.template as<Button>(), id,
                                PinnedSidebarAction::kSelect);
              });
              control.root.Children().Append(preview);
            }
          }
          control.button.Height(52);
          Grid::SetColumn(control.root,
                          static_cast<int>(essential_index % columns));
          Grid::SetRow(control.root,
                       static_cast<int>(essential_index / columns));
          next_essentials.push_back(control.root);
          ++essential_index;
          break;
        }
        case SidebarRowKind::kDivider: {
          if (!control.root) {
            control.root = Grid();
            control.root.MinHeight(20);
            control.root.Margin({10, 0, 10, 0});
            Border line;
            line.Height(0.5);
            line.VerticalAlignment(VerticalAlignment::Center);
            line.IsHitTestVisible(false);
            line.RenderTransform(ScaleTransform());
            line.SizeChanged([this, lifetime = std::weak_ptr<int>(lifetime_)](
                                 auto&&, auto&&) {
              if (!lifetime.expired())
                RefreshClear(false);
            });
            control.root.Children().Append(line);
            if (const auto old = clear_.Parent().try_as<Panel>()) {
              uint32_t index = 0;
              if (old.Children().IndexOf(clear_, index))
                old.Children().RemoveAt(index);
            }
            control.root.Children().Append(clear_);
            if (pinned() && !private_mode_ && !tabs_only_) {
              control.root.Background(style_.clear());
              BindBranchTarget(control.root, {});
            }
          }
          clear_line_ = control.root.Children().GetAt(0).as<Border>();
          clear_line_.Background(style_.divider());
          clear_line_scale_ =
              clear_line_.RenderTransform().as<ScaleTransform>();
          control.drop_target = control.root;
          append_row(control.root);
          break;
        }
        case SidebarRowKind::kNewTab: {
          if (!control.drop_target) {
            auto button = style_.NewTabButton();
            button.Click([this](auto&&, auto&&) { new_tab_(); });
            control.drop_target = button;
          }
          SetButtonShortcutHint(control.drop_target.as<Button>(), L"New Tab",
                                new_tab_shortcut_);
          control.drop_target.as<Button>().Foreground(style_.secondary());
          append_row(control.drop_target);
          break;
        }
        case SidebarRowKind::kFolder:
          if (focused_folder_button && row.id == focused_folder) {
            control.button = focused_folder_button;
          } else if (!control.button) {
            control.button = FolderButton(row);
            InitializeTabBodyBrushes(control);
          }
          append_row(control.button);
          break;
        case SidebarRowKind::kPin:
        case SidebarRowKind::kFolderTab:
        case SidebarRowKind::kRegular:
          append_row(control.root ? control.root : TabRow(row, control));
          break;
        case SidebarRowKind::kSplit:
          append_row(control.root ? control.root : SplitRow(row, control));
          break;
      }
      Refresh(row, control);
    }
    RefreshDeveloperStripe();
    const auto previous_empty = empty_essentials_;
    empty_essentials_ = nullptr;
    if (!essential_count && !private_mode_) {
      empty_essentials_ = !mode_changed && same_owner &&
                                  previous_space == next_space && previous_empty
                              ? previous_empty
                              : EmptyPlacement(PinnedTabPlacement::kEssentials);
      next_essentials.push_back(empty_essentials_);
    }
    const bool has_pins = std::ranges::any_of(last_, [](const Row& row) {
      return IsReturnPin(row) || row.kind == SidebarRowKind::kFolder;
    });
    const auto previous_end = pins_end_;
    const auto previous_slot = pins_end_slot_;
    pins_end_ = nullptr;
    pins_end_slot_ = nullptr;
    const bool retain_end = !mode_changed && same_owner &&
                            previous_space == next_space && previous_end &&
                            (has_pins == !!previous_slot);
    if (!retain_end)
      pins_end_layer_.Children().Clear();
    if (!next_space.empty() &&
        !std::ranges::find(last_, next_space, &Row::id)->collapsed) {
      if (!has_pins) {
        pins_end_ = retain_end ? previous_end
                               : EmptyPlacement(PinnedTabPlacement::kPins);
        next_rows.insert(next_rows.begin(), pins_end_);
      } else {
        FrameworkElement slot = retain_end ? previous_slot : Grid();
        slot.Height(0);
        GroupItem end = retain_end ? previous_end.as<GroupItem>() : GroupItem();
        end.Template(group_template_);
        end.Height(12);
        end.HorizontalContentAlignment(HorizontalAlignment::Stretch);
        end.IsTabStop(false);
        end.IsHitTestVisible(false);
        end.Background(style_.clear());
        Name(end, L"End of Pins");
        Automation::AutomationProperties::SetHelpText(
            end, L"Move a tab here to append it to Pins.");
        if (!retain_end)
          pins_end_layer_.Children().Append(end);
        pins_end_slot_ = slot;
        pins_end_ = end;
        // Core appends after the interleaved pins and folder blocks.
        const auto divider =
            std::ranges::find(last_, SidebarRowKind::kDivider, &Row::kind);
        const UIElement anchor = divider == last_.end()
                                     ? nullptr
                                     : controls_[divider - last_.begin()]
                                           .drop_target.as<UIElement>();
        next_rows.insert(std::ranges::find(next_rows, anchor), slot);
      }
    }
    if (!pins_end_ && pins_end_layer_.Children().Size())
      pins_end_layer_.Children().Clear();
    if (!mode_changed && same_owner && !settling_drag && !settled_swipe &&
        !previous_space.empty() && previous_space == next_space &&
        rows_.IsLoaded() && SidebarAnimationsEnabled())
      PrepareFolderRows(previous_rows, next_rows);
    ReconcileSidebarChildren(essentials_, next_essentials);
    ReconcileSidebarChildren(rows_, next_rows);
    ReconcileSidebarChildren(space_list_, next_spaces);
    if (committed_preview_) {
      const auto row =
          std::ranges::find(last_, committed_preview_->id, &Row::id);
      if (MatchesCommittedPreview(last_) && row != last_.end()) {
        committed_preview_->root = make_weak(
            controls_[row - last_.begin()].root.as<FrameworkElement>());
        committed_preview_->bound = true;
      } else {
        HideGhost();
      }
    }
    QueueScrollRefresh();
    essentials_.Visibility(private_mode_ || tabs_only_ ? Visibility::Collapsed
                                                       : Visibility::Visible);
    UpdateSpaceSettingsMenu();
    if (!batch_ids_.empty())
      PaintBatch();
    RefreshSplitJoinLabels();
    folder_preview_->SourceChanged();
    if (!lifetime.expired() && next_space == SelectedSpaceID() && direction)
      AnimateSpace(direction, settled_progress, SpaceSlide::kSelect);
    if (!lifetime.expired() && settled_swipe) {
      // Keep the new rows still through their first layout, just as for a
      // footer switch. Re-enable normal reorder motion after layout.
      restore_row_motion_ = true;
      viewport_.InvalidateArrange();
    }
    RefreshClear(false);
    preview_publication.serial = 0;
  }

  bool SetFavicons(std::span<const SidebarFaviconDisplay> rows) {
    const bool accepted = icons_.Replace(rows, [this](const auto& icon) {
      if (icon.tab_token || !icon.ticket)
        return false;
      for (const auto& row : last_) {
        if (row.kind == SidebarRowKind::kEssential && row.quick_view &&
            row.ticket == icon.ticket &&
            PinnedSidebarQuickViewID(row.id) == icon.id)
          return true;
        if (row.id == icon.id && row.ticket == icon.ticket &&
            (row.kind == SidebarRowKind::kEssential ||
             row.kind == SidebarRowKind::kRegular ||
             row.kind == SidebarRowKind::kPin ||
             row.kind == SidebarRowKind::kFolderTab))
          return true;
        for (const auto& pane : row.panes) {
          if (pane.id == icon.id && pane.ticket == icon.ticket)
            return true;
        }
      }
      return false;
    });
    if (!accepted)
      return false;
    RefreshSplitJoinLabels();
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      const auto& row = last_[i];
      auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kEssential && control.button)
        EssentialVisual(row, control);
      else if (row.kind == SidebarRowKind::kRegular ||
               row.kind == SidebarRowKind::kPin ||
               row.kind == SidebarRowKind::kFolderTab) {
        RefreshTabVisual(row, control);
        if (control.pin_return) {
          const auto icon =
              icons_.Refresh(control.return_icon, row.id, 0, row.ticket,
                             row.icon, 16, style_.secondary());
          if (control.pin_return.Content() != icon)
            control.pin_return.Content(icon);
        }
      } else if (row.kind == SidebarRowKind::kSplit) {
        for (size_t pane = 0;
             pane < row.panes.size() && pane < control.pane_buttons.size();
             ++pane) {
          const auto& member = row.panes[pane];
          const auto content =
              RefreshSplitLabel(control.pane_visuals[pane], member.id,
                                member.ticket, member.title);
          if (control.pane_buttons[pane].Content() != content)
            control.pane_buttons[pane].Content(content);
        }
      }
    }
    return true;
  }

 private:
  friend struct SidebarSpacesTest;
  bool private_mode_ = false;
  bool tabs_only_ = false;
  friend class SpacesManager;

  struct Pane {
    std::string id;
    std::wstring title;
    bool selected;
    uint64_t ticket;
    bool quick_view = false;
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
    uint64_t pin_close_ticket = 0;
    bool remove_pin = false;
    bool away = false, metadata = false, quick_view = false;
    bool shared_essential = false;
    size_t visible_children = 0;
    std::string parent = {};
    size_t depth = 0;
    std::wstring leaf = {};
    double Indent() const { return 16.0 * std::min<size_t>(depth, 6); }
    bool operator==(const Row&) const = default;
  };

  static void CountFolderChildren(std::vector<Row>& rows) {
    std::vector<Row*> ancestors;
    for (auto& row : rows) {
      row.visible_children = 0;
      const bool member = row.kind == SidebarRowKind::kFolderTab;
      // The legacy flat presenter has no parent metadata for its pins.
      if (member && row.parent.empty() && !ancestors.empty())
        row.parent = ancestors.back()->id;
      while (!ancestors.empty() && ancestors.back()->id != row.parent)
        ancestors.pop_back();
      row.depth = ancestors.size();
      if (member) {
        for (auto* ancestor : ancestors)
          ++ancestor->visible_children;
      } else if (row.kind == SidebarRowKind::kFolder) {
        row.leaf = row.title;
        if (!ancestors.empty()) {
          const auto prefix = ancestors.back()->title + L" › ";
          if (row.title.starts_with(prefix))
            row.leaf.erase(0, prefix.size());
        }
        ancestors.push_back(&row);
      }
    }
  }

  static std::wstring FolderStatus(bool collapsed, size_t count) {
    if (collapsed && !count)
      return L"Collapsed";
    return (collapsed ? L"Partially expanded, " : L"Expanded, ") +
           std::to_wstring(count) + (collapsed ? L" open" : L"") +
           (count == 1 ? L" pin" : L" pins");
  }

  void DispatchPinnedAction(PinnedSidebarAction action, std::string_view id,
                            uint64_t ticket) {
    if (manager_action_)
      manager_action_(action, id, ticket);
    else
      pinned_action_(action, ticket);
  }

  uint64_t ClearTicket() const { return pinned() ? clear_ticket_ : 0; }

  bool ClearAvailable() const {
    return ClearTicket() && PinnedReturnInputAvailable() && can_clear_ &&
           can_clear_();
  }

  void InvokeClear() {
    const auto ticket = ClearTicket();
    if (ticket && ClearAvailable())
      DispatchPinnedAction(PinnedSidebarAction::kClear, SelectedSpaceID(), ticket);
  }

  void RefreshClear(bool animate) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    if (!clear_)
      return;
    const auto selected = std::ranges::find_if(last_, [this](const Row& row) {
      return IsScopeSpace(row);
    });
    Name(clear_, selected == last_.end()
                     ? hstring(L"Clear Tabs")
                     : hstring(L"Clear Tabs in " + selected->title));
    clear_.IsEnabled(ClearAvailable());
    const bool visible =
        active_ && (sidebar_hovered_ || HeadingFocused(clear_));
    // Keep the real Button's intrinsic bounds for Tab/AX focus while hidden.
    // Only its paint/input and the hairline's trailing inset collapse.
    clear_.IsHitTestVisible(visible);
    double target = 1;
    try {
      animate = animate && clear_.IsLoaded() && clear_.XamlRoot();
      clear_.Measure({std::numeric_limits<float>::infinity(),
                      std::numeric_limits<float>::infinity()});
      if (visible && clear_line_ && clear_line_.ActualWidth() > 0)
        target = std::clamp(
            1 - (clear_.DesiredSize().Width + 8) / clear_line_.ActualWidth(),
            0.0, 1.0);
      const double from = clear_line_scale_.ScaleX();
      if (clear_motion_) {
        clear_motion_.Stop();
        clear_motion_ = nullptr;
      }
      clear_line_scale_.ScaleX(target);
      if (animate)
        SidebarOpacity(clear_, visible ? 1 : 0);
      else {
        clear_.OpacityTransition(nullptr);
        clear_.Opacity(visible ? 1 : 0);
      }
      if (clear_line_ && animate && from != target &&
          SidebarAnimationsEnabled()) {
        clear_motion_ = Storyboard();
        DoubleAnimation inset;
        inset.From(
            box_value(from).as<Windows::Foundation::IReference<double>>());
        inset.To(
            box_value(target).as<Windows::Foundation::IReference<double>>());
        inset.Duration(
            {std::chrono::milliseconds(140), DurationType::TimeSpan});
        CubicEase ease;
        ease.EasingMode(EasingMode::EaseOut);
        inset.EasingFunction(ease);
        Storyboard::SetTarget(inset, clear_line_scale_);
        Storyboard::SetTargetProperty(inset, L"ScaleX");
        clear_motion_.Children().Append(inset);
        clear_motion_.Begin();
      }
    } catch (const hresult_error&) {
      if (clear_motion_) {
        try {
          clear_motion_.Stop();
        } catch (const hresult_error&) {
        }
        clear_motion_ = nullptr;
      }
      clear_line_scale_.ScaleX(target);
      clear_.OpacityTransition(nullptr);
      clear_.Opacity(visible ? 1 : 0);
    }
  }

  struct AwayPinVisual {
    Grid root;
    TextBlock slash, title, subtitle;
    Microsoft::UI::Composition::Vector3KeyFrameAnimation title_motion{nullptr},
        subtitle_motion{nullptr};
    bool hint = false;
  };

  struct TabVisual {
    Grid label{nullptr};
    TextBlock title{nullptr};
    SidebarIcons::Visual icon;
  };

  integrations::Query integration_query_;
  struct BatchMenu {
    MenuFlyout group{nullptr};
    Controls::Primitives::FlyoutBase original{nullptr};
  };

  struct BatchDestination {
    SpacesManagerPlacement placement = SpacesManagerPlacement::kUnchanged;
    std::string space, folder, before;
  };
  using BatchAction = SpacesManagerAction;
  using BatchPlacement = SpacesManagerPlacement;
  BatchCommand batch_command_;
  SidebarSelectionCallback resolve_selection_ = nullptr;
  void* selection_context_ = nullptr;
  std::set<std::string> batch_members_;
  std::string batch_csv_;
  std::string batch_space_, batch_profile_, batch_active_, batch_active_pin_;
  bool batch_protected_ = false;
  uint64_t batch_ticket_ = 0, batch_serial_ = uint64_t{1} << 63;
  uint64_t batch_pending_ = 0, batch_generation_ = 0;
  std::set<std::string> batch_ids_;
  std::map<std::string, std::string> batch_panes_;
  std::vector<std::pair<std::string, std::wstring>> batch_spaces_,
      batch_folders_;

  std::string BatchID(std::string_view key) const {
    if (key.find(':') == std::string_view::npos)
      return std::string(key);
    const auto mapped = batch_panes_.find(std::string(key));
    return mapped == batch_panes_.end() ? std::string() : mapped->second;
  }

  bool InBatch(std::string_view key) const {
    return !batch_ids_.empty() && batch_ids_.contains(BatchID(key));
  }

  static bool BatchRow(SidebarRowKind kind) {
    return kind == SidebarRowKind::kRegular || kind == SidebarRowKind::kPin ||
           kind == SidebarRowKind::kEssential ||
           kind == SidebarRowKind::kFolderTab;
  }

  bool BatchActiveChanged(std::span<const Row> rows) const {
    std::string_view selected;
    for (const auto& row : rows) {
      if (BatchRow(row.kind) && row.selected)
        selected = row.id;
      for (const auto& pane : row.panes)
        if (pane.selected)
          selected = pane.id;
    }
    return !selected.empty() && batch_active_ != selected;
  }

 public:
  void BindSelection(void* context, SidebarSelectionCallback callback) {
    selection_context_ = context;
    resolve_selection_ = callback;
    DeselectTabs();
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      controls_[i].pinned_menu_kind.reset();
      controls_[i].pane_menu_bound = false;
      Refresh(last_[i], controls_[i]);
    }
  }

  void BindBatch(BatchCommand command) {
    resolve_selection_ = nullptr;
    selection_context_ = nullptr;
    batch_command_ = std::move(command);
    batch_ticket_ = batch_pending_ = 0;
    DeselectTabs();
  }

  void UpdateBatch(std::span<const SpacesManagerColumn> columns,
                   const SpacesManagerResult& result) {
    if (!batch_command_ || !resolve_selection_)
      return;
    const auto source =
        std::ranges::find(columns, true, &SpacesManagerColumn::selected);
    const bool available =
        source != columns.end() && !source->locked &&
        (source->capabilities &
         SpacesManagerCapability(BatchAction::kMoveSelection));
    const bool changed = !available || batch_space_ != source->id ||
                         batch_profile_ != source->profile_id ||
                         batch_protected_ != source->protected_space;
    const bool completed =
        batch_pending_ && result.request == batch_pending_ && !result.busy;
    if (completed || changed)
      batch_pending_ = 0;
    batch_ticket_ = available ? source->ticket : 0;
    batch_space_ = available ? source->id : "";
    batch_profile_ = available ? source->profile_id : "";
    batch_protected_ = available && source->protected_space;
    batch_spaces_.clear();
    batch_active_pin_.clear();
    batch_members_.clear();
    batch_folders_.clear();
    batch_panes_.clear();
    if (available) {
      for (const auto& column : columns)
        if (!column.locked && !column.selected)
          batch_spaces_.emplace_back(column.id, column.name);
      for (const auto& item : std::span(source->rows, source->row_count)) {
        const auto& display = item.display;
        if (display.kind == SidebarRowKind::kFolder) {
          batch_folders_.emplace_back(display.id, display.title);
        } else if (display.kind == SidebarRowKind::kSplit) {
          for (size_t i = 0; i < display.split_pane_count; ++i) {
            const auto id = display.split_panes[i].id;
            batch_panes_.emplace(
                std::string(display.id) + ":" + std::to_string(i), id);
            batch_members_.emplace(id);
          }
        } else if (BatchRow(display.kind) ||
                   display.kind == SidebarRowKind::kSidebar) {
          batch_members_.emplace(display.id);
          // A pin inside a collapsed folder is published as tab metadata.
          if (display.selected &&
              (display.kind == SidebarRowKind::kPin ||
               display.kind == SidebarRowKind::kFolderTab ||
               (display.kind == SidebarRowKind::kSidebar && display.pinned)))
            batch_active_pin_ = display.id;
        }
      }
    }
    if (changed || (completed && result.succeeded)) {
      DeselectTabs();
    } else if (!batch_ids_.empty()) {
      ResolveBatch({}, 0);
      if (completed)
        PaintBatch();
    }
  }

  bool DeselectTabs() {
    if (batch_ids_.empty())
      return false;
    batch_ids_.clear();
    batch_csv_.clear();
    ++batch_generation_;
    PaintBatch();
    AnnounceSelection();
    return true;
  }

  bool CloseSelection() {
    if (batch_ids_.empty())
      return false;
    if (!batch_pending_ && !DragActive() && !InlineTabRenameActive())
      QueueBatch({});
    return true;
  }

 private:
  void ResolveBatch(std::string_view key,
                    int32_t modifiers,
                    bool explicit_add = false) {
    if (!batch_ticket_ || !resolve_selection_ || !batch_command_ ||
        batch_space_ != SelectedSpaceID() || (batch_pending_ && modifiers))
      return;

    // The sidebar carries surrogate pane keys. The manager owns the backing
    // tab IDs and also lists members hidden inside collapsed folders.
    std::string active, active_key, order;
    std::set<std::string> visible;
    const auto append = [&](const std::string& id, bool hidden) {
      if (!order.empty())
        order += ',';
      if (hidden)
        order += '-';
      order += id;
    };
    const auto observe = [&](const auto& item) {
      auto id = BatchID(item.id);
      if (item.ticket && batch_members_.contains(id) &&
          visible.insert(id).second) {
        append(id, false);
        if (item.selected) {
          active = id;
          active_key = item.id;
        }
      }
    };
    for (const auto& row : last_) {
      if (BatchRow(row.kind))
        observe(row);
      for (const auto& pane : row.panes)
        observe(pane);
    }
    // Remember the identity of an already hidden active pin for its first
    // reveal. Only visible rows supply the anchor and order for range clicks.
    if (active_key.empty() && !visible.contains(batch_active_pin_))
      active_key = batch_active_pin_;
    const auto clicked = BatchID(key);
    if (modifiers && !visible.contains(clicked))
      return;
    // Add on the active row requests a single-row range. Plain Ctrl+click
    // intentionally toggles the active tab back out of an empty selection.
    if (explicit_add && batch_ids_.empty() && active == clicked)
      modifiers = 2;
    // Visible ranges follow the displayed order. Only hidden rows
    // come from the supplementary manager projection.
    for (const auto& id : batch_members_) {
      if (!visible.contains(id))
        append(id, true);
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto generation = batch_generation_;
    const auto ticket = batch_ticket_;
    const auto space = batch_space_;
    const auto selected = batch_csv_;
    std::optional<std::string> output;
    if (!resolve_selection_(
            selection_context_, space.c_str(), active.c_str(), clicked.c_str(),
            order.c_str(), selected.c_str(), modifiers, &output,
            [](void* sink, const char* csv) {
              if (csv)
                *static_cast<std::optional<std::string>*>(sink) = csv;
            }) ||
        life.expired() || !output || generation != batch_generation_ ||
        ticket != batch_ticket_ || space != batch_space_)
      return;
    // A disclosure may temporarily remove the active pin from the projection.
    if (modifiers && (!active_key.empty() || batch_ids_.empty()))
      batch_active_ = active_key;
    if (*output == batch_csv_)
      return;
    batch_csv_ = std::move(*output);
    batch_ids_.clear();
    for (size_t start = 0; start < batch_csv_.size();) {
      const auto end = batch_csv_.find(',', start);
      batch_ids_.insert(batch_csv_.substr(start, end - start));
      if (end == std::string::npos)
        break;
      start = end + 1;
    }
    ++batch_generation_;
    PaintBatch();
    AnnounceSelection();
  }

  bool SendBatch(const BatchDestination& destination, bool check) {
    if (!batch_command_ || batch_ids_.empty() || batch_pending_ ||
        !batch_ticket_ || batch_space_ != SelectedSpaceID() || !active_ ||
        !pinned())
      return false;
    const std::wstring members(batch_csv_.begin(), batch_csv_.end());
    const auto source = batch_space_;
    const bool close = destination.placement == BatchPlacement::kUnchanged;
    SpacesManagerRequest request{};
    request.action = check   ? BatchAction::kCheckSelection
                     : close ? BatchAction::kCloseSelection
                             : BatchAction::kMoveSelection;
    request.ticket = batch_ticket_;
    request.source_space = source.c_str();
    request.destination_space = destination.space.c_str();
    request.folder = destination.folder.c_str();
    request.anchor = destination.before.c_str();
    request.placement = destination.placement;
    request.text = members.data();
    request.text_count = members.size();
    if (!check)
      request.request = batch_pending_ = ++batch_serial_;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    auto dispatch = batch_command_;
    const bool ok = dispatch(request);
    if (!ok && !lifetime.expired() && !check)
      batch_pending_ = 0;
    return ok;
  }

  void QueueBatch(BatchDestination destination) {
    if (batch_pending_)
      return;
    viewport_.DispatcherQueue().TryEnqueue(
        [this, life = std::weak_ptr<int>(lifetime_), epoch = batch_generation_,
         ticket = batch_ticket_, destination = std::move(destination)] {
          if (!life.expired() && epoch == batch_generation_ &&
              ticket == batch_ticket_)
            SendBatch(destination, false);
        });
  }

  void AppendSelectionToggle(const MenuFlyout& menu,
                             const std::string& key,
                             bool remove) {
    MenuFlyoutItem toggle;
    toggle.Text(remove ? L"Remove from Tab Selection"
                       : L"Add to Tab Selection");
    // A menu can outlive a split reorder. Hold the actual member ID and
    // owner ticket from opening, never just its replaceable pane index.
    struct Target {
      std::string id;
      uint64_t ticket, epoch;
    };
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto target = std::make_shared<Target>();
    const auto capture = [this, life, key, target] {
      if (!life.expired())
        *target = {BatchID(key), batch_ticket_, batch_generation_};
    };
    if (remove)
      capture();  // Built during Opening.
    else
      menu.Opening([capture](auto&&, auto&&) { capture(); });
    toggle.Click([this, life, key, target, remove](auto&&, auto&&) {
      if (!life.expired() && target->ticket &&
          target->ticket == batch_ticket_ &&
          target->epoch == batch_generation_ && target->id == BatchID(key) &&
          InBatch(key) == remove)
        ResolveBatch(key, 1, !remove);
    });
    menu.Items().Append(toggle);
  }

  hstring CloseSelectionLabel() const {
    return hstring(
        L"Close " + std::to_wstring(batch_ids_.size()) +
        (batch_ids_.size() == 1 ? L" Selected Tab" : L" Selected Tabs"));
  }

  bool SplitHasSelection(const Row& row) const {
    return std::ranges::any_of(
        row.panes, [this](const Pane& pane) { return InBatch(pane.id); });
  }

  void AnnounceSelection() const {
    if (!scroll_.IsLoaded())
      return;
    using namespace Automation::Peers;
    auto peer = FrameworkElementAutomationPeer::FromElement(scroll_);
    if (!peer)
      peer = FrameworkElementAutomationPeer::CreatePeerForElement(scroll_);
    if (peer) {
      const auto count = batch_ids_.size();
      const auto message =
          count == 0 ? std::wstring(L"Tab selection cleared")
                     : std::to_wstring(count) +
                           (count == 1 ? L" tab selected" : L" tabs selected");
      peer.RaiseNotificationEvent(AutomationNotificationKind::Other,
                                  AutomationNotificationProcessing::MostRecent,
                                  message, L"Aven.SidebarSelection");
    }
  }

  using BatchMenuCommit = std::shared_ptr<std::function<void()>>;
  void PopulateBatchMenu(const MenuFlyout& menu,
                         const std::string& key,
                         uint32_t fixed,
                         const BatchMenuCommit& commit) {
    while (menu.Items().Size() > fixed)
      menu.Items().RemoveAtEnd();
    if (!InBatch(key))
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto epoch = batch_generation_;
    const auto ticket = batch_ticket_;
    const auto space = batch_space_;
    const auto folders = batch_folders_, spaces = batch_spaces_;
    const auto current = [this, life, epoch, ticket] {
      return !life.expired() && epoch == batch_generation_ &&
             ticket == batch_ticket_ && !batch_pending_;
    };
    const auto prepare = [this, current, commit](const MenuFlyoutItem& item,
                                                 BatchDestination destination) {
      item.Click([this, current, commit, destination](auto&&, auto&&) {
        if (current()) {
          *commit = [this, current, destination] {
            if (current())
              QueueBatch(destination);
          };
        }
      });
    };
    MenuFlyoutItem close;
    close.Text(CloseSelectionLabel());
    close.IsEnabled(ticket && !batch_pending_);
    prepare(close, {});
    menu.Items().Append(close);
    const auto add = [&](const MenuFlyoutSubItem& submenu,
                         const std::wstring& label,
                         BatchDestination destination) {
      MenuFlyoutItem item;
      item.Text(hstring(label));
      item.IsEnabled(current() && SendBatch(destination, true));
      prepare(item, destination);
      submenu.Items().Append(item);
    };
    MenuFlyoutSubItem move;
    move.Text(L"Move Selected Tabs to");
    add(move, L"Essentials", {BatchPlacement::kEssentials, space, {}, {}});
    add(move, L"Pins", {BatchPlacement::kPins, space, {}, {}});
    add(move, L"Tabs", {BatchPlacement::kTabs, space, {}, {}});
    if (!folders.empty())
      move.Items().Append(MenuFlyoutSeparator());
    for (const auto& [id, name] : folders)
      add(move, name, {BatchPlacement::kFolder, space, id, {}});
    menu.Items().Append(move);
    if (!spaces.empty()) {
      MenuFlyoutSubItem other;
      other.Text(L"Move Selected Tabs to Space");
      for (const auto& [id, name] : spaces)
        add(other, name, {BatchPlacement::kTabs, id, {}, {}});
      menu.Items().Append(other);
    }
    if (life.expired())
      return;
    menu.Items().Append(MenuFlyoutSeparator());
    AppendSelectionToggle(menu, key, true);
    MenuFlyoutItem clear;
    clear.Text(L"Deselect Tabs");
    clear.Click([this, life, epoch](auto&&, auto&&) {
      if (!life.expired() && epoch == batch_generation_)
        DeselectTabs();
    });
    menu.Items().Append(clear);
  }

  void SetTabStatus(const Button& button,
                    const std::string& key,
                    bool active) const {
    std::wstring status = active ? L"Selected" : L"";
    if (InBatch(key)) {
      status = active ? L"Active, in tab selection, " : L"In tab selection, ";
      status += std::to_wstring(batch_ids_.size()) + L" selected";
    }
    if (active && developer_mode_)
      status += L", Developer Mode";
    Automation::AutomationProperties::SetItemStatus(button, hstring(status));
  }

  void SetBatchMenu(const Button& button,
                    const std::string& key,
                    bool active,
                    BatchMenu& menus,
                    bool pane = false) {
    if (!button)
      return;
    const bool selected = InBatch(key);
    SetTabStatus(button, key, active);
    if (selected) {
      if (menus.group && button.ContextFlyout() == menus.group)
        return;
      menus.original = button.ContextFlyout();
      menus.group = MenuFlyout();
      // Explicit split commands keep the original whole-group target and
      // prepare/commit protocol even when the inline × acts on a selection.
      if (pane && split_actions_.query) {
        AddPinnedSplitItems(menus.group, key, button, true);
        menus.group.Items().Append(MenuFlyoutSeparator());
      }
      const auto fixed = menus.group.Items().Size();
      menus.group.Items().Append(MenuFlyoutItem());
      const auto commit = std::make_shared<std::function<void()>>();
      menus.group.Opening([this, life = std::weak_ptr<int>(lifetime_), key,
                           commit, weak = make_weak(menus.group), fixed,
                           anchor = make_weak(button)](auto&&, auto&&) {
        const auto popup = weak.get();
        const auto source = anchor.get();
        if (!life.expired() && popup && source &&
            source.ContextFlyout() == popup)
          PopulateBatchMenu(popup, key, fixed, commit);
      });
      // A menu is a competing command surface until its popup has closed.
      menus.group.Closed([commit](auto&&, auto&&) {
        if (auto run = std::exchange(*commit, nullptr))
          run();
      });
      button.ContextFlyout(menus.group);
    } else if (menus.group) {
      if (button.ContextFlyout() == menus.group)
        button.ContextFlyout(menus.original);
      menus = {};
    }
  }

  void PaintBatch() {
    if (last_.size() != controls_.size())
      return;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kSplit) {
        if (control.pane_buttons.size() != row.panes.size())
          continue;
        control.pane_batch.resize(row.panes.size());
        for (size_t j = 0; j < row.panes.size(); ++j)
          SetBatchMenu(control.pane_buttons[j], row.panes[j].id,
                       row.panes[j].selected, control.pane_batch[j], true);
        RefreshSplitVisual(row, control);
      } else if (BatchRow(row.kind)) {
        SetBatchMenu(control.button, row.id, row.selected, control.batch);
        RefreshCloseLabel(row, control.close);
        if (row.kind == SidebarRowKind::kEssential)
          UpdateEssentialBrushes(row, control);
        else
          RefreshTabVisual(row, control, false);
      }
    }
  }

  struct RowControls {
    BatchMenu batch;
    std::vector<BatchMenu> pane_batch;
    std::shared_ptr<integrations::Preview> preview;
    Grid root{nullptr};
    FrameworkElement drop_target{nullptr};
    Button button{nullptr};
    Button close{nullptr};
    Button pin_return{nullptr};
    SolidColorBrush body_hover_brush{nullptr}, body_pressed_brush{nullptr};
    uint64_t return_ticket = 0;
    bool hovered = false, return_hovered = false;
    TabVisual tab;
    SidebarIcons::Visual essential_icon, return_icon, quick_view_icon;
    LinearGradientBrush essential_fill{nullptr}, essential_hover{nullptr},
        essential_pressed{nullptr}, essential_outline{nullptr};
    std::vector<TabVisual> pane_visuals;
    std::shared_ptr<AwayPinVisual> away_visual;
    std::shared_ptr<SidebarIcons::FolderVisual> folder_icon;
    Grid folder_label{nullptr};
    TextBlock folder_title{nullptr};
    std::optional<bool> disclosure_collapsed;
    std::wstring disclosure_title, disclosure_icon;
    bool pin_menu = false;
    bool rename_menu = false;
    bool move_menu = false;
    bool duplicate_menu = false;
    bool window_menu = false;
    bool placement_menu = false;
    bool split_menu = false;
    bool pane_menu_bound = false;
    std::optional<SidebarRowKind> pinned_menu_kind;
    uint64_t pin_close_menu_ticket = 0;
    Button quick_view{nullptr};
    std::vector<Button> pane_quick_views;
    std::vector<Button> pane_buttons;
    std::vector<Button> pane_closes;
    std::vector<Grid> pane_tiles;
    std::vector<Border> pane_separators;
    Button split_close{nullptr};
  };

  // A single non-interactive layer tracks the selected row, including
  // reused controls and the selected tile within a split.
  bool developer_mode_ = false;
  Border developer_stripe_{nullptr};
  void RefreshDeveloperStripe(bool palette_changed = false) {
    if (!developer_mode_ && !developer_stripe_ && !palette_changed)
      return;
    Grid target{nullptr};
    double radius = 11;
    if (controls_.size() == last_.size()) {
      for (size_t i = 0; i < last_.size(); ++i) {
        const auto& row = last_[i];
        const auto& control = controls_[i];
        if (row.kind == SidebarRowKind::kSplit) {
          for (size_t j = 0;
               j < row.panes.size() && j < control.pane_tiles.size(); ++j) {
            if (!row.panes[j].selected || j >= control.pane_buttons.size() ||
                !control.pane_buttons[j])
              continue;
            target = control.pane_tiles[j];
            SetTabStatus(control.pane_buttons[j], row.panes[j].id, true);
            radius = 7;
            break;
          }
        } else if (row.selected && control.button &&
                   (row.kind == SidebarRowKind::kRegular ||
                    row.kind == SidebarRowKind::kPin ||
                    row.kind == SidebarRowKind::kFolderTab ||
                    row.kind == SidebarRowKind::kEssential)) {
          target = control.root;
          SetTabStatus(control.button, row.id, true);
          if (row.kind == SidebarRowKind::kEssential)
            radius = 12;
        }
        if (target)
          break;
      }
    }
    if (!developer_mode_)
      target = nullptr;
    if (developer_stripe_) {
      auto previous = developer_stripe_.Parent().try_as<Grid>();
      if (previous && previous == target && !palette_changed)
        return;
      uint32_t index;
      if (previous && previous.Children().IndexOf(developer_stripe_, index))
        previous.Children().RemoveAt(index);
      developer_stripe_ = nullptr;
    }
    if (!target || style_.high_contrast())
      return;
    LinearGradientBrush stripe;
    stripe.MappingMode(BrushMappingMode::Absolute);
    stripe.SpreadMethod(GradientSpreadMethod::Repeat);
    stripe.StartPoint({0, 0});
    stripe.EndPoint({5.5f, 5.5f});
    for (double offset : {0., 0.075, 0.38, 0.455, 1.}) {
      auto color = style_.primary().Color();
      color.A = offset > 0 && offset < 0.45 ? (color.R > 128 ? 7 : 21) : 0;
      GradientStop stop;
      stop.Offset(offset);
      stop.Color(color);
      stripe.GradientStops().Append(stop);
    }
    developer_stripe_ = Border();
    developer_stripe_.CornerRadius(Radius(radius));
    developer_stripe_.Background(stripe);
    developer_stripe_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        developer_stripe_, Automation::Peers::AccessibilityView::Raw);
    Grid::SetColumnSpan(developer_stripe_, 2);
    target.Children().Append(developer_stripe_);
  }

  void QueueGroupRename(const std::string& target, const std::string& moved) {
    // Re-resolve the two members after publication. Never pick a folder by
    // its title, which can be identical across several newly created groups.
    viewport_.DispatcherQueue().TryEnqueue(
        [this, lifetime = std::weak_ptr<int>(lifetime_), target, moved,
         space = SelectedSpaceID()] {
          if (lifetime.expired() || !pinned() || drag_ || inline_rename_ ||
              space != SelectedSpaceID() || !can_commit_pinned_placement_ ||
              !can_commit_pinned_placement_() || lifetime.expired())
            return;
          RenameGroup(target, moved);
        });
  }

  void RenameGroup(const std::string& target, const std::string& moved) {
    if (drag_ || inline_rename_ || !folder_preview_->bound())
      return;
    // Cross-profile moves can replace the moving ID. The original
    // destination pin remains first in the new folder.
    for (size_t i = 2; i < last_.size(); ++i) {
      const auto& folder = last_[i - 2];
      if (folder.kind != SidebarRowKind::kFolder || folder.collapsed ||
          last_[i - 1].kind != SidebarRowKind::kFolderTab ||
          last_[i - 1].id != target ||
          last_[i].kind != SidebarRowKind::kFolderTab ||
          (!moved.empty() && last_[i].id != moved))
        continue;
      if (const auto source = FolderSource(folder.id))
        folder_preview_->RenameCreated(*source);
      return;
    }
  }

  std::optional<FolderPreview::Source> FolderSource(std::string_view id) const {
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kFolder && row.id == id && row.ticket &&
          control.button)
        return FolderPreview::Source{row.id,
                                     row.ticket,
                                     control.button,
                                     control.folder_label,
                                     control.folder_title,
                                     row.collapsed};
    }
    return std::nullopt;
  }
  void UpdateFolderBrushes(const Row& row, RowControls& control) const {
    auto color = style_.primary().Color();
    color.A = Byte(0.09);
    if (control.body_hover_brush)
      control.body_hover_brush.Color(color);
    if (control.body_pressed_brush)
      control.body_pressed_brush.Color(color);
    if (branch_press_ && branch_drag_ && branch_drag_->target == row.id) {
      control.button.Background(style_.drop_fill());
      return;
    }
    control.button.Background(
        folder_preview_ && folder_preview_->Showing(row.id) ? Brush(color)
                                                            : style_.clear());
  }
  void RefreshFolderBrushes() {
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i)
      if (last_[i].kind == SidebarRowKind::kFolder)
        UpdateFolderBrushes(last_[i], controls_[i]);
  }

  template <typename T>
  bool IsScopeSpace(const T& row) const {
    return row.kind == SidebarRowKind::kSpace &&
           (manager_space_.empty() ? row.selected : manager_space_ == row.id);
  }

  std::string SelectedSpaceID() const {
    const auto selected = std::ranges::find_if(last_, [this](const Row& row) {
      return IsScopeSpace(row);
    });
    return selected == last_.end() ? std::string() : selected->id;
  }

  struct SpaceSettingsScope {
    std::weak_ptr<int> binding;
    HWND owner = nullptr;
    bool pinned = false;
    std::string id;
    Button heading{nullptr};
    MenuFlyout menu{nullptr}, popup{nullptr};
    std::shared_ptr<int> popup_lifetime;
  };

  bool CurrentSpaceSettingsScope(
      const std::shared_ptr<SpaceSettingsScope>& scope) const {
    return scope && scope == space_settings_scope_ &&
           !scope->binding.expired() && scope->owner == pinned_owner_ &&
           scope->pinned == pinned() && scope->id == SelectedSpaceID() &&
           scope->heading == (pinned() ? pinned_heading_ : heading_) &&
           (!scope->menu || scope->heading.ContextFlyout() == scope->menu);
  }

  void RetireSpaceSettingsMenu() {
    const auto scope = std::exchange(space_settings_scope_, nullptr);
    if (!scope)
      return;
    scope->popup_lifetime.reset();
    try {
      if (scope->menu && scope->heading.ContextFlyout() == scope->menu)
        scope->heading.ContextFlyout(nullptr);
    } catch (const hresult_error&) {
      // A retired anchor must not prevent the other menu from closing.
    }
    for (const auto& menu : {scope->menu, scope->popup}) {
      try {
        if (menu)
          menu.Hide();
      } catch (const hresult_error&) {
      }
    }
  }

  // The Space model can bind or change after the heading mounts. Build
  // both heading and ellipsis menus from the same current publication.
  MenuFlyout PrepareSpaceSettingsMenu(const Button& anchor) {
    const auto scope = space_settings_scope_;
    const auto factory = space_settings_menu_;
    if (!factory || !CurrentSpaceSettingsScope(scope) ||
        (anchor != scope->heading && anchor != space_settings_))
      return nullptr;
    const auto operation = std::make_shared<int>(0);
    scope->popup_lifetime = operation;
    const auto current = [this, lifetime = std::weak_ptr(lifetime_),
                          source = std::weak_ptr(scope),
                          operation = std::weak_ptr(operation)] {
      if (lifetime.expired())
        return false;
      const auto scope = source.lock();
      const auto token = operation.lock();
      return token && CurrentSpaceSettingsScope(scope) &&
             token == scope->popup_lifetime;
    };
    if (const auto previous = std::exchange(scope->popup, nullptr))
      previous.Hide();
    if (!current())
      return nullptr;
    const auto menu = factory(anchor, scope->id, current);
    if (!current())
      return nullptr;
    scope->popup = menu;
    return menu;
  }

  void UpdateSpaceSettingsMenu() {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto binding = std::weak_ptr<int>(space_settings_binding_);
    const auto id = SelectedSpaceID();
    const auto factory = space_settings_menu_;
    const auto can_edit = can_edit_pinned_space_;
    const auto heading = pinned() ? pinned_heading_ : heading_;
    const auto owner = pinned_owner_;
    const bool pinned_mode = pinned();
    const bool available =
        !id.empty() && (factory || !pinned_mode || (can_edit && can_edit(id)));
    const auto same_source = [&] {
      return !lifetime.expired() && !binding.expired() &&
             id == SelectedSpaceID() && owner == pinned_owner_ &&
             pinned_mode == pinned() &&
             heading == (pinned() ? pinned_heading_ : heading_);
    };
    if (!same_source())
      return;
    space_settings_.Visibility(!id.empty() && (factory || edit_space_)
                                   ? Visibility::Visible
                                   : Visibility::Collapsed);
    space_settings_.IsEnabled(available);
    if (CurrentSpaceSettingsScope(space_settings_scope_))
      return;
    RetireSpaceSettingsMenu();
    const bool empty_legacy =
        !pinned_mode && !factory && legacy_edit_space_ && edit_space_;
    if (!same_source() || space_settings_scope_ || !heading ||
        (id.empty() && !empty_legacy))
      return;
    const auto scope = std::make_shared<SpaceSettingsScope>();
    scope->binding = binding;
    scope->owner = owner;
    scope->pinned = pinned_mode;
    scope->id = id;
    scope->heading = heading;
    space_settings_scope_ = scope;
    const auto current = [this, lifetime, source = std::weak_ptr(scope)] {
      return !lifetime.expired() && CurrentSpaceSettingsScope(source.lock());
    };
    MenuFlyout menu{nullptr};
    if (factory)
      return;
    if (edit_space_ &&
        ((pinned_mode && can_edit) || (!pinned_mode && legacy_edit_space_))) {
      menu = MenuFlyout();
      MenuFlyoutItem edit;
      edit.Text(L"Edit Space…");
      const auto chosen = std::make_shared<bool>(false);
      const auto opening_lifetime = std::make_shared<std::shared_ptr<int>>();
      const auto weak_menu = make_weak(menu);
      const auto can_edit_current = [this, current, id, pinned_mode, can_edit] {
        return current() && (pinned_mode || !name_dialog_) &&
               (!pinned_mode || (can_edit && can_edit(id))) && current();
      };
      menu.Opening([chosen, opening_lifetime, can_edit_current,
                    item = make_weak(edit)](auto&&, auto&&) {
        *chosen = false;
        *opening_lifetime = std::make_shared<int>(0);
        const auto opening = std::weak_ptr<int>(*opening_lifetime);
        const bool enabled = can_edit_current();
        if (!opening.expired()) {
          if (const auto control = item.get())
            control.IsEnabled(enabled);
        }
      });
      edit.Click([chosen, opening_lifetime, can_edit_current, weak_menu](
                     auto&&, auto&&) {
        const auto menu = weak_menu.get();
        const auto opening = std::weak_ptr<int>(*opening_lifetime);
        if (menu && menu.IsOpen() && can_edit_current() && !opening.expired() &&
            menu.IsOpen())
          *chosen = true;
      });
      menu.Closed([this, lifetime, chosen, opening_lifetime, can_edit_current,
                   anchor = make_weak(heading)](auto&&, auto&&) {
        const auto opening = std::weak_ptr<int>(*opening_lifetime);
        if (lifetime.expired() || !std::exchange(*chosen, false) ||
            opening.expired() || !can_edit_current())
          return;
        viewport_.DispatcherQueue().TryEnqueue(
            [this, can_edit_current, anchor, opening] {
              if (!opening.expired() && can_edit_current()) {
                if (const auto control = anchor.get())
                  edit_space_(control);
              }
            });
      });
      menu.Items().Append(edit);
    }
    if (current() && menu) {
      scope->menu = menu;
      heading.ContextFlyout(menu);
    }
  }

  static bool SameVisual(const Row& a,
                         const Row& b,
                         bool native_pin_rows = false) {
    const auto tab_row = [](SidebarRowKind kind) {
      return kind == SidebarRowKind::kRegular || kind == SidebarRowKind::kPin;
    };
    const bool placement = native_pin_rows && a.kind != b.kind &&
                           tab_row(a.kind) && tab_row(b.kind);
    return a.depth == b.depth &&
           ((a.kind == b.kind && a.pinned == b.pinned) || placement) &&
           a.id == b.id && a.split_id == b.split_id &&
           a.quick_view == b.quick_view &&
           std::ranges::equal(
               a.panes, b.panes, [](const Pane& a, const Pane& b) {
                 return a.id == b.id && a.quick_view == b.quick_view;
               });
  }

  struct SpaceHeadingVisual {
    Button button{nullptr};
    Grid label, icons;
    FrameworkElement icon{nullptr};
    FontIcon chevron{nullptr};
    TextBlock title;
    std::wstring symbol;
    RotateTransform rotation;
    Microsoft::UI::Xaml::Media::Animation::Storyboard motion{nullptr};
    bool hovered = false, collapsed = false, disclosed = false;
    double angle = 90;
  };

  static bool HeadingFocused(const Button& button) {
    try {
      const auto state = button.FocusState();
      return state == FocusState::Keyboard || state == FocusState::Programmatic;
    } catch (const hresult_error&) {
      return false;
    }
  }

  static void PresentSpaceHeading(
      const std::shared_ptr<SpaceHeadingVisual>& visual,
      bool disclose,
      bool animate) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double angle = visual->collapsed ? 0 : 90;
    if (animate && visual->disclosed == disclose && visual->angle == angle)
      return;
    try {
      const double icon_from = visual->icon.Opacity();
      const double chevron_from = visual->chevron.Opacity();
      const double angle_from = visual->rotation.Angle();
      if (visual->motion) {
        visual->motion.Stop();
        visual->motion = nullptr;
      }
      visual->icon.Opacity(disclose ? 0 : 1);
      visual->chevron.Opacity(disclose ? 1 : 0);
      visual->rotation.Angle(angle);
      visual->disclosed = disclose;
      visual->angle = angle;
      if (!animate || !SidebarAnimationsEnabled())
        return;
      visual->motion = Storyboard();
      visual->motion.FillBehavior(FillBehavior::Stop);
      const auto append = [&](const DependencyObject& target,
                              const wchar_t* property, double from, double to,
                              int milliseconds, EasingMode mode) {
        if (from == to)
          return;
        DoubleAnimation animation;
        animation.From(
            box_value(from).as<Windows::Foundation::IReference<double>>());
        animation.To(
            box_value(to).as<Windows::Foundation::IReference<double>>());
        animation.Duration(
            {std::chrono::milliseconds(milliseconds), DurationType::TimeSpan});
        CubicEase ease;
        ease.EasingMode(mode);
        animation.EasingFunction(ease);
        Storyboard::SetTarget(animation, target);
        Storyboard::SetTargetProperty(animation, property);
        visual->motion.Children().Append(animation);
      };
      append(visual->icon, L"Opacity", icon_from, disclose ? 0 : 1, 140,
             EasingMode::EaseOut);
      append(visual->chevron, L"Opacity", chevron_from, disclose ? 1 : 0, 140,
             EasingMode::EaseOut);
      append(visual->rotation, L"Angle", angle_from, angle, 180,
             EasingMode::EaseInOut);
      visual->motion.Begin();
    } catch (const hresult_error&) {
      try {
        if (visual->motion)
          visual->motion.Stop();
      } catch (const hresult_error&) {
      }
      visual->motion = nullptr;
    } catch (...) {
      try {
        if (visual->motion)
          visual->motion.Stop();
      } catch (const hresult_error&) {
      }
      visual->motion = nullptr;
      throw;
    }
  }

  std::shared_ptr<SpaceHeadingVisual> MakeSpaceHeading(
      const Row& row,
      const Button& button) const {
    auto visual = std::make_shared<SpaceHeadingVisual>();
    visual->button = button;
    visual->collapsed = row.collapsed;
    visual->symbol = row.icon;
    ColumnDefinition leading;
    leading.Width({27, GridUnitType::Pixel});
    visual->label.ColumnDefinitions().Append(leading);
    visual->label.ColumnDefinitions().Append(ColumnDefinition());
    visual->icons.Width(16);
    visual->icons.Height(16);
    visual->icons.HorizontalAlignment(HorizontalAlignment::Left);
    visual->icons.VerticalAlignment(VerticalAlignment::Center);
    visual->icon = SpaceIcon(row.icon, style_.secondary(), 15);
    visual->chevron = Glyph(L"\uE76C", 10);
    visual->chevron.Foreground(style_.secondary());
    visual->chevron.RenderTransformOrigin({0.5f, 0.5f});
    visual->chevron.RenderTransform(visual->rotation);
    visual->icons.Children().Append(visual->icon);
    visual->icons.Children().Append(visual->chevron);
    MakeDragVisualInert(visual->icons);
    visual->label.Children().Append(visual->icons);
    visual->title.Text(row.title);
    visual->title.FontSize(12);
    visual->title.VerticalAlignment(VerticalAlignment::Center);
    visual->title.FontWeight(Windows::UI::Text::FontWeight{600});
    visual->title.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(visual->title, 1);
    visual->label.Children().Append(visual->title);
    return visual;
  }

  void SettleSpaceHeading(bool leaving = false) {
    if (const auto visual = space_heading_visual_) {
      if (leaving)
        visual->hovered = false;
      PresentSpaceHeading(
          visual,
          !leaving && (visual->hovered || HeadingFocused(visual->button)),
          false);
    }
  }

  void BindSpaceContext(const Button& button) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    button.ContextRequested(
        [this, lifetime](const auto& sender,
                         const Input::ContextRequestedEventArgs& args) {
          if (lifetime.expired() || !space_settings_menu_)
            return;
          const auto anchor = sender.template as<Button>();
          Windows::Foundation::Point point;
          const bool pointer = args.TryGetPosition(anchor, point);
          if (const auto menu = PrepareSpaceSettingsMenu(anchor)) {
            args.Handled(true);
            if (pointer)
              menu.ShowAt(anchor, point);
            else
              menu.ShowAt(anchor);
          }
        });
  }

  void BindSpaceHeading(const Button& button) {
    BindSpaceContext(button);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto refresh = [this, lifetime, weak = make_weak(button)] {
      if (lifetime.expired())
        return;
      const auto visual = space_heading_visual_;
      const auto current = weak.get();
      if (visual && current && visual->button == current)
        PresentSpaceHeading(
            visual,
            current.IsEnabled() && (visual->hovered || HeadingFocused(current)),
            true);
    };
    button.PointerEntered(
        [this, lifetime, weak = make_weak(button), refresh](auto&&, auto&&) {
          if (!lifetime.expired() && space_heading_visual_ &&
              space_heading_visual_->button == weak.get()) {
            space_heading_visual_->hovered = true;
            refresh();
          }
        });
    button.PointerExited(
        [this, lifetime, weak = make_weak(button), refresh](auto&&, auto&&) {
          if (!lifetime.expired() && space_heading_visual_ &&
              space_heading_visual_->button == weak.get()) {
            space_heading_visual_->hovered = false;
            refresh();
          }
        });
    button.GotFocus([refresh](auto&&, auto&&) { refresh(); });
    button.LostFocus([refresh](auto&&, auto&&) { refresh(); });
    button.Unloaded([this, lifetime, weak = make_weak(button)](auto&&, auto&&) {
      if (!lifetime.expired() && space_heading_visual_ &&
          space_heading_visual_->button == weak.get())
        SettleSpaceHeading(true);
    });
  }

  void RefreshSpaceHeading(const Row& row, const Button& button) {
    const bool reuse =
        space_heading_visual_ && space_heading_visual_->button == button;
    if (!reuse) {
      SettleSpaceHeading(true);
      space_heading_visual_ = MakeSpaceHeading(row, button);
      button.Content(space_heading_visual_->label);
    }
    const auto visual = space_heading_visual_;
    visual->title.Text(row.title);
    if (reuse && visual->symbol != row.icon) {
      SettleSpaceHeading();
      const auto icon = SpaceIcon(row.icon, style_.secondary(), 15);
      MakeDragVisualInert(icon);
      icon.Opacity(visual->icon.Opacity());
      visual->icons.Children().SetAt(0, icon);
      visual->icon = icon;
      visual->symbol = row.icon;
    }
    visual->collapsed = row.collapsed;
    PresentSpaceHeading(visual, visual->hovered || HeadingFocused(button),
                        reuse);
  }

  // Compare only child rows of a retained header whose disclosure changed.
  // Metadata, live children that stay visible and the whole Pins section
  // never become decorative copies or interrupt keyboard traversal.
  struct FolderChange {
    size_t header, child, offset;
  };
  static std::vector<FolderChange> ChangedFolderRows(
      const std::vector<Row>& expanded,
      const std::vector<Row>& collapsed) {
    std::vector<FolderChange> changes;
    std::set<std::string> retained, animated;
    for (const auto& row : collapsed)
      if (row.kind == SidebarRowKind::kFolder ||
          row.kind == SidebarRowKind::kFolderTab)
        retained.insert(row.id);
    for (size_t index = 0; index < expanded.size(); ++index) {
      const auto& folder = expanded[index];
      if (folder.kind != SidebarRowKind::kFolder || folder.collapsed)
        continue;
      const auto header = std::ranges::find(collapsed, folder.id, &Row::id);
      if (header == collapsed.end() ||
          header->kind != SidebarRowKind::kFolder || !header->collapsed)
        continue;
      for (size_t child = index + 1;
           child < expanded.size() && expanded[child].depth > folder.depth;
           ++child) {
        const auto& id = expanded[child].id;
        if (!retained.contains(id) && animated.insert(id).second)
          changes.push_back({static_cast<size_t>(header - collapsed.begin()),
                             child, child - index - 1});
      }
    }
    return changes;
  }

  struct FolderMotionRow {
    FrameworkElement root;
    bool exiting;
  };
  std::vector<FolderMotionRow> folder_rows_;
  CompositionTarget::Rendering_revoker folder_rendering_;

  void PaintFolderRows(double progress) {
    for (const auto& row : folder_rows_) {
      const double fraction = row.exiting ? 1 - progress : progress;
      row.root.Height(appearance::kTabRowHeight * fraction);
      row.root.Margin(
          {row.root.Margin().Left, 0, 0, -rows_.Spacing() * (1 - fraction)});
      row.root.Opacity(fraction);
    }
  }

  void FinishFolderRows() {
    if (folder_rows_.empty())
      return;
    folder_rendering_.revoke();
    PaintFolderRows(1);
    const auto finished = std::exchange(folder_rows_, {});
    for (const auto& row : finished) {
      uint32_t index = 0;
      if (row.exiting && rows_.Children().IndexOf(row.root, index))
        rows_.Children().RemoveAt(index);
    }
    ApplyRowMotion();
    QueueScrollRefresh();
  }

  void PrepareFolderRows(const std::vector<Row>& previous,
                         std::vector<UIElement>& elements) {
    for (const auto& change : ChangedFolderRows(last_, previous)) {
      const auto& control = controls_[change.child];
      folder_rows_.push_back({control.root
                                  ? control.root.as<FrameworkElement>()
                                  : control.button.as<FrameworkElement>(),
                              false});
    }
    for (const auto& change : ChangedFolderRows(previous, last_)) {
      const auto header = std::ranges::find(
          elements, controls_[change.header].button.as<UIElement>());
      if (header == elements.end())
        continue;
      // Outgoing decorations are never the retired interactive controls.
      const auto& row = previous[change.child];
      RowControls visual;
      FrameworkElement root{nullptr};
      if (row.kind == SidebarRowKind::kFolder) {
        auto folder = FolderButton(row, false);
        RefreshDisclosure(row, visual, folder, false, false);
        root = folder;
      } else {
        root = TabRow(row, visual, false);
        RefreshTabVisual(row, visual, false);
      }
      MakeDragVisualInert(root);
      elements.insert(
          header + 1 +
              std::min(change.offset,
                       static_cast<size_t>(elements.end() - header - 1)),
          root);
      folder_rows_.push_back({root, true});
    }
    if (folder_rows_.empty())
      return;
    SidebarRowTransitions(rows_, false);
    PaintFolderRows(0);
    using Clock = std::chrono::steady_clock;
    folder_rendering_ = CompositionTarget::Rendering(
        auto_revoke, [this, weak = std::weak_ptr<int>(lifetime_),
                      start = Clock::now()](auto&&, auto&&) {
          if (weak.expired())
            return;
          const auto elapsed =
              std::chrono::duration<double, std::milli>(Clock::now() - start)
                  .count();
          if (elapsed >= FolderGeometry::duration_ms)
            FinishFolderRows();
          else
            PaintFolderRows(FolderGeometry::progress(0, 1, elapsed));
        });
  }

  void SettleFolderIcons() {
    FinishFolderRows();
    for (const auto& control : controls_)
      if (control.folder_icon)
        SidebarIcons::PresentFolder(control.folder_icon,
                                    control.folder_icon->expanded, false);
  }

  void RefreshDisclosure(const Row& row,
                         RowControls& control,
                         const Button& button,
                         bool space,
                         bool animate = true) {
    if (control.disclosure_collapsed == row.collapsed &&
        control.disclosure_title == row.title &&
        control.disclosure_icon == row.icon &&
        (space
             ? space_heading_visual_ && space_heading_visual_->button == button
             : control.folder_icon && button.Content() == control.folder_label))
      return;
    if (space) {
      RefreshSpaceHeading(row, button);
    } else {
      const bool reuse =
          control.folder_icon && button.Content() == control.folder_label;
      if (!reuse) {
        control.folder_icon = SidebarIcons::MakeFolder(
            row.icon, !row.collapsed, style_.primary(), folder_surface_);
        control.folder_label = Grid();
        ColumnDefinition leading;
        leading.Width({31, GridUnitType::Pixel});
        control.folder_label.ColumnDefinitions().Append(leading);
        control.folder_label.ColumnDefinitions().Append(ColumnDefinition());
        control.folder_label.Children().Append(control.folder_icon->root);
        control.folder_title = TextBlock();
        control.folder_title.FontSize(13);
        control.folder_title.FontWeight(
            Windows::UI::Text::FontWeights::SemiBold());
        control.folder_title.Foreground(style_.primary());
        control.folder_title.VerticalAlignment(VerticalAlignment::Center);
        control.folder_title.TextTrimming(TextTrimming::CharacterEllipsis);
        Grid::SetColumn(control.folder_title, 1);
        control.folder_label.Children().Append(control.folder_title);
        button.Content(control.folder_label);
      }
      control.folder_title.Text(row.leaf.empty() ? row.title : row.leaf);
      SidebarIcons::UpdateFolder(control.folder_icon, row.icon, !row.collapsed,
                                 style_.primary(), folder_surface_,
                                 animate && reuse);
    }
    control.disclosure_collapsed = row.collapsed;
    control.disclosure_title = row.title;
    control.disclosure_icon = row.icon;
  }

  void ApplyRowMotion() {
    const bool reposition = folder_rows_.empty() &&
                            !(drag_ && drag_->started) && returning_.empty();
    SidebarRowTransitions(rows_, reposition, false);
    SidebarRowTransitions(essentials_, reposition, false);
    SidebarRowTransitions(content_, false);
    for (auto& control : controls_) {
      if (control.root)
        SidebarHoverTransition(control.root);
    }
  }

  void ResetSwipe(bool animate_drawer = false, bool interrupted = true) {
    if (swipe_timer_) {
      swipe_timer_.Stop();
      swipe_timer_ = nullptr;
    }
    if (swipe_) {
      // A zero crossing is a reversal, not an external interruption. Reject
      // the tail after Escape, a new publication or loss of ownership.
      swipe_axis_.Finish(interrupted && !swipe_->dispatched &&
                         swipe_->Direction());
      swipe_.reset();
      // A reversed or rejected sample may have lost its target while the
      // previous Downloads preview still owns the page clip.
      if (preview_drawer_)
        preview_drawer_(0, animate_drawer);
      if (swipe_theme_)
        swipe_theme_({});
    }
  }

  void StopSpaceAnimation() {
    ++space_motion_generation_;
    if (space_motion_) {
      space_motion_.Completed(space_motion_completed_);
      space_motion_.Stop();
      space_motion_ = nullptr;
    }
  }

  void StopSpaceMotion() {
    ResetSwipe();
    if (space_motion_hit_test_) {
      content_.IsHitTestVisible(*space_motion_hit_test_);
      space_motion_hit_test_.reset();
    }
    StopSpaceAnimation();
    space_offset_.X(0);
    outgoing_offset_.X(0);
    outgoing_space_.Visibility(Visibility::Collapsed);
    outgoing_space_.Child(nullptr);
    snapshot_space_.clear();
    content_.Opacity(1);
  }

  void BlockSpacePointerInput() {
    if (!space_motion_hit_test_)
      space_motion_hit_test_ = content_.IsHitTestVisible();
    content_.IsHitTestVisible(false);
  }

  enum class SpaceSlide { kSelect, kAccept, kReturn };

  void AnimateSpace(int direction,
                    double progress = 0,
                    SpaceSlide mode = SpaceSlide::kSelect) {
    const bool returning = mode == SpaceSlide::kReturn;
    const bool accepting = mode == SpaceSlide::kAccept;
    const bool tracking = mode != SpaceSlide::kSelect;
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double remaining = returning ? progress : 1 - progress;
    if (!SidebarAnimationsEnabled() || viewport_.ActualWidth() <= 0 ||
        remaining <= 0) {
      ApplyRowMotion();
      StopSpaceMotion();
      return;
    }
    try {
      BlockSpacePointerInput();
      // The footer remains still; only the current Space's clipped content
      // moves. A later selection stops this transition before publishing its
      // own rows.
      SidebarRowTransitions(rows_, false);
      SidebarRowTransitions(essentials_, false);
      SidebarRowTransitions(content_, false);
      space_motion_ = Storyboard();
      DoubleAnimation slide;
      const double span = direction * viewport_.ActualWidth();
      const auto duration =
          std::chrono::milliseconds(std::lround(240 * remaining));
      slide.From(box_value((tracking ? -progress : 1 - progress) * span)
                     .as<Windows::Foundation::IReference<double>>());
      slide.To(box_value(accepting ? -span : 0.0)
                   .as<Windows::Foundation::IReference<double>>());
      slide.Duration({duration, DurationType::TimeSpan});
      CubicEase ease;
      ease.EasingMode(EasingMode::EaseOut);
      slide.EasingFunction(ease);
      Storyboard::SetTarget(slide, space_offset_);
      Storyboard::SetTargetProperty(slide, L"X");
      space_motion_.Children().Append(slide);
      DoubleAnimation outgoing;
      outgoing.From(box_value((tracking ? 1 - progress : -progress) * span)
                        .as<Windows::Foundation::IReference<double>>());
      outgoing.To(box_value(accepting   ? 0.0
                            : returning ? span
                                        : -span)
                      .as<Windows::Foundation::IReference<double>>());
      outgoing.Duration({duration, DurationType::TimeSpan});
      outgoing.EasingFunction(ease);
      Storyboard::SetTarget(outgoing, outgoing_offset_);
      Storyboard::SetTargetProperty(outgoing, L"X");
      space_motion_.Children().Append(outgoing);
      const auto generation = space_motion_generation_;
      space_motion_completed_ = space_motion_.Completed(
          [this, generation, lifetime = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                       auto&&) {
            if (!lifetime.expired() && generation == space_motion_generation_ &&
                !swipe_) {
              StopSpaceMotion();
              ApplyRowMotion();
            }
          });
      space_motion_.Begin();
    } catch (const hresult_error&) {
      StopSpaceMotion();
      ApplyRowMotion();
    } catch (...) {
      StopSpaceMotion();
      ApplyRowMotion();
      throw;
    }
  }

  Grid SnapshotClearDivider(const RowControls& current) const {
    Grid copy;
    copy.MinHeight(current.root.MinHeight());
    copy.Margin(current.root.Margin());
    if (current.root.ActualHeight() > 0)
      copy.Height(current.root.ActualHeight());
    Border line;
    line.Height(clear_line_.Height());
    line.VerticalAlignment(clear_line_.VerticalAlignment());
    line.Background(clear_line_.Background());
    ScaleTransform scale;
    scale.ScaleX(clear_line_scale_.ScaleX());
    line.RenderTransform(scale);
    copy.Children().Append(line);
    auto button = style_.MakeButton(L"Clear");
    button.MinHeight(clear_.MinHeight());
    button.Width(clear_.Width());
    button.Height(clear_.Height());
    button.Padding(clear_.Padding());
    button.Foreground(clear_.Foreground());
    button.Background(clear_.Background());
    button.HorizontalAlignment(clear_.HorizontalAlignment());
    button.VerticalAlignment(clear_.VerticalAlignment());
    button.Opacity(clear_.Opacity());
    button.Visibility(clear_.Visibility());
    button.IsEnabled(clear_.IsEnabled());
    const auto label = clear_.Content().as<Grid>();
    const auto symbol = label.Children().GetAt(0).as<FontIcon>();
    const auto title = label.Children().GetAt(1).as<TextBlock>();
    auto content =
        Label(symbol.Glyph().c_str(), title.Text().c_str()).as<Grid>();
    content.Children().GetAt(0).as<FontIcon>().FontSize(symbol.FontSize());
    const auto text = content.Children().GetAt(1).as<TextBlock>();
    text.FontSize(title.FontSize());
    text.FontWeight(title.FontWeight());
    button.Content(content);
    copy.Children().Append(button);
    MakeDragVisualInert(copy);
    return copy;
  }

  StackPanel BuildSpaceSnapshot(const SidebarSpaces& source) {
    // The inactive manager column is unmeasured. Use the live sidebar's
    // clipping, palette and browser-only controls for both panes.
    const double width = source.scroll_.ActualWidth();
    double height = source.scroll_.ActualHeight();
    StackPanel snapshot;
    snapshot.Spacing(0);
    Grid essentials;
    essentials.ColumnSpacing(8);
    essentials.RowSpacing(8);
    const size_t count =
        std::ranges::count(last_, SidebarRowKind::kEssential, &Row::kind);
    const size_t columns = std::clamp(count, size_t{1}, size_t{4});
    for (size_t i = 0; i < columns; ++i)
      essentials.ColumnDefinitions().Append(ColumnDefinition());
    for (size_t i = 0; i < count; i += columns)
      essentials.RowDefinitions().Append(RowDefinition());
    size_t index = 0;
    for (const auto& row : last_) {
      if (row.kind != SidebarRowKind::kEssential)
        continue;
      RowControls visual;
      visual.button = style_.MakeButton(hstring(row.title));
      InitializeTabBodyBrushes(visual);
      EssentialVisual(row, visual);
      const auto button = visual.button;
      Grid::SetColumn(button, static_cast<int>(index % columns));
      Grid::SetRow(button, static_cast<int>(index / columns));
      essentials.Children().Append(button);
      ++index;
    }
    if (!count)
      essentials.Children().Append(
          EmptyPlacement(PinnedTabPlacement::kEssentials));
    essentials.Margin(essentials_group_.Margin());
    snapshot.Children().Append(essentials);
    const auto space = std::ranges::find(last_, SelectedSpaceID(), &Row::id);
    // Manager columns always expose their pins. The footer carries each
    // Space's actual browser disclosure state, including unvisited Spaces.
    const bool collapsed =
        space != last_.end() &&
        (this == &source
             ? space->collapsed
             : std::ranges::find(source.collapsed_pins_, space->id) !=
                   source.collapsed_pins_.end());
    if (space != last_.end()) {
      auto heading = style_.MakeButton(hstring(space->title));
      StyleHeading(heading);
      auto header = *space;
      header.collapsed = collapsed;
      const auto visual = MakeSpaceHeading(header, heading);
      PresentSpaceHeading(visual, false, false);
      if (this == &source && space_heading_visual_) {
        visual->icon.Opacity(space_heading_visual_->icon.Opacity());
        visual->chevron.Opacity(space_heading_visual_->chevron.Opacity());
        visual->rotation.Angle(space_heading_visual_->rotation.Angle());
      }
      heading.Content(visual->label);
      Grid heading_row;
      heading_row.Margin(heading_row_.Margin());
      heading_row.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition settings_column;
      settings_column.Width({28, GridUnitType::Pixel});
      heading_row.ColumnDefinitions().Append(settings_column);
      heading_row.Children().Append(heading);
      auto settings = style_.MakeButton(L"Space Settings", true);
      settings.Content(Glyph(L"\uE712", 14));
      settings.VerticalAlignment(space_settings_.VerticalAlignment());
      settings.Visibility(source.space_settings_.Visibility());
      settings.IsEnabled(source.space_settings_.IsEnabled());
      settings.Opacity(source.space_settings_.Opacity());
      settings.Background(source.space_settings_.Background());
      Grid settings_presentation;
      settings_presentation.Children().Append(settings);
      if (HeadingFocused(space_settings_) &&
          space_settings_.UseSystemFocusVisuals()) {
        Border primary, secondary;
        primary.BorderBrush(space_settings_.FocusVisualPrimaryBrush());
        primary.BorderThickness(space_settings_.FocusVisualPrimaryThickness());
        primary.Margin(space_settings_.FocusVisualMargin());
        primary.CornerRadius(space_settings_.CornerRadius());
        secondary.BorderBrush(space_settings_.FocusVisualSecondaryBrush());
        secondary.BorderThickness(
            space_settings_.FocusVisualSecondaryThickness());
        secondary.CornerRadius(space_settings_.CornerRadius());
        primary.Child(secondary);
        primary.Visibility(space_settings_.Visibility());
        primary.Opacity(space_settings_.Opacity());
        settings_presentation.Children().Append(primary);
      }
      Grid::SetColumn(settings_presentation, 1);
      heading_row.Children().Append(settings_presentation);
      snapshot.Children().Append(heading_row);
    }
    // The destination may have a different number of Essential rows.
    const Windows::Foundation::Size available{
        static_cast<float>(width), std::numeric_limits<float>::infinity()};
    if (this != &source) {
      snapshot.Measure(available);
      height = std::max(
          0.0, source.viewport_.ActualHeight() - snapshot.DesiredSize().Height);
    }
    StackPanel snapshot_rows;
    snapshot_rows.Spacing(list_content_.Spacing());
    snapshot_rows.Margin(list_content_.Margin());
    if (!status_.Text().empty()) {
      TextBlock status;
      status.Text(status_.Text());
      status.Foreground(style_.secondary());
      status.FontSize(12);
      status.Margin(status_.Margin());
      status.TextWrapping(TextWrapping::Wrap);
      snapshot_rows.Children().Append(status);
    }
    StackPanel rows;
    rows.Spacing(rows_.Spacing());
    const bool has_pins = std::ranges::any_of(last_, [](const Row& row) {
      return IsReturnPin(row) || row.kind == SidebarRowKind::kFolder;
    });
    if (!has_pins && space != last_.end() && !collapsed)
      // Use the browser's drop area height, including its extra row spacing.
      rows.Children().Append(source.EmptyPlacement(PinnedTabPlacement::kPins));
    bool pins_end = !collapsed && !!pins_end_slot_;
    const bool has_divider = std::ranges::any_of(last_, [](const Row& row) {
      return row.kind == SidebarRowKind::kDivider;
    });
    // Empty manager columns omit both the divider and New Tab.
    if (this != &source && !has_divider) {
      Grid divider;
      divider.MinHeight(20);
      divider.Margin({10, 0, 10, 0});
      Border line;
      line.Height(0.5);
      line.VerticalAlignment(VerticalAlignment::Center);
      line.Background(style_.divider());
      divider.Children().Append(line);
      rows.Children().Append(divider);
      rows.Children().Append(style_.NewTabButton());
    }
    bool skip_pins = collapsed && has_divider;
    // The preview is clipped and cannot scroll. Do not construct controls
    // for the entire tail of a large Space on the first wheel sample.
    const double end = height + SnapshotScrollOffset(
                                    source, std::numeric_limits<double>::max());
    size_t visible_rows = 0;
    for (const auto& row : last_) {
      if (row.kind == SidebarRowKind::kDivider)
        skip_pins = false;
      if (skip_pins)
        continue;
      if (this != &source && visible_rows * appearance::kTabRowHeight > end)
        break;
      if (IsPinnedPinRow(row) || row.kind == SidebarRowKind::kFolder ||
          row.kind == SidebarRowKind::kSplit)
        ++visible_rows;
      const auto& current = controls_[&row - last_.data()];
      if (pins_end && row.kind == SidebarRowKind::kDivider) {
        Grid slot;
        slot.Height(0);
        rows.Children().Append(slot);
        pins_end = false;
      }
      if (IsPinnedPinRow(row)) {
        RowControls visual;
        rows.Children().Append(TabRow(row, visual, false));
        visual.hovered = current.hovered;
        visual.return_hovered = current.return_hovered;
        RefreshTabVisual(row, visual, false);
        if (visual.close && current.close) {
          visual.close.Opacity(current.close.Opacity());
          visual.close.IsEnabled(current.close.IsEnabled());
        }
        if (current.pin_return &&
            current.pin_return.Visibility() == Visibility::Visible) {
          Border favicon;
          favicon.Width(current.pin_return.Width());
          favicon.Height(current.pin_return.Height());
          favicon.Margin(current.pin_return.Margin());
          favicon.CornerRadius(current.pin_return.CornerRadius());
          favicon.HorizontalAlignment(current.pin_return.HorizontalAlignment());
          favicon.VerticalAlignment(current.pin_return.VerticalAlignment());
          favicon.Opacity(current.pin_return.Opacity());
          favicon.Background(current.pin_return.IsPressed() ? style_.pressed()
                             : current.return_hovered
                                 ? style_.hover()
                                 : current.pin_return.Background());
          const auto icon = icons_.Make(row.id, 0, row.ticket, row.icon, 16,
                                        style_.secondary());
          icon.HorizontalAlignment(HorizontalAlignment::Center);
          icon.VerticalAlignment(VerticalAlignment::Center);
          favicon.Child(icon);
          visual.root.Children().Append(favicon);
        }
      } else if (row.kind == SidebarRowKind::kFolder) {
        auto folder = FolderButton(row, false);
        RowControls visual;
        RefreshDisclosure(row, visual, folder, false, false);
        visual.folder_icon->Palette(style_.primary(), source.folder_surface_);
        if (current.folder_icon)
          SidebarIcons::FreezeFolder(current.folder_icon, visual.folder_icon);
        rows.Children().Append(folder);
      } else if (row.kind == SidebarRowKind::kSplit) {
        RowControls visual;
        rows.Children().Append(SplitRow(row, visual, false));
        visual.hovered = current.hovered;
        visual.pane_visuals.resize(row.panes.size());
        for (size_t i = 0; i < row.panes.size(); ++i)
          visual.pane_buttons[i].Content(
              RefreshSplitLabel(visual.pane_visuals[i], row.panes[i].id,
                                row.panes[i].ticket, row.panes[i].title));
        if (pinned())
          RefreshSplitVisual(row, visual);
      } else if (row.kind == SidebarRowKind::kDivider) {
        rows.Children().Append(SnapshotClearDivider(current));
        // Manager projections omit the browser's New Tab command.
        if (this != &source && !std::ranges::any_of(last_, [](const Row& item) {
              return item.kind == SidebarRowKind::kNewTab;
            })) {
          rows.Children().Append(style_.NewTabButton());
        }
      } else if (row.kind == SidebarRowKind::kNewTab) {
        rows.Children().Append(style_.NewTabButton());
      }
    }
    snapshot_rows.Children().Append(rows);
    TranslateTransform scrolled;
    if (this != &source)
      snapshot_rows.Measure(available);
    scrolled.Y(-SnapshotScrollOffset(
        source, snapshot_rows.DesiredSize().Height - height));
    snapshot_rows.RenderTransform(scrolled);
    Border clipped_rows;
    clipped_rows.Height(height);
    RectangleGeometry clip;
    clip.Rect({0, 0, static_cast<float>(width), static_cast<float>(height)});
    clipped_rows.Clip(clip);
    clipped_rows.Child(snapshot_rows);
    snapshot.Children().Append(clipped_rows);
    MakeDragVisualInert(snapshot);
    return snapshot;
  }

  void SnapshotSpace() {
    ShowSpaceSnapshot(BuildSpaceSnapshot(*this), SelectedSpaceID());
  }

  void ShowSpaceSnapshot(const UIElement& snapshot, const std::string& id) {
    snapshot_space_ = id;
    outgoing_space_.Width(viewport_.ActualWidth());
    outgoing_space_.HorizontalAlignment(HorizontalAlignment::Left);
    outgoing_space_.Child(snapshot);
    outgoing_space_.Visibility(Visibility::Visible);
  }

  void EssentialVisual(const Row& row, RowControls& control) const {
    const auto& button = control.button;
    button.Height(52);
    button.CornerRadius(Radius(12));
    button.HorizontalContentAlignment(HorizontalAlignment::Center);
    button.VerticalContentAlignment(VerticalAlignment::Center);
    if (Renaming(row.id))
      button.Content(nullptr);
    else {
      const auto icon =
          icons_.Refresh(control.essential_icon, row.id, 0, row.ticket,
                         row.icon, 24, style_.secondary());
      if (button.Content() != icon)
        button.Content(icon);
    }
    if (row.quick_view && control.quick_view) {
      const auto icon = icons_.Refresh(control.quick_view_icon,
                                       PinnedSidebarQuickViewID(row.id), 0,
                                       row.ticket, L"", 16, style_.primary());
      if (control.quick_view.Content() != icon)
        control.quick_view.Content(icon);
    }

    UpdateEssentialBrushes(row, control);
  }

  static void PresentAwayHint(const std::shared_ptr<AwayPinVisual>& visual,
                              bool hint,
                              bool animate) {
    if (!visual || (animate && visual->hint == hint))
      return;
    const Windows::Foundation::Numerics::float3 title{hint ? -9.0f : 0.0f,
                                                      hint ? -7.0f : 0.0f, 0};
    const Windows::Foundation::Numerics::float3 subtitle{
        hint ? -9.0f : 0.0f, hint ? 9.0f : 37.0f, 0};
    if (animate && SidebarAnimationsEnabled()) {
      visual->title_motion =
          SidebarSpringTranslation(visual->title, title, 0.24, 0.9f);
      visual->subtitle_motion =
          SidebarSpringTranslation(visual->subtitle, subtitle, 0.24, 0.9f);
      SidebarOpacity(visual->slash, hint ? 0 : 1);
      SidebarOpacity(visual->subtitle, hint ? 1 : 0);
    } else {
      if (visual->title_motion)
        visual->title.StopAnimation(visual->title_motion);
      if (visual->subtitle_motion)
        visual->subtitle.StopAnimation(visual->subtitle_motion);
      visual->title_motion = visual->subtitle_motion = nullptr;
      visual->title.Translation(title);
      visual->subtitle.Translation(subtitle);
      visual->slash.OpacityTransition(nullptr);
      visual->subtitle.OpacityTransition(nullptr);
      visual->slash.Opacity(hint ? 0 : 1);
      visual->subtitle.Opacity(hint ? 1 : 0);
    }
    Automation::AutomationProperties::SetAccessibilityView(
        visual->subtitle, hint ? Automation::Peers::AccessibilityView::Content
                               : Automation::Peers::AccessibilityView::Raw);
    visual->hint = hint;
  }

  std::shared_ptr<AwayPinVisual> MakeAwayPinVisual() const {
    auto visual = std::make_shared<AwayPinVisual>();
    ColumnDefinition slash;
    slash.Width({9, GridUnitType::Pixel});
    visual->root.ColumnDefinitions().Append(slash);
    visual->root.ColumnDefinitions().Append(ColumnDefinition());
    visual->root.Height(37);
    visual->slash.Text(L"/");
    visual->slash.FontSize(17);
    visual->slash.FontWeight(Windows::UI::Text::FontWeights::Medium());
    visual->slash.Foreground(style_.tertiary());
    visual->slash.VerticalAlignment(VerticalAlignment::Center);
    Automation::AutomationProperties::SetAccessibilityView(
        visual->slash, Automation::Peers::AccessibilityView::Raw);
    visual->root.Children().Append(visual->slash);
    visual->title.FontSize(13);
    visual->title.TextTrimming(TextTrimming::CharacterEllipsis);
    visual->title.VerticalAlignment(VerticalAlignment::Center);
    visual->subtitle.Text(L"Back to pinned URL");
    visual->subtitle.FontSize(11);
    visual->subtitle.Foreground(style_.secondary());
    visual->subtitle.TextTrimming(TextTrimming::CharacterEllipsis);
    visual->subtitle.VerticalAlignment(VerticalAlignment::Center);
    for (const auto& text : {visual->title, visual->subtitle}) {
      Grid::SetColumn(text, 1);
      visual->root.Children().Append(text);
    }
    RectangleGeometry clip;
    visual->root.Clip(clip);
    visual->root.SizeChanged([clip](auto&&, const SizeChangedEventArgs& args) {
      const auto size = args.NewSize();
      clip.Rect({0, 0, size.Width, size.Height});
    });
    PresentAwayHint(visual, false, false);
    return visual;
  }

  bool RowAway(const Row& row) const {
    return IsReturnPin(row) && (row.away || PinnedReturnToken(row.id));
  }

  void InitializeTabBodyBrushes(RowControls& control) const {
    control.body_hover_brush = SolidColorBrush(style_.clear().Color());
    control.body_pressed_brush = SolidColorBrush(style_.clear().Color());
    control.button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                                      control.body_hover_brush);
    control.button.Resources().Insert(box_value(L"ButtonBackgroundPressed"),
                                      control.body_pressed_brush);
  }

  void UpdateEssentialBrushes(const Row& row, RowControls& control) const {
    if (!control.button)
      return;
    if (!control.essential_fill) {
      const auto make = [] {
        LinearGradientBrush brush;
        brush.StartPoint({0, 0});
        brush.EndPoint({1, 1});
        for (int i = 0; i < 4; ++i) {
          GradientStop stop;
          stop.Offset(i / 3.0);
          brush.GradientStops().Append(stop);
        }
        return brush;
      };
      control.essential_fill = make();
      control.essential_hover = make();
      control.essential_pressed = make();
      control.essential_outline = make();
      auto resources = control.button.Resources();
      resources.Insert(box_value(L"ButtonBackgroundPointerOver"),
                       control.essential_hover);
      resources.Insert(box_value(L"ButtonBackgroundPressed"),
                       control.essential_pressed);
      for (const auto* key :
           {L"ButtonBorderBrushPointerOver", L"ButtonBorderBrushPressed",
            L"ButtonBorderBrushDisabled"})
        resources.Insert(box_value(key), control.essential_outline);
      control.button.Background(control.essential_fill);
      control.button.BorderBrush(control.essential_outline);
      control.button.BorderThickness({2, 2, 2, 2});
    }
    const auto rgb = [](Windows::UI::Color c) {
      return essential::RGB{c.R / 255.0, c.G / 255.0, c.B / 255.0};
    };
    const auto color = [](essential::RGB c) {
      return Windows::UI::Color{255, Byte(c.r), Byte(c.g), Byte(c.b)};
    };
    const auto primary = rgb(style_.primary().Color());
    const auto background = rgb(folder_surface_);
    const bool dark = essential::Luminance(primary) > .5;
    const auto palette = SidebarIcons::Palette(control.essential_icon);
    const auto neutral = essential::Mix(
        background, primary, style_.essential_selected().Color().A / 255.0);
    for (size_t i = 0; i < 4; ++i) {
      auto fill = style_.row_hover().Color(),
           hover = style_.essential_hover().Color(),
           pressed = style_.essential_pressed().Color(),
           outline = style_.clear().Color();
      if (!row.selected && InBatch(row.id)) {
        fill = hover = style_.primary().Color();
        fill.A = hover.A = 36;
      }
      if (row.selected) {
        const bool tinted = !style_.high_contrast() && !palette.empty();
        const auto accent =
            tinted ? essential::Adapt(palette[std::min(palette.size() - 1,
                                                       i * palette.size() / 4)],
                                      dark)
                   : primary;
        const auto surface =
            tinted ? essential::Mix(neutral, accent, dark ? .20 : .12)
                   : neutral;
        fill = hover = pressed = color(surface);
        outline =
            color(style_.high_contrast() ? primary
                                         : essential::Outline(accent, surface));
      }
      control.essential_fill.GradientStops().GetAt(i).Color(fill);
      control.essential_hover.GradientStops().GetAt(i).Color(hover);
      control.essential_pressed.GradientStops().GetAt(i).Color(pressed);
      control.essential_outline.GradientStops().GetAt(i).Color(outline);
    }
    SetTabStatus(control.button, row.id, row.selected);
  }

  void UpdateTabBodyBrushes(RowControls& control, bool hover) const {
    if (control.body_hover_brush)
      control.body_hover_brush.Color(
          (hover ? style_.hover() : style_.clear()).Color());
    if (control.body_pressed_brush)
      control.body_pressed_brush.Color(
          (hover ? style_.pressed() : style_.clear()).Color());
  }

  void RefreshTabVisual(const Row& row,
                        RowControls& control,
                        bool animate = true) const {
    if (!control.root || !control.button)
      return;
    const bool away = RowAway(row);
    const bool close =
        control.close && control.close.Visibility() == Visibility::Visible;
    const double trailing = close ? 40 : 10;
    control.button.Margin(
        {away ? 37.0 : 0.0, 0, away && close ? 30.0 : 0.0, 0});
    control.button.Padding({away ? 0.0 : 10.0, 0, away ? 10 : trailing, 0});
    control.button.CornerRadius(
        Radius(away ? appearance::kSidebarButtonCornerRadius
                    : appearance::kTabRowCornerRadius));
    const bool body_hover = away && !row.selected && !InBatch(row.id);
    UpdateTabBodyBrushes(control, body_hover);
    if (away) {
      if (!control.away_visual) {
        control.away_visual = MakeAwayPinVisual();
      }
      const auto& visual = control.away_visual;
      visual->title.Text(Renaming(row.id) ? L"" : hstring(row.title));
      visual->title.FontWeight(row.selected
                                   ? Windows::UI::Text::FontWeights::Medium()
                                   : Windows::UI::Text::FontWeights::Normal());
      const bool hint = control.return_hovered && !Renaming(row.id) &&
                        !(drag_ && drag_->id == row.id);
      PresentAwayHint(visual, hint, animate);
      const bool replace_content = control.button.Content() != visual->root;
      if (replace_content) {
        control.button.Content(visual->root);
      }
    } else {
      if (control.away_visual)
        PresentAwayHint(control.away_visual, false, false);
      control.away_visual.reset();
      const auto content = RefreshTabLabel(control.tab, row.id, row.ticket,
                                           Renaming(row.id) ? L"" : row.title,
                                           row.icon, row.selected);
      if (control.button.Content() != content)
        control.button.Content(content);
    }
    control.button.Background(style_.clear());
    if (animate)
      SidebarHoverTransition(control.root);
    else
      control.root.BackgroundTransition(nullptr);
    control.root.Background(row.selected ? style_.selected()
                            : InBatch(row.id)
                                ? Brush(style_.primary().Color(), 0.10)
                            : control.hovered && !away ? style_.row_hover()
                                                       : style_.clear());
    control.root.CornerRadius(Radius(appearance::kTabRowCornerRadius));
  }

  static void MakeDragVisualInert(const UIElement& element) {
    element.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        element, Automation::Peers::AccessibilityView::Raw);
    if (const auto control = element.try_as<Control>())
      control.IsTabStop(false);
    if (const auto panel = element.try_as<Panel>()) {
      for (const auto& child : panel.Children())
        MakeDragVisualInert(child);
      return;
    } else if (const auto viewbox = element.try_as<Viewbox>()) {
      if (const auto child = viewbox.Child())
        MakeDragVisualInert(child);
      return;
    } else if (const auto border = element.try_as<Border>()) {
      if (const auto child = border.Child())
        MakeDragVisualInert(child);
      return;
    } else if (const auto content = element.try_as<ContentControl>()) {
      if (const auto child = content.Content().try_as<UIElement>()) {
        MakeDragVisualInert(child);
        return;
      }
    }
    for (int i = 0; i < VisualTreeHelper::GetChildrenCount(element); ++i) {
      if (const auto child =
              VisualTreeHelper::GetChild(element, i).try_as<UIElement>())
        MakeDragVisualInert(child);
    }
  }

  FrameworkElement EmptyPlacement(PinnedTabPlacement placement) const {
    const bool essential = placement == PinnedTabPlacement::kEssentials;
    TextBlock label;
    label.Text(essential ? L"Drag tabs here for Essentials"
                         : L"Drag tabs here to pin");
    label.FontSize(11);
    label.Foreground(style_.tertiary());
    label.HorizontalAlignment(HorizontalAlignment::Center);
    label.VerticalAlignment(VerticalAlignment::Center);
    GroupItem area;
    area.Template(group_template_);
    area.Height(essential ? 52
                          : 37 + (manager_space_.empty() ? rows_.Spacing() : 0));
    area.CornerRadius(Radius(12));
    area.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    area.VerticalContentAlignment(VerticalAlignment::Stretch);
    area.Background(essential ? style_.empty_essentials() : style_.clear());
    area.Content(label);
    area.IsTabStop(false);
    area.IsHitTestVisible(false);
    Name(area, essential ? L"Essentials drop area" : L"Pins drop area");
    return area;
  }

  double SnapshotScrollOffset(const SidebarSpaces& source,
                              double maximum) const {
    // An inactive manager column supplies rows, never the browser's scroll.
    return this == &source
               ? scroll_.VerticalOffset()
               : source.scroll_positions_.Restore(SelectedSpaceID(), maximum);
  }

  void SelectScrollSpace(const std::string& space, bool reset) {
    if (!reset && scroll_space_ == space)
      return;
    if (reset)
      scroll_positions_.Reset();
    else
      SaveScroll();
    scroll_space_ = space;
    PrepareScrollRestore();
  }

  void SaveScroll() {
    if (scroll_presented_ && scroll_restored_ && scroll_.ViewportHeight() > 0 &&
        !AtRetiredScrollOffset())
      scroll_positions_.Save(scroll_space_, scroll_.VerticalOffset());
  }

  bool AtRetiredScrollOffset() const {
    return retired_scroll_offset_ &&
           std::abs(scroll_.VerticalOffset() - *retired_scroll_offset_) <= 0.5;
  }

  void ScrollViewChanged(bool final) {
    // A provider can publish a cancelled offset after the next list has
    // settled. It cannot authorize a save or complete a different request.
    if (AtRetiredScrollOffset()) {
      retired_scroll_offset_.reset();
      if (scroll_destination_)
        FinishScrollRestore(false);
      else if (scroll_restored_)
        PrepareScrollRestore();
    } else if (scroll_destination_) {
      FinishScrollRestore(final);
    }
  }

  void ShowScrollList(bool visible) {
    // Space motion and sidebar dismissal gate input on their own ancestors.
    list_viewport_.IsHitTestVisible(visible);
    list_viewport_.Opacity(visible ? 1 : 0);
  }

  void StopScrollDeadline() {
    if (const auto timer = std::exchange(scroll_deadline_, nullptr))
      timer.Stop();
  }

  void WatchScrollRestore() {
    if (scroll_deadline_)
      return;
    // A collapsed or remeasured viewer can accept ChangeView and never
    // signal completion. Bound each wait without polling or replaying it.
    scroll_deadline_ = viewport_.DispatcherQueue().CreateTimer();
    scroll_deadline_.IsRepeating(false);
    scroll_deadline_.Interval(std::chrono::milliseconds(250));
    scroll_deadline_.Tick([this, life = std::weak_ptr<int>(lifetime_)](
                              const auto& timer, auto&&) {
      if (life.expired() || timer != scroll_deadline_)
        return;
      StopScrollDeadline();
      if (scroll_destination_) {
        if (std::abs(scroll_.VerticalOffset() - *scroll_destination_) > 0.5)
          retired_scroll_offset_ = scroll_destination_;
        FinishScrollRestore(true);
      } else if (scroll_pending_) {
        // No usable measurement. Leave the viewer accessible and the
        // previously saved position intact until the next presentation.
        scroll_pending_ = false;
        ShowScrollList(true);
      }
    });
    scroll_deadline_.Start();
  }

  void PrepareScrollRestore(bool unloaded = false) {
    scroll_restored_ = false;
    scroll_pending_ = scroll_presented_ && !scroll_space_.empty() &&
                      scroll_positions_.Connect();
    // Only a live viewer may still deliver the outgoing request normally.
    // On remount measure the current Space without waiting for an old event.
    if (unloaded || !scroll_pending_) {
      StopScrollDeadline();
      if (scroll_destination_)
        retired_scroll_offset_ =
            std::exchange(scroll_destination_, std::nullopt);
      ShowScrollList(true);
      return;
    }
    if (!scroll_destination_) {
      StopScrollDeadline();
      if (scroll_.IsLoaded())
        WatchScrollRestore();
    }
    ShowScrollList(false);
    scroll_.InvalidateMeasure();
  }

  // LayoutUpdated runs before the queued cue refresh. A retained viewer can
  // still report the previous extent while its new content is being arranged.
  void RestoreScrollAfterLayout() {
    if (scroll_destination_ || !scroll_.IsLoaded())
      return;
    const double height = scroll_.ViewportHeight();
    const double maximum = scroll_.ScrollableHeight();
    const double content = list_content_.ActualHeight();
    const double offset = scroll_.VerticalOffset();
    if (!(height > 0 && content >= 0 && maximum >= 0) ||
        !std::isfinite(height + maximum + content + offset) ||
        std::abs(std::max(0.0, content - height) - maximum) > 1) {
      WatchScrollRestore();
      return;
    }
    StopScrollDeadline();
    scroll_pending_ = false;
    const double target = scroll_positions_.Restore(scroll_space_, maximum);
    if (std::abs(offset - target) <= 0.5) {
      if (AtRetiredScrollOffset())
        retired_scroll_offset_.reset();
      scroll_restored_ = true;
      ShowScrollList(true);
      return;
    }
    // Some providers apply even a nonanimated request asynchronously.
    // Keep the outgoing offset out of the incoming list's first frame.
    const auto life = std::weak_ptr<int>(lifetime_);
    scroll_destination_ = target;
    ShowScrollList(false);
    bool accepted = false;
    try {
      accepted = scroll_.ChangeView(nullptr, target, nullptr, true);
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
    if (!life.expired() && scroll_destination_ == target)
      FinishScrollRestore(!accepted);
  }

  void FinishScrollRestore(bool final) {
    const bool reached =
        std::abs(scroll_.VerticalOffset() - *scroll_destination_) <= 0.5;
    if (!reached && !final) {
      WatchScrollRestore();
      return;
    }
    StopScrollDeadline();
    if (reached && AtRetiredScrollOffset())
      retired_scroll_offset_.reset();
    scroll_destination_.reset();
    if (scroll_pending_) {
      // The receipt belongs to the outgoing list. Measure the successor
      // before comparing offsets and never save this as its position.
      WatchScrollRestore();
      scroll_.InvalidateMeasure();
      return;
    }
    scroll_restored_ = reached && scroll_presented_ && !scroll_space_.empty();
    ShowScrollList(true);
  }

  struct RevealTarget {
    std::string id;
    std::wstring title;
    Grid root;
    Button focus;
  };

  struct RevealScroll {
    std::string id;
    HWND owner;
    weak_ref<Grid> root;
    weak_ref<Button> button;
    double start, destination, height, maximum;
    HWND focus_site;
  };

  bool RevealAvailable() const {
    return manager_space_.empty() && active_ && !drag_ && !inline_rename_ &&
           !name_dialog_ && folder_preview_ && !FolderEditing() &&
           viewport_.IsLoaded() &&
           viewport_.Visibility() == Visibility::Visible;
  }

  std::optional<RevealTarget> SelectedRevealTarget() const {
    if (last_.size() != controls_.size())
      return std::nullopt;
    std::optional<RevealTarget> target;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kEssential && row.selected)
        return std::nullopt;
      const bool split = row.kind == SidebarRowKind::kSplit;
      if (!split && row.kind != SidebarRowKind::kPin &&
          row.kind != SidebarRowKind::kFolderTab &&
          row.kind != SidebarRowKind::kRegular)
        continue;
      Button focus = control.button;
      const auto* title = &row.title;
      bool selected = row.selected;
      if (split) {
        size_t selected_panes = 0;
        for (size_t pane = 0; pane < row.panes.size(); ++pane) {
          if (row.panes[pane].selected) {
            if (++selected_panes != 1 || pane >= control.pane_buttons.size())
              return std::nullopt;
            selected = true;
            title = &row.panes[pane].title;
            focus = control.pane_buttons[pane];
          }
        }
      }
      if (!selected)
        continue;
      if (target || row.id.empty() || !control.root || !focus ||
          !focus.IsEnabled() ||
          control.root.Visibility() != Visibility::Visible)
        return std::nullopt;
      target = RevealTarget{row.id, *title, control.root, focus};
    }
    return target;
  }

  static bool MeasuredRevealBounds(const Windows::Foundation::Rect& bounds,
                                   double height) {
    return std::isfinite(height) && height > 0 && std::isfinite(bounds.X) &&
           std::isfinite(bounds.Y) && std::isfinite(bounds.Width) &&
           std::isfinite(bounds.Height) && bounds.Width > 0 &&
           bounds.Height > 0 && std::isfinite(bounds.X + bounds.Width) &&
           std::isfinite(bounds.Y + bounds.Height);
  }

  static int RevealDirection(const Windows::Foundation::Rect& bounds,
                             double height) {
    if (!MeasuredRevealBounds(bounds, height))
      return 0;
    if (bounds.Y + bounds.Height <= 0)
      return -1;
    if (bounds.Y >= height)
      return 1;
    return 0;
  }

  void QueueScrollRefresh() {
    if (scroll_refresh_queued_)
      return;
    scroll_refresh_queued_ = true;
    if (!viewport_.DispatcherQueue().TryEnqueue(
            [this, lifetime = std::weak_ptr<int>(lifetime_)] {
              if (lifetime.expired())
                return;
              scroll_refresh_queued_ = false;
              // A coalesced event can be inferred only at the destination.
              if (scroll_destination_)
                FinishScrollRestore(false);
              RefreshScrollControls();
              if (!lifetime.expired() && folder_preview_)
                folder_preview_->Reposition();
            })) {
      scroll_refresh_queued_ = false;
    }
  }

  void RefreshScrollControls() {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    if (drag_ && drag_->geometry_refreshing) {
      drag_->geometry_pending = true;
      return;
    }
    const auto show = [](const UIElement& item, bool visible) {
      const auto value = visible ? Visibility::Visible : Visibility::Collapsed;
      if (item.Visibility() != value)
        item.Visibility(value);
    };
    try {
      CompleteCommittedPreview();
      RefreshDragGeometry();
      if (lifetime.expired())
        return;
      UpdatePinsEndGeometry();
      const double height = scroll_.ViewportHeight();
      const double offset = scroll_.VerticalOffset();
      const double maximum = scroll_.ScrollableHeight();
      const bool valid = RevealAvailable() && std::isfinite(height) &&
                         height > 0 && std::isfinite(offset) &&
                         std::isfinite(maximum) && maximum > 0.5;
      show(scroll_above_, valid && offset > 0.5);
      show(scroll_below_, valid && maximum - offset > 0.5);
      const auto target = valid ? SelectedRevealTarget() : std::nullopt;
      const auto bounds =
          target ? target->root.TransformToVisual(scroll_).TransformBounds(
                       {0, 0, static_cast<float>(target->root.ActualWidth()),
                        static_cast<float>(target->root.ActualHeight())})
                 : Windows::Foundation::Rect{};
      const int edge = target ? RevealDirection(bounds, height) : 0;
      if (reveal_scroll_ && !CurrentReveal(target))
        CancelRevealScroll();
      if (reveal_scroll_ && !reveal_timer_ &&
          std::abs(offset - reveal_scroll_->destination) <= 1) {
        const HWND site = reveal_scroll_->focus_site;
        CancelRevealScroll();
        if (site && GetFocus() == site && !edge &&
            MeasuredRevealBounds(bounds, height) && !GetCapture() &&
            viewport_.XamlRoot() &&
            Input::FocusManager::GetFocusedElement(viewport_.XamlRoot()) ==
                reveal_) {
          target->focus.Focus(FocusState::Programmatic);
          if (lifetime.expired())
            return;
        }
      }
      if (edge &&
          (edge != reveal_direction_ || target->title != reveal_title_)) {
        reveal_title_ = target->title;
        reveal_.Content(Glyph(edge < 0 ? L"\uE70E" : L"\uE70D", 12));
        const hstring help(edge < 0 ? L"Scroll up to selected tab"
                                    : L"Scroll down to selected tab");
        const auto detail =
            reveal_title_.empty()
                ? help
                : hstring((edge < 0 ? L"Scroll up to " : L"Scroll down to ") +
                          reveal_title_);
        ToolTipService::SetToolTip(reveal_, box_value(detail));
        Automation::AutomationProperties::SetHelpText(reveal_, help);
        Automation::AutomationProperties::SetFullDescription(reveal_, detail);
        const auto alignment =
            edge < 0 ? VerticalAlignment::Top : VerticalAlignment::Bottom;
        reveal_.VerticalAlignment(alignment);
        reveal_surface_.VerticalAlignment(alignment);
      } else if (!edge && reveal_direction_) {
        reveal_title_.clear();
        ToolTipService::SetToolTip(reveal_, nullptr);
        Automation::AutomationProperties::SetFullDescription(reveal_, L"");
      }
      reveal_direction_ = edge;
      if (edge && target->focus != reveal_button_.get())
        reveal_button_ = make_weak(target->focus);
      const bool visible =
          edge || (reveal_scroll_ && reveal_scroll_->focus_site);
      show(reveal_surface_, visible);
      show(reveal_, visible);
    } catch (const hresult_error&) {
      if (lifetime.expired())
        return;
      CancelRevealScroll();
      reveal_direction_ = 0;
      show(reveal_, false);
      show(reveal_surface_, false);
      show(scroll_above_, false);
      show(scroll_below_, false);
    }
  }

  bool RevealOwnerCurrent() const {
    return !pinned_owner_ ||
           (GetForegroundWindow() == pinned_owner_ &&
            IsWindowVisible(pinned_owner_) && IsWindowEnabled(pinned_owner_) &&
            !IsIconic(pinned_owner_));
  }

  bool CurrentReveal(const std::optional<RevealTarget>& target) const {
    return target && reveal_scroll_ && reveal_scroll_->owner == pinned_owner_ &&
           RevealOwnerCurrent() && target->id == reveal_scroll_->id &&
           target->root == reveal_scroll_->root.get() &&
           target->focus == reveal_scroll_->button.get() &&
           scroll_.ViewportHeight() == reveal_scroll_->height &&
           scroll_.ScrollableHeight() == reveal_scroll_->maximum;
  }

  void CancelRevealScroll() {
    if (const auto timer = std::exchange(reveal_timer_, nullptr))
      timer.Stop();
    reveal_scroll_.reset();
  }

  void AdvanceReveal(double progress) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    try {
      if (!RevealAvailable() || !CurrentReveal(SelectedRevealTarget())) {
        CancelRevealScroll();
      } else {
        const auto& request = *reveal_scroll_;
        const double remaining = 1 - progress;
        const double offset =
            request.destination +
            (request.start - request.destination) * remaining * remaining;
        if (progress >= 1) {
          if (const auto timer = std::exchange(reveal_timer_, nullptr))
            timer.Stop();
        }
        if (std::abs(offset - scroll_.VerticalOffset()) > 0.5 &&
            !scroll_.ChangeView(nullptr, offset, nullptr, true) &&
            !lifetime.expired())
          CancelRevealScroll();
      }
    } catch (const hresult_error&) {
      if (!lifetime.expired())
        CancelRevealScroll();
    }
    if (!lifetime.expired())
      QueueScrollRefresh();
  }

  void RevealSelectedTab() {
    if (!RevealAvailable() || !RevealOwnerCurrent())
      return;
    try {
      const auto target = SelectedRevealTarget();
      const double height = scroll_.ViewportHeight();
      const double maximum = scroll_.ScrollableHeight();
      if (!target || !std::isfinite(maximum) || maximum <= 0)
        return;
      const auto bounds =
          target->root.TransformToVisual(scroll_).TransformBounds(
              {0, 0, static_cast<float>(target->root.ActualWidth()),
               static_cast<float>(target->root.ActualHeight())});
      const int edge = RevealDirection(bounds, height);
      if (!edge || edge != reveal_direction_ ||
          target->focus != reveal_button_.get())
        return;
      const double offset = scroll_.VerticalOffset();
      if (!std::isfinite(offset))
        return;
      const double destination = std::clamp(
          offset + (edge < 0 ? bounds.Y : bounds.Y + bounds.Height - height),
          0.0, maximum);
      CancelRevealScroll();
      const bool handoff = pinned_owner_ && viewport_.XamlRoot() &&
                           Input::FocusManager::GetFocusedElement(
                               viewport_.XamlRoot()) == reveal_;
      reveal_scroll_ = RevealScroll{target->id,
                                    pinned_owner_,
                                    make_weak(target->root),
                                    make_weak(target->focus),
                                    offset,
                                    destination,
                                    height,
                                    maximum,
                                    handoff ? GetFocus() : nullptr};
      if (!motion_settings_.AnimationsEnabled()) {
        AdvanceReveal(1);
        return;
      }
      // Use immediate ScrollViewer steps so a transfer can stop the motion
      // before another row takes the selected slot.
      const auto start = std::chrono::steady_clock::now();
      reveal_timer_ = viewport_.DispatcherQueue().CreateTimer();
      reveal_timer_.Interval(std::chrono::milliseconds(16));
      reveal_timer_.Tick(
          [this, start, lifetime = std::weak_ptr<int>(lifetime_)](
              const auto& timer, auto&&) {
            if (lifetime.expired() || timer != reveal_timer_) {
              timer.Stop();
              return;
            }
            const std::chrono::duration<double> elapsed =
                std::chrono::steady_clock::now() - start;
            AdvanceReveal(std::min(1.0, elapsed.count() / 0.22));
          });
      reveal_timer_.Start();
    } catch (const hresult_error&) {
      CancelRevealScroll();
      QueueScrollRefresh();
    }
  }

  struct InlineRename {
    std::string id;
    uint64_t token;
    uint64_t row_ticket;
    Grid root;
    Button button;
    Button close;
    TextBox input;
    bool composing = false;
    bool finishing = false;
  };

  static constexpr wchar_t kInlineRenameSaveError[] =
      L"Could not rename this tab. Press Enter to retry.";

  struct PlacementIntent {
    PinnedTabPlacement placement;
    std::string folder;
    uint64_t ticket;
  };

  struct DropArea {
    PinnedTabPlacement placement;
    Windows::Foundation::Rect bounds;
    int priority = 0;
    bool line = false;
  };

  struct DragShift {
    FrameworkElement element;
    double width;
    double measured_width = 0;
    float layout_shift_y = 0;
    std::optional<double> width_target;
    Microsoft::UI::Xaml::Media::Animation::Storyboard width_motion{nullptr};
    int delay = 0;
    double response = 0.3;
    float damping = 0.82f;
    Microsoft::UI::Composition::Vector3KeyFrameAnimation motion{nullptr};
    HorizontalAlignment alignment = HorizontalAlignment::Stretch;
  };

  struct DropIntent {
    std::string anchor, profile;
    Windows::Foundation::Rect bounds;
    bool after = false;
    bool tile = false;
    bool area = false;
    uint64_t ticket = 0;
    PinnedTabPlacement operation = PinnedTabPlacement::kBefore;
    uint64_t anchor_ticket = 0;
    bool legacy = false;
    int priority = 0;
    float hit_area = 0;
    std::optional<size_t> split_join = std::nullopt;
  };

  struct SplitJoinFace {
    Pane pane;
    std::wstring icon;
    Grid root;
    TabVisual label;
    TranslateTransform offset;
    Microsoft::UI::Xaml::Media::Animation::Storyboard motion{nullptr};
  };

  struct SplitJoinPreview {
    std::string anchor;
    uint64_t ticket = 0;
    size_t position = 0;
    weak_ref<Grid> target;
    double target_opacity = 1;
    Canvas strip;
    std::vector<SplitJoinFace> faces;
  };

  struct SourceAccessibility {
    UIElement element;
    Automation::Peers::AccessibilityView view;
    std::optional<bool> tab_stop;
  };

  struct DragInput {
    Windows::Foundation::Point point;
    bool release;
    bool alt = (GetKeyState(VK_MENU) & 0x8000) != 0;
  };

  struct Drag {
    std::string id;
    uint32_t pointer;
    Windows::Foundation::Point origin;
    Windows::Foundation::Rect bounds;
    uint64_t generation, serial;
    bool started = false;
    uint64_t split_ticket = 0;
    std::optional<Row> split_source;
    std::string split_tab;
    weak_ref<Button> split_face;
    bool canceled = false, finishing = false, committing = false;
    bool split_committing = false;
    double essential_group_height = NAN;
    double essential_original_width = 0;
    std::vector<Windows::Foundation::Rect> targets, base_targets,
        original_targets;
    std::vector<DragShift> shifted;
    std::vector<SourceAccessibility> accessibility;
    double source_opacity = 1;
    uint64_t batch_epoch = 0;
    std::vector<std::pair<UIElement, double>> companions;
    std::vector<PlacementIntent> placements;
    std::vector<DropArea> areas, base_areas;
    std::optional<DropIntent> essential_slot;
    bool essential_layout_ready = false;
    std::optional<DropIntent> essential_layout_drop;
    std::optional<bool> preview_tile;
    std::optional<DropIntent> prepared_drop;
    bool prepared_drop_valid = false;
    weak_ref<Button> source_control;
    SidebarRowKind source_kind = SidebarRowKind::kRegular;
    uint64_t source_ticket = 0;
    bool source_return = false;
    Windows::Foundation::Point location{}, list_origin{};
    bool geometry_refreshing = false, geometry_valid = false;
    bool geometry_pending = false, input_queued = false;
    bool released = false, threshold_crossed = false, alt = false;
    std::optional<DragInput> pending_input;
    Windows::Foundation::Rect geometry_rows{}, geometry_clip{},
        geometry_essentials{};
  };

  struct MoveIntent {
    std::string space, tab, profile, anchor, anchor_profile;
    uint64_t generation, revision;
    bool after;
  };

  struct MoveMenu {
    std::optional<MoveIntent> up, down, chosen;
  };

  bool Draggable(const Row& row) const {
    if (!pinned())
      return Ordinary(row);
    return row.ticket && !row.profile_id.empty() && row.split_id.empty() &&
           (row.kind == SidebarRowKind::kRegular ||
            row.kind == SidebarRowKind::kPin ||
            row.kind == SidebarRowKind::kFolderTab ||
            row.kind == SidebarRowKind::kEssential);
  }

  static bool Ordinary(const Row& row) {
    return row.kind == SidebarRowKind::kRegular && !row.pinned &&
           row.split_id.empty() && !row.profile_id.empty();
  }

  static bool CanRenameInline(const Row& row) {
    return row.kind == SidebarRowKind::kRegular ||
           row.kind == SidebarRowKind::kPin ||
           row.kind == SidebarRowKind::kFolderTab ||
           row.kind == SidebarRowKind::kEssential;
  }

  bool Renaming(std::string_view id) const {
    return inline_rename_ && inline_rename_->id == id;
  }

  bool BeginInlineRename(const std::string& id,
                         const Button& button,
                         uint64_t token = 0) {
    if (!can_inline_rename_ || !can_inline_rename_() || name_dialog_ ||
        inline_rename_)
      return false;
    const auto row = std::ranges::find(last_, id, &Row::id);
    if (row == last_.end() || !CanRenameInline(*row))
      return false;
    const auto row_ticket = row->ticket;
    const auto displayed_title = row->title;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    if (!token) {
      token =
          inline_rename_callbacks_.begin(inline_rename_callbacks_.context,
                                         id.c_str(), displayed_title.c_str());
    }
    if (!token || lifetime.expired())
      return false;
    std::wstring title = displayed_title;
    if (pinned_rename_text_) {
      const auto borrowed =
          pinned_rename_text_(inline_rename_callbacks_.context, token);
      if (!borrowed)
        return false;
      title = borrowed;
      if (lifetime.expired() || !validate_pinned_rename_ ||
          !validate_pinned_rename_(inline_rename_callbacks_.context, token,
                                   row_ticket) ||
          lifetime.expired())
        return false;
    }
    const auto current = std::ranges::find(last_, id, &Row::id);
    if (current == last_.end() || !CanRenameInline(*current) ||
        current->ticket != row_ticket || current->title != displayed_title)
      return false;
    auto& control = controls_[current - last_.begin()];
    if (control.button != button || !control.root.XamlRoot())
      return false;
    CancelDrag();
    EndDrag();
    TextBox input;
    Name(input, hstring(L"Rename " + title));
    input.UseSystemFocusVisuals(true);
    input.Text(title);
    input.FontSize(13);
    input.FontWeight(current->selected &&
                             current->kind != SidebarRowKind::kEssential
                         ? Windows::UI::Text::FontWeights::Medium()
                         : Windows::UI::Text::FontWeights::Normal());
    input.MinWidth(0);
    input.MinHeight(0);
    input.Margin(current->kind == SidebarRowKind::kEssential
                     ? Thickness{8, 3, 8, 3}
                     : Thickness{RowAway(*current) ? 46.0 : 37.0, 3, 1, 3});
    input.Padding({0, 2, 3, 2});
    input.Background(style_.clear());
    input.Foreground(style_.primary());
    input.BorderThickness({0, 0, 0, 0});
    for (const auto* key :
         {L"TextControlBackground", L"TextControlBackgroundPointerOver",
          L"TextControlBackgroundFocused", L"TextControlBorderBrushFocused"})
      input.Resources().Insert(box_value(key), style_.clear());
    input.VerticalContentAlignment(VerticalAlignment::Center);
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
    QueueScrollRefresh();
    inline_rename_.emplace(InlineRename{id, token, row_ticket, control.root,
                                        button, control.close, input});
    Automation::AutomationProperties::SetAccessibilityView(
        button, Automation::Peers::AccessibilityView::Raw);
    button.IsTabStop(false);
    button.IsHitTestVisible(false);
    if (control.close)
      control.close.Visibility(Visibility::Collapsed);
    Refresh(*current, control);
    control.root.Children().Append(input);
    RefreshClear(false);
    return true;
  }

  void FinishInlineRename(uint64_t token, bool commit, bool restore_focus) {
    if (!inline_rename_ || inline_rename_->token != token ||
        inline_rename_->finishing) {
      return;
    }
    inline_rename_->finishing = true;
    const auto draft = inline_rename_->input.Text();
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const bool pinned_edit = validate_pinned_rename_ != nullptr;
    const auto result = inline_rename_callbacks_.finish(
        inline_rename_callbacks_.context, token,
        commit && can_inline_rename_() ? draft.c_str() : nullptr);
    if (lifetime.expired() || !inline_rename_ || inline_rename_->token != token)
      return;
    if (result == InlineTabRenameResult::kRetry &&
        (!pinned_edit || validate_pinned_rename_)) {
      inline_rename_->finishing = false;
      ShowStatus(kInlineRenameSaveError);
      return;
    }
    const auto edit = std::exchange(inline_rename_, std::nullopt).value();
    RefreshClear(false);
    QueueScrollRefresh();
    const bool restore_row =
        restore_focus &&
        (!pinned_edit || edit.input.FocusState() != FocusState::Unfocused);
    uint32_t index;
    if (edit.root.Children().IndexOf(edit.input, index))
      edit.root.Children().RemoveAt(index);
    Automation::AutomationProperties::SetAccessibilityView(
        edit.button, Automation::Peers::AccessibilityView::Content);
    edit.button.IsTabStop(true);
    edit.button.IsHitTestVisible(true);
    if (edit.close) {
      edit.close.Opacity(0);
      edit.close.Visibility(Visibility::Visible);
    }
    if (status_.Text() == kInlineRenameSaveError)
      ShowStatus(L"");
    const auto row = std::ranges::find(last_, edit.id, &Row::id);
    if (row != last_.end()) {
      auto& control = controls_[row - last_.begin()];
      if (control.button == edit.button) {
        Refresh(*row, control);
        if (restore_row && result != InlineTabRenameResult::kStale &&
            can_inline_rename_ && can_inline_rename_()) {
          edit.button.Focus(FocusState::Programmatic);
        }
      }
    }
  }

  static bool SameDragRows(const Row& left, const Row& right) {
    return left.kind == right.kind && left.id == right.id &&
           left.profile_id == right.profile_id &&
           left.selected == right.selected && left.parent == right.parent &&
           left.depth == right.depth && left.collapsed == right.collapsed &&
           left.pinned == right.pinned &&
           left.can_add_to_split == right.can_add_to_split &&
           left.split_id == right.split_id && left.ticket == right.ticket &&
           left.pin_close_ticket == right.pin_close_ticket &&
           left.remove_pin == right.remove_pin && left.away == right.away &&
           left.metadata == right.metadata &&
           left.shared_essential == right.shared_essential &&
           left.quick_view == right.quick_view &&
           std::ranges::equal(left.panes, right.panes,
                              [](const Pane& a, const Pane& b) {
                                return a.id == b.id && a.ticket == b.ticket &&
                                       a.selected == b.selected;
                              });
  }

  static bool SameReorderRows(const Row& left, const Row& right) {
    return SameStructure(left, right) && left.profile_id == right.profile_id &&
           left.selected == right.selected;
  }

  static bool SameStructure(const Row& left, const Row& right) {
    return left.kind == right.kind && left.id == right.id &&
           left.parent == right.parent && left.depth == right.depth &&
           left.collapsed == right.collapsed && left.pinned == right.pinned &&
           left.can_add_to_split == right.can_add_to_split &&
           left.split_id == right.split_id &&
           left.pin_close_ticket == right.pin_close_ticket &&
           left.shared_essential == right.shared_essential &&
           left.quick_view == right.quick_view &&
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
    heading.Margin({0, 0, 0, 0});
    heading.Foreground(style_.secondary());
  }

  Button PinnedHeading(const std::string& id) {
    if (pinned_heading_ && pinned_heading_id_ == id)
      return pinned_heading_;
    pinned_heading_id_ = id;
    pinned_heading_ = style_.MakeButton(L"Space");
    StyleHeading(pinned_heading_);
    BindSpaceHeading(pinned_heading_);
    pinned_heading_.Click([this, id](const auto& sender, auto&&) {
      InvokePinnedRow(sender.template as<Button>(), id,
                      PinnedSidebarAction::kTogglePins);
    });
    UpdateSpaceSettingsMenu();
    heading_row_.Children().SetAt(0, pinned_heading_);
    return pinned_heading_;
  }

  Grid RowRoot(std::string_view id) const {
    const auto row = std::ranges::find(last_, id, &Row::id);
    return row == last_.end() ? nullptr : controls_[row - last_.begin()].root;
  }

  Windows::Foundation::Rect RowBounds(const FrameworkElement& row) const {
    return row.TransformToVisual(viewport_).TransformBounds(
        {0, 0, static_cast<float>(row.ActualWidth()),
         static_cast<float>(row.ActualHeight())});
  }

  Windows::Foundation::Rect DragListBounds(
      const FrameworkElement& element) const {
    // Reflow animates list_viewport_'s Translation. Targets use its assigned
    // layout slot, while retaining real scroll and containing-Space motion.
    auto bounds =
        element.TransformToVisual(list_viewport_)
            .TransformBounds({0, 0, static_cast<float>(element.ActualWidth()),
                              static_cast<float>(element.ActualHeight())});
    const auto slot =
        Controls::Primitives::LayoutInformation::GetLayoutSlot(list_viewport_);
    bounds.X += slot.X;
    bounds.Y += slot.Y;
    return content_.TransformToVisual(viewport_).TransformBounds(bounds);
  }

  static int FollowerDelay(size_t index) {
    return static_cast<int>(std::min(index, size_t{7})) * 20;
  }

  void ShiftDragElement(const FrameworkElement& element,
                        float x,
                        float y,
                        std::optional<double> width = {},
                        size_t distance = 0,
                        double response = 0.3,
                        float damping = 0.82f,
                        float layout_shift_y = 0) {
    if (!element || (width && (!std::isfinite(*width) || *width < 0)))
      return;
    auto shifted =
        std::ranges::find(drag_->shifted, element, &DragShift::element);
    if (shifted == drag_->shifted.end()) {
      const double original = element.Width();
      drag_->shifted.push_back(
          {element, original,
           std::isfinite(original) ? original : element.ActualWidth()});
      shifted = std::prev(drag_->shifted.end());
      shifted->alignment = element.HorizontalAlignment();
    }
    shifted->delay = FollowerDelay(distance);
    shifted->response = response;
    shifted->damping = damping;
    shifted->layout_shift_y += layout_shift_y;
    if (width && shifted->width_target != width) {
      shifted->width_target = width;
      SpringWidth(*shifted, *width, *width, true);
    }
    shifted->motion = SidebarSpringTranslation(
        element, {x, y, 0}, response, damping, shifted->delay, layout_shift_y);
  }

  void MaskDragSource(const UIElement& element) {
    if (!element || !drag_)
      return;
    if (std::ranges::find(drag_->accessibility, element,
                          &SourceAccessibility::element) ==
        drag_->accessibility.end()) {
      const auto control = element.try_as<Control>();
      drag_->accessibility.push_back(
          {element,
           Automation::AutomationProperties::GetAccessibilityView(element),
           control ? std::optional<bool>(control.IsTabStop()) : std::nullopt});
    }
    Automation::AutomationProperties::SetAccessibilityView(
        element, Automation::Peers::AccessibilityView::Raw);
    if (const auto control = element.try_as<Control>()) {
      // Keep the focused batch source focused while its ghost is visible.
      // All other tab stops are restored together with their source opacity.
      if (!drag_->batch_epoch || control.FocusState() == FocusState::Unfocused)
        control.IsTabStop(false);
    }
    for (int i = 0; i < VisualTreeHelper::GetChildrenCount(element); ++i) {
      if (const auto child =
              VisualTreeHelper::GetChild(element, i).try_as<UIElement>())
        MaskDragSource(child);
    }
  }

  void UpdatePinsEndGeometry() {
    if (!pins_end_slot_ || !pins_end_)
      return;
    auto frame = DragListBounds(pins_end_slot_);
    frame.Y -= 6;
    frame.Height = 12;
    if (drag_ && drag_->started && !drag_->canceled) {
      const auto area =
          std::ranges::find_if(drag_->areas, [](const DropArea& area) {
            return area.placement == PinnedTabPlacement::kPins && area.line;
          });
      if (area != drag_->areas.end())
        frame = area->bounds;
    }
    pins_end_.Width(std::max(0.0f, frame.Width));
    Canvas::SetLeft(pins_end_, frame.X);
    Canvas::SetTop(pins_end_, frame.Y);
    pins_end_clip_.Rect(DragListBounds(scroll_));
  }

  void LiftRow(size_t source) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    drag_trace(260);
    auto& drag = *drag_;
    drag.essential_group_height = essentials_group_.Height();
    drag.essential_original_width = essentials_.ActualWidth();
    const auto bounds = DragListBounds(rows_);
    drag.list_origin = {bounds.X, bounds.Y};
    drag.targets.resize(last_.size());
    if (pinned()) {
      drag.areas.push_back(
          {PinnedTabPlacement::kEssentials, RowBounds(essentials_)});
      float ordinary_start = bounds.Y + bounds.Height;
      for (size_t i = 0; i < last_.size(); ++i) {
        if (last_[i].kind == SidebarRowKind::kNewTab &&
            controls_[i].drop_target) {
          ordinary_start = DragListBounds(controls_[i].drop_target).Y;
          break;
        }
      }
      if (pins_end_) {
        auto frame =
            DragListBounds(pins_end_slot_ ? pins_end_slot_ : pins_end_);
        if (pins_end_slot_) {
          frame.Y -= 6;
          frame.Height = 12;
        }
        drag.areas.push_back({PinnedTabPlacement::kPins, frame,
                              pins_end_slot_ ? 1 : 0, !!pins_end_slot_});
      }
      drag.areas.push_back(
          {PinnedTabPlacement::kTabs,
           {bounds.X, ordinary_start, bounds.Width,
            static_cast<float>(viewport_.ActualHeight()) - ordinary_start}});
    }
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& control = controls_[i];
      const FrameworkElement visual =
          control.root     ? control.root.as<FrameworkElement>()
          : control.button ? control.button.as<FrameworkElement>()
                           : nullptr;
      // Keep the final member's geometry when it is the lifted source.
      // The outer gap can still move it to root depth after this folder.
      if ((i != source || last_[i].kind == SidebarRowKind::kFolderTab) &&
          visual &&
          (Draggable(last_[i]) ||
           (pinned() && (last_[i].kind == SidebarRowKind::kFolder ||
                         (last_[i].kind == SidebarRowKind::kSplit &&
                          (drag.split_source || !private_mode_))))))
        drag.targets[i] = last_[i].kind == SidebarRowKind::kEssential
                              ? RowBounds(visual)
                              : DragListBounds(visual);
    }
    drag_trace(261);
    drag.original_targets = drag.targets;
    if (source < drag.original_targets.size())
      drag.original_targets[source] = drag.bounds;
    TraceSidebarPublish(406, 0, drag.list_origin.X, drag.list_origin.Y);
    drag.base_targets = drag.targets;
    drag.base_areas = drag.areas;
    drag_trace(262);
    const FrameworkElement face =
        source < controls_.size()
            ? controls_[source].root.as<FrameworkElement>()
            : drag.split_face.get().as<FrameworkElement>();
    if (face) {
      drag.source_opacity = face.Opacity();
      face.Opacity(drag.source_opacity * 0.35);
      MaskDragSource(face);
    }
    if (drag.batch_epoch) {
      const auto mute = [&](const UIElement& element, const std::string& key) {
        if (element && key != drag.id && InBatch(key)) {
          drag.companions.emplace_back(element, element.Opacity());
          element.Opacity(element.Opacity() * .35);
        }
      };
      for (size_t i = 0; i < last_.size(); ++i) {
        const auto& row = last_[i];
        if (BatchRow(row.kind))
          mute(controls_[i].root, row.id);
        for (size_t j = 0; j < row.panes.size(); ++j)
          mute(controls_[i].pane_tiles[j], row.panes[j].id);
      }
    }
    drag_trace(263);
    drag_trace(264);
    UpdatePinsEndGeometry();
    drag_trace(265);
  }

  std::vector<std::string> EssentialPreviewIDs(
      const std::optional<DropIntent>& drop) const {
    std::vector<std::string> ids;
    for (const auto& row : last_) {
      if (row.kind == SidebarRowKind::kEssential && row.id != drag_->id)
        ids.push_back(row.id);
    }
    if (drop && drop->tile) {
      auto position = ids.end();
      const auto source = std::ranges::find(last_, drag_->id, &Row::id);
      if (source != last_.end() && source->kind == SidebarRowKind::kEssential) {
        position = std::ranges::find(ids, drop->anchor);
        if (position != ids.end() &&
            drop->operation == PinnedTabPlacement::kAfter)
          ++position;
      }
      ids.insert(position, drag_->id);
    }
    return ids;
  }

  bool ProjectDragRows(bool* changed = nullptr) {
    if (!DragActive() || drag_->base_targets.size() != last_.size())
      return false;
    const auto rows = DragListBounds(rows_);
    const auto clip = DragListBounds(scroll_);
    const auto essentials =
        pinned() ? RowBounds(essentials_) : Windows::Foundation::Rect{};
    const float x = rows.X - drag_->list_origin.X;
    const float y = rows.Y - drag_->list_origin.Y;
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(clip.X) ||
        !std::isfinite(clip.Y) || !std::isfinite(clip.Width) ||
        !std::isfinite(clip.Height) || clip.Width < 0 || clip.Height < 0)
      return false;
    const auto same = [](const Windows::Foundation::Rect& a,
                         const Windows::Foundation::Rect& b) {
      return a.X == b.X && a.Y == b.Y && a.Width == b.Width &&
             a.Height == b.Height;
    };
    const bool moved = !drag_->geometry_valid ||
                       !same(rows, drag_->geometry_rows) ||
                       !same(clip, drag_->geometry_clip) ||
                       !same(essentials, drag_->geometry_essentials);
    if (changed)
      *changed = moved;
    if (!moved)
      return true;
    if (!drag_->geometry_valid)
      TraceSidebarPublish(407, 0, x, y);
    drag_->geometry_valid = true;
    drag_->geometry_rows = rows;
    drag_->geometry_clip = clip;
    drag_->geometry_essentials = essentials;
    drag_->targets = drag_->base_targets;
    drag_->areas = drag_->base_areas;
    for (size_t i = 0; i < drag_->targets.size(); ++i) {
      auto& frame = drag_->targets[i];
      if (last_[i].kind != SidebarRowKind::kEssential && frame.Width > 0) {
        frame.X += x;
        frame.Y += y;
      }
    }
    for (auto& area : drag_->areas) {
      if (area.placement == PinnedTabPlacement::kEssentials) {
        area.bounds = essentials;
      } else {
        area.bounds.X += x;
        area.bounds.Y += y;
        if (area.placement == PinnedTabPlacement::kTabs)
          area.bounds.Height =
              std::max(0.0f, clip.Y + clip.Height - area.bounds.Y);
      }
    }
    return true;
  }

  void PreviewEssentials(std::optional<DropIntent>& drop) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    if (!pinned() || !DragActive())
      return;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    const bool tile = drop && drop->tile;
    drag_trace(270, tile);
    const auto& previous = drag_->essential_layout_drop;
    const bool changed =
        !drag_->essential_layout_ready ||
        !((!tile && !previous) ||
          (tile && previous && previous->anchor == drop->anchor &&
           previous->operation == drop->operation &&
           previous->anchor_ticket == drop->anchor_ticket));
    const auto destination_ids = EssentialPreviewIDs(drop);
    auto ids = destination_ids;
    const bool reserve_source =
        drag_->batch_epoch || drag_->source_kind == SidebarRowKind::kEssential;
    if (reserve_source) {
      ids.clear();
      for (const auto& row : last_) {
        if (row.kind == SidebarRowKind::kEssential)
          ids.push_back(row.id);
      }
    }
    if (changed) {
      drag_->essential_layout_ready = true;
      drag_->essential_layout_drop = tile ? drop : std::nullopt;
      if (empty_essentials_)
        empty_essentials_.Opacity(ids.empty() ? 1 : 0);
      if (ids.empty() && !empty_essentials_ && !lifted_empty_essentials_) {
        lifted_empty_essentials_ =
            EmptyPlacement(PinnedTabPlacement::kEssentials);
        lifted_empty_essentials_.VerticalAlignment(VerticalAlignment::Top);
        essentials_.Children().Append(lifted_empty_essentials_);
      } else if (!ids.empty() && lifted_empty_essentials_) {
        uint32_t index = 0;
        if (essentials_.Children().IndexOf(lifted_empty_essentials_, index))
          essentials_.Children().RemoveAt(index);
        lifted_empty_essentials_ = nullptr;
      }
    }
    drag_trace(271, tile);
    const auto columns = std::clamp(ids.size(), size_t{1}, size_t{4});
    const float height =
        ids.empty() ? 52.0f
                    : static_cast<float>((ids.size() - 1) / columns * 60 + 52);
    const double previous_height = essentials_group_.ActualHeight();
    if (changed && previous_height != height) {
      const bool refreshing = drag_->geometry_refreshing;
      drag_->geometry_refreshing = true;
      try {
        drag_trace(272, tile);
        essentials_group_.Height(height);
        drag_trace(273, tile);
        content_.UpdateLayout();
        drag_trace(274, tile);
      } catch (...) {
        if (!lifetime.expired() && drag_ && drag_->serial == serial)
          drag_->geometry_refreshing = refreshing;
        throw;
      }
      if (lifetime.expired() || !drag_ || drag_->serial != serial)
        return;
      drag_->geometry_refreshing = refreshing;
      if (!DragActive())
        return;
    }
    if (!ProjectDragRows()) {
      CancelDrag();
      return;
    }
    const auto grid = RowBounds(essentials_);
    const double width =
        std::max(0.0, (grid.Width - 8.0 * (columns - 1)) / columns);
    if (changed && previous_height != height) {
      const auto shift = static_cast<float>(height - previous_height);
      ShiftDragElement(heading_row_, 0, 0, {}, 0, 0.24, 0.88f, shift);
      ShiftDragElement(list_viewport_, 0, 0, {}, 0, 0.24, 0.88f, shift);
    }
    for (size_t i = 0; i < last_.size(); ++i) {
      if (last_[i].kind != SidebarRowKind::kEssential)
        continue;
      const auto position = std::ranges::find(ids, last_[i].id);
      if (position == ids.end() || last_[i].id == drag_->id)
        continue;
      const auto index = static_cast<size_t>(position - ids.begin());
      const auto x = grid.X + static_cast<float>(index % columns * (width + 8));
      const auto y = grid.Y + static_cast<float>(index / columns * 60);
      const auto& original = drag_->original_targets[i];
      if (changed && !reserve_source)
        ShiftDragElement(controls_[i].root, x - original.X, y - original.Y,
                         width, index, 0.24, 0.88f);
      drag_->targets[i] = {x, y, static_cast<float>(width), 52};
    }
    drag_trace(275, tile);
    for (auto& area : drag_->areas) {
      if (area.placement == PinnedTabPlacement::kEssentials)
        area.bounds = {grid.X, grid.Y, grid.Width, height};
    }
    UpdatePinsEndGeometry();
    drag_trace(276, tile);
    drag_->essential_slot.reset();
    if (drop && drop->tile) {
      const auto position = std::ranges::find(destination_ids, drag_->id);
      const auto index =
          static_cast<size_t>(position - destination_ids.begin());
      drop->bounds = {
          grid.X + static_cast<float>(index % columns * (width + 8)),
          grid.Y + static_cast<float>(index / columns * 60),
          static_cast<float>(width), 52};
      drop->area = true;
      drag_->essential_slot = drop;
    }
  }

  std::optional<MoveIntent> MakeMove(const Row& source,
                                     const Row& anchor,
                                     bool after,
                                     uint64_t generation) const {
    const auto space = std::ranges::find_if(last_, [this](const auto& row) {
      return IsScopeSpace(row);
    });
    if (space == last_.end() || !Draggable(source) ||
        !(Draggable(anchor) ||
          (pinned() && anchor.kind == SidebarRowKind::kFolder)) ||
        source.id == anchor.id) {
      return std::nullopt;
    }
    return MoveIntent{
        space->id,         source.id,  source.profile_id, anchor.id,
        anchor.profile_id, generation, reorder_revision_, after};
  }

  void QueueMove(MoveIntent move,
                 bool restore_focus,
                 uint64_t drag_serial = 0) {
    const bool queued = viewport_.DispatcherQueue().TryEnqueue(
        [this, move = std::move(move), restore_focus, drag_serial,
         lifetime = std::weak_ptr<int>(lifetime_)] {
          if (lifetime.expired())
            return;
          if ((drag_serial && (!drag_ || drag_->serial != drag_serial ||
                               !drag_->finishing || drag_->canceled)) ||
              move.revision != reorder_revision_ || !can_reorder_ ||
              !can_reorder_()) {
            if (drag_serial && drag_ && drag_->serial == drag_serial)
              EndDrag();
            return;
          }
          bool restore_row = restore_focus;
          if (restore_row && pinned()) {
            const auto source = std::ranges::find(last_, move.tab, &Row::id);
            const auto xaml = viewport_.XamlRoot();
            restore_row = source != last_.end() && xaml &&
                          Input::FocusManager::GetFocusedElement(xaml) ==
                              controls_[source - last_.begin()].button;
          }
          if (drag_serial)
            drag_->committing = true;
          bool moved = false;
          try {
            moved = reorder_.move(
                reorder_.context,
                {move.space.c_str(), move.tab.c_str(), move.profile.c_str(),
                 move.anchor.c_str(), move.anchor_profile.c_str(),
                 move.generation, move.after});
          } catch (...) {
            if (!lifetime.expired() && drag_serial && drag_ &&
                drag_->serial == drag_serial)
              EndDrag(false);
            throw;
          }
          if (lifetime.expired())
            return;
          if (drag_serial && drag_ && drag_->serial == drag_serial)
            EndDrag(!moved);
          if (!moved || !restore_row || !can_reorder_)
            return;
          const auto row = std::ranges::find(last_, move.tab, &Row::id);
          if (row != last_.end() && can_reorder_()) {
            const auto button = controls_[row - last_.begin()].button;
            const auto revision = reorder_revision_;
            viewport_.UpdateLayout();
            if (!lifetime.expired() && revision == reorder_revision_ &&
                can_reorder_ && can_reorder_()) {
              button.Focus(FocusState::Programmatic);
            }
          }
        });
    if (!queued && drag_serial && drag_ && drag_->serial == drag_serial) {
      CancelDrag();
      EndDrag();
    }
  }

  bool SameDragSection(const Row& source, const Row& other) const {
    if (source.kind != other.kind)
      return false;
    if (source.kind != SidebarRowKind::kFolderTab)
      return true;
    return source.parent == other.parent;
  }

  void AddMoveMenu(const MenuFlyout& menu,
                   const Row& row,
                   std::function<bool()> current_menu = {}) {
    const auto choices = std::make_shared<MoveMenu>();
    MenuFlyoutItem up, down;
    up.Text(L"Move Up");
    down.Text(L"Move Down");
    menu.Opening([this, id = row.id, choices, up = make_weak(up),
                  down = make_weak(down), current_menu,
                  lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *choices = {};
      const auto current = std::ranges::find(last_, id, &Row::id);
      if (current != last_.end() && Draggable(*current) &&
          reorder_.generation && (!current_menu || current_menu())) {
        const auto generation = reorder_.generation(reorder_.context);
        if (lifetime.expired())
          return;
        const bool compatible = !pinned() || Ordinary(*current) ||
                                (prepare_pinned_placement_ &&
                                 prepare_pinned_placement_(
                                     current->id, current->ticket,
                                     PinnedTabPlacement::kBefore, current->id));
        if (lifetime.expired())
          return;
        if (!compatible || !generation) {
          if (const auto item = up.get())
            item.IsEnabled(false);
          if (const auto item = down.get())
            item.IsEnabled(false);
          return;
        }
        for (auto sibling = current; sibling != last_.begin();) {
          --sibling;
          if (Draggable(*sibling) && SameDragSection(*current, *sibling)) {
            choices->up = MakeMove(*current, *sibling, false, generation);
            break;
          }
        }
        for (auto sibling = std::next(current); sibling != last_.end();
             ++sibling) {
          if (Draggable(*sibling) && SameDragSection(*current, *sibling)) {
            choices->down = MakeMove(*current, *sibling, true, generation);
            break;
          }
        }
      }
      if (const auto item = up.get())
        item.IsEnabled(choices->up.has_value());
      if (const auto item = down.get())
        item.IsEnabled(choices->down.has_value());
    });
    up.Click([choices](auto&&, auto&&) { choices->chosen = choices->up; });
    down.Click([choices](auto&&, auto&&) { choices->chosen = choices->down; });
    menu.Closed([this, choices, current_menu,
                 lifetime = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (!lifetime.expired() && choices->chosen &&
          (!current_menu || current_menu())) {
        QueueMove(std::move(*choices->chosen), true);
      }
      choices->chosen.reset();
    });
    menu.Items().Append(up);
    menu.Items().Append(down);
  }

  void AddTabDrag(const Button& button, const std::string& id) {
    using namespace Input;
    button.AddHandler(UIElement::PointerPressedEvent(),
                      box_value(PointerEventHandler(
                          [this, id](const auto& sender, const auto& args) {
                            BeginDrag(id, sender.template as<Button>(), args);
                          })),
                      true);
  }

  bool TabClickBlocked(std::string_view id) const {
    return (manager_blocked_ && manager_blocked_(id)) || Renaming(id) ||
           (drag_ && drag_->id == id &&
            (drag_->started || drag_->threshold_crossed || drag_->canceled)) ||
           suppressed_click_ == id;
  }

  // A ticketed member in another window has no single-row reorder profile.
  // A batch uses its own membership, owner and native placement validation.
  bool BatchDragSource(const Row& row, uint64_t epoch) const {
    return epoch && epoch == batch_generation_ && !batch_pending_ &&
           batch_ticket_ && pinned() && !private_mode_ && row.ticket &&
           row.split_id.empty() && BatchRow(row.kind) && InBatch(row.id);
  }

  bool IsCurrentTabDragControl(std::string_view id,
                               const Button& button,
                               uint64_t batch_epoch) const {
    if (!button || !button.IsEnabled() ||
        button.Visibility() != Visibility::Visible)
      return false;
    const auto row = std::ranges::find(last_, id, &Row::id);
    if (row == last_.end() ||
        !(batch_epoch ? BatchDragSource(*row, batch_epoch) : Draggable(*row)))
      return false;
    const auto& control = controls_[row - last_.begin()];
    return control.root &&
           (control.button == button || (IsReturnPin(*row) && RowAway(*row) &&
                                         control.pin_return == button));
  }

  const Row* DragSourceRow() const {
    if (!drag_)
      return nullptr;
    if (drag_->split_source)
      return &*drag_->split_source;
    const auto source = std::ranges::find(last_, drag_->id, &Row::id);
    return source == last_.end() ? nullptr : &*source;
  }

  Button CurrentDragSourceControl() const {
    if (!drag_ || drag_->canceled)
      return nullptr;
    const auto source = drag_->source_control.get();
    if (drag_->split_source) {
      if (drag_->batch_epoch &&
          !BatchDragSource(*drag_->split_source, drag_->batch_epoch))
        return nullptr;
      if (!source || !source.IsEnabled() ||
          source.Visibility() != Visibility::Visible || !source.XamlRoot() ||
          source.XamlRoot() != viewport_.XamlRoot())
        return nullptr;
      for (const auto& row : last_) {
        for (const auto& pane : row.panes) {
          if (pane.id == drag_->id && pane.ticket == drag_->source_ticket)
            return source;
        }
      }
      return nullptr;
    }
    const auto row = std::ranges::find(last_, drag_->id, &Row::id);
    if (row == last_.end() || row->kind != drag_->source_kind ||
        row->ticket != drag_->source_ticket ||
        !IsCurrentTabDragControl(drag_->id, source, drag_->batch_epoch))
      return nullptr;
    const auto& control = controls_[row - last_.begin()];
    return (control.pin_return == source) == drag_->source_return ? source
                                                                  : nullptr;
  }

  static double DragScrollStep(Windows::Foundation::Point point,
                               Windows::Foundation::Rect clip,
                               bool horizontal = false) {
    if (clip.Width <= 0 || clip.Height <= 0 || point.X < clip.X ||
        point.X >= clip.X + clip.Width || point.Y < clip.Y ||
        point.Y >= clip.Y + clip.Height)
      return 0;
    const double extent = horizontal ? clip.Width : clip.Height;
    const double band = std::min(40.0, extent / 4.0);
    const double start = horizontal ? point.X - clip.X : point.Y - clip.Y;
    const double end = extent - start;
    const double distance = std::min(start, end);
    if (!(distance < band))
      return 0;
    const double speed = 2 + 14 * (1 - distance / band);
    return start < end ? -speed : speed;
  }

  static bool HasDragPointerCapture(const Button& source, uint32_t pointer) {
    if (!source)
      return false;
    const auto captures = source.PointerCaptures();
    if (captures) {
      for (const auto& current : captures) {
        if (current.PointerId() == pointer && current.IsInContact() &&
            current.PointerDeviceType() ==
                Microsoft::UI::Input::PointerDeviceType::Mouse)
          return true;
      }
    }
    return false;
  }

  void BeginDrag(std::string_view id,
                 const Button& button,
                 const Input::PointerRoutedEventArgs& args) {
    if (space_motion_hit_test_)
      return;
    const auto pointer = args.Pointer();
    if (drag_ ||
        pointer.PointerDeviceType() !=
            Microsoft::UI::Input::PointerDeviceType::Mouse ||
        (args.KeyModifiers() != Windows::System::VirtualKeyModifiers::None &&
         !(pinned() && !private_mode_ &&
           args.KeyModifiers() ==
               Windows::System::VirtualKeyModifiers::Menu)) ||
        (pinned() && !pinned_reorder_) || !can_reorder_ || !can_reorder_()) {
      return;
    }
    const auto point = args.GetCurrentPoint(viewport_);
    if (!point.Properties().IsLeftButtonPressed())
      return;
    if (batch_pending_)
      return;
    const auto row = std::ranges::find(last_, id, &Row::id);
    const uint64_t batch_epoch = InBatch(id) ? batch_generation_ : 0;
    if (row == last_.end() && batch_epoch) {
      // A selected sidebar pane has no standalone row. Use its mounted
      // button as the drag source without arming a renderer split operation.
      for (size_t i = 0; i < last_.size(); ++i) {
        const auto& panes = last_[i].panes;
        const auto pane = std::ranges::find(panes, id, &Pane::id);
        if (pane == panes.end() || !pane->ticket ||
            controls_[i].pane_buttons[pane - panes.begin()] != button)
          continue;
        if (!HasDragPointerCapture(button, pointer.PointerId()) &&
            !button.CapturePointer(pointer))
          return;
        drag_ = Drag{std::string(id),
                     pointer.PointerId(),
                     point.Position(),
                     RowBounds(button),
                     0,
                     ++pointer_serial_};
        drag_->split_source = Row{SidebarRowKind::kRegular,
                                  pane->id,
                                  last_[i].profile_id,
                                  pane->title,
                                  L"",
                                  false,
                                  false,
                                  false,
                                  false,
                                  "",
                                  {},
                                  pane->ticket};
        drag_->source_control = make_weak(button);
        drag_->split_face = make_weak(button);
        drag_->source_kind = SidebarRowKind::kRegular;
        drag_->source_ticket = pane->ticket;
        drag_->batch_epoch = batch_epoch;
        drag_->location = point.Position();
        return;
      }
    }
    if (!IsCurrentTabDragControl(id, button, batch_epoch))
      return;
    const auto& control = controls_[row - last_.begin()];
    const auto grid = control.root;
    const auto source_kind = row->kind;
    const auto source_ticket = row->ticket;
    const bool source_return = control.pin_return == button;
    bool captured = false;
    if (const auto captures = button.PointerCaptures()) {
      for (const auto& current : captures)
        captured |= current.PointerId() == pointer.PointerId();
    }
    if (!captured && !button.CapturePointer(pointer)) {
      return;
    }
    const auto revision = reorder_revision_;
    const auto generation = reorder_.generation(reorder_.context);
    if (!generation)
      return;
    std::vector<PlacementIntent> placements;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto prepare_placement = prepare_pinned_placement_;
    if (pinned() && !batch_epoch) {
      if (!prepare_placement)
        return;
      const auto source_ready =
          prepare_placement(std::string(id), source_ticket,
                            PinnedTabPlacement::kBefore, std::string(id));
      if (lifetime.expired() || revision != reorder_revision_)
        return;
      if (!source_ready)
        return;
      const auto prepare = [&](PinnedTabPlacement placement,
                               const std::string& folder = "") {
        const auto ticket = prepare_placement(std::string(id), source_ticket,
                                              placement, folder);
        if (ticket)
          placements.push_back({placement, folder, ticket});
      };
      prepare(PinnedTabPlacement::kPins);
      if (lifetime.expired() || revision != reorder_revision_)
        return;
      prepare(PinnedTabPlacement::kEssentials);
      if (lifetime.expired() || revision != reorder_revision_)
        return;
      prepare(PinnedTabPlacement::kTabs);
      if (lifetime.expired())
        return;
    }
    if (revision != reorder_revision_ || !can_reorder_ || !can_reorder_() ||
        !IsCurrentTabDragControl(id, button, batch_epoch))
      return;
    const auto current_row = std::ranges::find(last_, id, &Row::id);
    if (current_row == last_.end() || current_row->kind != source_kind ||
        current_row->ticket != source_ticket ||
        (controls_[current_row - last_.begin()].pin_return == button) !=
            source_return)
      return;
    const auto returning_count = returning_.size();
    const auto source_index = current_row - last_.begin();
    if (committed_preview_)
      HideGhost();
    StopReturningMotion();
    QueueScrollRefresh();
    drag_ = Drag{std::string(id), pointer.PointerId(), point.Position(),
                 RowBounds(grid), generation,          ++pointer_serial_};
    drag_->batch_epoch = batch_epoch;
    drag_->placements = std::move(placements);
    drag_->source_control = make_weak(button);
    drag_->source_kind = source_kind;
    drag_->source_ticket = source_ticket;
    drag_->source_return = source_return;
    drag_->location = point.Position();
    TraceSidebarPublish(400, static_cast<unsigned>(source_kind),
                        static_cast<double>(drag_->serial),
                        static_cast<double>(returning_count));
    TraceSidebarPublish(401, 0, drag_->origin.Y, drag_->bounds.Y);
    TraceSidebarPublish(402, static_cast<unsigned>(source_index + 1),
                        drag_->bounds.Height);
    RefreshClear(false);
  }

  static std::optional<size_t> SidebarSplitJoinPosition(
      const Row& target,
      const Row& source,
      Windows::Foundation::Point point,
      Windows::Foundation::Rect frame) {
    const auto count =
        target.kind == SidebarRowKind::kSplit ? target.panes.size() : size_t{1};
    if ((target.kind != SidebarRowKind::kSplit && !target.ticket) ||
        target.id == source.id || count == 0 || count >= 4 ||
        std::ranges::any_of(
            target.panes,
            [&](const Pane& pane) { return pane.id == source.id; }) ||
        !std::isfinite(point.X) || !std::isfinite(frame.Width) ||
        frame.Width <= 0)
      return std::nullopt;
    const double fraction = std::clamp(
        static_cast<double>((point.X - frame.X) / frame.Width), 0.0, 1.0);
    return std::min(count, static_cast<size_t>(fraction * (count + 1)));
  }

  std::optional<DropIntent> ResolveDrop(Windows::Foundation::Point point,
                                        bool alt = false) const {
    if (!drag_ || point.X < 0 || point.Y < 0 ||
        point.X >= viewport_.ActualWidth() ||
        point.Y >= viewport_.ActualHeight())
      return std::nullopt;
    const auto contains = [point](Windows::Foundation::Rect frame) {
      return frame.Width > 0 && frame.Height > 0 && point.X >= frame.X &&
             point.X < frame.X + frame.Width && point.Y >= frame.Y &&
             point.Y < frame.Y + frame.Height;
    };
    const auto clip = [](Windows::Foundation::Rect frame,
                         Windows::Foundation::Rect viewport) {
      const float x = std::max(frame.X, viewport.X),
                  y = std::max(frame.Y, viewport.Y);
      return Windows::Foundation::Rect{
          x, y,
          std::max(
              0.0f,
              std::min(frame.X + frame.Width, viewport.X + viewport.Width) - x),
          std::max(0.0f, std::min(frame.Y + frame.Height,
                                  viewport.Y + viewport.Height) -
                             y)};
    };
    std::optional<DropIntent> best;
    const auto consider = [&](DropIntent candidate) {
      if (!best || candidate.priority > best->priority ||
          (candidate.priority == best->priority &&
           candidate.hit_area < best->hit_area))
        best = std::move(candidate);
    };
    const auto scrolling = DragListBounds(scroll_);
    const bool root_edges =
        pinned() && (!drag_->split_source || drag_->batch_epoch);
    for (size_t i = 0; i < drag_->targets.size(); ++i) {
      const auto& frame = drag_->targets[i];
      const auto& row = last_[i];
      if (row.kind == SidebarRowKind::kEssential || frame.Width <= 0)
        continue;
      auto hit = frame;
      hit.Y -= 1.5f;
      hit.Height += 3;
      const bool next_block = row.kind == SidebarRowKind::kFolderTab &&
                              i + 1 < last_.size() &&
                              last_[i + 1].depth < row.depth;
      if (row.id == drag_->id && !(root_edges && next_block &&
                                   point.Y > frame.Y + frame.Height + 1.5f))
        continue;
      if (next_block) {
        // A clipped child must never outrank the next visible pin.
        hit.Height += 12;
        if (i + 1 < drag_->targets.size() && drag_->targets[i + 1].Width > 0)
          hit.Height = std::min(
              hit.Height, std::max(0.0f, drag_->targets[i + 1].Y - hit.Y));
      }
      if (!contains(clip(hit, scrolling)))
        continue;
      const bool after = point.Y >= frame.Y + frame.Height / 2;
      DropIntent drop{row.id,
                      row.profile_id,
                      frame,
                      after,
                      false,
                      false,
                      0,
                      row.kind == SidebarRowKind::kFolder
                          ? PinnedTabPlacement::kFolderFirst
                      : after ? PinnedTabPlacement::kAfter
                              : PinnedTabPlacement::kBefore,
                      row.ticket};
      drop.priority = 2;
      const auto hit_bounds = clip(hit, scrolling);
      drop.hit_area = hit_bounds.Width * hit_bounds.Height;
      const float edge = std::min(7.0f, frame.Height / 4);
      if (!drag_->batch_epoch && pinned() && !private_mode_ &&
          !drag_->split_source &&
          (row.kind == SidebarRowKind::kRegular ||
           row.kind == SidebarRowKind::kSplit ||
           (alt && (row.kind == SidebarRowKind::kPin ||
                    row.kind == SidebarRowKind::kFolderTab))) &&
          point.Y > frame.Y + edge && point.Y < frame.Y + frame.Height - edge) {
        const auto source = DragSourceRow();
        drop.split_join = source ? SidebarSplitJoinPosition(row, *source,
                                                             point, frame)
                                 : std::nullopt;
        // An invalid center join must not fall through to an area reorder.
        if (!drop.split_join)
          return std::nullopt;
        consider(std::move(drop));
        continue;
      }
      if (!drag_->batch_epoch && pinned() && !private_mode_ &&
          !drag_->split_source && row.kind == SidebarRowKind::kPin &&
          row.id != drag_->id && point.Y > frame.Y + edge &&
          point.Y < frame.Y + frame.Height - edge) {
        const auto source = DragSourceRow();
        if (source && (source->kind == SidebarRowKind::kRegular ||
                       source->kind == SidebarRowKind::kPin ||
                       source->kind == SidebarRowKind::kFolderTab)) {
          if (!folder_preview_->bound())
            return std::nullopt;
          drop.operation = PinnedTabPlacement::kGroupWithPin;
          drop.area = true;
          consider(std::move(drop));
          continue;
        }
      }
      // The lower outer edge follows the last visible child, including
      // open pins retained by a collapsed folder. Keep its anchor on the
      // folder so hidden members cannot change the destination depth.
      const bool header = row.kind == SidebarRowKind::kFolder;
      const bool has_child =
          i + 1 < last_.size() && last_[i + 1].depth > row.depth;
      const bool before_folder = header && point.Y < frame.Y + edge;
      const bool after_folder =
          !has_child &&
          ((header && point.Y > frame.Y + frame.Height - edge) ||
           (next_block && point.Y > frame.Y + frame.Height + 1.5f));
      if (root_edges && (before_folder || after_folder)) {
        size_t folder_index = i;
        if (!header) {
          const auto parent = std::ranges::find(last_, row.parent, &Row::id);
          if (parent == last_.end() || parent->kind != SidebarRowKind::kFolder)
            continue;
          folder_index = static_cast<size_t>(parent - last_.begin());
        }
        const auto& folder = last_[folder_index];
        drop.anchor = folder.id;
        drop.anchor_ticket = folder.ticket;
        drop.profile = folder.profile_id;
        drop.operation = before_folder ? PinnedTabPlacement::kBeforeFolder
                                       : PinnedTabPlacement::kAfterFolder;
        drop.after = after_folder;
        drop.bounds = drag_->targets[folder_index];
        drop.bounds.Y =
            before_folder ? frame.Y - 1.5f : frame.Y + frame.Height + 1.5f;
        drop.bounds.Height = 2;
      } else if (header) {
        drop.after = false;
        if (root_edges && has_child &&
            point.Y >= frame.Y + frame.Height - edge) {
          const float indent = row.depth >= 6 ? 0.0f : 16.0f;
          drop.bounds.X += indent;
          drop.bounds.Width = std::max(0.0f, drop.bounds.Width - indent);
          drop.bounds.Y = frame.Y + frame.Height + 1.5f;
          drop.bounds.Height = 2;
        } else {
          drop.area = true;
        }
      } else {
        drop.bounds.Y += after ? drop.bounds.Height + 1.5f : -1.5f;
        drop.bounds.Height = 2;
      }
      consider(std::move(drop));
    }
    if (!pinned())
      return best;
    const auto source = std::ranges::find(last_, drag_->id, &Row::id);
    for (const auto& area : drag_->areas) {
      const auto hit = area.placement == PinnedTabPlacement::kEssentials
                           ? area.bounds
                           : clip(area.bounds, scrolling);
      if (!contains(hit))
        continue;
      const auto prepared = std::ranges::find(drag_->placements, area.placement,
                                              &PlacementIntent::placement);
      if (!drag_->batch_epoch && prepared == drag_->placements.end())
        continue;
      DropIntent drop{
          {},
          {},
          area.placement == PinnedTabPlacement::kTabs ? hit : area.bounds,
          false,
          area.placement == PinnedTabPlacement::kEssentials,
          !area.line,
          drag_->batch_epoch ? 0 : prepared->ticket,
          area.placement};
      drop.priority = area.priority;
      drop.hit_area = hit.Width * hit.Height;
      if (area.line) {
        drop.bounds.Y += drop.bounds.Height / 2 - 1;
        drop.bounds.Height = 2;
      }
      if (area.line && area.placement == PinnedTabPlacement::kPins &&
          !drag_->batch_epoch && source != last_.end() &&
          source->kind == SidebarRowKind::kPin) {
        // The Pin command leaves an existing loose pin in place. The end
        // marker explicitly orders it after the last remaining root item.
        const auto tail =
            std::find_if(last_.rbegin(), last_.rend(), [&](const Row& row) {
              return row.id != drag_->id && !row.depth &&
                     (row.kind == SidebarRowKind::kFolder ||
                      row.kind == SidebarRowKind::kPin);
            });
        if (tail == last_.rend())
          continue;
        drop.operation = tail->kind == SidebarRowKind::kFolder
                             ? PinnedTabPlacement::kAfterFolder
                             : PinnedTabPlacement::kAfter;
        drop.anchor = tail->id;
        drop.profile = tail->profile_id;
        drop.anchor_ticket = tail->ticket;
        drop.after = true;
        drop.ticket = 0;
      }
      if (drop.tile && source != last_.end() &&
          source->kind == SidebarRowKind::kEssential) {
        const auto count =
            std::ranges::count(last_, SidebarRowKind::kEssential, &Row::kind);
        const auto columns = std::clamp(count, ptrdiff_t{1}, ptrdiff_t{4});
        const auto width = (area.bounds.Width - 8 * (columns - 1)) / columns;
        const auto column =
            std::clamp(static_cast<int>(std::floor((point.X - area.bounds.X) /
                                                   std::max(1.0f, width + 8))),
                       0, static_cast<int>(columns - 1));
        const auto row = std::max(
            0, static_cast<int>(std::floor((point.Y - area.bounds.Y) / 60)));
        const auto slot = row * columns + column;
        ptrdiff_t remaining = 0;
        for (const auto& member : last_) {
          if (member.kind != SidebarRowKind::kEssential ||
              member.id == drag_->id ||
              (drag_->batch_epoch && InBatch(member.id)))
            continue;
          // Existing Essentials need an anchored reorder, including the tail.
          drop.after = remaining++ != slot;
          drop.anchor = member.id;
          drop.profile = member.profile_id;
          drop.operation = drop.after ? PinnedTabPlacement::kAfter
                                      : PinnedTabPlacement::kBefore;
          drop.anchor_ticket = member.ticket;
          drop.ticket = 0;
          if (!drop.after)
            break;
        }
      }
      consider(std::move(drop));
    }
    return best;
  }

  std::optional<BatchDestination> BatchDrop(const DropIntent& drop) const {
    if (!drag_ || !drag_->batch_epoch ||
        batch_generation_ != drag_->batch_epoch || !InBatch(drag_->id) ||
        drop.split_join)
      return std::nullopt;
    BatchDestination target{BatchPlacement::kTabs, batch_space_, {}, {}};
    switch (drop.operation) {
      case PinnedTabPlacement::kEssentials:
        target.placement = BatchPlacement::kEssentials;
        return target;
      case PinnedTabPlacement::kTabs:
        return target;
      case PinnedTabPlacement::kPins:
        target.placement = BatchPlacement::kPins;
        return target;
      case PinnedTabPlacement::kFolderFirst:
      case PinnedTabPlacement::kFolder:
        target.placement = BatchPlacement::kFolder;
        target.folder = drop.anchor;
        // A folder ID tells Core to resolve the first saved nonmoving
        // member, including pins hidden by collapsed disclosure.
        if (drop.operation == PinnedTabPlacement::kFolderFirst)
          target.before = drop.anchor;
        return target;
      default:
        break;
    }
    auto anchor = std::ranges::find(last_, drop.anchor, &Row::id);
    if (anchor == last_.end() || InBatch(anchor->id))
      return std::nullopt;
    if (!anchor->parent.empty()) {
      target.placement = BatchPlacement::kFolder;
      target.folder = anchor->parent;
    } else if (anchor->kind == SidebarRowKind::kPin ||
               anchor->kind == SidebarRowKind::kFolder) {
      target.placement = BatchPlacement::kPins;
    } else if (anchor->kind == SidebarRowKind::kEssential) {
      target.placement = BatchPlacement::kEssentials;
    }
    if (target.placement == BatchPlacement::kPins ||
        target.placement == BatchPlacement::kFolder) {
      if (drop.after)
        target.placement = BatchPlacement::kAfterPinnedSibling;
      target.before = anchor->id;
      return target;
    }
    if (drop.after)
      ++anchor;
    for (; anchor != last_.end(); ++anchor) {
      if (InBatch(anchor->id))
        continue;
      const auto kind = anchor->kind;
      if ((target.placement == BatchPlacement::kTabs &&
           (kind == SidebarRowKind::kRegular ||
            kind == SidebarRowKind::kSplit)) ||
          (target.placement == BatchPlacement::kEssentials &&
           kind == SidebarRowKind::kEssential)) {
        target.before = anchor->id;
        break;
      }
    }
    return target;
  }

  std::optional<DropIntent> PrepareDrop(std::optional<DropIntent> drop) {
    if (!drop || !drag_)
      return std::nullopt;
    if (drag_->batch_epoch) {
      const auto destination = BatchDrop(*drop);
      if (!destination)
        return std::nullopt;
      const auto& previous = drag_->prepared_drop;
      if (!previous || previous->anchor != drop->anchor ||
          previous->operation != drop->operation ||
          previous->after != drop->after) {
        drag_->prepared_drop = drop;
        const auto serial = drag_->serial;
        const auto life = std::weak_ptr<int>(lifetime_);
        const bool valid = SendBatch(*destination, true);
        if (life.expired() || !drag_ || drag_->serial != serial ||
            drag_->batch_epoch != batch_generation_)
          return std::nullopt;
        drag_->prepared_drop_valid = valid;
      }
      return drag_->prepared_drop_valid ? drop : std::nullopt;
    }
    if ((drop->ticket && !drag_->split_source && !drop->split_join) ||
        !pinned()) {
      drop->legacy = !pinned();
      return drop;
    }
    const auto same = [&](const DropIntent& previous) {
      return previous.anchor == drop->anchor &&
             previous.operation == drop->operation &&
             previous.anchor_ticket == drop->anchor_ticket;
    };
    if (!drop->split_join && !drag_->split_source && drag_->prepared_drop &&
        !drag_->prepared_drop->split_join && same(*drag_->prepared_drop)) {
      drop->ticket = drag_->prepared_drop->ticket;
      drop->legacy = drag_->prepared_drop->legacy;
      return drag_->prepared_drop_valid ? drop : std::nullopt;
    }
    const auto source = DragSourceRow();
    const auto anchor = std::ranges::find(last_, drop->anchor, &Row::id);
    if (!source || (!drag_->split_source && anchor == last_.end()))
      return std::nullopt;
    const auto serial = drag_->serial;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto prepare = prepare_pinned_placement_;
    if (drop->split_join) {
      const auto read = split_drop_.source;
      const auto prepare_join = split_drop_.sidebar;
      if (!read || !prepare_join)
        return std::nullopt;
      const auto id = source->id;
      const auto profile = source->profile_id;
      const auto row_ticket = source->ticket;
      const auto captured = read(id, serial);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          !captured || captured->key != id || captured->profile != profile ||
          captured->ticket != row_ticket)
        return std::nullopt;
      const auto position =
          static_cast<int32_t>(PinnedSplitSidebarPlacement::kJoinBeforeFirst) +
          static_cast<int32_t>(*drop->split_join);
      drop->ticket = prepare_join(id, serial, position, drop->anchor,
                                  drop->anchor_ticket, drag_->released);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return std::nullopt;
      return drop->ticket ? drop : std::nullopt;
    }
    const auto ticket =
        drag_->split_source && split_drop_.sidebar
            ? split_drop_.sidebar(drag_->split_tab, serial,
                                  static_cast<int32_t>(drop->operation),
                                  drop->anchor, drop->anchor_ticket,
                                  drag_->released)
        : prepare
            ? prepare(source->id, source->ticket, drop->operation, drop->anchor)
            : 0;
    if (lifetime.expired() || !drag_ || drag_->serial != serial ||
        drag_->canceled)
      return std::nullopt;
    drop->ticket = ticket;
    drop->legacy = false;
    drag_->prepared_drop = *drop;
    drag_->prepared_drop_valid = ticket != 0;
    return drag_->prepared_drop_valid ? drop : std::nullopt;
  }

  struct DragFace {
    Grid root, content;
    Viewbox icon;
    TranslateTransform icon_offset;
    TextBlock slash, title;
    double icon_target_size = NAN, icon_target_x = NAN;
  };

  struct WindowPreview {
    Grid root;
    TextBlock title;
    Border page;
    FontIcon fallback{nullptr};
    ImageBrush image;
  };

  void EnsureWindowPreview() {
    if (window_preview_)
      return;
    window_preview_.emplace(WindowPreview{});
    auto& visual = *window_preview_;
    visual.root.Background(style_.address());
    RowDefinition heading;
    heading.Height({30, GridUnitType::Pixel});
    visual.root.RowDefinitions().Append(heading);
    visual.root.RowDefinitions().Append(RowDefinition());
    Grid title;
    title.Margin({12, 0, 12, 0});
    ColumnDefinition icon;
    icon.Width({21, GridUnitType::Pixel});
    title.ColumnDefinitions().Append(icon);
    title.ColumnDefinitions().Append(ColumnDefinition());
    auto glyph = NamedGlyph(L"square.on.square", 13);
    glyph.Foreground(style_.secondary());
    title.Children().Append(glyph);
    visual.title.FontSize(12);
    visual.title.FontWeight(Windows::UI::Text::FontWeights::Medium());
    visual.title.Foreground(style_.primary());
    visual.title.VerticalAlignment(VerticalAlignment::Center);
    visual.title.TextTrimming(TextTrimming::CharacterEllipsis);
    Grid::SetColumn(visual.title, 1);
    title.Children().Append(visual.title);
    visual.root.Children().Append(title);
    Grid body;
    visual.image.Stretch(Stretch::UniformToFill);
    visual.image.AlignmentX(AlignmentX::Center);
    visual.image.AlignmentY(AlignmentY::Top);
    visual.page.Background(visual.image);
    body.Children().Append(visual.page);
    visual.fallback = NamedGlyph(L"globe", 28);
    visual.fallback.Foreground(style_.secondary());
    visual.fallback.HorizontalAlignment(HorizontalAlignment::Center);
    visual.fallback.VerticalAlignment(VerticalAlignment::Center);
    body.Children().Append(visual.fallback);
    Grid::SetRow(body, 1);
    visual.root.Children().Append(body);
    MakeDragVisualInert(visual.root);
  }

  void PresentWindowPreview(bool entering) {
    EnsureWindowPreview();
    if (const auto row = DragSourceRow())
      window_preview_->title.Text(row->title);
    preview_.Child(window_preview_->root);
    preview_.CornerRadius(Radius(appearance::kPageCornerRadius));
    preview_.Opacity(1);
    preview_.Visibility(Visibility::Visible);
    if (!entering)
      return;
    const bool first_row = drag_ && !drag_->preview_tile.has_value();
    const double width = first_row
                             ? std::max(220.0, double(drag_->bounds.Width))
                             : preview_.ActualWidth();
    const double height =
        first_row ? appearance::kTabRowHeight : preview_.ActualHeight();
    StopSizeSpring(ghost_size_motion_);
    preview_.Width(320);
    preview_.Height(224);
    if (!SidebarAnimationsEnabled() || width <= 0 || height <= 0)
      return;
    using namespace Microsoft::UI::Xaml::Media::Animation;
    ghost_size_motion_ = Storyboard();
    ghost_size_motion_.FillBehavior(FillBehavior::Stop);
    for (const auto& value : {std::tuple{L"Width", width, 320.0},
                              std::tuple{L"Height", height, 224.0}}) {
      DoubleAnimation animation;
      animation.From(box_value(std::get<1>(value))
                         .as<Windows::Foundation::IReference<double>>());
      animation.To(box_value(std::get<2>(value))
                       .as<Windows::Foundation::IReference<double>>());
      animation.Duration(
          {std::chrono::milliseconds(160), DurationType::TimeSpan});
      animation.EnableDependentAnimation(true);
      ExponentialEase ease;
      ease.Exponent(5);
      ease.EasingMode(EasingMode::EaseOut);
      animation.EasingFunction(ease);
      Storyboard::SetTarget(animation, preview_);
      Storyboard::SetTargetProperty(animation, std::get<0>(value));
      ghost_size_motion_.Children().Append(animation);
    }
    ghost_size_motion_.Begin();
  }

  bool PreviewWindowDrag(bool released) {
    if (drag_ && drag_->batch_epoch)
      return false;
    const auto row = DragSourceRow();
    if (!drag_ || private_mode_ || drag_->split_source || !row ||
        row->kind != SidebarRowKind::kRegular || row->pinned ||
        !window_drag_callbacks_.preview || !window_drag_screen_)
      return false;
    const auto screen = window_drag_screen_(viewport_, drag_->location);
    if (!screen) {
      CancelDrag();
      return true;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    const bool was_outside = TabWindowDragOutside();
    TabWindowDragDecision next;
    const bool read = window_drag_callbacks_.preview(
        window_drag_callbacks_.context, window_drag_owner_, row->id.c_str(),
        row->ticket, serial, *screen, GetCapture(), released, &next);
    if (lifetime.expired() || !drag_ || drag_->serial != serial ||
        drag_->canceled)
      return true;
    if (!read) {
      if (was_outside)
        CancelDrag();
      return was_outside;
    }
    if (next.mode != TabWindowDragMode::kInside &&
        next.mode != TabWindowDragMode::kOutside &&
        next.mode != TabWindowDragMode::kForeignWindow &&
        next.mode != TabWindowDragMode::kRefused) {
      CancelDrag();
      return true;
    }
    window_drag_decision_ = next;
    if (next.mode == TabWindowDragMode::kInside) {
      if (was_outside) {
        StopSizeSpring(ghost_size_motion_);
        preview_.Child(ghost_face_ ? ghost_face_->root : Grid{nullptr});
        ghost_target_width_ = ghost_target_height_ = 0;
        drag_->preview_tile.reset();
      }
      return false;
    }
    if (!was_outside && drag_->split_ticket && split_drop_.cancel) {
      drag_->split_ticket = 0;
      split_drop_.cancel(serial);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return true;
    }
    HideSplitJoin();
    insertion_.Visibility(Visibility::Collapsed);
    essential_slot_.Visibility(Visibility::Collapsed);
    PresentWindowPreview(!was_outside);
    return true;
  }

  static void PresentDragFace(DragFace& face, bool tile, bool animate) {
    if (animate) {
      SidebarOpacity(face.title, tile ? 0 : 1, 240);
      SidebarOpacity(face.slash, tile ? 0 : 1, 240);
    } else {
      face.title.OpacityTransition(nullptr);
      face.slash.OpacityTransition(nullptr);
      face.title.Opacity(tile ? 0 : 1);
      face.slash.Opacity(tile ? 0 : 1);
    }
  }

  DragFace DragVisual(const Row& row, bool tile) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    drag_trace(240, tile);
    DragFace face;
    const auto& surface = face.root;
    Media::Brush material = SolidColorBrush(drag_surface_());
    drag_trace(241, tile);
    try {
      const Windows::UI::ViewManagement::UISettings settings;
      drag_trace(242, tile);
      const bool high_contrast =
          Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
      drag_trace(243, tile);
      if (!high_contrast && settings.AdvancedEffectsEnabled()) {
        AcrylicBrush acrylic;
        acrylic.TintColor(drag_surface_());
        acrylic.TintOpacity(0.45);
        acrylic.FallbackColor(drag_surface_());
        material = acrylic;
      }
    } catch (const hresult_error&) {
      // The opaque surface remains available without advanced materials.
    }
    drag_trace(244, tile);
    surface.Background(material);
    drag_trace(245, tile);
    Border wash;
    wash.Background(style_.ghost_wash());
    surface.Children().Append(wash);
    drag_trace(246, tile);
    const auto& content = face.content;
    content.Margin({10, 0, 10, 0});
    content.VerticalAlignment(VerticalAlignment::Center);
    ColumnDefinition icon_column;
    icon_column.Width({25, GridUnitType::Pixel});
    content.ColumnDefinitions().Append(icon_column);
    ColumnDefinition slash_column;
    slash_column.Width({RowAway(row) ? 14.0 : 0.0, GridUnitType::Pixel});
    content.ColumnDefinitions().Append(slash_column);
    content.ColumnDefinitions().Append(ColumnDefinition());
    face.icon.Child(
        icons_.Make(row.id, 0, row.ticket, row.icon, 24, style_.secondary()));
    face.icon.Width(tile ? 24 : 16);
    face.icon.Height(tile ? 24 : 16);
    face.icon.HorizontalAlignment(HorizontalAlignment::Left);
    face.icon.VerticalAlignment(VerticalAlignment::Center);
    face.icon.RenderTransform(face.icon_offset);
    Grid::SetColumnSpan(face.icon, 3);
    content.Children().Append(face.icon);
    face.slash.Text(RowAway(row) ? L"/" : L"");
    face.slash.FontSize(17);
    face.slash.FontWeight(Windows::UI::Text::FontWeights::Medium());
    face.slash.Foreground(style_.secondary());
    Grid::SetColumn(face.slash, 1);
    content.Children().Append(face.slash);
    face.title.Text(drag_ && drag_->batch_epoch
                        ? hstring(std::to_wstring(batch_ids_.size()) +
                                  (batch_ids_.size() == 1 ? L" tab" : L" tabs"))
                        : hstring(row.title));
    face.title.FontSize(13);
    face.title.FontWeight(Windows::UI::Text::FontWeights::Medium());
    face.title.TextTrimming(TextTrimming::CharacterEllipsis);
    face.title.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(face.title, 2);
    content.Children().Append(face.title);
    PresentDragFace(face, tile, false);
    drag_trace(251, tile);
    surface.Children().Append(content);
    drag_trace(252, tile);
    MakeDragVisualInert(surface);
    drag_trace(253, tile);
    return face;
  }

  static void StopSizeSpring(
      Microsoft::UI::Xaml::Media::Animation::Storyboard& motion) noexcept {
    try {
      if (motion)
        motion.Stop();
    } catch (const hresult_error&) {
    }
    motion = nullptr;
  }

  static void AppendSizeSpring(
      const Microsoft::UI::Xaml::Media::Animation::Storyboard& motion,
      const DependencyObject& element,
      const wchar_t* property,
      double from,
      double to,
      int delay_ms = 0) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    constexpr double response = 0.24, damping = 0.88;
    const double omega = 2 * 3.14159265358979323846 / response;
    const double root = std::sqrt(1 - damping * damping);
    const double duration = -std::log(0.001) / (damping * omega);
    DoubleAnimationUsingKeyFrames animation;
    animation.EnableDependentAnimation(true);
    // Hold the original width until translation starts. Delaying the
    // Storyboard itself would expose the new layout width during the wait.
    if (delay_ms) {
      LinearDoubleKeyFrame hold;
      hold.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
      hold.Value(from);
      animation.KeyFrames().Append(hold);
    }
    for (int index = 0; index <= 30; ++index) {
      const double t = duration * index / 30;
      const double progress =
          index == 30 ? 1
                      : 1 - std::exp(-damping * omega * t) *
                                (std::cos(omega * root * t) +
                                 damping / root * std::sin(omega * root * t));
      LinearDoubleKeyFrame frame;
      frame.KeyTime(KeyTimeHelper::FromTimeSpan(
          std::chrono::duration_cast<Windows::Foundation::TimeSpan>(
              std::chrono::duration<double>(t) +
              std::chrono::milliseconds(delay_ms))));
      frame.Value(std::max(0.0, from + (to - from) * progress));
      animation.KeyFrames().Append(frame);
    }
    Storyboard::SetTarget(animation, element);
    Storyboard::SetTargetProperty(animation, property);
    motion.Children().Append(animation);
  }

  static void SpringWidth(DragShift& shifted,
                          double base,
                          double target,
                          bool animate) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double current = shifted.element.Width();
    const bool hold_left =
        shifted.element.HorizontalAlignment() == HorizontalAlignment::Left;
    const double from = std::isfinite(current) && current >= 0
                            ? current
                            : shifted.element.ActualWidth();
    StopSizeSpring(shifted.width_motion);
    const auto alignment =
        shifted.width_target ? HorizontalAlignment::Left : shifted.alignment;
    shifted.element.HorizontalAlignment(alignment);
    shifted.element.Width(base);
    if (!animate || !SidebarAnimationsEnabled() || !std::isfinite(from) ||
        from < 0 || !std::isfinite(target) || target < 0 || from == target)
      return;
    try {
      shifted.width_motion = Storyboard();
      shifted.width_motion.FillBehavior(FillBehavior::Stop);
      AppendSizeSpring(shifted.width_motion, shifted.element, L"Width", from,
                       target, shifted.delay);
      if (hold_left && alignment != HorizontalAlignment::Left) {
        const auto width = shifted.width_motion.Children()
                               .GetAt(0)
                               .as<DoubleAnimationUsingKeyFrames>();
        ObjectAnimationUsingKeyFrames hold;
        for (const auto key :
             {KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)),
              width.KeyFrames()
                  .GetAt(width.KeyFrames().Size() - 1)
                  .KeyTime()}) {
          DiscreteObjectKeyFrame frame;
          frame.KeyTime(key);
          frame.Value(box_value(HorizontalAlignment::Left));
          hold.KeyFrames().Append(frame);
        }
        Storyboard::SetTarget(hold, shifted.element);
        Storyboard::SetTargetProperty(hold, L"HorizontalAlignment");
        shifted.width_motion.Children().Append(hold);
      }
      shifted.width_motion.Begin();
    } catch (const hresult_error&) {
      StopSizeSpring(shifted.width_motion);
    }
  }

  void MorphGhost(double width, double height, bool animate) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    drag_trace(280, animate);
    using namespace Microsoft::UI::Xaml::Media::Animation;
    if (!std::isfinite(width) || width < 0 || !std::isfinite(height) ||
        height < 0)
      return;
    const bool tile = drag_ && drag_->preview_tile == true;
    const double icon_size = tile ? 24 : 16;
    const double icon_x =
        tile ? std::max(0.0, (width - 20 - icon_size) / 2) : 0;
    const auto set_endpoints = [&] {
      preview_.Width(width);
      preview_.Height(height);
      ghost_target_width_ = width;
      ghost_target_height_ = height;
      if (ghost_face_) {
        ghost_face_->icon.Width(icon_size);
        ghost_face_->icon.Height(icon_size);
        ghost_face_->icon_offset.X(icon_x);
        ghost_face_->icon_target_size = icon_size;
        ghost_face_->icon_target_x = icon_x;
      }
    };
    try {
      const bool same_icon =
          !ghost_face_ || (ghost_face_->icon_target_size == icon_size &&
                           ghost_face_->icon_target_x == icon_x);
      if (ghost_target_width_ == width && ghost_target_height_ == height &&
          same_icon && animate && SidebarAnimationsEnabled())
        return;
      const double from_width = preview_.Width(),
                   from_height = preview_.Height();
      const double from_icon_width =
          ghost_face_ ? ghost_face_->icon.Width() : NAN;
      const double from_icon_height =
          ghost_face_ ? ghost_face_->icon.Height() : NAN;
      const double from_icon_x =
          ghost_face_ ? unbox_value<double>(ghost_face_->icon_offset.GetValue(
                            TranslateTransform::XProperty()))
                      : NAN;
      StopSizeSpring(ghost_size_motion_);
      drag_trace(281, animate);
      set_endpoints();
      drag_trace(284, animate);
      if (!animate || !SidebarAnimationsEnabled() ||
          !std::isfinite(from_width) || from_width < 0 ||
          !std::isfinite(from_height) || from_height < 0) {
        if (ghost_face_)
          PresentDragFace(*ghost_face_, tile, false);
        return;
      }
      ghost_size_motion_ = Storyboard();
      drag_trace(285, animate);
      ghost_size_motion_.FillBehavior(FillBehavior::Stop);
      AppendSizeSpring(ghost_size_motion_, preview_, L"Width", from_width,
                       width);
      drag_trace(286, animate);
      AppendSizeSpring(ghost_size_motion_, preview_, L"Height", from_height,
                       height);
      if (ghost_face_ && std::isfinite(from_icon_width) &&
          std::isfinite(from_icon_height) && std::isfinite(from_icon_x)) {
        AppendSizeSpring(ghost_size_motion_, ghost_face_->icon, L"Width",
                         from_icon_width, icon_size);
        AppendSizeSpring(ghost_size_motion_, ghost_face_->icon, L"Height",
                         from_icon_height, icon_size);
        AppendSizeSpring(ghost_size_motion_, ghost_face_->icon_offset, L"X",
                         from_icon_x, icon_x);
      }
      drag_trace(287, animate);
      ghost_size_motion_.Begin();
      drag_trace(288, animate);
    } catch (const hresult_error&) {
      StopSizeSpring(ghost_size_motion_);
      set_endpoints();
      if (ghost_face_)
        PresentDragFace(*ghost_face_, tile, false);
    }
  }

  void RefreshDragFace(const Row& source,
                       const std::optional<DropIntent>& drop) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    // A group keeps its count legible, including over a narrow Essential.
    const bool tile = !drag_->batch_epoch && drop && drop->tile;
    const bool first_preview = !drag_->preview_tile.has_value();
    if (first_preview) {
      ghost_face_ = DragVisual(source, tile);
      preview_.Child(ghost_face_->root);
    } else if (drag_->preview_tile != tile) {
      PresentDragFace(*ghost_face_, tile, true);
    }
    preview_.CornerRadius(Radius(tile ? 12 : appearance::kTabRowCornerRadius));
    drag_->preview_tile = tile;
    const auto count =
        std::ranges::count(last_, SidebarRowKind::kEssential, &Row::kind) +
        (source.kind != SidebarRowKind::kEssential);
    const auto columns = std::clamp(count, ptrdiff_t{1}, ptrdiff_t{4});
    const double width =
        tile ? (essentials_.ActualWidth() - 8 * (columns - 1)) / columns
             : std::max(220.0, static_cast<double>(drag_->bounds.Width));
    const double height = tile ? 52 : appearance::kTabRowHeight;
    drag_trace(219, tile);
    MorphGhost(width, height, !first_preview);
    drag_trace(220, tile);
  }

  bool OverDragSourceSlot(Windows::Foundation::Point point) const {
    if (!drag_ || !drag_->started)
      return false;
    const auto source = std::ranges::find(last_, drag_->id, &Row::id);
    if (source == last_.end())
      return false;
    const auto viewport = viewport_;
    const auto root = controls_[source - last_.begin()].root;
    const FrameworkElement clip = source->kind == SidebarRowKind::kEssential
                                      ? essentials_.as<FrameworkElement>()
                                      : scroll_.as<FrameworkElement>();
    if (!root)
      return false;
    const auto bounds = root.TransformToVisual(viewport).TransformBounds(
        {0, 0, static_cast<float>(root.ActualWidth()),
         static_cast<float>(root.ActualHeight())});
    const auto visible = clip.TransformToVisual(viewport).TransformBounds(
        {0, 0, static_cast<float>(clip.ActualWidth()),
         static_cast<float>(clip.ActualHeight())});
    return point.X >= std::max(0.0f, std::max(bounds.X, visible.X)) &&
           point.Y >= std::max(0.0f, std::max(bounds.Y, visible.Y)) &&
           point.X < std::min(static_cast<float>(viewport.ActualWidth()),
                              std::min(bounds.X + bounds.Width,
                                       visible.X + visible.Width)) &&
           point.Y < std::min(static_cast<float>(viewport.ActualHeight()),
                              std::min(bounds.Y + bounds.Height,
                                       visible.Y + visible.Height));
  }

  bool DragCueChangesPlacement(const DropIntent& drop) const {
    // The grabbed row alone cannot establish a no-op for a mixed selection.
    if (!drag_ || drag_->batch_epoch)
      return true;
    const auto source = std::ranges::find(last_, drag_->id, &Row::id);
    if (source == last_.end())
      return true;
    const std::string_view source_folder = source->parent;
    const auto parent = std::ranges::find(last_, source->parent, &Row::id);
    const bool collapsed = parent != last_.end() && parent->collapsed;
    std::vector<std::string_view> members;
    for (const auto& row : last_) {
      const bool member =
          source->kind == SidebarRowKind::kEssential
              ? row.kind == SidebarRowKind::kEssential
          : source->kind == SidebarRowKind::kRegular
              ? row.kind == SidebarRowKind::kRegular ||
                    row.kind == SidebarRowKind::kSplit
          : source->kind == SidebarRowKind::kPin
              ? row.kind == SidebarRowKind::kPin ||
                    (row.kind == SidebarRowKind::kFolder && row.parent.empty())
              : (row.kind == SidebarRowKind::kFolderTab ||
                 row.kind == SidebarRowKind::kFolder) &&
                    row.parent == source_folder;
      if (member)
        members.push_back(row.id);
    }
    const auto current = std::ranges::find(members, source->id);
    if (current == members.end())
      return true;
    const bool before = drop.operation == PinnedTabPlacement::kBefore ||
                        drop.operation == PinnedTabPlacement::kBeforeFolder;
    if (before || drop.operation == PinnedTabPlacement::kAfter ||
        drop.operation == PinnedTabPlacement::kAfterFolder) {
      if (source->kind != SidebarRowKind::kPin &&
          (drop.operation == PinnedTabPlacement::kBeforeFolder ||
           drop.operation == PinnedTabPlacement::kAfterFolder))
        return true;
      const auto anchor = std::ranges::find(members, drop.anchor);
      if (anchor == members.end())
        return true;
      if (anchor == current)
        return false;
      return before ? std::next(current) != anchor
                    : std::next(anchor) != current;
    }
    if (drop.operation == PinnedTabPlacement::kFolderFirst &&
        source->kind == SidebarRowKind::kFolderTab &&
        drop.anchor == source_folder)
      return collapsed || current != members.begin();
    const bool same_container =
        (drop.operation == PinnedTabPlacement::kTabs &&
         source->kind == SidebarRowKind::kRegular) ||
        (drop.operation == PinnedTabPlacement::kPins &&
         source->kind == SidebarRowKind::kPin) ||
        (drop.operation == PinnedTabPlacement::kEssentials &&
         source->kind == SidebarRowKind::kEssential) ||
        (drop.operation == PinnedTabPlacement::kFolder &&
         source->kind == SidebarRowKind::kFolderTab &&
         drop.anchor == source_folder);
    return !same_container || std::next(current) != members.end();
  }

  void RefreshSplitJoinLabels() {
    if (!split_join_preview_)
      return;
    auto& preview = *split_join_preview_;
    const auto target = std::ranges::find(last_, preview.anchor, &Row::id);
    const auto root = preview.target.get();
    if (!root || target == last_.end() || target->ticket != preview.ticket ||
        controls_[target - last_.begin()].root != root || !DragActive()) {
      HideSplitJoin();
      return;
    }
    root.Opacity(0);
    for (auto& face : preview.faces) {
      const auto row = std::ranges::find(last_, face.pane.id, &Row::id);
      const auto member =
          std::ranges::find(target->panes, face.pane.id, &Pane::id);
      if (row != last_.end() && row->kind != SidebarRowKind::kSplit &&
          row->ticket == face.pane.ticket) {
        face.pane.title = row->title;
        face.icon = row->icon;
      } else if (member != target->panes.end() &&
                 member->ticket == face.pane.ticket) {
        face.pane.title = member->title;
      } else {
        HideSplitJoin();
        return;
      }
      RefreshSplitLabel(face.label, face.pane.id, face.pane.ticket,
                        face.pane.title);
      icons_.Refresh(face.label.icon, face.pane.id, 0, face.pane.ticket,
                     face.icon, 14, style_.secondary());
    }
  }

  void HideSplitJoin() {
    preview_.Opacity(1);
    split_join_.Visibility(Visibility::Collapsed);
    if (split_join_preview_) {
      for (auto& face : split_join_preview_->faces) {
        if (face.motion)
          face.motion.Stop();
      }
      if (const auto target = split_join_preview_->target.get())
        target.Opacity(split_join_preview_->target_opacity);
      split_join_preview_.reset();
      split_join_.Child(nullptr);
    }
  }

  void PresentSplitJoin(const DropIntent* drop) {
    if (!drop || !drop->split_join || !drag_) {
      HideSplitJoin();
      return;
    }
    const auto target = std::ranges::find(last_, drop->anchor, &Row::id);
    const auto source = DragSourceRow();
    if (target == last_.end() || !source ||
        target->ticket != drop->anchor_ticket) {
      HideSplitJoin();
      return;
    }
    const bool same_target = split_join_preview_ &&
                             split_join_preview_->anchor == drop->anchor &&
                             split_join_preview_->ticket == drop->anchor_ticket;
    if (!same_target) {
      HideSplitJoin();
      split_join_preview_.emplace(SplitJoinPreview{});
      auto& preview = *split_join_preview_;
      preview.anchor = drop->anchor;
      preview.ticket = drop->anchor_ticket;
      preview.position = *drop->split_join;
      const auto target_root = controls_[target - last_.begin()].root;
      preview.target = make_weak(target_root);
      preview.target_opacity = target_root.Opacity();
      target_root.Opacity(0);
      auto members = target->panes;
      if (members.empty())
        members.push_back({target->id, target->title, false, target->ticket});
      members.push_back({source->id, source->title, false, source->ticket});
      preview.faces.reserve(members.size());
      for (const auto& pane : members) {
        auto& face = preview.faces.emplace_back();
        face.pane = pane;
        face.icon = pane.id == source->id   ? source->icon
                    : pane.id == target->id ? target->icon
                                            : L"";
        face.root.Height(29);
        face.root.CornerRadius(Radius(7));
        face.root.RenderTransform(face.offset);
        auto label =
            RefreshSplitLabel(face.label, pane.id, pane.ticket, pane.title);
        icons_.Refresh(face.label.icon, pane.id, 0, pane.ticket, face.icon, 14,
                       style_.secondary());
        label.Margin({6, 0, 6, 0});
        label.VerticalAlignment(VerticalAlignment::Center);
        face.root.Children().Append(label);
        face.root.Background(pane.id == source->id
                                 ? Brush(style_.accent().Color(), 0.18)
                                 : Brush(style_.primary().Color(), 0.08));
        if (pane.id == source->id) {
          Microsoft::UI::Xaml::Shapes::Rectangle outline;
          outline.RadiusX(7);
          outline.RadiusY(7);
          outline.Stroke(style_.accent());
          outline.StrokeThickness(1);
          outline.StrokeDashArray().Append(4);
          outline.StrokeDashArray().Append(3);
          face.root.Children().Append(outline);
        }
        MakeDragVisualInert(face.root);
        preview.strip.Children().Append(face.root);
      }
      preview.strip.Background(Brush(style_.primary().Color(), 0.08));
      MakeDragVisualInert(preview.strip);
      split_join_.Child(preview.strip);
    }
    auto& preview = *split_join_preview_;
    const bool changed = !same_target || preview.position != *drop->split_join;
    const double width = std::max(
        0.0, (drop->bounds.Width - 8.0 - 4.0 * (preview.faces.size() - 1)) /
                 preview.faces.size());
    for (size_t i = 0; i < preview.faces.size(); ++i) {
      auto& face = preview.faces[i];
      const auto column = i + 1 == preview.faces.size() ? *drop->split_join
                          : i < *drop->split_join       ? i
                                                        : i + 1;
      const double x = 4 + column * (width + 4);
      face.root.Width(width);
      Canvas::SetTop(face.root, 4);
      if (changed) {
        const double from = face.offset.X();
        if (face.motion)
          face.motion.Stop();
        face.offset.X(x);
        if (same_target && SidebarAnimationsEnabled() && from != x) {
          using namespace Microsoft::UI::Xaml::Media::Animation;
          face.motion = Storyboard();
          DoubleAnimation movement;
          movement.From(
              box_value(from).as<Windows::Foundation::IReference<double>>());
          movement.To(
              box_value(x).as<Windows::Foundation::IReference<double>>());
          movement.Duration(
              {std::chrono::milliseconds(160), DurationType::TimeSpan});
          CubicEase ease;
          ease.EasingMode(EasingMode::EaseOut);
          movement.EasingFunction(ease);
          Storyboard::SetTarget(movement, face.offset);
          Storyboard::SetTargetProperty(movement, L"X");
          face.motion.Children().Append(movement);
          face.motion.Begin();
        }
      } else if (!SidebarAnimationsEnabled()) {
        if (face.motion)
          face.motion.Stop();
        face.offset.X(x);
      }
    }
    preview.position = *drop->split_join;
    split_join_.Width(drop->bounds.Width);
    split_join_.Height(37);
    Canvas::SetLeft(split_join_, drop->bounds.X);
    Canvas::SetTop(split_join_, drop->bounds.Y);
    split_join_.Visibility(Visibility::Visible);
    preview_.Opacity(0);
  }

  std::optional<FolderPreview::Drop> PreviewMemberTarget(
      const std::string& member,
      Windows::Foundation::Point point) const {
    if (drag_ || !pinned() || private_mode_ || inline_rename_ ||
        !viewport_.IsLoaded() || controls_.size() != last_.size())
      return std::nullopt;
    point = viewport_.XamlRoot()
                .Content()
                .as<UIElement>()
                .TransformToVisual(viewport_)
                .TransformPoint(point);
    const auto inside = [point](Windows::Foundation::Rect frame) {
      return point.X >= frame.X && point.X < frame.X + frame.Width &&
             point.Y >= frame.Y && point.Y < frame.Y + frame.Height;
    };
    const auto scrolling = DragListBounds(scroll_);
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      const bool header = row.kind == SidebarRowKind::kFolder;
      const auto root = header ? controls_[i].button.as<FrameworkElement>()
                               : controls_[i].root.as<FrameworkElement>();
      const bool tile = row.kind == SidebarRowKind::kEssential;
      if (row.id == member || !root || !root.IsLoaded() || !row.ticket ||
          (!tile && !inside(scrolling)) || (!header && !Draggable(row)))
        continue;
      const auto bounds = RowBounds(root);
      if (!inside(bounds))
        continue;
      const bool after = tile ? point.X >= bounds.X + bounds.Width / 2
                              : point.Y >= bounds.Y + bounds.Height / 2;
      return FolderPreview::Drop{member, row.id, row.ticket, false,
                                 !header && after};
    }
    return std::nullopt;
  }

  void ShowMemberCue(const std::optional<FolderPreview::Drop>& target) {
    if (drag_)
      return;
    drag_overlay_.Visibility(Visibility::Collapsed);
    if (!target)
      return;
    const auto row = std::ranges::find(last_, target->row, &Row::id);
    if (row == last_.end() || row->ticket != target->ticket)
      return;
    const bool header = row->kind == SidebarRowKind::kFolder;
    const auto& control = controls_[row - last_.begin()];
    const auto frame = RowBounds(header ? control.button.as<FrameworkElement>()
                                        : control.root.as<FrameworkElement>());
    const bool tile = row->kind == SidebarRowKind::kEssential;
    insertion_.Width(tile ? 2 : frame.Width);
    insertion_.Height(tile || header ? frame.Height : 2);
    insertion_.CornerRadius(Radius(header ? 10 : 0));
    insertion_.BorderThickness(header ? Thickness{2, 2, 2, 2} : Thickness{});
    insertion_.BorderBrush(style_.drop_border());
    insertion_.Background(header ? style_.drop_fill() : style_.accent());
    Canvas::SetLeft(insertion_,
                    frame.X + (tile && target->after ? frame.Width - 2 : 0));
    Canvas::SetTop(insertion_,
                   frame.Y + (!tile && target->after ? frame.Height - 2 : 0));
    insertion_.Visibility(Visibility::Visible);
    essential_slot_.Visibility(Visibility::Collapsed);
    preview_.Visibility(Visibility::Collapsed);
    drag_overlay_.Visibility(Visibility::Visible);
  }

  bool OverFolderPreview(Windows::Foundation::Point point, bool release) {
    if (!drag_ || drag_->batch_epoch || drag_->split_source ||
        !folder_preview_ || !folder_preview_->active())
      return false;
    const auto source = DragSourceRow();
    if (!source)
      return false;
    const auto root = viewport_.XamlRoot();
    return root &&
           folder_preview_->OverPreview(
               viewport_.TransformToVisual(root.Content().as<UIElement>())
                   .TransformPoint(point),
               source->id, source->ticket, release);
  }

  void PresentDragCue(const std::optional<DropIntent>& drop) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    const auto serial = drag_ ? drag_->serial : 0;
    const bool self_slot = drag_ && OverDragSourceSlot(drag_->location);
    if (drag_trace_lifetime.expired() ||
        (serial && (!drag_ || drag_->serial != serial)))
      return;
    const auto cue =
        drop && !self_slot &&
                (drop->split_join || DragCueChangesPlacement(*drop))
            ? &*drop
            : nullptr;
    if (drag_ && !drag_->batch_epoch && !drag_->split_source) {
      const bool header = cue && cue->area &&
                          cue->operation == PinnedTabPlacement::kFolderFirst;
      folder_preview_->Dwell(header ? FolderSource(cue->anchor) : std::nullopt);
      if (drag_trace_lifetime.expired() || !DragActive() ||
          drag_->serial != serial)
        return;
    }
    PresentSplitJoin(cue);
    drag_trace(226, cue && cue->tile);
    essential_slot_.Visibility(cue && cue->tile ? Visibility::Visible
                                                : Visibility::Collapsed);
    insertion_.Visibility(cue && !cue->tile && !cue->split_join
                              ? Visibility::Visible
                              : Visibility::Collapsed);
    if (cue && !cue->split_join) {
      const auto& frame = cue->bounds;
      if (cue->tile) {
        essential_slot_.Width(frame.Width);
        essential_slot_.Height(frame.Height);
        Canvas::SetLeft(essential_slot_, frame.X);
        Canvas::SetTop(essential_slot_, frame.Y);
      } else {
        insertion_.CornerRadius(Radius(cue->area ? 10 : 0));
        insertion_.BorderThickness(cue->area ? Thickness{2, 2, 2, 2}
                                             : Thickness{});
        insertion_.BorderBrush(style_.drop_border());
        insertion_.Background(cue->area ? style_.drop_fill() : style_.accent());
        insertion_.Width(frame.Width);
        insertion_.Height(cue->area ? frame.Height : 2);
        Canvas::SetLeft(insertion_, frame.X);
        Canvas::SetTop(insertion_, frame.Y);
      }
    }
    drag_trace(227, cue && cue->tile);
  }

  void UpdateDragAlt(bool pressed) {
    if (!DragActive() || drag_->released || drag_->split_source ||
        drag_->batch_epoch || !pinned() || private_mode_ ||
        !HasDragPointerCapture(CurrentDragSourceControl(), drag_->pointer))
      return;
    // Keep the latest physical pointer sample when layout is still busy.
    const auto& pending = drag_->pending_input;
    if ((pending ? pending->alt : drag_->alt) != pressed)
      ProcessDragInput(
          {pending ? pending->point : drag_->location, false, pressed});
  }

  void RememberDragInput(DragInput input) {
    if (!drag_ || (drag_->pending_input && drag_->pending_input->release))
      return;
    drag_->pending_input = input;
  }

  void QueueDragInput() {
    if (!drag_ || drag_->canceled || drag_->finishing ||
        drag_->geometry_refreshing || drag_->input_queued ||
        !drag_->pending_input)
      return;
    const auto serial = drag_->serial;
    drag_->input_queued = true;
    if (!viewport_.DispatcherQueue().TryEnqueue(
            [this, serial, lifetime = std::weak_ptr<int>(lifetime_)] {
              if (lifetime.expired() || !drag_ || drag_->serial != serial)
                return;
              drag_->input_queued = false;
              // A callback may pump the queue while layout still owns the
              // gesture. Its outer completion drains the pending input once.
              if (drag_->geometry_refreshing || !drag_->pending_input)
                return;
              const auto input = *drag_->pending_input;
              drag_->pending_input.reset();
              ProcessDragInput(input, true);
            })) {
      if (drag_ && drag_->serial == serial) {
        drag_->input_queued = false;
        CancelDrag();
        EndDrag();
      }
    }
  }

  void FinishDragProcessing(uint64_t serial) {
    if (!drag_ || drag_->serial != serial)
      return;
    drag_->geometry_refreshing = false;
    if (drag_->released && drag_->canceled) {
      EndDrag();
      return;
    }
    const bool refresh = std::exchange(drag_->geometry_pending, false);
    QueueDragInput();
    if (refresh)
      QueueScrollRefresh();
  }

  void ProcessDragInput(DragInput input, bool deferred = false) {
    if (!drag_ || drag_->finishing ||
        (input.release ? !drag_->released : drag_->released))
      return;
    if (drag_->geometry_refreshing) {
      RememberDragInput(input);
      return;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    drag_->pending_input.reset();
    drag_->alt = input.alt;
    drag_->geometry_refreshing = true;
    try {
      if (input.release)
        FinishDragAt(input.point, deferred);
      else if (!drag_->released)
        ContinueDragAt(input.point);
    } catch (...) {
      if (!lifetime.expired() && drag_ && drag_->serial == serial) {
        CancelDrag();
        FinishDragProcessing(serial);
      }
      throw;
    }
    if (!lifetime.expired())
      FinishDragProcessing(serial);
  }

  bool PresentDragGhost(Windows::Foundation::Point point,
                        const std::optional<DropIntent>& drop) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    const auto drag_trace = [this, lifetime](unsigned stage,
                                             unsigned kind = 0) {
      if (!lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    const bool outside = TabWindowDragOutside();
    // The floating card needs the pointer itself. Its title offset belongs
    // to the popup monitor, which can have a different scale from the row.
    auto origin = point;
    if (!outside) {
      origin.X -= drag_->origin.X - drag_->bounds.X;
      origin.Y -= drag_->origin.Y - drag_->bounds.Y;
    }
    // A stable finite host envelope includes the largest tile and spring
    // overshoot.
    preview_.MaxWidth(std::max({outside ? 320.0 : 220.0,
                                static_cast<double>(drag_->bounds.Width),
                                essentials_.ActualWidth()}) +
                      8);
    drag_trace(221, drop && drop->tile);
    preview_.MaxHeight(outside ? 224 : 60);
    drag_trace(222, drop && drop->tile);
    try {
      uint32_t child = 0;
      if (drag_overlay_.Children().IndexOf(preview_, child))
        drag_overlay_.Children().RemoveAt(child);
      if (viewport_.Children().IndexOf(drag_overlay_, child)) {
        drag_overlay_index_ = child;
        viewport_.Children().RemoveAt(child);
      }
      drag_overlay_.Width(viewport_.ActualWidth());
      drag_overlay_.Height(viewport_.ActualHeight());
      drag_trace(223, drop && drop->tile);
      const auto actual_source = CurrentDragSourceControl();
      const auto root = viewport_.XamlRoot();
      if (!actual_source || !root ||
          !HasDragPointerCapture(actual_source, drag_->pointer) ||
          actual_source.XamlRoot() != root) {
        CancelDrag();
        EndDrag();
        return false;
      }
      const auto pointer = drag_->pointer;
      drag_trace(224, drop && drop->tile);
      const bool shown = present_drag_overlay_ &&
                         present_drag_overlay_(
                             viewport_, preview_, origin, drag_overlay_,
                             drop ? std::optional(drop->bounds) : std::nullopt,
                             actual_source, pointer, serial);
      drag_trace(225, drop && drop->tile);
      if (lifetime.expired())
        return false;
      if (!drag_ || drag_->serial != serial || drag_->canceled ||
          drag_->released)
        return false;
      if (!shown || !CurrentDragSourceControl()) {
        CancelDrag();
        EndDrag();
        return false;
      }
    } catch (const hresult_error&) {
      if (!lifetime.expired()) {
        CancelDrag();
        EndDrag();
      }
      return false;
    } catch (...) {
      if (!lifetime.expired()) {
        CancelDrag();
        EndDrag();
      }
      throw;
    }
    return true;
  }

  void RestoreDragOverlay() {
    uint32_t index = 0;
    if (viewport_.Children().IndexOf(drag_overlay_, index)) {
      drag_overlay_index_.reset();
      return;
    }
    if (VisualTreeHelper::GetParent(drag_overlay_) || drag_overlay_.Parent())
      return;
    drag_overlay_.Width(NAN);
    drag_overlay_.Height(NAN);
    drag_overlay_.ClearValue(Canvas::LeftProperty());
    drag_overlay_.ClearValue(Canvas::TopProperty());
    viewport_.Children().InsertAt(
        std::min(drag_overlay_index_.value_or(viewport_.Children().Size()),
                 viewport_.Children().Size()),
        drag_overlay_);
    drag_overlay_index_.reset();
  }

  void StopDragScroll() {
    if (drag_scroll_) {
      drag_scroll_.Stop();
      drag_scroll_ = nullptr;
    }
  }

  void UpdateDragScroll(Windows::Foundation::Point point) {
    if (!pinned() || !manager_space_.empty())
      return;
    const auto clip = DragListBounds(scroll_);
    const double step = DragScrollStep(point, clip);
    const auto offset = scroll_.VerticalOffset();
    if (!step ||
        (step < 0 ? offset <= 0 : offset >= scroll_.ScrollableHeight())) {
      StopDragScroll();
      return;
    }
    if (drag_scroll_ &&
        (drag_scroll_point_.Y < clip.Y + clip.Height / 2) != (step < 0))
      StopDragScroll();
    drag_scroll_point_ = point;
    if (drag_scroll_)
      return;
    // Allow quick drops on a visible edge row without shifting the target.
    drag_scroll_ = viewport_.DispatcherQueue().CreateTimer();
    drag_scroll_.Interval(std::chrono::milliseconds(200));
    drag_scroll_.Tick([this, life = std::weak_ptr<int>(lifetime_)](
                          const auto& timer, auto&&) {
      if (life.expired() || timer != drag_scroll_)
        return;
      if (drag_ && drag_->geometry_refreshing)
        return;
      const bool held =
          DragActive() && !drag_->released &&
          HasDragPointerCapture(CurrentDragSourceControl(), drag_->pointer) &&
          can_reorder_ && can_reorder_();
      if (life.expired() || timer != drag_scroll_)
        return;
      if (!held || !active_ || inline_rename_ || name_dialog_ ||
          !scroll_.IsLoaded()) {
        StopDragScroll();
        return;
      }
      const double delta =
          DragScrollStep(drag_scroll_point_, DragListBounds(scroll_));
      const double current = scroll_.VerticalOffset();
      const double next =
          std::clamp(current + delta, 0.0, scroll_.ScrollableHeight());
      if (current == next) {
        StopDragScroll();
        return;
      }
      timer.Interval(std::chrono::milliseconds(24));
      // ViewChanged reprojects the targets. No synthetic mouse move or
      // release is needed, and there is no inertia after leaving the edge.
      if (!scroll_.ChangeView(nullptr, next, nullptr, true) &&
          !life.expired() && timer == drag_scroll_)
        StopDragScroll();
    });
    drag_scroll_.Start();
  }

  void RefreshDragGeometry() {
    if (!DragActive() || drag_->released)
      return;
    if (drag_->geometry_refreshing) {
      drag_->geometry_pending = true;
      return;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    drag_->geometry_refreshing = true;
    const auto refresh = [&] {
      bool changed = false;
      if (!CurrentDragSourceControl() || !ProjectDragRows(&changed)) {
        CancelDrag();
        return;
      }
      if (!changed)
        return;
      const bool available = can_reorder_ && can_reorder_();
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          drag_->released)
        return;
      if (!available) {
        CancelDrag();
        return;
      }
      if (drag_->split_source) {
        ContinueDragAt(drag_->location);
        return;
      }
      if (OverFolderPreview(drag_->location, false)) {
        if (!lifetime.expired() && DragActive() && drag_->serial == serial)
          StopDragScroll();
        return;
      }
      if (PreviewWindowDrag(false)) {
        if (!lifetime.expired() && DragActive() && drag_->serial == serial)
          PresentDragGhost(drag_->location, std::nullopt);
        return;
      }
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return;
      auto drop = PrepareDrop(ResolveDrop(drag_->location, drag_->alt));
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          drag_->released)
        return;
      PreviewEssentials(drop);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          drag_->released)
        return;
      const auto source = DragSourceRow();
      if (!source) {
        CancelDrag();
        return;
      }
      RefreshDragFace(*source, drop);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          drag_->released)
        return;
      if (!PresentDragGhost(drag_->location, drop))
        return;
      PresentDragCue(drop);
    };
    try {
      refresh();
    } catch (...) {
      if (!lifetime.expired() && drag_ && drag_->serial == serial) {
        CancelDrag();
        FinishDragProcessing(serial);
      }
      throw;
    }
    if (!lifetime.expired())
      FinishDragProcessing(serial);
  }

  void OnDragCaptureLost(const Input::PointerRoutedEventArgs& args) {
    // A real loss while still held must disarm the transfer before a later
    // up event, even if the dispatcher has not drained its queue.
    if (drag_->started && !private_mode_ && !drag_->split_source &&
        !drag_->batch_epoch &&
        args.GetCurrentPoint(viewport_).Properties().IsLeftButtonPressed()) {
      const auto serial = drag_->serial;
      const auto life = std::weak_ptr<int>(lifetime_);
      CancelDrag();
      if (!life.expired() && drag_ && drag_->serial == serial)
        EndDrag();
      return;
    }
    // Button can release its own capture during the routed release event.
    QueueUnreleasedDragCancellation();
  }

  void QueueUnreleasedDragCancellation() {
    if (!drag_ || drag_->finishing || drag_->released)
      return;
    const auto serial = drag_->serial;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto cancel = [this, serial, lifetime] {
      if (!lifetime.expired() && drag_ && !drag_->finishing &&
          !drag_->released && drag_->serial == serial) {
        drag_->finishing = true;
        CancelDrag();
        if (!lifetime.expired() && drag_ && drag_->serial == serial)
          EndDrag();
      }
    };
    if (!viewport_.DispatcherQueue().TryEnqueue(cancel))
      cancel();
  }

  void TrackDrag(const Input::PointerRoutedEventArgs& args) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    if (!drag_ || drag_->canceled || drag_->finishing || drag_->released ||
        drag_->pointer != args.Pointer().PointerId())
      return;
    drag_trace(200);
    const auto current = args.GetCurrentPoint(viewport_);
    drag_trace(201);
    if (!current.Properties().IsLeftButtonPressed()) {
      // Preserve the matching routed release as the only final-point authority.
      QueueUnreleasedDragCancellation();
      return;
    }
    const auto point = current.Position();
    const double dx = point.X - drag_->origin.X;
    const double dy = point.Y - drag_->origin.Y;
    constexpr double kDragThreshold = 5;
    drag_->threshold_crossed |=
        dx * dx + dy * dy >= kDragThreshold * kDragThreshold;
    const bool handled = drag_->started || drag_->threshold_crossed;
    ProcessDragInput({point, false});
    if (handled)
      args.Handled(true);
  }

  void StartDragRow(size_t source) {
    FinishFolderRows();
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    const auto serial = drag_->serial;
    drag_->started = true;
    folder_preview_->BeginDrag();
    if (drag_trace_lifetime.expired() || !DragActive() ||
        drag_->serial != serial)
      return;
    SidebarRowTransitions(rows_, false);
    SidebarRowTransitions(essentials_, false);
    drag_trace(203);
    LiftRow(source);
    drag_trace(204);
    preview_.Background(style_.clear());
    drag_trace(205);
    preview_.Visibility(Visibility::Visible);
    ghost_target_width_ = ghost_target_height_ = 0;
    drag_overlay_.Visibility(Visibility::Visible);
    drag_trace(206);
  }

  void ContinueDragAt(Windows::Foundation::Point point) {
    const auto drag_trace_lifetime = std::weak_ptr<int>(lifetime_);
    const auto drag_trace = [this, drag_trace_lifetime](unsigned stage,
                                                        unsigned kind = 0) {
      if (!drag_trace_lifetime.expired())
        TraceSidebarPublish(stage, kind);
    };
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    const bool available = can_reorder_ && can_reorder_();
    if (lifetime.expired() || !drag_ || drag_->serial != serial ||
        drag_->canceled || drag_->released)
      return;
    if (!available || !CurrentDragSourceControl()) {
      CancelDrag();
      return;
    }
    drag_trace(202);
    drag_->location = point;
    const auto source = DragSourceRow();
    if (!source || (!drag_->batch_epoch && !Draggable(*source))) {
      CancelDrag();
      return;
    }
    if (!drag_->started) {
      if (!drag_->threshold_crossed)
        return;
      StartDragRow(drag_->split_source
                       ? last_.size()
                       : static_cast<size_t>(source - last_.data()));
      if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
          drag_->released)
        return;
    }
    if (!ProjectDragRows()) {
      CancelDrag();
      return;
    }
    if (OverFolderPreview(point, false)) {
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return;
      StopDragScroll();
      std::optional<DropIntent> no_tile;
      PreviewEssentials(no_tile);
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return;
      if (drag_->split_ticket && split_drop_.cancel) {
        drag_->split_ticket = 0;
        split_drop_.cancel(serial);
        if (lifetime.expired() || !DragActive() || drag_->serial != serial)
          return;
      }
      insertion_.Visibility(Visibility::Collapsed);
      essential_slot_.Visibility(Visibility::Collapsed);
      HideSplitJoin();
      PresentDragGhost(point, std::nullopt);
      return;
    }
    UpdateDragScroll(point);
    if (PreviewWindowDrag(false)) {
      if (!lifetime.expired() && DragActive() && drag_->serial == serial)
        folder_preview_->Dwell(std::nullopt);
      if (!lifetime.expired() && DragActive() && drag_->serial == serial)
        PresentDragGhost(point, std::nullopt);
      return;
    }
    drag_trace(207);
    std::optional<DropIntent> drop;
    const bool on_board = PreviewSplitDrop(false) != 0;
    if (!on_board)
      drop = PrepareDrop(ResolveDrop(point, drag_->alt));
    drag_trace(208);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
        drag_->released)
      return;
    PreviewEssentials(drop);
    drag_trace(209);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
        drag_->released)
      return;
    if (on_board) {
      HideGhost();
      PresentDragCue(std::nullopt);
      return;
    }
    const auto current_source = DragSourceRow();
    if (!current_source)
      return;
    preview_.Visibility(Visibility::Visible);
    RefreshDragFace(*current_source, drop);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial ||
        drag_->released)
      return;
    if (!PresentDragGhost(point, drop))
      return;
    PresentDragCue(drop);
  }

  uint64_t PreviewSplitDrop(bool released) {
    if (drag_ && drag_->batch_epoch)
      return 0;
    if (!pinned() || !drag_ || !drag_->started || drag_->canceled ||
        !split_drop_.preview ||
        (drag_->serial >= (uint64_t{1} << 63) && !drag_->split_source))
      return 0;
    const auto point = split_drop_.screen
                           ? split_drop_.screen(viewport_, drag_->location)
                           : std::nullopt;
    if (!point)
      return 0;
    const auto serial = drag_->serial;
    const auto ticket =
        split_drop_.preview(drag_->split_source ? drag_->split_tab : drag_->id,
                            drag_->split_source ? 0 : drag_->source_ticket,
                            serial, *point, released);
    if (drag_ && drag_->serial == serial)
      drag_->split_ticket = ticket;
    return ticket;
  }

  bool MatchesCommittedPreview(std::span<const Row> rows) const {
    if (!committed_preview_ || pinned_owner_ != committed_preview_->owner ||
        pointer_serial_ != committed_preview_->serial)
      return false;
    const auto row = std::ranges::find(rows, committed_preview_->id, &Row::id);
    const auto space = std::ranges::find_if(rows, [this](const Row& row) {
      return IsScopeSpace(row);
    });
    return row != rows.end() && row->kind == committed_preview_->kind &&
           (row->kind == SidebarRowKind::kEssential ||
            row->kind == SidebarRowKind::kPin) &&
           row->ticket == committed_preview_->ticket && space != rows.end() &&
           space->id == committed_preview_->space;
  }

  void CompleteCommittedPreview() {
    if (!committed_preview_ || !committed_preview_->bound)
      return;
    try {
      const auto root = committed_preview_->root.get();
      if (drag_ || !active_ || !MatchesCommittedPreview(last_) || !root ||
          !IsWindowVisible(pinned_owner_) || !IsWindowEnabled(pinned_owner_) ||
          GetForegroundWindow() != pinned_owner_) {
        HideGhost();
        return;
      }
      const auto container = committed_preview_->container.get();
      const auto expected_container =
          committed_preview_->kind == SidebarRowKind::kEssential
              ? essentials_.as<Panel>()
              : rows_.as<Panel>();
      uint32_t index = 0;
      if (!container || container != expected_container ||
          RowRoot(committed_preview_->id) != root ||
          !container.Children().IndexOf(root, index)) {
        HideGhost();
        return;
      }
      const auto xaml = viewport_.XamlRoot();
      if (!root.IsLoaded() || !xaml || !xaml.IsHostVisible() ||
          root.XamlRoot() != xaml || root.Visibility() != Visibility::Visible ||
          root.ActualWidth() <= 0 || root.ActualHeight() <= 0)
        return;
      const auto frame = RowBounds(root);
      if (MeasuredRevealBounds(frame, root.ActualHeight()))
        HideGhost();
    } catch (const hresult_error&) {
      HideGhost();
    }
  }

  void HideGhost() noexcept {
    const bool committed = committed_preview_.has_value();
    committed_preview_.reset();
    if (drag_ && drag_->released && drag_->started && ghost_face_)
      TraceSidebarPublish(421,
                          (drag_->committing ? 1u : 0u) |
                              (drag_->canceled ? 2u : 0u) |
                              (drag_->geometry_refreshing ? 4u : 0u) |
                              (drag_->preview_tile.has_value() ? 8u : 0u) |
                              (drag_->preview_tile == true ? 16u : 0u),
                          static_cast<double>(drag_->serial));
    // Hiding the native plane comes first even if the XAML owner has retired.
    if (hide_drag_overlay_) {
      try {
        hide_drag_overlay_();
      } catch (...) {
        // Decorative teardown must still restore the captured source row.
      }
    }
    try {
      RestoreDragOverlay();
      StopSizeSpring(ghost_size_motion_);
      preview_.Visibility(Visibility::Collapsed);
    } catch (const hresult_error&) {
    }
    if (committed) {
      try {
        preview_.Child(nullptr);
      } catch (const hresult_error&) {
      }
      ghost_face_.reset();
    }
  }

  void ReleaseDrag(const Input::PointerRoutedEventArgs& args) {
    if (!drag_ || drag_->finishing || drag_->released ||
        drag_->pointer != args.Pointer().PointerId())
      return;
    const auto current = args.GetCurrentPoint(viewport_);
    if (current.Properties().IsLeftButtonPressed())
      return;
    // Only this matching real release supplies after-up provenance. Moves or
    // capture loss cannot manufacture or replace its final point.
    const DragInput release{current.Position(), true};
    drag_->released = true;
    if (drag_->started)
      TraceSidebarPublish(420,
                          (drag_->geometry_refreshing ? 1u : 0u) |
                              (drag_->preview_tile.has_value() ? 2u : 0u) |
                              (drag_->preview_tile == true ? 4u : 0u),
                          static_cast<double>(drag_->serial));
    if (drag_->started || drag_->threshold_crossed)
      args.Handled(true);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    if (drag_->geometry_refreshing)
      HideGhost();
    if (!lifetime.expired() && drag_ && drag_->serial == serial)
      ProcessDragInput(release);
  }

  void FinishDragAt(Windows::Foundation::Point point, bool deferred) {
    if (folder_preview_->ExpiredDwell()) {
      CancelDrag();
      EndDrag();
      return;
    }
    if ((!drag_->started && !drag_->threshold_crossed) || drag_->canceled) {
      EndDrag();
      return;
    }
    // A deferred release runs after its actual routed event returned. Refuse
    // any remaining HWND capture; zero alone never supplies release provenance.
    if (deferred && GetCapture()) {
      CancelDrag();
      EndDrag();
      return;
    }
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    const bool available = can_reorder_ && can_reorder_();
    if (lifetime.expired() || !drag_ || drag_->serial != serial)
      return;
    if (drag_->canceled || !available || !CurrentDragSourceControl()) {
      CancelDrag();
      EndDrag();
      return;
    }
    if (!drag_->started) {
      const auto source = std::ranges::find(last_, drag_->id, &Row::id);
      if (source == last_.end() && !drag_->split_source) {
        CancelDrag();
        EndDrag();
        return;
      }
      StartDragRow(source - last_.begin());
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return;
    }
    drag_->location = point;
    if (!ProjectDragRows()) {
      CancelDrag();
      EndDrag();
      return;
    }
    if (OverFolderPreview(point, true)) {
      if (!lifetime.expired() && drag_ && drag_->serial == serial)
        EndDrag();
      return;
    }
    if (PreviewWindowDrag(true)) {
      if (lifetime.expired() || !DragActive() || drag_->serial != serial)
        return;
      const auto ticket = window_drag_decision_.ticket;
      drag_->finishing = true;
      HideGhost();
      if (const auto control = CurrentDragSourceControl())
        control.ReleasePointerCaptures();
      if (lifetime.expired() || !drag_ || drag_->serial != serial)
        return;
      if (drag_->canceled || GetCapture() || !CurrentDragSourceControl()) {
        EndDrag();
        return;
      }
      drag_->committing = true;
      if (ticket && window_drag_callbacks_.commit)
        window_drag_callbacks_.commit(window_drag_callbacks_.context,
                                      window_drag_owner_, serial, ticket);
      if (!lifetime.expired() && drag_ && drag_->serial == serial)
        EndDrag();
      return;
    }
    const auto split_ticket = PreviewSplitDrop(true);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial)
      return;
    if (split_ticket) {
      drag_->finishing = true;
      HideGhost();
      if (const auto source = CurrentDragSourceControl())
        source.ReleasePointerCaptures();
      const bool queued = viewport_.DispatcherQueue().TryEnqueue(
          [this, lifetime, serial, split_ticket] {
            if (lifetime.expired() || !drag_ || drag_->serial != serial ||
                !drag_->finishing || drag_->canceled)
              return;
            drag_->committing = true;
            const bool eligible = !GetCapture() && CurrentDragSourceControl() &&
                                  split_drop_.commit;
            if (lifetime.expired() || !drag_ || drag_->serial != serial ||
                !drag_->finishing || drag_->canceled)
              return;
            bool saved = false;
            if (eligible) {
              drag_->split_committing = true;
              try {
                saved = split_drop_.commit(serial, split_ticket);
              } catch (...) {
                if (!lifetime.expired() && drag_ && drag_->serial == serial) {
                  drag_->split_committing = false;
                  EndDrag(false);
                }
                throw;
              }
            }
            if (!lifetime.expired() && drag_ && drag_->serial == serial) {
              drag_->split_committing = false;
              EndDrag(!saved);
            }
          });
      if (!queued && drag_ && drag_->serial == serial)
        EndDrag();
      return;
    }
    const bool source_slot = OverDragSourceSlot(drag_->location);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial)
      return;
    if (source_slot) {
      EndDrag();
      return;
    }
    auto drop = PrepareDrop(ResolveDrop(drag_->location, drag_->alt));
    if (lifetime.expired() || !DragActive() || drag_->serial != serial)
      return;
    PreviewEssentials(drop);
    if (lifetime.expired() || !DragActive() || drag_->serial != serial)
      return;
    const auto source = DragSourceRow();
    if (!drop || !source) {
      CancelDrag();
      EndDrag();
      return;
    }
    if (drag_->batch_epoch) {
      const auto destination = BatchDrop(*drop);
      if (destination)
        QueueBatch(*destination);
      EndDrag();
      return;
    }
    const bool from_split = drag_->split_source.has_value();
    const bool split_transaction = from_split || drop->split_join.has_value();
    const auto id = drag_->id;
    const auto source_control = CurrentDragSourceControl();
    if (!source_control) {
      CancelDrag();
      EndDrag();
      return;
    }
    const bool return_origin =
        !from_split &&
        controls_[source - last_.data()].pin_return == source_control;
    const bool restore_focus =
        source_control.FocusState() != FocusState::Unfocused;
    std::string fallback = drop->operation == PinnedTabPlacement::kFolderFirst
                               ? drop->anchor
                               : SelectedSpaceID();
    std::optional<MoveIntent> move;
    const auto anchor = std::ranges::find(last_, drop->anchor, &Row::id);
    if (drop->legacy && anchor != last_.end())
      move = MakeMove(*source, *anchor, drop->after, drag_->generation);
    drag_->finishing = true;
    if (split_transaction) {
      HideGhost();
      HideSplitJoin();
      source_control.ReleasePointerCaptures();
    }
    if (move) {
      QueueMove(std::move(*move), restore_focus, serial);
      return;
    }
    if (!drop->ticket) {
      CancelDrag();
      EndDrag();
      return;
    }
    const auto revision = reorder_revision_;
    const auto group_target =
        drop->operation == PinnedTabPlacement::kGroupWithPin ? drop->anchor
                                                             : std::string();
    const bool queued = viewport_.DispatcherQueue().TryEnqueue(
        [this, placement = drop->ticket, id, fallback, revision, restore_focus,
         return_origin, serial, lifetime, split_transaction, group_target] {
          if (lifetime.expired())
            return;
          if (!drag_ || drag_->serial != serial || !drag_->finishing ||
              drag_->canceled || revision != reorder_revision_ ||
              (split_transaction ? !split_drop_.commit || GetCapture()
                          : !can_commit_pinned_placement_ ||
                                !can_commit_pinned_placement_())) {
            if (drag_ && drag_->serial == serial)
              EndDrag();
            return;
          }
          const auto source_control = CurrentDragSourceControl();
          if (!source_control) {
            CancelDrag();
            EndDrag();
            return;
          }
          const bool restore = restore_focus && viewport_.XamlRoot() &&
                               Input::FocusManager::GetFocusedElement(
                                   viewport_.XamlRoot()) == source_control;
          drag_->committing = true;
          bool committed = false;
          try {
            drag_->split_committing = split_transaction;
            committed = split_transaction ? split_drop_.commit(serial, placement)
                                   : commit_pinned_placement_(placement);
          } catch (...) {
            if (!lifetime.expired() && drag_ && drag_->serial == serial) {
              drag_->split_committing = false;
              EndDrag(false);
            }
            throw;
          }
          if (lifetime.expired())
            return;
          // An actual publication already reconciled the model inside commit.
          // A successful no-op has no publication and settles here once.
          if (drag_ && drag_->serial == serial) {
            drag_->split_committing = false;
            EndDrag(!committed);
          }
          if (lifetime.expired() || split_transaction || !committed)
            return;
          if (!group_target.empty()) {
            QueueGroupRename(group_target, id);
            return;
          }
          if (!restore || !can_commit_pinned_placement_ ||
              !can_commit_pinned_placement_())
            return;
          auto current = std::ranges::find(last_, id, &Row::id);
          if (current == last_.end() && !return_origin)
            current = std::ranges::find(last_, fallback, &Row::id);
          if (current != last_.end()) {
            const auto& control = controls_[current - last_.begin()];
            const auto button =
                return_origin && IsCurrentPinnedReturnControl(
                                     id, control.pin_return, true)
                    ? control.pin_return
                    : control.button;
            if (button && button.IsEnabled() &&
                button.Visibility() == Visibility::Visible)
              button.Focus(FocusState::Programmatic);
          }
        });
    if (!queued && drag_ && drag_->serial == serial) {
      CancelDrag();
      EndDrag();
    }
  }

  void StopReturningMotion() {
    for (auto& shifted : returning_) {
      StopSizeSpring(shifted.width_motion);
      if (shifted.motion)
        shifted.element.StopAnimation(shifted.motion);
      shifted.element.TranslationTransition(nullptr);
      shifted.element.Translation({0, 0, 0});
      shifted.element.Width(shifted.width);
      shifted.element.HorizontalAlignment(shifted.alignment);
    }
    returning_.clear();
  }

  void RestoreDragSource() noexcept {
    for (const auto& state : drag_->accessibility) {
      try {
        Automation::AutomationProperties::SetAccessibilityView(state.element,
                                                               state.view);
        if (state.tab_stop)
          state.element.as<Control>().IsTabStop(*state.tab_stop);
      } catch (const hresult_error&) {
        // A retired child must not prevent restoration of its surviving
        // siblings.
      }
    }
    drag_->accessibility.clear();
    for (const auto& [element, opacity] : drag_->companions) {
      try {
        element.Opacity(opacity);
      } catch (const hresult_error&) {
        // Continue restoring surviving rows after a sidebar refresh.
      }
    }
    drag_->companions.clear();
    try {
      if (drag_->split_source) {
        if (const auto face = drag_->split_face.get())
          face.Opacity(drag_->source_opacity);
      } else if (const auto row = RowRoot(drag_->id)) {
        row.Opacity(drag_->source_opacity);
      }
    } catch (const hresult_error&) {
    }
  }

  void HideDrag(bool animate = true, bool keep_preview = false) {
    if (!drag_ || !drag_->started)
      return;
    StopDragScroll();
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto serial = drag_->serial;
    if (window_drag_callbacks_.cancel)
      window_drag_callbacks_.cancel(window_drag_callbacks_.context,
                                    window_drag_owner_, serial);
    if (lifetime.expired() || !drag_ || drag_->serial != serial)
      return;
    window_preview_.reset();
    window_drag_decision_ = {};
    if (split_drop_.cancel && (!drag_->split_committing || drag_->canceled))
      split_drop_.cancel(drag_->serial);
    if (!keep_preview)
      HideGhost();
    HideSplitJoin();
    RestoreDragSource();
    essentials_group_.Height(drag_->essential_group_height);
    const bool width_return =
        animate && essentials_.ActualWidth() == drag_->essential_original_width;
    for (auto& shifted : drag_->shifted) {
      const double width =
          std::isfinite(shifted.width) ? shifted.width : shifted.measured_width;
      const bool animate_width =
          width_return && shifted.width_target.has_value();
      shifted.width_target.reset();
      SpringWidth(shifted, shifted.width, width, animate_width);
      if (animate && SidebarAnimationsEnabled()) {
        // Escape can restore the original grid without a pointer exit.
        // Only undo rows still reserved by the preview.
        shifted.motion = SidebarSpringTranslation(
            shifted.element, {0, 0, 0}, shifted.response, shifted.damping,
            shifted.delay, -shifted.layout_shift_y);
        returning_.push_back(shifted);
      } else {
        if (shifted.motion)
          shifted.element.StopAnimation(shifted.motion);
        shifted.element.TranslationTransition(nullptr);
        shifted.element.Translation({0, 0, 0});
      }
    }
    drag_->shifted.clear();
    drag_->targets.clear();
    if (folder_preview_)
      folder_preview_->EndDrag();
    if (lifetime.expired() || !drag_ || drag_->serial != serial)
      return;
    drag_overlay_.Visibility(Visibility::Collapsed);
    essential_slot_.Visibility(Visibility::Collapsed);
    if (!keep_preview) {
      preview_.Child(nullptr);
      ghost_face_.reset();
    }
    if (empty_essentials_)
      empty_essentials_.Opacity(1);
    if (lifted_empty_essentials_) {
      uint32_t index = 0;
      if (essentials_.Children().IndexOf(lifted_empty_essentials_, index))
        essentials_.Children().RemoveAt(index);
      lifted_empty_essentials_ = nullptr;
    }
  }

  void EndDrag(bool animate = true, bool keep_preview = false) {
    if (!drag_)
      return;
    const auto end_lifetime = std::weak_ptr<int>(lifetime_);
    const auto end_serial = drag_->serial;
    HideDrag(animate, keep_preview);
    if (end_lifetime.expired() || !drag_ || drag_->serial != end_serial)
      return;
    if (!animate)
      StopReturningMotion();
    if (drag_->started || drag_->threshold_crossed || drag_->canceled) {
      suppressed_click_ = drag_->id;
      viewport_.DispatcherQueue().TryEnqueue(
          [this, lifetime = std::weak_ptr<int>(lifetime_)] {
            if (!lifetime.expired())
              suppressed_click_.clear();
          });
    }
    const auto split_finished =
        !drag_->split_tab.empty() ? split_drop_.finished : nullptr;
    const auto split_serial = drag_->serial;
    if (drag_->split_source) {
      if (const auto source = drag_->source_control.get())
        source.ReleasePointerCaptures();
    }
    drag_.reset();
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    if (split_finished)
      split_finished(split_serial, animate);
    if (lifetime.expired())
      return;
    RefreshClear(false);
    QueueScrollRefresh();
  }

  static bool IsReturnPin(const Row& row) {
    return row.kind == SidebarRowKind::kPin ||
           row.kind == SidebarRowKind::kFolderTab;
  }

  static bool IsPinnedPinRow(const Row& row) {
    return row.kind == SidebarRowKind::kRegular || IsReturnPin(row);
  }

  void RefreshTabClose(const Row& row, RowControls& control) {
    if (!pinned() || !IsPinnedPinRow(row) || !control.root || !control.button)
      return;
    const bool available =
        !Renaming(row.id) && (row.kind == SidebarRowKind::kRegular ||
                              (IsReturnPin(row) && row.pin_close_ticket));
    if (available && !control.close) {
      control.close = AddCloseButton(
          control.root, row.title, row.id,
          IsReturnPin(row) ? PinCloseTitle(row.remove_pin) : L"Close",
          row.remove_pin);
      control.close.Opacity(control.hovered ? 1 : 0);
    }
    if (control.close) {
      control.close.Visibility(available ? Visibility::Visible
                                         : Visibility::Collapsed);
      if (!available)
        control.close.IsEnabled(false);
    }
    if (control.root.ColumnDefinitions().Size() > 1)
      control.root.ColumnDefinitions().GetAt(1).Width(
          {available ? 40.0 : 0.0, GridUnitType::Pixel});
    if (control.close) {
      const auto icon = control.close.Content().try_as<FontIcon>();
      const auto glyph = row.remove_pin ? L"\uE738" : L"\uE711";
      if (icon && icon.Glyph() != glyph)
        icon.Glyph(glyph);
    }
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
        }
        const auto label = hstring(text);
        Name(button, label);
        ToolTipService::SetToolTip(button, box_value(label));
        if (manager_menu_)
          button.ContextFlyout(manager_menu_(pane.id, button));
        if (pinned() && !manager_menu_ &&
            (!control.pane_menu_bound ||
             control.duplicate_menu != static_cast<bool>(duplicate_tab_) ||
             control.split_menu != static_cast<bool>(split_actions_.query))) {
          MenuFlyout menu;
          if (duplicate_tab_)
            AddPinnedDuplicateItem(menu, pane.id, button);
          if (split_actions_.query)
            AddPinnedSplitItems(menu, pane.id, button, true);
          TrackTabMenu(menu);
          if (tab_actions_menu_ && !private_mode_ && !tabs_only_)
            tab_actions_menu_(menu, button, row.id, index);
          if (resolve_selection_)
            AppendSelectionToggle(menu, pane.id, false);
          button.ContextFlyout(menu.Items().Size() ? menu : nullptr);
        }
        if (control.pane_visuals.size() < row.panes.size())
          control.pane_visuals.resize(row.panes.size());
        const auto content = RefreshSplitLabel(
            control.pane_visuals[index], pane.id, pane.ticket, pane.title);
        if (button.Content() != content)
          button.Content(content);
        button.Background(style_.clear());
        SetTabStatus(button, pane.id, pane.selected);
      }
      if (pinned()) {
        RefreshSplitVisual(row, control);
        control.pane_menu_bound = true;
        control.duplicate_menu = static_cast<bool>(duplicate_tab_);
        control.split_menu = static_cast<bool>(split_actions_.query);
      }
      return;
    }
    if (!control.button)
      return;
    RefreshTabClose(row, control);
    const auto& button = control.button;
    if (pinned()) {
      button.IsEnabled(row.ticket != 0);
      if (control.close)
        control.close.IsEnabled(
            control.close.Visibility() == Visibility::Visible &&
            (IsReturnPin(row) ? row.pin_close_ticket : row.ticket) != 0);
    }
    switch (row.kind) {
      case SidebarRowKind::kSpace:
        Name(button, hstring(L"Space " + row.title));
        if (!pinned()) {
          button.Content(SpaceIcon(row.icon, style_.secondary(), 13));
          button.Background(row.selected ? style_.result() : style_.clear());
        }
        if (row.selected) {
          const auto& heading = pinned() ? pinned_heading_ : heading_;
          if (displayed_heading_space_ != row.id) {
            SettleSpaceHeading(true);
            space_heading_visual_.reset();
            control.disclosure_collapsed.reset();
            displayed_heading_space_ = row.id;
          }
          RefreshDisclosure(row, control, heading, true);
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
        Name(button, hstring(row.title));
        button.Margin({row.Indent(), 0, 0, 0});
        ToolTipService::SetToolTip(button, box_value(hstring(row.title)));
        // A bound manager uses the same validated inline editor as the
        // sidebar. Only the legacy, unbound manager needs a form menu.
        if (manager_menu_ && !folder_preview_->bound())
          button.ContextFlyout(manager_menu_(row.id, button));
        else if (button.ContextFlyout())
          button.ContextFlyout(nullptr);
        UpdateFolderBrushes(row, control);
        RefreshDisclosure(row, control, button, false);
        Automation::AutomationProperties::SetItemStatus(
            button, hstring(FolderStatus(row.collapsed, row.visible_children)));
        return;
      case SidebarRowKind::kEssential: {
        if (integration_query_ && pinned() && !manager_menu_) {
          if (!control.preview) {
            control.preview = std::make_shared<integrations::Preview>(
                style_, folder_surface_);
            control.preview->Attach(
                button, control.root, to_hstring(row.id), integration_query_,
                [this, life = std::weak_ptr<int>(lifetime_),
                 id = row.id](const Button& anchor) {
                  if (!life.expired())
                    InvokePinnedRow(anchor, id, PinnedSidebarAction::kSelect);
                });
            control.pinned_menu_kind = SidebarRowKind::kRegular;
          }
        }
        if (pinned())
          UpdatePinnedTabMenu(row, control, 0);
        const auto label = hstring(
            (row.shared_essential ? L"Shared Essential " : L"Essential ") +
            row.title);
        Name(button, label);
        const auto tooltip = row.shared_essential ? label : hstring(row.title);
        if (control.preview)
          control.preview->Badge(tooltip);
        else
          ToolTipService::SetToolTip(button, box_value(tooltip));
        EssentialVisual(row, control);
        break;
      }
      default:
        Name(button,
             hstring(row.selected ? row.title + L", selected" : row.title));
        const auto return_ticket = IsReturnPin(row) && !Renaming(row.id)
                                       ? PinnedReturnToken(row.id)
                                       : 0;
        if (pinned() && IsPinnedPinRow(row))
          UpdatePinnedTabMenu(row, control, return_ticket);
        if (pinned() && (IsReturnPin(row) || control.pin_return))
          UpdatePinnedReturnControl(row.id, control, return_ticket);
        const bool pin_return = control.pin_return && return_ticket;
        RefreshTabVisual(row, control);
        if (!pinned() && control.pin_return) {
          control.pin_return.Visibility(pin_return ? Visibility::Visible
                                                   : Visibility::Collapsed);
        }
        RefreshCloseLabel(row, control.close);
        break;
    }
    SetTabStatus(button, row.id, row.selected);
  }

  void RefreshCloseLabel(const Row& row, const Button& close) const {
    if (!close)
      return;
    const auto action =
        pinned() && IsReturnPin(row) ? PinCloseTitle(row.remove_pin) : L"Close";
    const auto name = InBatch(row.id)
                          ? CloseSelectionLabel()
                          : hstring(action + std::wstring(L" ") + row.title);
    Name(close, name);
    ToolTipService::SetToolTip(close, box_value(name));
  }

  Grid RefreshSplitLabel(TabVisual& visual,
                         const std::string& id,
                         uint64_t ticket,
                         const std::wstring& title) const {
    if (!visual.label) {
      visual.label = Grid();
      ColumnDefinition icon;
      icon.Width({20, GridUnitType::Pixel});
      visual.label.ColumnDefinitions().Append(icon);
      visual.label.ColumnDefinitions().Append(ColumnDefinition());
      visual.title = TextBlock();
      visual.title.FontSize(13);
      visual.title.FontWeight(Windows::UI::Text::FontWeights::Medium());
      visual.title.TextTrimming(TextTrimming::CharacterEllipsis);
      visual.title.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(visual.title, 1);
      visual.label.Children().Append(visual.title);
      const auto image = icons_.Refresh(visual.icon, id, 0, ticket, L"", 14,
                                        style_.secondary());
      image.HorizontalAlignment(HorizontalAlignment::Left);
      image.VerticalAlignment(VerticalAlignment::Center);
      visual.label.Children().InsertAt(0, image);
    } else {
      icons_.Refresh(visual.icon, id, 0, ticket, L"", 14, style_.secondary());
    }
    if (visual.title.Text() != title)
      visual.title.Text(title);
    return visual.label;
  }

  void RefreshSplitVisual(const Row& row, RowControls& control) const {
    const bool active = std::ranges::any_of(row.panes, &Pane::selected);
    const bool focused =
        std::ranges::any_of(control.pane_buttons, HeadingFocused);
    SidebarHoverTransition(control.root);
    const bool selected = SplitHasSelection(row);
    control.root.Background(
        Brush(style_.primary().Color(), active                         ? 0.16
                                        : control.hovered && !selected ? 0.10
                                                                       : 0));
    const auto reveal = [&](const Button& button, bool available) {
      const bool visible =
          available && (control.hovered || focused || HeadingFocused(button));
      button.Visibility(available ? Visibility::Visible
                                  : Visibility::Collapsed);
      button.IsHitTestVisible(visible);
      Automation::AutomationProperties::SetAccessibilityView(
          button, available ? Automation::Peers::AccessibilityView::Content
                            : Automation::Peers::AccessibilityView::Raw);
      SidebarOpacity(button, visible ? 1 : 0);
    };
    for (size_t i = 0; i < row.panes.size(); ++i) {
      control.pane_tiles[i].Background(
          Brush(style_.primary().Color(), row.panes[i].selected      ? 0.15
                                          : InBatch(row.panes[i].id) ? 0.12
                                          : active                   ? 0.08
                                                                     : 0));
      control.pane_tiles[i].ColumnDefinitions().GetAt(1).Width(
          {active                      ? 23.0
           : i + 1 == row.panes.size() ? 26.0
                                       : 0.0,
           GridUnitType::Pixel});
      const auto& close = control.pane_closes[i];
      const auto label =
          InBatch(row.panes[i].id)
              ? CloseSelectionLabel()
              : hstring(L"Close Split pane " + row.panes[i].title + L", pane " +
                        std::to_wstring(i + 1) + L" of " +
                        std::to_wstring(row.panes.size()));
      Name(close, label);
      ToolTipService::SetToolTip(close, box_value(label));
      reveal(close, active);
      if (i < control.pane_separators.size()) {
        control.pane_separators[i].Background(
            Brush(style_.primary().Color(), 0.16));
        control.pane_separators[i].Visibility(active ? Visibility::Collapsed
                                                     : Visibility::Visible);
      }
    }
    if (control.split_close) {
      const bool permitted =
          selected ? batch_ticket_ && !batch_pending_
                   : !row.panes.empty() && split_actions_.query &&
                         split_actions_.query(
                             row.panes.front().id, row.panes.front().ticket,
                             PinnedSplitAction::kCloseGroup, "");
      const hstring label =
          selected ? CloseSelectionLabel() : hstring(L"Close Split View");
      Name(control.split_close, label);
      const hstring help =
          selected ? label
                   : hstring(L"Close all " + std::to_wstring(row.panes.size()) +
                             L" tabs in this Split View");
      Automation::AutomationProperties::SetHelpText(control.split_close, help);
      ToolTipService::SetToolTip(control.split_close, box_value(help));
      control.split_close.IsEnabled(permitted);
      reveal(control.split_close, !active && permitted);
    }
  }

  void InvokeSplitGroupClose(const Button& sender) {
    if (!sender.IsEnabled())
      return;
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      const auto& row = last_[i];
      if (row.kind == SidebarRowKind::kSplit &&
          controls_[i].split_close == sender && !row.panes.empty() &&
          std::ranges::none_of(row.panes, &Pane::selected)) {
        if (SplitHasSelection(row)) {
          CloseSelection();
          return;
        }
        if (!split_actions_.prepare || !split_actions_.commit ||
            !split_actions_.can_commit || !split_actions_.can_commit())
          return;
        const auto token = split_actions_.prepare(
            row.panes.front().id, row.panes.front().ticket,
            PinnedSplitAction::kCloseGroup, "");
        if (token && split_actions_.can_commit())
          split_actions_.commit(token);
        return;
      }
    }
  }

  void RefreshSplitHover(const Grid& root, std::optional<bool> hovered) {
    for (size_t i = 0; i < controls_.size() && i < last_.size(); ++i) {
      if (controls_[i].root == root &&
          last_[i].kind == SidebarRowKind::kSplit) {
        if (hovered)
          controls_[i].hovered = *hovered;
        RefreshSplitVisual(last_[i], controls_[i]);
        return;
      }
    }
  }

  Grid RefreshTabLabel(TabVisual& visual,
                       const std::string& id,
                       uint64_t ticket,
                       const std::wstring& title,
                       const std::wstring& custom = L"",
                       bool selected = true) const {
    if (!visual.label) {
      visual.label = Label(L"\uE774", L"", L"", false).as<Grid>();
      visual.title = visual.label.Children().GetAt(0).as<TextBlock>();
      const auto icon = icons_.Refresh(visual.icon, id, 0, ticket, custom, 16,
                                       style_.secondary());
      icon.HorizontalAlignment(HorizontalAlignment::Left);
      visual.label.Children().InsertAt(0, icon);
    } else {
      icons_.Refresh(visual.icon, id, 0, ticket, custom, 16,
                     style_.secondary());
    }
    if (visual.title.Text() != title)
      visual.title.Text(title);
    visual.title.FontWeight(selected
                                ? Windows::UI::Text::FontWeights::Medium()
                                : Windows::UI::Text::FontWeights::Normal());
    return visual.label;
  }

  FrameworkElement TabLabel(const std::string& id,
                            uint64_t ticket,
                            const std::wstring& title,
                            const std::wstring& custom = L"",
                            bool show_icon = true,
                            bool selected = true) const {
    auto label = Label(L"\uE774", title, custom, show_icon).as<Grid>();
    if (show_icon) {
      auto icon = icons_.Make(id, 0, ticket, custom, 16, style_.secondary());
      icon.HorizontalAlignment(HorizontalAlignment::Left);
      label.Children().SetAt(0, icon);
    }
    for (const auto& child : label.Children()) {
      if (const auto text = child.try_as<TextBlock>())
        text.FontWeight(selected ? Windows::UI::Text::FontWeights::Medium()
                                 : Windows::UI::Text::FontWeights::Normal());
    }
    return label;
  }

  FrameworkElement Label(const wchar_t* glyph,
                         const std::wstring& title,
                         const std::wstring& custom = L"",
                         bool show_icon = true,
                         const wchar_t* disclosure = nullptr) const {
    UIElement icon{nullptr};
    if (show_icon) {
      if (!*glyph) {
        icon = SpaceIcon(custom, style_.secondary(), 15);
      } else if (custom.empty()) {
        auto symbol = Glyph(glyph, 15);
        symbol.Foreground(style_.secondary());
        symbol.HorizontalAlignment(HorizontalAlignment::Left);
        icon = symbol;
      } else {
        TextBlock symbol;
        symbol.Text(custom);
        symbol.FontSize(15);
        icon = symbol;
      }
    }
    auto label = style_.RowLabel(icon, hstring(title));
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

  // A branch drag is local to this sidebar (one window and Space). Only the
  // initiating control's completion can consume an accepted local drop.
  using BranchOperation =
      Windows::ApplicationModel::DataTransfer::DataPackageOperation;
  struct BranchDrag {
    std::string id, space;
    uint64_t ticket, session;
    weak_ref<Button> source;
    double opacity;
    std::optional<std::string> target;
  };
  std::optional<BranchDrag> branch_drag_;
  UIElement::DropCompleted_revoker branch_completion_;
  uint64_t branch_serial_ = 0;

  // Reset also runs for a retired ticket or unloaded header, where XAML
  // need not deliver DropCompleted. Release before touching visual state.
  void ClearBranchDrag() {
    if (!branch_drag_)
      return;
    const auto drag = std::exchange(branch_drag_, std::nullopt);
    const auto press = std::exchange(branch_press_, std::nullopt);
    branch_completion_.revoke();
    if (const auto source = drag->source.get())
      source.Opacity(drag->opacity);
    HighlightBranch({}, false);
    RefreshFolderBrushes();
    if (press) {
      if (const auto source = press->button.get();
          source && HasDragPointerCapture(source, press->pointer.PointerId()))
        source.ReleasePointerCapture(press->pointer);
    }
  }

  void FinishBranchDrag(uint64_t serial, BranchOperation result) {
    if (!branch_drag_ || serial != branch_serial_)
      return;
    const auto session = branch_drag_->session;
    const auto target = branch_drag_->target;
    const auto life = std::weak_ptr<int>(lifetime_);
    const bool commit =
        result == BranchOperation::Move && target && BranchCurrent();
    ClearBranchDrag();
    if (life.expired() || serial != branch_serial_ ||
        session != folder_preview_->BranchSession())
      return;
    if (!commit) {
      folder_preview_->Dismiss();
      return;
    }
    // Release native capture before revalidating the source and committing.
    const bool queued = viewport_.DispatcherQueue().TryEnqueue(
        [this, life, serial, session, parent = *target] {
          if (!life.expired() && serial == branch_serial_ &&
              session == folder_preview_->BranchSession())
            folder_preview_->CommitBranch(PinnedFolderEdit::kMove, parent);
        });
    if (!queued)
      folder_preview_->Dismiss();
  }

  bool BranchCurrent() const {
    if (!branch_drag_ || drag_ || inline_rename_ || !folder_rows_.empty() ||
        branch_drag_->space != SelectedSpaceID() ||
        branch_drag_->session != folder_preview_->BranchSession())
      return false;
    const auto source = FolderSource(branch_drag_->id);
    return source && source->ticket == branch_drag_->ticket &&
           source->button == branch_drag_->source.get();
  }

  void HighlightBranch(const std::string& id, bool highlight) {
    if (id.empty()) {
      if (clear_line_) {
        clear_line_.Height(highlight ? 2 : 0.5);
        clear_line_.Background(highlight ? style_.accent() : style_.divider());
      }
    } else if (const auto target = FolderSource(id)) {
      if (highlight)
        target->button.Background(style_.drop_fill());
      else
        RefreshFolderBrushes();
    }
  }

  void BindBranchTarget(const FrameworkElement& target, const std::string& id) {
    const auto life = std::weak_ptr<int>(lifetime_);
    target.AllowDrop(true);
    const auto accept = [this, life, id](const DragEventArgs& args, bool drop) {
      if (life.expired() || !BranchCurrent() ||
          !folder_preview_->CanMoveBranch(id))
        return;
      args.AcceptedOperation(BranchOperation::Move);
      args.Handled(true);
      HighlightBranch(id, !drop);
      if (drop)
        branch_drag_->target = id;
    };
    target.DragOver(
        [accept](auto&&, const DragEventArgs& args) { accept(args, false); });
    target.Drop(
        [accept](auto&&, const DragEventArgs& args) { accept(args, true); });
    target.DragLeave([this, life, id](auto&&, auto&&) {
      if (!life.expired() && branch_drag_)
        HighlightBranch(id, false);
    });
  }

  // WinUI islands can route the full mouse gesture without ever raising
  // DragStarting. Keep local moves on the captured button, just like pins.
  struct BranchPress {
    Input::Pointer pointer;
    Windows::Foundation::Point origin;
    weak_ref<Button> button;
    std::string id, space;
    uint64_t ticket, serial;
    bool started = false;
  };
  std::optional<BranchPress> branch_press_;

  std::optional<std::string> BranchAt(Windows::Foundation::Point point) const {
    const auto inside = [this, point](const FrameworkElement& element) {
      if (!element || !element.IsLoaded() || !element.IsHitTestVisible() ||
          element.Visibility() != Visibility::Visible)
        return false;
      const auto bounds = RowBounds(element);
      return point.X >= bounds.X && point.X < bounds.X + bounds.Width &&
             point.Y >= bounds.Y && point.Y < bounds.Y + bounds.Height;
    };
    if (!inside(scroll_) ||
        (!manager_space_.empty() && !inside(manager_clip_.get())))
      return {};
    for (size_t i = 0; i < last_.size() && i < controls_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.kind == SidebarRowKind::kFolder && control.button &&
          control.button.IsEnabled() && inside(control.button) &&
          folder_preview_->CanMoveBranch(row.id))
        return row.id;
      if (row.kind == SidebarRowKind::kDivider && inside(control.root) &&
          folder_preview_->CanMoveBranch({}))
        return std::string{};
    }
    return {};
  }

  bool CancelBranchPress() {
    if (!branch_press_)
      return false;
    if (!branch_press_->started) {
      branch_press_.reset();
      return false;
    }
    FinishBranchDrag(branch_press_->serial, BranchOperation::None);
    return true;
  }

  // A final move or capture loss can precede the routed release. Give
  // that release one turn to settle the gesture, never commit from loss.
  void QueueBranchCancellation() {
    if (!viewport_.DispatcherQueue().TryEnqueue(
            [this, life = std::weak_ptr<int>(lifetime_),
             serial = branch_press_->serial] {
              if (!life.expired() && branch_press_ &&
                  branch_press_->serial == serial)
                CancelBranchPress();
            }))
      CancelBranchPress();
  }

  void TrackBranchPress(const Input::PointerRoutedEventArgs& args,
                        bool release) {
    if (!branch_press_ ||
        args.Pointer().PointerId() != branch_press_->pointer.PointerId())
      return;
    const auto current = args.GetCurrentPoint(viewport_);
    if (release == current.Properties().IsLeftButtonPressed()) {
      if (!release)
        QueueBranchCancellation();
      return;
    }
    const auto press = *branch_press_;
    const auto source = FolderSource(press.id);
    if (!source || source->button != press.button.get() ||
        source->ticket != press.ticket || SelectedSpaceID() != press.space ||
        (!release &&
         !HasDragPointerCapture(source->button, press.pointer.PointerId()))) {
      CancelBranchPress();
      return;
    }
    const auto point = current.Position();
    if (!press.started) {
      if (release) {
        branch_press_.reset();
        return;
      }
      const auto dx = point.X - press.origin.X;
      const auto dy = point.Y - press.origin.Y;
      if (dx * dx + dy * dy < 25)
        return;
      const auto life = std::weak_ptr<int>(lifetime_);
      if (drag_ || inline_rename_ || !folder_rows_.empty() ||
          !folder_preview_->BeginBranch(*source) || life.expired()) {
        if (!life.expired() && branch_serial_ == press.serial)
          branch_press_.reset();
        return;
      }
      if (branch_serial_ != press.serial || branch_drag_)
        return;
      if (!branch_press_ ||
          !HasDragPointerCapture(source->button, press.pointer.PointerId())) {
        branch_press_.reset();
        folder_preview_->Dismiss();
        return;
      }
      branch_press_->started = true;
      branch_drag_ = BranchDrag{press.id,
                                press.space,
                                press.ticket,
                                folder_preview_->BranchSession(),
                                press.button,
                                source->button.Opacity(),
                                {}};
      source->button.Opacity(0.45);
      if (life.expired())
        return;
    }
    if (!branch_press_ || branch_serial_ != press.serial)
      return;
    if (!BranchCurrent()) {
      CancelBranchPress();
      return;
    }
    args.Handled(true);
    UpdateBranchTarget(press.serial, BranchAt(point), release);
  }

  void UpdateBranchTarget(uint64_t serial,
                          const std::optional<std::string>& target,
                          bool release) {
    if (!branch_drag_ || serial != branch_serial_)
      return;
    if (release) {
      const bool accept = target && target == branch_drag_->target;
      suppressed_click_ = branch_press_->id;
      if (!viewport_.DispatcherQueue().TryEnqueue(
              [this, life = std::weak_ptr<int>(lifetime_)] {
                if (!life.expired())
                  suppressed_click_.clear();
              }))
        suppressed_click_.clear();
      branch_press_.reset();
      FinishBranchDrag(serial,
                       accept ? BranchOperation::Move : BranchOperation::None);
      return;
    }
    if (target == branch_drag_->target)
      return;
    if (const auto previous = std::exchange(branch_drag_->target, target))
      HighlightBranch(*previous, false);
    if (target)
      HighlightBranch(*target, true);
  }

  void BindBranchPointer(const Button& button, const std::string& id) {
    using namespace Input;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto origin = make_weak(button);
    button.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(PointerEventHandler([this, life, id, origin](
                                          auto&&,
                                          const PointerRoutedEventArgs& args) {
          const auto pointer = args.Pointer();
          if (life.expired() || branch_press_ || branch_drag_ || drag_ ||
              inline_rename_ || folder_preview_->editing() ||
              !folder_rows_.empty() ||
              pointer.PointerDeviceType() !=
                  Microsoft::UI::Input::PointerDeviceType::Mouse ||
              args.KeyModifiers() != Windows::System::VirtualKeyModifiers::None)
            return;
          const auto point = args.GetCurrentPoint(viewport_);
          const auto source = FolderSource(id);
          if (!point.Properties().IsLeftButtonPressed() || !source ||
              source->button != origin.get() ||
              (!HasDragPointerCapture(source->button, pointer.PointerId()) &&
               !source->button.CapturePointer(pointer)))
            return;
          branch_press_ = BranchPress{
              pointer,           point.Position(), origin,          id,
              SelectedSpaceID(), source->ticket,   ++branch_serial_};
        })),
        true);
    button.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(PointerEventHandler(
            [this, life, origin](auto&&, const PointerRoutedEventArgs& args) {
              if (!life.expired() && branch_press_ &&
                  branch_press_->button.get() == origin.get())
                TrackBranchPress(args, false);
            })),
        true);
    button.AddHandler(
        UIElement::PointerReleasedEvent(),
        box_value(PointerEventHandler(
            [this, life, origin](auto&&, const PointerRoutedEventArgs& args) {
              if (!life.expired() && branch_press_ &&
                  branch_press_->button.get() == origin.get())
                TrackBranchPress(args, true);
            })),
        true);
    button.AddHandler(
        UIElement::PointerCanceledEvent(),
        box_value(PointerEventHandler(
            [this, life, origin](auto&&, const PointerRoutedEventArgs& args) {
              if (!life.expired() && branch_press_ &&
                  branch_press_->button.get() == origin.get() &&
                  branch_press_->pointer.PointerId() ==
                      args.Pointer().PointerId())
                CancelBranchPress();
            })),
        true);
    button.AddHandler(
        UIElement::PointerCaptureLostEvent(),
        box_value(PointerEventHandler(
            [this, life, origin](auto&&, const PointerRoutedEventArgs& args) {
              if (life.expired() || !branch_press_ ||
                  branch_press_->button.get() != origin.get() ||
                  branch_press_->pointer.PointerId() !=
                      args.Pointer().PointerId())
                return;
              if (args.GetCurrentPoint(viewport_)
                      .Properties()
                      .IsLeftButtonPressed())
                CancelBranchPress();
              else
                QueueBranchCancellation();
            })),
        true);
  }

  void BindBranchDrag(const Button& button, const std::string& id) {
    if (!pinned() || private_mode_ || tabs_only_)
      return;
    BindBranchTarget(button, id);
    BindBranchPointer(button, id);
    button.CanDrag(true);
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto origin = make_weak(button);
    button.DragStarting(
        [this, life, origin, id](auto&&, const DragStartingEventArgs& args) {
          if (life.expired() || drag_ || branch_drag_ || inline_rename_ ||
              !folder_rows_.empty()) {
            args.Cancel(true);
            return;
          }
          const auto source = FolderSource(id);
          if (!source || source->button != origin.get() ||
              !folder_preview_->BeginBranch(*source) || life.expired()) {
            args.Cancel(true);
            return;
          }
          branch_press_.reset();
          // The data package contains no folder, Space, pin or profile data.
          args.AllowedOperations(BranchOperation::Move);
          args.Data().SetData(L"Aven.LocalFolder", box_value(L"local"));
          branch_drag_ = BranchDrag{id,
                                    SelectedSpaceID(),
                                    source->ticket,
                                    folder_preview_->BranchSession(),
                                    origin,
                                    source->button.Opacity(),
                                    {}};
          branch_completion_ = source->button.DropCompleted(
              auto_revoke, [this, life, serial = ++branch_serial_](
                               auto&&, const DropCompletedEventArgs& args) {
                if (!life.expired())
                  FinishBranchDrag(serial, args.DropResult());
              });
          source->button.Opacity(0.45);
        });
  }

  void BindTreeKeys(const Button& button, const std::string& id) {
    button.PreviewKeyDown([this, life = std::weak_ptr<int>(lifetime_), id,
                           origin = make_weak(button)](
                              auto&&, const Input::KeyRoutedEventArgs& args) {
      using Key = Windows::System::VirtualKey;
      if (life.expired() || !pinned() || private_mode_ || tabs_only_ || drag_ ||
          branch_drag_ || inline_rename_ || folder_preview_->editing() ||
          args.Handled() || GetKeyState(VK_MENU) < 0)
        return;
      const auto row = std::ranges::find(last_, id, &Row::id);
      if (row == last_.end() || !row->ticket)
        return;
      const auto index = static_cast<size_t>(row - last_.begin());
      const auto owner = origin.get();
      if (!owner || owner != controls_[index].button ||
          owner.FocusState() == FocusState::Unfocused)
        return;
      const bool header = row->kind == SidebarRowKind::kFolder;
      if (!header && row->kind != SidebarRowKind::kPin &&
          row->kind != SidebarRowKind::kFolderTab)
        return;
      const auto key = args.Key();
      const bool right = key == Key::Right;
      const bool left = key == Key::Left;
      const bool control = GetKeyState(VK_CONTROL) < 0;
      const bool shift = GetKeyState(VK_SHIFT) < 0;
      if (control && shift && (right || left)) {
        if (header) {
          const auto source = FolderSource(id);
          if (source && folder_preview_->BeginBranch(*source)) {
            args.Handled(true);
            folder_preview_->CommitBranch(right ? PinnedFolderEdit::kIndent
                                                : PinnedFolderEdit::kOutdent);
          }
        } else if (!manager_menu_ && prepare_pinned_placement_ &&
                   commit_pinned_placement_ && can_commit_pinned_placement_ &&
                   can_commit_pinned_placement_()) {
          const auto prepare = prepare_pinned_placement_;
          const auto commit = commit_pinned_placement_;
          const auto ticket = prepare(id, row->ticket,
                                      right ? PinnedTabPlacement::kIndentPin
                                            : PinnedTabPlacement::kOutdentPin,
                                      {});
          if (!ticket || life.expired())
            return;
          args.Handled(true);
          if (!commit(ticket) || life.expired())
            return;
          const auto moved = std::ranges::find(last_, id, &Row::id);
          if (moved != last_.end() && controls_[moved - last_.begin()].button)
            controls_[moved - last_.begin()].button.Focus(FocusState::Keyboard);
        }
        return;
      }
      if (control || shift)
        return;
      if (header && ((left && !row->collapsed) || (right && row->collapsed))) {
        args.Handled(true);
        folder_preview_->Dismiss();
        if (!life.expired())
          InvokePinnedRow(owner, id, PinnedSidebarAction::kToggleFolder);
        return;
      }
      size_t target = last_.size();
      if (left && !row->parent.empty()) {
        target =
            std::ranges::find(last_, row->parent, &Row::id) - last_.begin();
      } else if (right && header && index + 1 < last_.size() &&
                 last_[index + 1].parent == row->id) {
        target = index + 1;
      } else if (key == Key::Up && index > 0) {
        target = index - 1;
      } else if (key == Key::Down) {
        target = index + 1;
      }
      if (target < last_.size() &&
          (last_[target].kind == SidebarRowKind::kFolder ||
           IsReturnPin(last_[target])) &&
          controls_[target].button &&
          controls_[target].button.Focus(FocusState::Keyboard))
        args.Handled(true);
    });
  }

  Button FolderButton(const Row& row, bool interactive = true) {
    auto button = style_.MakeButton(hstring(row.title));
    button.Margin({row.Indent(), 0, 0, 0});
    button.Height(37);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button.CornerRadius(Radius(11));
    if (interactive) {
      BindTreeKeys(button, row.id);
      BindBranchDrag(button, row.id);
      button.PointerEntered([this, life = std::weak_ptr<int>(lifetime_),
                             id = row.id,
                             origin = make_weak(button)](auto&&, auto&&) {
        if (life.expired())
          return;
        const auto source = FolderSource(id);
        if (source && source->button == origin.get())
          folder_preview_->Hover(*source, true);
      });
      button.PointerExited([this, life = std::weak_ptr<int>(lifetime_),
                            id = row.id,
                            origin = make_weak(button)](auto&&, auto&&) {
        if (life.expired())
          return;
        const auto source = FolderSource(id);
        if (source && source->button == origin.get())
          folder_preview_->Hover(*source, false);
      });
      button.ContextRequested(
          [this, life = std::weak_ptr<int>(lifetime_), id = row.id,
           origin = make_weak(button)](
              auto&&, const Input::ContextRequestedEventArgs& args) {
            if (life.expired() || branch_drag_ || folder_preview_->editing())
              return;
            const auto source = FolderSource(id);
            if (source && source->button == origin.get() &&
                folder_preview_->bound()) {
              args.Handled(true);
              folder_preview_->HeaderMenu(*source);
            }
          });
      button.Click([this, life = std::weak_ptr<int>(lifetime_), id = row.id,
                    pinned_row = pinned()](const auto& sender, auto&&) {
        if (life.expired())
          return;
        const auto source = FolderSource(id);
        if ((pinned_row &&
             (!source || source->button != sender.template as<Button>())) ||
            branch_drag_ || suppressed_click_ == id ||
            folder_preview_->editing())
          return;
        folder_preview_->Dismiss();
        if (life.expired())
          return;
        if (pinned_row)
          InvokePinnedRow(sender.template as<Button>(), id,
                          PinnedSidebarAction::kToggleFolder);
        else
          send_(WorkspaceCommand::kToggleFolder, id.c_str(), L"");
      });
    }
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
      BindTreeKeys(button, row.id);
      if (!manager_menu_ && !tabs_only_ && !private_mode_)
        TrackTabModifiers(button);
      button.Click([this, id = row.id](const auto& sender, auto&&) {
        if (!TabClickBlocked(id))
          InvokePinnedRow(sender.template as<Button>(), id,
                          PinnedSidebarAction::kSelect);
      });
      if (row.kind == SidebarRowKind::kRegular ||
          row.kind == SidebarRowKind::kPin ||
          row.kind == SidebarRowKind::kFolderTab ||
          row.kind == SidebarRowKind::kEssential)
        AddTabDrag(button, row.id);
      return button;
    }
    button.Click([this, id = row.id](auto&&, auto&&) {
      if (!TabClickBlocked(id))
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
    if (!pinned_reorder_ && reorder_.move && Ordinary(row)) {
      AddTabDrag(button, row.id);
      AddMoveMenu(menu, row);
    }
    append(L"Close Tab", WorkspaceCommand::kCloseTab);
    button.ContextFlyout(menu);
    return button;
  }

  Grid SplitRow(const Row& row, RowControls& control, bool interactive = true) {
    Grid group;
    control.root = group;
    group.Height(appearance::kTabRowHeight);
    group.ColumnSpacing(3);
    group.Background(style_.row_hover());
    group.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    Name(group, L"Split View");
    if (pinned()) {
      group.Height(37);
      group.ColumnSpacing(4);
      group.Padding({4, 4, 4, 4});
      group.CornerRadius(Radius(11));
      if (interactive) {
        const auto weak = make_weak(group);
        const auto lifetime = std::weak_ptr<int>(lifetime_);
        group.PointerEntered([this, weak, lifetime](auto&&, auto&&) {
          if (!lifetime.expired())
            if (const auto root = weak.get())
              RefreshSplitHover(root, true);
        });
        group.PointerExited([this, weak, lifetime](auto&&, const auto& args) {
          if (!lifetime.expired()) {
            if (const auto root = weak.get()) {
              const auto point = args.GetCurrentPoint(root).Position();
              if (point.X < 0 || point.Y < 0 || point.X >= root.ActualWidth() ||
                  point.Y >= root.ActualHeight())
                RefreshSplitHover(root, false);
            }
          }
        });
        const auto focus = [this, weak, lifetime](auto&&, auto&&) {
          if (!lifetime.expired())
            if (const auto root = weak.get())
              RefreshSplitHover(root, std::nullopt);
        };
        group.GotFocus(focus);
        group.LostFocus(focus);
      }
    }
    for (const auto& pane : row.panes) {
      const auto index = static_cast<int>(control.pane_buttons.size());
      group.ColumnDefinitions().Append(ColumnDefinition());
      auto button = style_.MakeButton(L"Split pane");
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      if (pinned()) {
        if (interactive && !manager_menu_ && !tabs_only_ && !private_mode_) {
          TrackTabModifiers(button);
          AddTabDrag(button, pane.id);
        }
        if (interactive)
          button.Click([this, id = pane.id](const auto& sender, auto&&) {
            InvokePinnedRow(sender.template as<Button>(), id,
                            PinnedSidebarAction::kSelect);
          });
        Grid tile;
        if (interactive)
          MiddleClickFor(button, pane.id).Attach(tile);
        tile.Height(29);
        tile.CornerRadius(Radius(7));
        tile.ColumnDefinitions().Append(ColumnDefinition());
        tile.ColumnDefinitions().Append(ColumnDefinition());
        tile.ColumnDefinitions().GetAt(1).Width({23, GridUnitType::Pixel});
        button.MinHeight(0);
        button.Height(29);
        button.CornerRadius(Radius(7));
        button.Resources().Insert(box_value(L"ButtonBackgroundPointerOver"),
                                  style_.clear());
        button.Resources().Insert(box_value(L"ButtonBackgroundPressed"),
                                  style_.clear());
        button.Padding({6, 0, 3, 0});
        tile.Children().Append(button);
        auto close = style_.MakeButton(hstring(L"Close " + pane.title), true);
        close.MinWidth(0);
        close.MinHeight(0);
        close.Width(21);
        close.Height(21);
        close.CornerRadius(Radius(6));
        close.Content(Glyph(L"\uE711", 9));
        close.Margin({0, 0, 2, 0});
        close.VerticalAlignment(VerticalAlignment::Center);
        Grid::SetColumn(close, 1);
        tile.Children().Append(close);
        if (interactive)
          close.Click([this, id = pane.id](const auto& sender, auto&&) {
            InvokePinnedRow(sender.template as<Button>(), id,
                            PinnedSidebarAction::kClose);
          });
        control.pane_quick_views.push_back(nullptr);
        if (pane.quick_view) {
          ColumnDefinition preview_column;
          preview_column.Width({24, GridUnitType::Pixel});
          tile.ColumnDefinitions().Append(preview_column);
          auto preview = style_.MakeButton(
              hstring(L"Show Quick View for " + pane.title), true);
          control.pane_quick_views.back() = preview;
          preview.Content(Glyph(L"\uE8A7", 10));
          preview.Width(21);
          preview.Height(21);
          preview.VerticalAlignment(VerticalAlignment::Center);
          ToolTipService::SetToolTip(preview, box_value(L"Show Quick View"));
          if (interactive)
            preview.Click([this, id = pane.id](const auto& sender, auto&&) {
              InvokePinnedRow(sender.template as<Button>(), id,
                              PinnedSidebarAction::kSelect);
            });
          else {
            preview.IsHitTestVisible(false);
            preview.IsTabStop(false);
          }
          Grid::SetColumn(preview, 2);
          tile.Children().Append(preview);
        }
        control.pane_closes.push_back(close);
        control.pane_tiles.push_back(tile);
        if (index + 1 == static_cast<int>(row.panes.size())) {
          auto group_close = style_.MakeButton(L"Close Split View", true);
          group_close.MinWidth(0);
          group_close.MinHeight(0);
          group_close.Width(24);
          group_close.Height(24);
          group_close.CornerRadius(Radius(6));
          group_close.Content(Glyph(L"\uE711", 11));
          group_close.Background(Brush(style_.primary().Color(), 0.08));
          group_close.Margin({0, 0, 2, 0});
          group_close.VerticalAlignment(VerticalAlignment::Center);
          Grid::SetColumn(group_close, 1);
          tile.Children().Append(group_close);
          control.split_close = group_close;
          if (interactive)
            group_close.Click([this](const auto& sender, auto&&) {
              InvokeSplitGroupClose(sender.template as<Button>());
            });
        }
        if (index + 1 < static_cast<int>(row.panes.size())) {
          Border separator;
          separator.Width(1);
          separator.Height(15);
          separator.Background(Brush(style_.primary().Color(), 0.16));
          separator.HorizontalAlignment(HorizontalAlignment::Right);
          separator.VerticalAlignment(VerticalAlignment::Center);
          separator.Margin({0, 0, -2, 0});
          separator.IsHitTestVisible(false);
          Automation::AutomationProperties::SetAccessibilityView(
              separator, Automation::Peers::AccessibilityView::Raw);
          tile.Children().Append(separator);
          Grid::SetColumnSpan(separator, 2);
          control.pane_separators.push_back(separator);
        }
        Grid::SetColumn(tile, index);
        group.Children().Append(tile);
        control.pane_buttons.push_back(button);
        continue;
      }
      if (!interactive) {
        Grid::SetColumn(button, index);
        group.Children().Append(button);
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

  Grid TabRow(const Row& row, RowControls& control, bool interactive = true) {
    Grid root;
    control.root = root;
    root.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition trailing;
    const bool close_available = !pinned() ||
                                 row.kind == SidebarRowKind::kRegular ||
                                 (IsReturnPin(row) && row.pin_close_ticket);
    const double trailing_width =
        (close_available ? 40.0 : 0.0) + (row.quick_view ? 28.0 : 0.0);
    trailing.Width({trailing_width, GridUnitType::Pixel});
    root.ColumnDefinitions().Append(trailing);
    root.Height(appearance::kTabRowHeight);
    if (row.kind == SidebarRowKind::kFolderTab)
      root.Margin({row.Indent(), 0, 0, 0});
    auto button =
        interactive ? TabButton(row) : style_.MakeButton(hstring(row.title));
    button.Height(appearance::kTabRowHeight);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    button.CornerRadius(Radius(appearance::kTabRowCornerRadius));
    control.button = button;
    if (interactive && pinned())
      MiddleClickFor(button, row.id).Attach(root);
    InitializeTabBodyBrushes(control);
    button.Padding({10, 0, trailing_width ? trailing_width : 10.0, 0});
    Grid::SetColumnSpan(button, 2);
    root.Children().Append(button);
    if (interactive && !pinned() && IsReturnPin(row)) {
      control.pin_return = MakePinnedReturnButton(row.id, 0);
      control.pin_return.Visibility(Visibility::Collapsed);
      root.Children().Append(control.pin_return);
    }
    if (close_available)
      control.close = AddCloseButton(root, row.title, row.id,
                                     pinned() && IsReturnPin(row)
                                         ? PinCloseTitle(row.remove_pin)
                                         : L"Close",
                                     row.remove_pin, interactive);
    if (row.quick_view) {
      if (control.close)
        control.close.Margin({0, 0, 34, 0});
      auto preview =
          style_.MakeButton(hstring(L"Show Quick View for " + row.title), true);
      control.quick_view = preview;
      preview.Content(Glyph(L"\uE8A7", 12));
      preview.Width(24);
      preview.Height(24);
      preview.VerticalAlignment(VerticalAlignment::Center);
      preview.HorizontalAlignment(HorizontalAlignment::Right);
      preview.Margin({0, 0, 6, 0});
      ToolTipService::SetToolTip(preview, box_value(L"Show Quick View"));
      if (interactive)
        preview.Click([this, id = row.id](const auto& sender, auto&&) {
          InvokePinnedRow(sender.template as<Button>(), id,
                          PinnedSidebarAction::kSelect);
        });
      else {
        preview.IsHitTestVisible(false);
        preview.IsTabStop(false);
      }
      Grid::SetColumn(preview, 1);
      root.Children().Append(preview);
    }
    if (interactive) {
      const auto hover = [this, id = row.id, weak = make_weak(root),
                          lifetime =
                              std::weak_ptr<int>(lifetime_)](bool inside) {
        if (lifetime.expired())
          return;
        const auto current = std::ranges::find(last_, id, &Row::id);
        if (current == last_.end())
          return;
        auto& controls = controls_[current - last_.begin()];
        if (controls.root != weak.get())
          return;
        controls.hovered = inside;
        RefreshTabVisual(*current, controls);
      };
      root.PointerEntered([hover](auto&&, auto&&) { hover(true); });
      root.PointerExited([hover](auto&&, auto&&) { hover(false); });
    }
    return root;
  }

  static std::wstring PinCloseTitle(bool remove) {
    return remove ? L"Close Pinned Tab" : L"Reset Pin";
  }

  Button AddCloseButton(const Grid& root,
                        const std::wstring& title,
                        const std::string& id,
                        const std::wstring& action = L"Close",
                        bool remove_pin = false,
                        bool interactive = true) {
    const hstring name(action + L" " + title);
    auto close = style_.MakeButton(name, true);
    ToolTipService::SetToolTip(close, box_value(name));
    close.Content(Glyph(remove_pin ? L"\uE738" : L"\uE711", 11));
    close.Width(24);
    close.Height(24);
    close.VerticalAlignment(VerticalAlignment::Center);
    close.HorizontalAlignment(HorizontalAlignment::Right);
    close.Margin({0, 0, 6, 0});
    if (interactive)
      close.Click(
          [this, id, pinned_row = pinned()](const auto& sender, auto&&) {
            if (pinned_row)
              InvokePinnedRow(sender.template as<Button>(), id,
                              PinnedSidebarAction::kClose);
            else
              send_(WorkspaceCommand::kCloseTab, id.c_str(), L"");
          });
    close.Opacity(0);
    Grid::SetColumn(close, 1);
    root.Children().Append(close);
    if (!interactive)
      return close;
    const auto weak = make_weak(close);
    root.PointerEntered([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        SidebarOpacity(close, 1);
    });
    root.PointerExited([weak](auto&&, auto&&) {
      if (auto close = weak.get();
          close && close.FocusState() == FocusState::Unfocused)
        SidebarOpacity(close, 0);
    });
    close.GotFocus([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        SidebarOpacity(close, 1);
    });
    close.LostFocus([weak](auto&&, auto&&) {
      if (auto close = weak.get())
        SidebarOpacity(close, 0);
    });
    return close;
  }

  DWORD mouse_press_time_ = 0;
  WPARAM mouse_modifiers_ = 0;
  weak_ref<Button> pressed_tab_;
  Windows::System::VirtualKeyModifiers pressed_keys_{};
  void TrackTabModifiers(const Button& button) {
    using namespace Input;
    // WinUI can deliver Click after the corresponding key-up. Use the
    // modifiers that belonged to this specific mouse press.
    button.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(PointerEventHandler(
            [this, life = std::weak_ptr<int>(lifetime_)](
                const auto& sender, const PointerRoutedEventArgs& args) {
              if (life.expired())
                return;
              pressed_tab_ = make_weak(sender.template as<Button>());
              using Modifiers = Windows::System::VirtualKeyModifiers;
              pressed_keys_ = args.KeyModifiers();
              if (GetTickCount() - mouse_press_time_ <= GetDoubleClickTime()) {
                if (mouse_modifiers_ & MK_CONTROL)
                  pressed_keys_ |= Modifiers::Control;
                if (mouse_modifiers_ & MK_SHIFT)
                  pressed_keys_ |= Modifiers::Shift;
              }
              mouse_modifiers_ = 0;
            })),
        true);
    button.AddHandler(
        UIElement::PointerReleasedEvent(),
        box_value(PointerEventHandler(
            [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
              if (!life.expired())
                pressed_tab_ = {};
            })),
        true);
  }

  bool HandleSelectionClick(const Button& button,
                            std::string_view id,
                            bool close) {
    if (!resolve_selection_)
      return false;
    if (close)
      return InBatch(id) && CloseSelection();
    using Modifiers = Windows::System::VirtualKeyModifiers;
    const auto keys =
        pressed_tab_.get() == button ? pressed_keys_ : Modifiers::None;
    pressed_tab_ = {};
    const bool range = (keys & Modifiers::Shift) != Modifiers::None ||
                       (GetKeyState(VK_SHIFT) & 0x8000);
    const bool toggle = (keys & Modifiers::Control) != Modifiers::None ||
                        (GetKeyState(VK_CONTROL) & 0x8000);
    if (range || toggle) {
      ResolveBatch(id, (toggle ? 1 : 0) | (range ? 2 : 0));
      return true;
    }
    DeselectTabs();
    return false;
  }

  TabMiddleClick MiddleClickFor(const Button& button, const std::string& id) {
    return TabMiddleClick(
        [this, life = std::weak_ptr<int>(lifetime_), weak = make_weak(button),
         id]() -> uint64_t {
          const auto face = weak.get();
          if (life.expired() || !face || !face.IsEnabled() || !active_ ||
              !pinned() || !PinnedReturnInputAvailable() || batch_pending_ ||
              space_motion_hit_test_ || TabClickBlocked(id) ||
              last_.size() != controls_.size())
            return 0;
          for (size_t i = 0; i < last_.size(); ++i) {
            const auto& row = last_[i];
            const auto& control = controls_[i];
            if (row.kind == SidebarRowKind::kSplit) {
              if (row.panes.size() != control.pane_buttons.size())
                continue;
              for (size_t j = 0; j < row.panes.size(); ++j) {
                if (row.panes[j].id == id && control.pane_buttons[j] == face)
                  return row.panes[j].ticket;
              }
            } else if (row.id == id && control.button == face &&
                       (IsPinnedPinRow(row) ||
                        row.kind == SidebarRowKind::kEssential)) {
              // Removal belongs only to the explicit shortcut command.
              return row.remove_pin ? 0 : row.ticket;
            }
          }
          return 0;
        },
        [this, id](uint64_t ticket) {
          DispatchPinnedAction(PinnedSidebarAction::kCloseLive, id, ticket);
        });
  }

  void InvokePinnedRow(const Button& button,
                       std::string_view id,
                       PinnedSidebarAction action) {
    if (!pinned() || !button.IsEnabled() ||
        (action == PinnedSidebarAction::kSelect && TabClickBlocked(id)))
      return;
    const bool close = action == PinnedSidebarAction::kClose;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      const auto& control = controls_[i];
      if (row.id == id &&
          (button == (close ? control.close : control.button) ||
           (!close && row.quick_view && button == control.quick_view))) {
        if ((close || (action == PinnedSidebarAction::kSelect &&
                       button == control.button)) &&
            HandleSelectionClick(button, id, close))
          return;
        DispatchPinnedAction(action, id,
                             close && IsReturnPin(row) ? row.pin_close_ticket
                                                       : row.ticket);
        return;
      }
      for (size_t pane = 0; pane < row.panes.size(); ++pane) {
        if (row.panes[pane].id == id &&
            (button == (close ? control.pane_closes[pane]
                              : control.pane_buttons[pane]) ||
             (!close && row.panes[pane].quick_view &&
              pane < control.pane_quick_views.size() &&
              button == control.pane_quick_views[pane]))) {
          if ((close || (action == PinnedSidebarAction::kSelect &&
                         button == control.pane_buttons[pane])) &&
              HandleSelectionClick(button, id, close))
            return;
          if (close && split_actions_.prepare) {
            if (!split_actions_.commit || !split_actions_.can_commit ||
                !split_actions_.can_commit())
              return;
            const auto token = split_actions_.prepare(
                row.panes[pane].id, row.panes[pane].ticket,
                PinnedSplitAction::kClosePane, "");
            if (token && split_actions_.can_commit())
              split_actions_.commit(token);
            return;
          }
          DispatchPinnedAction(action, id, row.panes[pane].ticket);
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
    winui::AvenPrompt::Decorate(dialog, PromptKind::kNormal, true);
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
        const auto space = std::ranges::find_if(last_, [this](const auto& row) {
          return IsScopeSpace(row);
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
  hstring new_tab_shortcut_;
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

  Button MakePinnedReturnButton(const std::string& id,
                                uint64_t return_ticket,
                                SidebarIcons::Visual* visual = nullptr) {
    auto button = style_.MakeButton(L"Back to pinned URL");
    const auto row = std::ranges::find(last_, id, &Row::id);
    if (row == last_.end())
      button.Content(Glyph(L"\uE774", 14));
    else if (visual)
      button.Content(icons_.Refresh(*visual, row->id, 0, row->ticket, row->icon,
                                    16, style_.secondary()));
    else
      button.Content(icons_.Make(row->id, 0, row->ticket, row->icon, 16,
                                 style_.secondary()));
    button.Width(37);
    button.Height(37);
    button.Padding({0, 0, 0, 0});
    button.Margin({0, 0, 0, 0});
    button.HorizontalContentAlignment(HorizontalAlignment::Center);
    button.VerticalContentAlignment(VerticalAlignment::Center);
    button.HorizontalAlignment(HorizontalAlignment::Left);
    button.VerticalAlignment(VerticalAlignment::Center);
    Name(button, L"Back to pinned URL");
    ToolTipService::SetToolTip(button,
                               box_value(hstring(L"Back to pinned URL")));
    const auto hover = [this, id, weak = make_weak(button),
                        lifetime = std::weak_ptr<int>(lifetime_)](bool inside) {
      if (lifetime.expired())
        return;
      const auto current = std::ranges::find(last_, id, &Row::id);
      if (current == last_.end())
        return;
      auto& control = controls_[current - last_.begin()];
      if (control.pin_return == weak.get()) {
        control.return_hovered = inside;
        RefreshTabVisual(*current, control);
      }
    };
    button.PointerEntered([hover](auto&&, auto&&) { hover(true); });
    button.PointerExited([hover](auto&&, auto&&) { hover(false); });
    AddTabDrag(button, id);
    button.Click([this, id, return_ticket](const auto& sender, auto&&) {
      const auto source = sender.template as<Button>();
      if (TabClickBlocked(id) ||
          (pinned() && !IsCurrentPinnedReturnControl(id, source, true)))
        return;
      if (drag_) {
        if (drag_->id != id || CurrentDragSourceControl() != source)
          return;
        // A plain click may arrive before the viewport's routed release
        // handler.
        EndDrag(false);
      }
      InvokePinnedReturn(id,
                         return_ticket ? return_ticket : PinnedReturnToken(id));
    });
    return button;
  }

  void UpdatePinnedReturnControl(const std::string& id,
                                 RowControls& control,
                                 uint64_t return_ticket) {
    const auto current = std::ranges::find(last_, id, &Row::id);
    const bool show =
        return_ticket || (current != last_.end() && current->away);
    if (control.return_ticket == return_ticket &&
        static_cast<bool>(control.pin_return) == show) {
      if (control.pin_return && current != last_.end())
        control.pin_return.Content(
            icons_.Refresh(control.return_icon, current->id, 0, current->ticket,
                           current->icon, 16, style_.secondary()));
      return;
    }
    control.return_ticket = return_ticket;
    control.return_hovered = false;
    const auto& button = control.button;
    const auto children = control.root.Children();
    if (control.pin_return) {
      if (control.pin_return.FocusState() != FocusState::Unfocused &&
          can_invoke_pinned_return_ && can_invoke_pinned_return_()) {
        button.Focus(FocusState::Programmatic);
      }
      control.pin_return.Content(nullptr);
      uint32_t index = 0;
      if (children.IndexOf(control.pin_return, index))
        children.RemoveAt(index);
      control.pin_return = nullptr;
    }
    if (show) {
      control.pin_return =
          MakePinnedReturnButton(id, return_ticket, &control.return_icon);
      control.pin_return.IsEnabled(return_ticket != 0);
      children.Append(control.pin_return);
      if (!button.ContextFlyout()) {
        MenuFlyout menu;
        AddPinnedReturnItem(menu, id, button);
        button.ContextFlyout(menu);
      }
    } else if (!control.pin_menu && !control.rename_menu &&
               !control.move_menu && !control.duplicate_menu &&
               !control.window_menu && !control.placement_menu &&
               !control.split_menu) {
      button.ContextFlyout(nullptr);
    }
  }

  const Row* CurrentPinnedPinRow(
      const std::string& id,
      SidebarRowKind kind,
      const Button& button,
      bool allow_unselected_essential = false) const {
    if (!pinned() || !button || !button.IsEnabled() ||
        button.Visibility() != Visibility::Visible || inline_rename_ || drag_)
      return nullptr;
    const auto row = std::ranges::find(last_, id, &Row::id);
    return row != last_.end() && row->kind == kind &&
                   (row->selected || row->metadata ||
                    (allow_unselected_essential &&
                     kind == SidebarRowKind::kEssential)) &&
                   row->ticket &&
                   controls_[row - last_.begin()].button == button
               ? &*row
               : nullptr;
  }

  void AddPinnedPinItem(const MenuFlyout& menu,
                        const Row& row,
                        const Button& button) {
    MenuFlyoutItem item;
    const auto id = row.id;
    const auto kind = row.kind;
    item.Text(kind == SidebarRowKind::kRegular ? L"Pin" : L"Remove Pin");
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto ticket = std::make_shared<uint64_t>(0);
    const auto chosen = std::make_shared<bool>(false);
    menu.Opening([this, lifetime, id, kind, anchor, flyout, ticket, chosen,
                  control = make_weak(item)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *chosen = false;
      const auto source = anchor.get();
      const auto current_menu = flyout.get();
      const auto* current = CurrentPinnedPinRow(id, kind, source);
      *ticket = current && current_menu &&
                        source.ContextFlyout() == current_menu &&
                        prepare_pinned_pin_
                    ? prepare_pinned_pin_(id, current->ticket)
                    : 0;
      if (const auto action = control.get())
        action.Visibility(*ticket ? Visibility::Visible
                                  : Visibility::Collapsed);
    });
    item.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed([this, lifetime, id, kind, anchor, flyout, ticket, chosen](
                    auto&&, auto&&) {
      if (lifetime.expired() || !std::exchange(*chosen, false) || !*ticket)
        return;
      viewport_.DispatcherQueue().TryEnqueue([this, lifetime, id, kind, anchor,
                                              flyout, expected = *ticket] {
        if (lifetime.expired())
          return;
        const auto source = anchor.get();
        const auto current_menu = flyout.get();
        if (!CurrentPinnedPinRow(id, kind, source) || !current_menu ||
            source.ContextFlyout() != current_menu || !can_commit_pinned_pin_ ||
            !can_commit_pinned_pin_()) {
          return;
        }
        const auto xaml = source.XamlRoot();
        const bool restore =
            xaml && Input::FocusManager::GetFocusedElement(xaml) == source;
        const auto commit = commit_pinned_pin_;
        if (!commit || !commit(expected) || lifetime.expired() || !restore ||
            !can_commit_pinned_pin_ || !can_commit_pinned_pin_()) {
          return;
        }
        const auto replacement = std::ranges::find(last_, id, &Row::id);
        const auto new_kind = kind == SidebarRowKind::kRegular
                                  ? SidebarRowKind::kPin
                                  : SidebarRowKind::kRegular;
        if (replacement != last_.end() && replacement->kind == new_kind) {
          const auto& button = controls_[replacement - last_.begin()].button;
          if (button && button.IsEnabled() &&
              button.Visibility() == Visibility::Visible)
            button.Focus(FocusState::Programmatic);
        }
      });
    });
    menu.Items().Append(item);
  }

  void AddPinnedRenameItem(const MenuFlyout& menu,
                           const Row& row,
                           const Button& button) {
    MenuFlyoutItem item;
    item.Text(L"Rename…");
    struct MenuRename {
      uint64_t token = 0;
      uint64_t row_ticket = 0;
      bool chosen = false;
    };
    const auto state = std::make_shared<MenuRename>();
    const auto id = row.id;
    const auto kind = row.kind;
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    menu.Opening([this, lifetime, id, kind, anchor, flyout, state,
                  control = make_weak(item)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *state = {};
      const auto source = anchor.get();
      const auto current_menu = flyout.get();
      const auto* current = CurrentPinnedPinRow(id, kind, source, true);
      if (current && current_menu && source.ContextFlyout() == current_menu &&
          can_prepare_pinned_rename_ && can_prepare_pinned_rename_()) {
        state->row_ticket = current->ticket;
        state->token =
            inline_rename_callbacks_.begin(inline_rename_callbacks_.context,
                                           id.c_str(), current->title.c_str());
      }
      if (const auto action = control.get())
        action.Visibility(state->token ? Visibility::Visible
                                       : Visibility::Collapsed);
    });
    item.Click([state](auto&&, auto&&) { state->chosen = true; });
    menu.Closed(
        [this, lifetime, id, kind, anchor, flyout, state](auto&&, auto&&) {
          if (lifetime.expired())
            return;
          const auto expected = std::exchange(*state, MenuRename{});
          if (!expected.token || !validate_pinned_rename_)
            return;
          auto begin = [this, lifetime, id, kind, anchor, flyout, expected] {
            if (lifetime.expired() || !validate_pinned_rename_)
              return;
            const auto source = anchor.get();
            const auto current_menu = flyout.get();
            const auto* current = CurrentPinnedPinRow(id, kind, source, true);
            if (current && current->ticket == expected.row_ticket &&
                current_menu && source.ContextFlyout() == current_menu &&
                validate_pinned_rename_(inline_rename_callbacks_.context,
                                        expected.token, expected.row_ticket) &&
                BeginInlineRename(id, source, expected.token)) {
              return;
            }
            inline_rename_callbacks_.finish(inline_rename_callbacks_.context,
                                            expected.token, nullptr);
          };
          if (!expected.chosen ||
              !viewport_.DispatcherQueue().TryEnqueue(std::move(begin))) {
            inline_rename_callbacks_.finish(inline_rename_callbacks_.context,
                                            expected.token, nullptr);
          }
        });
    menu.Items().Append(item);
  }

  std::pair<std::string, uint64_t> SelectedDuplicate() const {
    if (!pinned() || inline_rename_ || drag_)
      return {};
    for (const auto& row : last_) {
      for (const auto& pane : row.panes) {
        if (pane.selected)
          return {pane.id, pane.ticket};
      }
      if (row.selected &&
          (IsPinnedPinRow(row) || row.kind == SidebarRowKind::kEssential))
        return {row.id, row.ticket};
    }
    return {};
  }

  uint64_t CurrentDuplicateTicket(const std::string& id,
                                  const Button& button) const {
    if (!pinned() || !button || !button.IsEnabled() ||
        button.Visibility() != Visibility::Visible || inline_rename_ || drag_)
      return 0;
    for (size_t i = 0; i < last_.size(); ++i) {
      const auto& row = last_[i];
      if (row.id == id && controls_[i].button == button)
        return row.ticket;
      for (size_t pane = 0; pane < row.panes.size(); ++pane) {
        if (row.panes[pane].id == id &&
            controls_[i].pane_buttons[pane] == button)
          return row.panes[pane].ticket;
      }
    }
    return 0;
  }

  uint64_t CurrentTabWindowMenuTicket(const std::string& id,
                                      const Button& button) const {
    const auto* row = CurrentPinnedPlacementRow(id, button);
    return !private_mode_ && row && row->kind == SidebarRowKind::kRegular &&
                   !row->pinned && row->split_id.empty()
               ? row->ticket
               : 0;
  }

  void AddPinnedWindowItem(const MenuFlyout& menu,
                           const std::string& id,
                           const Button& button) {
    MenuFlyoutItem item;
    item.Text(L"Show in New Window");
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto callbacks = window_drag_callbacks_;
    const HWND owner = window_drag_owner_;
    const auto ticket = std::make_shared<uint64_t>(0);
    const auto row = std::make_shared<uint64_t>(0);
    const auto chosen = std::make_shared<bool>(false);
    const auto cancel = [callbacks, owner, ticket] {
      if (const auto expected = std::exchange(*ticket, 0))
        callbacks.cancel_detach(callbacks.context, owner, expected);
    };
    const auto current = [this, id, anchor, flyout, callbacks, owner] {
      const auto source = anchor.get();
      const auto menu = flyout.get();
      return owner == window_drag_owner_ &&
                     callbacks.context == window_drag_callbacks_.context &&
                     callbacks.query_detach ==
                         window_drag_callbacks_.query_detach &&
                     callbacks.detach == window_drag_callbacks_.detach &&
                     callbacks.cancel_detach ==
                         window_drag_callbacks_.cancel_detach &&
                     source && menu && source.ContextFlyout() == menu
                 ? CurrentTabWindowMenuTicket(id, source)
                 : uint64_t{0};
    };
    menu.Opening([this, lifetime, id, callbacks, owner, current, cancel, row,
                  ticket, chosen, control = make_weak(item)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      if (auto previous = std::exchange(cancel_window_menu_, {}))
        previous();
      if (lifetime.expired())
        return;
      *chosen = false;
      *row = current();
      cancel_window_menu_ = cancel;
      *ticket = *row ? callbacks.query_detach(callbacks.context, owner,
                                              id.c_str(), *row)
                     : 0;
      if (lifetime.expired())
        return;
      if (*ticket && current() != *row)
        cancel();
      if (lifetime.expired())
        return;
      if (const auto action = control.get())
        action.IsEnabled(*ticket != 0);
    });
    item.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed([this, lifetime, id, callbacks, owner, current, cancel, row,
                 ticket, chosen](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      if (!std::exchange(*chosen, false) || !*ticket) {
        cancel();
        return;
      }
      const auto expected = *ticket;
      const auto source_row = *row;
      if (!viewport_.DispatcherQueue().TryEnqueue(
              [lifetime, id, callbacks, owner, current, cancel, ticket,
               expected, source_row] {
                if (lifetime.expired() || *ticket != expected)
                  return;
                if (current() != source_row) {
                  cancel();
                  return;
                }
                *ticket = 0;
                if (!callbacks.detach(callbacks.context, owner, id.c_str(),
                                      source_row, expected) &&
                    !lifetime.expired())
                  callbacks.cancel_detach(callbacks.context, owner, expected);
              }))
        cancel();
    });
    menu.Items().Append(item);
  }

  void AddPinnedDuplicateItem(const MenuFlyout& menu,
                              const std::string& id,
                              const Button& button) {
    MenuFlyoutItem item;
    item.Text(L"Duplicate");
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto ticket = std::make_shared<uint64_t>(0);
    const auto chosen = std::make_shared<bool>(false);
    menu.Opening([this, lifetime, id, anchor, ticket, chosen,
                  control = make_weak(item)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *chosen = false;
      *ticket = CurrentDuplicateTicket(id, anchor.get());
      const bool available =
          *ticket && duplicate_tab_ &&
          duplicate_tab_(id, *ticket, PinnedDuplicateTabAction::kAvailable);
      if (const auto action = control.get())
        action.IsEnabled(available);
    });
    item.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed([this, lifetime, id, anchor, flyout, ticket, chosen](auto&&,
                                                                     auto&&) {
      if (lifetime.expired() || !std::exchange(*chosen, false) || !*ticket)
        return;
      viewport_.DispatcherQueue().TryEnqueue([this, lifetime, id, anchor,
                                              flyout, expected = *ticket] {
        if (lifetime.expired())
          return;
        const auto source = anchor.get();
        const auto menu = flyout.get();
        if (menu && source && source.ContextFlyout() == menu &&
            CurrentDuplicateTicket(id, source) == expected && duplicate_tab_) {
          duplicate_tab_(id, expected, PinnedDuplicateTabAction::kDuplicate);
        }
      });
    });
    menu.Items().Append(item);
  }

  uint64_t CurrentPinCloseTicket(const std::string& id,
                                 const Button& button) const {
    if (!CurrentDuplicateTicket(id, button))
      return 0;
    const auto row = std::ranges::find(last_, id, &Row::id);
    return row == last_.end() ? 0 : row->pin_close_ticket;
  }

  void AddPinnedPinCloseItem(const MenuFlyout& menu,
                             const Row& row,
                             const Button& button) {
    MenuFlyoutItem item;
    item.Text(PinCloseTitle(row.remove_pin));
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto chosen = std::make_shared<bool>(false);
    const auto expected = row.pin_close_ticket;
    const auto id = row.id;
    menu.Opening([this, lifetime, id, anchor, chosen, expected,
                  control = make_weak(item)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      *chosen = false;
      if (const auto action = control.get())
        action.IsEnabled(expected &&
                         CurrentPinCloseTicket(id, anchor.get()) == expected);
    });
    item.Click([chosen](auto&&, auto&&) { *chosen = true; });
    menu.Closed(
        [this, lifetime, id, anchor, flyout, chosen, expected](auto&&, auto&&) {
          if (lifetime.expired() || !std::exchange(*chosen, false))
            return;
          viewport_.DispatcherQueue().TryEnqueue(
              [this, lifetime, id, anchor, flyout, expected] {
                if (lifetime.expired())
                  return;
                const auto source = anchor.get();
                const auto menu = flyout.get();
                if (menu && source && source.ContextFlyout() == menu &&
                    CurrentPinCloseTicket(id, source) == expected)
                  DispatchPinnedAction(PinnedSidebarAction::kClose, id, expected);
              });
        });
    menu.Items().Append(item);
  }

  const Row* CurrentPinnedPlacementRow(const std::string& id,
                                       const Button& button) const {
    if (!pinned() || !button || !button.IsEnabled() ||
        button.Visibility() != Visibility::Visible || inline_rename_ || drag_)
      return nullptr;
    const auto row = std::ranges::find(last_, id, &Row::id);
    return row != last_.end() && row->ticket &&
                   (IsPinnedPinRow(*row) ||
                    row->kind == SidebarRowKind::kEssential) &&
                   controls_[row - last_.begin()].button == button
               ? &*row
               : nullptr;
  }

  void AddPinnedPlacementItems(const MenuFlyout& menu,
                               const Row& row,
                               const Button& button) {
    struct Choice {
      PinnedTabPlacement placement;
      std::string folder;
      weak_ref<MenuFlyoutItem> control;
      uint64_t ticket = 0, source_ticket = 0;
    };
    const auto choices = std::make_shared<std::vector<Choice>>();
    const auto chosen = std::make_shared<std::optional<size_t>>();
    const auto add = [choices, chosen](const wchar_t* title,
                                       PinnedTabPlacement placement,
                                       std::string folder, const auto& items) {
      MenuFlyoutItem item;
      item.Text(title);
      const auto index = choices->size();
      choices->push_back({placement, std::move(folder), make_weak(item)});
      item.Click([chosen, index](auto&&, auto&&) { *chosen = index; });
      items.Append(item);
    };
    if (row.kind == SidebarRowKind::kRegular ||
        row.kind == SidebarRowKind::kEssential ||
        row.kind == SidebarRowKind::kFolderTab)
      add(row.kind == SidebarRowKind::kRegular     ? L"Pin"
          : row.kind == SidebarRowKind::kEssential ? L"Move to Pins"
                                                   : L"Top Level",
          PinnedTabPlacement::kPins, {}, menu.Items());
    if (row.kind != SidebarRowKind::kEssential)
      add(L"Add to Essentials", PinnedTabPlacement::kEssentials, {},
          menu.Items());
    const auto fixed_choices = choices->size();
    MenuFlyoutSubItem folders;
    folders.Text(L"Move to Folder");
    folders.Visibility(Visibility::Collapsed);
    menu.Items().Append(folders);
    MenuFlyoutSubItem group;
    group.Text(L"New Folder With");
    group.Visibility(Visibility::Collapsed);
    menu.Items().Append(group);
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto anchor = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto id = row.id;
    menu.Opening([this, lifetime, anchor, flyout, id, choices, chosen,
                  fixed_choices, add, group = make_weak(group),
                  folders = make_weak(folders)](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      chosen->reset();
      choices->resize(fixed_choices);
      const auto submenu = folders.get();
      const auto pins = group.get();
      if (!submenu || !pins)
        return;
      submenu.Items().Clear();
      pins.Items().Clear();
      const auto source = anchor.get();
      const auto current_menu = flyout.get();
      const auto* current = CurrentPinnedPlacementRow(id, source);
      const auto query = query_pinned_placement_;
      const auto destinations =
          current && current_menu && source.ContextFlyout() == current_menu &&
                  query
              ? query(id, current->ticket)
              : std::nullopt;
      if (lifetime.expired())
        return;
      if (destinations && CurrentPinnedPlacementRow(id, source) &&
          source.ContextFlyout() == current_menu) {
        for (const auto& [folder, name] : *destinations)
          add(name.c_str(), PinnedTabPlacement::kFolder, folder,
              submenu.Items());
        const auto* fresh = CurrentPinnedPlacementRow(id, source);
        if (fresh && pinned_reorder_ && !private_mode_ &&
            folder_preview_->bound() && Draggable(*fresh) &&
            fresh->kind != SidebarRowKind::kEssential) {
          for (const auto& pin : last_)
            if (pin.kind == SidebarRowKind::kPin && pin.id != id &&
                Draggable(pin))
              add(pin.title.c_str(), PinnedTabPlacement::kGroupWithPin, pin.id,
                  pins.Items());
        }
      }
      bool has_folder = false, has_pin = false, can_pin = false;
      for (auto& choice : *choices) {
        choice.ticket = 0;
        const auto* fresh = CurrentPinnedPlacementRow(id, source);
        const auto prepare = prepare_pinned_placement_;
        if (destinations && fresh && current_menu &&
            source.ContextFlyout() == current_menu && prepare) {
          if (choice.placement == PinnedTabPlacement::kGroupWithPin) {
            // Preparing every pin would stage the workspace repeatedly.
            // Hold both row tickets, then validate the chosen pair once.
            const auto pin = std::ranges::find(last_, choice.folder, &Row::id);
            if ((fresh->kind == SidebarRowKind::kPin || can_pin) &&
                pin != last_.end()) {
              choice.source_ticket = fresh->ticket;
              choice.ticket = pin->ticket;
            }
          } else {
            choice.ticket =
                prepare(id, fresh->ticket, choice.placement, choice.folder);
          }
        }
        if (lifetime.expired())
          return;
        if (const auto item = choice.control.get())
          item.Visibility(choice.ticket ? Visibility::Visible
                                        : Visibility::Collapsed);
        can_pin |=
            choice.ticket && choice.placement == PinnedTabPlacement::kPins;
        has_folder |=
            choice.ticket && choice.placement == PinnedTabPlacement::kFolder;
        has_pin |= choice.ticket &&
                   choice.placement == PinnedTabPlacement::kGroupWithPin;
      }
      pins.Visibility(has_pin ? Visibility::Visible : Visibility::Collapsed);
      submenu.Visibility(has_folder ? Visibility::Visible
                                    : Visibility::Collapsed);
    });
    menu.Closed(
        [this, lifetime, anchor, flyout, id, choices, chosen](auto&&, auto&&) {
          if (lifetime.expired() || !*chosen)
            return;
          const auto index = **chosen;
          chosen->reset();
          if (index >= choices->size() || !(*choices)[index].ticket)
            return;
          const auto choice = (*choices)[index];
          viewport_.DispatcherQueue().TryEnqueue([this, lifetime, anchor,
                                                  flyout, id, choice] {
            if (lifetime.expired())
              return;
            const auto source = anchor.get();
            const auto current_menu = flyout.get();
            if (!current_menu || !CurrentPinnedPlacementRow(id, source) ||
                source.ContextFlyout() != current_menu ||
                !can_commit_pinned_placement_ ||
                !can_commit_pinned_placement_() || lifetime.expired())
              return;
            const auto xaml = source.XamlRoot();
            const bool restore =
                xaml && Input::FocusManager::GetFocusedElement(xaml) == source;
            const auto commit = commit_pinned_placement_;
            if (choice.placement == PinnedTabPlacement::kGroupWithPin) {
              const auto* row = CurrentPinnedPlacementRow(id, source);
              const auto pin =
                  std::ranges::find(last_, choice.folder, &Row::id);
              const auto prepare = prepare_pinned_placement_;
              if (!row || row->ticket != choice.source_ticket ||
                  pin == last_.end() || pin->ticket != choice.ticket ||
                  pin->kind != SidebarRowKind::kPin ||
                  !folder_preview_->bound() || !prepare || !commit ||
                  !pinned_reorder_ || !reorder_.generation ||
                  !reorder_.generation(reorder_.context) || lifetime.expired())
                return;
              const auto ticket = prepare(id, choice.source_ticket,
                                          choice.placement, choice.folder);
              if (ticket && !lifetime.expired() && commit(ticket) &&
                  !lifetime.expired())
                QueueGroupRename(choice.folder, id);
              return;
            }
            if (!commit || !commit(choice.ticket) || lifetime.expired() ||
                !restore || !can_commit_pinned_placement_ ||
                !can_commit_pinned_placement_())
              return;
            auto target = std::ranges::find(last_, id, &Row::id);
            if (target == last_.end() &&
                choice.placement == PinnedTabPlacement::kFolder)
              target = std::ranges::find(last_, choice.folder, &Row::id);
            if (target == last_.end())
              target = std::ranges::find_if(last_, [this](const auto& row) {
                return IsScopeSpace(row);
              });
            if (target != last_.end()) {
              const auto current = controls_[target - last_.begin()].button;
              if (current && current.IsEnabled() &&
                  current.Visibility() == Visibility::Visible)
                current.Focus(FocusState::Programmatic);
            }
          });
        });
  }

  void AddPinnedSplitItems(const MenuFlyout& menu,
                           const std::string& id,
                           const Button& button,
                           bool in_split) {
    const auto lifetime = std::weak_ptr<int>(lifetime_);
    const auto source = make_weak(button);
    const auto flyout = make_weak(menu);
    const auto current = [this, id, source, flyout, lifetime] {
      if (lifetime.expired() || !pinned() || !split_actions_.query)
        return false;
      const auto anchor = source.get();
      const auto menu = flyout.get();
      if (!anchor || !menu || anchor.ContextFlyout() != menu || Renaming(id))
        return false;
      for (size_t index = 0; index < last_.size(); ++index) {
        if (last_[index].id == id && controls_[index].button == anchor)
          return last_[index].ticket != 0;
        for (size_t pane = 0; pane < last_[index].panes.size(); ++pane) {
          if (last_[index].panes[pane].id == id &&
              controls_[index].pane_buttons[pane] == anchor)
            return last_[index].panes[pane].ticket != 0;
        }
      }
      return false;
    };
    const auto ticket = [this, id, current] {
      if (!current())
        return uint64_t{0};
      for (const auto& row : last_) {
        if (row.id == id)
          return row.ticket;
        for (const auto& pane : row.panes) {
          if (pane.id == id)
            return pane.ticket;
        }
      }
      return uint64_t{0};
    };
    SplitBoard::AppendActions(
        menu, id, ticket, in_split, split_actions_, current,
        viewport_.DispatcherQueue(), lifetime, [this, id] {
          for (const auto& row : last_) {
            if (std::ranges::find(row.panes, id, &Pane::id) != row.panes.end())
              return row.panes.size();
          }
          return size_t{0};
        });
  }

  void TrackTabMenu(const MenuFlyout& menu) {
    menu.Opening([this, life = std::weak_ptr<int>(lifetime_),
                  current = make_weak(menu)](auto&&, auto&&) {
      if (!life.expired())
        open_tab_menu_ = current;
    });
  }

  void UpdatePinnedTabMenu(const Row& row,
                           RowControls& control,
                           uint64_t return_ticket) {
    if (manager_menu_) {
      control.button.ContextFlyout(manager_menu_(row.id, control.button));
      return;
    }
    if (private_mode_) {
      if (control.split_menu == static_cast<bool>(split_actions_.query) &&
          control.placement_menu)
        return;
      MenuFlyout menu;
      if (split_actions_.query)
        AddPinnedSplitItems(menu, row.id, control.button, false);
      MenuFlyoutItem close;
      close.Text(L"Close Tab");
      close.Click([this, id = row.id, button = make_weak(control.button)](
                      auto&&, auto&&) {
        if (const auto current = button.get())
          InvokePinnedRow(current, id, PinnedSidebarAction::kClose);
      });
      menu.Items().Append(close);
      control.button.ContextFlyout(menu);
      control.split_menu = static_cast<bool>(split_actions_.query);
      control.placement_menu = true;
      return;
    }
    const bool placement = !tabs_only_ && query_pinned_placement_ &&
                           prepare_pinned_placement_ &&
                           commit_pinned_placement_ && row.ticket;
    const bool pin =
        !tabs_only_ &&
        (IsPinnedPinRow(row) || row.kind == SidebarRowKind::kEssential) &&
        prepare_pinned_pin_ && (row.selected || row.metadata) && row.ticket &&
        !(placement && row.kind == SidebarRowKind::kRegular);
    const bool rename = CanRenameInline(row) && validate_pinned_rename_ &&
                        row.ticket &&
                        (row.metadata || (row.kind == SidebarRowKind::kEssential
                                              ? pinned_rename_text_ != nullptr
                                              : row.selected));
    const bool move = pinned_reorder_ && Draggable(row);
    const bool duplicate = duplicate_tab_ && row.ticket;
    const bool split = split_actions_.query && row.ticket;
    const bool window = row.kind == SidebarRowKind::kRegular && !row.pinned &&
                        row.split_id.empty() && row.ticket &&
                        window_drag_callbacks_.query_detach &&
                        window_drag_callbacks_.detach &&
                        window_drag_callbacks_.cancel_detach;
    if (control.pinned_menu_kind == row.kind && pin == control.pin_menu &&
        rename == control.rename_menu && move == control.move_menu &&
        duplicate == control.duplicate_menu && window == control.window_menu &&
        placement == control.placement_menu && split == control.split_menu &&
        row.pin_close_ticket == control.pin_close_menu_ticket) {
      return;
    }
    control.pinned_menu_kind = row.kind;
    control.pin_menu = pin;
    control.rename_menu = rename;
    control.move_menu = move;
    control.duplicate_menu = duplicate;
    control.window_menu = window;
    control.placement_menu = placement;
    control.split_menu = split;
    control.pin_close_menu_ticket = row.pin_close_ticket;
    if (!pin && !rename && !move && !duplicate && !window && !placement &&
        !split && !return_ticket && !row.pin_close_ticket &&
        !resolve_selection_) {
      control.button.ContextFlyout(nullptr);
      return;
    }
    MenuFlyout menu;
    if (row.kind == SidebarRowKind::kEssential && control.preview)
      control.preview->Menu(menu);
    if (duplicate)
      AddPinnedDuplicateItem(menu, row.id, control.button);
    if (window)
      AddPinnedWindowItem(menu, row.id, control.button);
    if (split)
      AddPinnedSplitItems(menu, row.id, control.button, false);
    TrackTabMenu(menu);
    if (tab_actions_menu_ && !tabs_only_)
      tab_actions_menu_(menu, control.button, row.id, std::nullopt);
    if (pin)
      AddPinnedPinItem(menu, row, control.button);
    if (rename)
      AddPinnedRenameItem(menu, row, control.button);
    if (placement)
      AddPinnedPlacementItems(menu, row, control.button);
    if (move) {
      AddMoveMenu(
          menu, row,
          [this, anchor = make_weak(control.button), flyout = make_weak(menu)] {
            const auto source = anchor.get();
            const auto current = flyout.get();
            return pinned() && pinned_reorder_ && source && current &&
                   source.ContextFlyout() == current;
          });
    }
    if (IsReturnPin(row))
      AddPinnedReturnItem(menu, row.id, control.button);
    if (row.pin_close_ticket)
      AddPinnedPinCloseItem(menu, row, control.button);
    if (resolve_selection_)
      AppendSelectionToggle(menu, row.id, false);
    menu.Opening([this, lifetime = std::weak_ptr<int>(lifetime_),
                  owner = pinned_owner_, id = row.id,
                  anchor = make_weak(control.button),
                  flyout = make_weak(menu)](auto&&, auto&&) {
      if (lifetime.expired() || !active_ || name_dialog_ || !owner ||
          pinned_owner_ != owner || !IsWindow(owner) ||
          GetForegroundWindow() != owner || !IsWindowVisible(owner) ||
          !IsWindowEnabled(owner) || GetAncestor(owner, GA_ROOT) != owner ||
          GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId())
        return;
      const auto source = anchor.get();
      const auto current_menu = flyout.get();
      const auto xaml = viewport_.XamlRoot();
      if (!source || !current_menu || !xaml || !xaml.IsHostVisible() ||
          viewport_.Visibility() != Visibility::Visible ||
          source.XamlRoot() != xaml || source.ContextFlyout() != current_menu ||
          !CurrentPinnedPlacementRow(id, source))
        return;
      source.Focus(FocusState::Programmatic);
    });
    control.button.ContextFlyout(menu);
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
    if (token && token == PinnedReturnToken(id) &&
        PinnedReturnInputAvailable() && request_pinned_return_ &&
        can_invoke_pinned_return_()) {
      request_pinned_return_(pinned_return_context_, id.c_str(), token);
    }
  }

  std::function<std::optional<std::vector<
      std::pair<std::string, std::wstring>>>(const std::string&, uint64_t)>
      query_pinned_placement_;
  std::function<uint64_t(const std::string&,
                         uint64_t,
                         PinnedTabPlacement,
                         const std::string&)>
      prepare_pinned_placement_;
  std::function<bool(uint64_t)> commit_pinned_placement_;
  std::function<bool()> can_commit_pinned_placement_;
  std::function<uint64_t(const std::string&, uint64_t)> prepare_pinned_pin_;
  std::function<bool(uint64_t)> commit_pinned_pin_;
  std::function<bool()> can_commit_pinned_pin_;
  std::vector<std::pair<std::string, uint64_t>> pinned_returns_,
      pinned_targets_;
  std::function<bool()> can_clear_;
  Button clear_{nullptr};
  Border clear_line_{nullptr};
  ScaleTransform clear_line_scale_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard clear_motion_{nullptr};
  bool sidebar_hovered_ = false;
  uint64_t clear_ticket_ = 0;
  DuplicateTab duplicate_tab_;
  void* pinned_return_context_ = nullptr;
  RequestPinnedReturn request_pinned_return_ = nullptr;
  std::function<bool()> can_invoke_pinned_return_;
  InlineTabRenameCallbacks inline_rename_callbacks_{};
  std::function<bool()> can_inline_rename_;
  ValidatePinnedInlineTabRename validate_pinned_rename_ = nullptr;
  PinnedInlineRenameText pinned_rename_text_ = nullptr;
  std::function<bool()> can_prepare_pinned_rename_;
  std::optional<InlineRename> inline_rename_;
  bool pinned_reorder_ = false;
  bool reorder_events_installed_ = false;
  OrdinaryTabReorderCallbacks reorder_{};
  std::function<bool()> can_reorder_;
  std::function<Windows::UI::Color()> drag_surface_;
  std::optional<Drag> drag_;
  struct CommittedPreview {
    std::string id, space;
    uint64_t ticket, serial;
    HWND owner;
    weak_ref<FrameworkElement> root;
    bool bound = false;
    SidebarRowKind kind = SidebarRowKind::kEssential;
    weak_ref<Panel> container;
  };
  std::optional<CommittedPreview> committed_preview_;
  std::vector<DragShift> returning_;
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
  bool legacy_edit_space_ = false;
  SpaceSettings space_settings_menu_;
  std::shared_ptr<int> space_settings_binding_ = std::make_shared<int>(0);
  std::shared_ptr<SpaceSettingsScope> space_settings_scope_;
  std::function<bool(const std::string&)> can_edit_pinned_space_;
  std::string manager_space_;
  weak_ref<ScrollViewer> manager_clip_;
  ManagerMenu manager_menu_;
  weak_ref<MenuFlyout> open_tab_menu_;
  TabActionsMenu tab_actions_menu_;
  std::function<bool(std::string_view)> manager_blocked_;
  std::function<bool(const std::string&, uint64_t, const wchar_t*)> manager_rename_;
  std::function<void(PinnedSidebarAction, std::string_view, uint64_t)> manager_action_;
  HWND pinned_owner_ = nullptr;
  Border scroll_above_, scroll_below_, reveal_surface_;
  Button reveal_{nullptr};
  int reveal_direction_ = 0;
  std::wstring reveal_title_;
  weak_ref<Button> reveal_button_;
  SidebarScroll scroll_positions_;
  std::string scroll_space_;
  bool scroll_presented_ = true;
  bool scroll_pending_ = false;
  bool scroll_restored_ = false;
  std::optional<double> scroll_destination_, retired_scroll_offset_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer scroll_deadline_{nullptr};
  bool scroll_refresh_queued_ = false;
  std::optional<RevealScroll> reveal_scroll_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer reveal_timer_{nullptr};
  Microsoft::UI::Dispatching::DispatcherQueueTimer drag_scroll_{nullptr};
  Windows::Foundation::Point drag_scroll_point_{};
  ScrollViewer scroll_;
  Grid viewport_;
  Canvas drag_overlay_;
  std::optional<uint32_t> drag_overlay_index_;
  DragOverlay present_drag_overlay_;
  std::function<void()> hide_drag_overlay_;
  Media::RectangleGeometry drag_clip_;
  Border insertion_, preview_;
  Microsoft::UI::Xaml::Shapes::Rectangle essential_slot_;
  std::optional<DragFace> ghost_face_;
  FrameworkElement empty_essentials_{nullptr},
      lifted_empty_essentials_{nullptr};
  Microsoft::UI::Xaml::Media::Animation::Storyboard ghost_size_motion_{nullptr};
  double ghost_target_width_ = 0, ghost_target_height_ = 0;
  StackPanel list_content_, rows_, space_list_;
  Grid content_, list_viewport_, essentials_, footer_, heading_row_;
  GroupItem essentials_group_;
  ControlTemplate group_template_{nullptr};
  FrameworkElement pins_end_{nullptr}, pins_end_slot_{nullptr};
  Canvas pins_end_layer_;
  Media::RectangleGeometry pins_end_clip_;
  Button space_settings_{nullptr};
  Button create_{nullptr}, downloads_{nullptr};
  SplitActions split_actions_;
  SplitDropActions split_drop_;
  HWND window_drag_owner_ = nullptr;
  TabWindowDragCallbacks window_drag_callbacks_{};
  TabWindowDragDecision window_drag_decision_{};
  std::function<std::optional<POINT>(const UIElement&,
                                     Windows::Foundation::Point)>
      window_drag_screen_;
  std::optional<WindowPreview> window_preview_;
  std::function<void()> cancel_window_menu_;
  Border split_join_;
  std::optional<SplitJoinPreview> split_join_preview_;
  MenuFlyoutItem split_command_;
  std::string pending_split_tab_;
  TextBlock status_;
  Button heading_ = style_.MakeButton(L"Space");
  Button pinned_heading_{nullptr};
  std::shared_ptr<SpaceHeadingVisual> space_heading_visual_;
  std::string pinned_heading_id_, displayed_heading_space_;
  Border outgoing_space_;
  std::string snapshot_space_;
  std::function<void(double, bool)> preview_drawer_;
  TranslateTransform space_offset_, outgoing_offset_;
  Media::RectangleGeometry space_clip_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard space_motion_{nullptr};
  event_token space_motion_completed_{};
  uint64_t space_motion_generation_ = 0;
  std::optional<bool> space_motion_hit_test_;
  Windows::UI::ViewManagement::UISettings motion_settings_;
  Windows::UI::ViewManagement::UISettings::AnimationsEnabledChanged_revoker
      animations_changed_;
  std::vector<std::string> space_order_, collapsed_pins_;
  std::function<void(const std::string&)> swipe_theme_;
  SpaceSwipeAxis swipe_axis_;
  std::optional<SpaceSwipe> swipe_;
  int momentum_direction_ = 0;
  SpaceSwipe::Clock::time_point momentum_until_{};
  bool restore_row_motion_ = false;
  bool commit_swipe_ = false;
  Microsoft::UI::Dispatching::DispatcherQueueTimer swipe_timer_{nullptr};
  std::vector<Row> last_;
  std::vector<RowControls> controls_;
  SidebarIcons icons_;
  std::unique_ptr<FolderPreview> folder_preview_;
  Windows::UI::Color folder_surface_ = motion_settings_.GetColorValue(
      Windows::UI::ViewManagement::UIColorType::Background);
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  ContentDialog name_dialog_{nullptr};
  mutable unsigned publish_trace_remaining_ = 64;
  bool active_ = false;
  bool left_ = true;
};

}  // namespace aven::winui

#endif
