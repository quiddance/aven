#ifndef AVEN_WINDOWS_WINUI_AVEN_VIEW_H_
#define AVEN_WINDOWS_WINUI_AVEN_VIEW_H_

#include <algorithm>
#include <chrono>
#include <cstring>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.System.h>

#include "AvenPrompt.h"
#include "../../desktop/prototype/aven_store.h"
#include "../chromium/pinned_create_new_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "../chromium/selected_close_bridge.h"
#include "AddressBar.h"
#include "BrowserBackground.h"
#include "IconPicker.h"
#include "CommandBar.h"
#include "CommandScrim.h"
#include "DeveloperCapture.h"
#include "DeviceCaptureList.h"
#include "SidebarPlayback.h"
#include "UpdateReadyBadge.h"
#include "AppRelease.h"
#include "DownloadViews.h"
#include "LibraryView.h"
#include "PageActions.h"
#include "PageFindBar.h"
#include "PdfToolbar.h"
#include "QuickView.h"
#include "RecentTabs.h"
#include "SidebarMotion.h"
#include "SidebarSpaces.h"
#include "SpaceEditor.h"
#include "ShortcutUi.h"
#include "SpacePicker.h"
#include "SplitBoard.h"
#include "SplitResizeControls.h"
#include "TabSidebar.h"
#include "TitleBar.h"
#include "Toast.h"
#include "WebsiteFullscreen.h"

#include "../chromium/space_editor_bridge.h"

namespace aven::winui {

class AvenView {
 public:
  void BindIntegrations(integrations::Query query) {
    library_.BindIntegrations(query);
    spaces_.BindIntegrations(std::move(query));
  }

  AvenView(const UiCallbacks& callbacks,
           HWND native,
           bool pinned_sidebar_pointer,
           bool pinned_primary_footer,
           bool pinned_regular_child_footer)
      : callbacks_(callbacks),
        native_(native),
        pinned_sidebar_pointer_(pinned_sidebar_pointer),
        pinned_create_page_shield_(
            native,
            this,
            [](void* context) {
              static_cast<AvenView*>(context)->ClosePinnedCreateMenu(true);
            }),
        capture_shield_(
            native,
            this,
            [](void* context) {
              if (auto current =
                      static_cast<AvenView*>(context)->developer_capture_)
                current->Dismiss();
            },
            0.01,
            [](void* context, bool released) {
              if (auto current =
                      static_cast<AvenView*>(context)->developer_capture_)
                current->FinishOutsideInput(released);
            }),
        address_(background_.style()),
        title_bar_(background_.style()),
        toast_(background_.style()),
        page_actions_(background_.style(), native),
        split_board_(background_.style()),
        split_resize_(background_.style()),
        tabs_(background_.style(),
              [this](Action action, size_t index) { Perform(action, index); }),
        downloads_(
            background_.style(),
            native,
            [this](DownloadAction action, uint64_t id) {
              if (callbacks_.download_action &&
                  (!regular_child_ || CanActOnPinnedRegularChildDownloads())) {
                callbacks_.download_action(callbacks_.context, action, id);
              }
            }),
        spaces_(
            background_.style(),
            [this](auto command, auto id, auto value) {
              if (!callbacks_.workspace_action)
                return;
              if (command == WorkspaceCommand::kSelectSpace)
                downloads_.Close();
              if (command == WorkspaceCommand::kAddTabToSplit && !*id &&
                  (!CanShowRecentTabs() || recent_tabs_.open())) {
                return;
              }
              callbacks_.workspace_action(callbacks_.context, command, id,
                                          value);
            },
            [this] { Perform(Action::kNewTab); },
            [this] {
              if (!CanShowRecentTabs() || recent_tabs_.open())
                return false;
              command_bar_.FinishClosingForMenu();
              return true;
            },
            [this](bool presented) {
              if (presented) {
                spaces_.CancelDrag();
                downloads_.Close();
              }
              naming_presented_ = presented;
              LayoutPage();
            },
            callbacks.edit_space_style
                ? SidebarSpaces::OpenSpaceEditor(
                      [this](const Button& anchor) { OpenSpaceEditor(anchor); })
                : SidebarSpaces::OpenSpaceEditor(),
            callbacks.workspace_action != nullptr,
            callbacks.download_action &&
                    ((!pinned_primary_footer && !pinned_regular_child_footer) ||
                     callbacks.workspace_action)
                ? downloads_.Control()
                : nullptr),
        space_editor_(
            background_.style(),
            native,
            [this](const SpaceStyleDisplay& style) {
              return callbacks_.edit_space_style(callbacks_.context, style);
            },
            [this](const SpaceStyleDisplay& style) {
              if (background_.SetSpaceStyle(style))
                ApplyTheme();
            },
            [this](bool presented, bool covers_page) {
              editing_presented_ = presented;
              editing_covers_page_ = covers_page;
              SpaceEditorLayoutChanged();
            }),
        quick_view_(background_.style(), native),
        recent_tabs_(background_.style(), native),
        library_(background_.style()),
        command_bar_(
            callbacks_,
            background_.style(),
            [this](bool presented, bool restore_focus) {
              CommandBarVisibilityChanged(presented, restore_focus);
            },
            native),
        find_bar_(
            background_.style(),
            [this](const wchar_t* text, bool forward, bool next) {
              callbacks_.find(callbacks_.context, text, forward, next);
            },
            [this] { callbacks_.dismiss_find(callbacks_.context); }) {
    root_.KeyboardAcceleratorPlacementMode(
        Input::KeyboardAcceleratorPlacementMode::Hidden);
    spaces_.BindClearAvailability(
        [this] { return CanInvokePinnedReturn(native_); });
    spaces_.BindTabActionsMenu(
        [this](const MenuFlyout& menu, const Button& anchor,
               const std::string& id, std::optional<size_t> pane) {
          library_.AppendTabActions(menu, anchor, id, pane, [this] {
            return CanInvokeSidebarTabAction();
          });
        });
    using namespace Microsoft::UI::Xaml::Input;
    using Windows::System::VirtualKey;
    using Windows::System::VirtualKeyModifiers;
    const auto& style = background_.style();

    empty_.Spacing(16);
    empty_.HorizontalAlignment(HorizontalAlignment::Center);
    if ((pinned_primary_footer || pinned_regular_child_footer) &&
        callbacks_.command_results && callbacks_.command_submit) {
      BuildEmptySearch(style);
    } else {
      // The disconnected preview has no profile-aware ranked session.
      empty_.VerticalAlignment(VerticalAlignment::Center);
      auto globe = Glyph(L"\uE774", 30);
      globe.Foreground(style.secondary());
      globe.Opacity(0.65);
      empty_.Children().Append(globe);
      TextBlock headline;
      headline.Text(L"A little room to explore.");
      headline.FontSize(17);
      headline.FontWeight(Windows::UI::Text::FontWeight{500});
      headline.Foreground(style.primary());
      empty_.Children().Append(headline);
      empty_search_ = style.MakeButton(L"Search or enter a URL (Ctrl+T)");
      empty_search_.Content(box_value(L"Search or enter a URL (Ctrl+T)"));
      empty_search_.Height(36);
      empty_search_.Foreground(style.secondary());
      empty_search_.HorizontalAlignment(HorizontalAlignment::Center);
      empty_search_.Click([this](auto&&, auto&&) { Perform(Action::kNewTab); });
    }
    empty_.Children().Append(empty_search_);
    browsing_.Children().Append(split_board_.Root());
    browsing_.Children().Append(empty_);
    release_.Bind(style, [this] {
      UpdateReleaseNavigation();
      LayoutPage();
    });
    browsing_.Children().Append(release_.Reader());
    pdf_host_.VerticalAlignment(VerticalAlignment::Top);
    pdf_host_.Height(kPdfHeight);
    pdf_host_.Visibility(Visibility::Collapsed);
    browsing_.Children().Append(pdf_host_);

    sidebar_.HorizontalAlignment(HorizontalAlignment::Left);
    sidebar_.Background(style.clear());
    Name(sidebar_, L"Sidebar");
    sidebar_.PointerEntered(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](auto&&,
                                                                    auto&&) {
          if (!life.expired())
            spaces_.SetControlsHovered(true);
        });
    sidebar_.PointerExited(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](auto&&,
                                                                    auto&&) {
          if (!life.expired())
            spaces_.SetControlsHovered(false);
        });
    sidebar_.Padding({appearance::kSidebarDividerWidth / 2.0, 0,
                      appearance::kSidebarDividerWidth / 2.0, 0});
    for (int index = 0; index < 7; ++index) {
      RowDefinition row;
      row.Height(index == 1 ? GridLength{1, GridUnitType::Star}
                            : GridLength{0, GridUnitType::Auto});
      sidebar_.RowDefinitions().Append(row);
    }
    sidebar_toggle_ = style.MakeButton(L"Hide Sidebar", true);
    sidebar_toggle_.HorizontalAlignment(HorizontalAlignment::Left);
    sidebar_toggle_.VerticalAlignment(VerticalAlignment::Center);
    auto sidebar_icon = Glyph(L"\uE89F", 15);
    sidebar_icon.RenderTransformOrigin({0.5f, 0.5f});
    sidebar_icon.RenderTransform(sidebar_icon_scale_);
    sidebar_toggle_.Content(sidebar_icon);
    sidebar_toggle_.Click([this](auto&&, auto&&) { ToggleSidebar(); });
    MenuFlyout position;
    position.Opening([this](auto&&, auto&&) { pending_pinned_dock_.reset(); });
    position.Closed([this](auto&&, auto&&) {
      const auto side = std::exchange(pending_pinned_dock_, std::nullopt);
      if (side && pinned_sidebar_save_ &&
          RequestPinnedSidebarPreference(
              PinnedSidebarPreference::kRight,
              *side == desktop::SidebarPosition::kRight)) {
        MoveSidebar(*side);
      }
    });
    auto add_side = [&](const wchar_t* label, desktop::SidebarPosition side) {
      MenuFlyoutItem item;
      item.Text(label);
      item.Click([this, side](auto&&, auto&&) {
        if (restoring_pinned_sidebar_ ||
            (pinned_space_editor_ && editing_presented_)) {
          return;
        }
        if (callbacks_.workspace_action) {
          callbacks_.workspace_action(
              callbacks_.context, WorkspaceCommand::kSetSidebarPosition, "",
              side == desktop::SidebarPosition::kLeft ? L"left" : L"right");
          return;
        }
        if (pinned_sidebar_save_) {
          if (store_.sidebar_position() != side)
            pending_pinned_dock_ = side;
          return;
        }
        MoveSidebar(side);
      });
      position.Items().Append(item);
    };
    add_side(L"Move Sidebar Left", desktop::SidebarPosition::kLeft);
    add_side(L"Move Sidebar Right", desktop::SidebarPosition::kRight);
    sidebar_toggle_.ContextFlyout(position);
    back_ = NavigationButton(L"Back", L"\uE72B", Action::kBack);
    forward_ = NavigationButton(L"Forward", L"\uE72A", Action::kForward);
    reload_ = NavigationButton(L"Reload", L"\uE72C", Action::kReload);
    address_.Control().Click(
        [this](auto&&, auto&&) { Perform(Action::kLocation); });
    title_bar_.SetControls({sidebar_toggle_, back_, forward_, reload_},
                           address_);
    title_bar_.new_tab = [this] { Perform(Action::kNewTab); };
    title_bar_.close_window = [this] { Perform(Action::kCloseWindow); };

    add_ = style.MakeButton(L"New Tab");
    add_.Height(36);
    add_.Foreground(style.secondary());
    add_.HorizontalAlignment(HorizontalAlignment::Stretch);
    add_.HorizontalContentAlignment(HorizontalAlignment::Left);
    add_.Margin({8, 8, 8, 3});
    StackPanel new_label;
    new_label.Orientation(Orientation::Horizontal);
    new_label.Spacing(10);
    new_label.Children().Append(Glyph(L"\uE710", 15));
    TextBlock new_text;
    new_text.Text(L"New Tab");
    new_label.Children().Append(new_text);
    add_.Content(new_label);
    add_.Click([this](auto&&, auto&&) { Perform(Action::kNewTab); });
    Grid::SetRow(add_, 0);
    sidebar_.Children().Append(add_);

    const auto tab_root = tabs_.Root();
    tab_root.Margin({8, 0, 8, 0});
    Grid::SetRow(tab_root, 1);
    sidebar_.Children().Append(tab_root);
    const auto workspace_tabs = spaces_.Root();
    Grid::SetRow(workspace_tabs, 1);
    sidebar_.Children().Append(workspace_tabs);

    footer_.MinHeight(appearance::kSidebarFooterReservedHeight);
    if (callbacks_.workspace_action) {
      footer_.Child(spaces_.Footer());
    } else if (pinned_primary_footer) {
      BuildPinnedFooter(false);
    } else {
      footer_.Child(space_picker_.Control());
    }
    Grid::SetRow(captures_.Root(), 2);
    sidebar_.Children().Append(captures_.Root());
    Grid::SetRow(playback_.Root(), 3);
    sidebar_.Children().Append(playback_.Root());
    Grid::SetRow(update_ready_.Root(), 4);
    sidebar_.Children().Append(update_ready_.Root());
    Grid::SetRow(release_.Row(), 5);
    sidebar_.Children().Append(release_.Row());
    Grid::SetRow(footer_, 6);
    sidebar_.Children().Append(footer_);
    downloads_.MountHover(sidebar_, footer_);
    sidebar_host_.Content(sidebar_);
    sidebar_host_.IsTabStop(false);
    sidebar_host_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    sidebar_host_.VerticalContentAlignment(VerticalAlignment::Stretch);
    browsing_.Children().Append(sidebar_host_);

    divider_.Width(appearance::kSidebarDividerWidth);
    divider_.Background(style.clear());
    Name(divider_, L"Sidebar resize divider");
    divider_.IsTabStop(true);
    divider_.UseSystemFocusVisuals(true);
    Automation::AutomationProperties::SetHelpText(
        divider_, L"Drag or use the left and right arrow keys to resize.");
    divider_.PreviewKeyDown(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
            auto&&, const Input::KeyRoutedEventArgs& args) {
          using Key = Windows::System::VirtualKey;
          const auto key = args.Key();
          if (life.expired() || (key != Key::Left && key != Key::Right) ||
              ((GetKeyState(VK_MENU) | GetKeyState(VK_CONTROL) |
                GetKeyState(VK_SHIFT) | GetKeyState(VK_LWIN) |
                GetKeyState(VK_RWIN)) &
               0x8000) ||
              !store_.sidebar_visible() || sidebar_motion_ || resizing_ ||
              !native_ || GetForegroundWindow() != native_ ||
              !IsWindowEnabled(native_) || !BrowsingFocusAvailable(true))
            return;
          args.Handled(true);
          const bool grow = (key == Key::Right) == LeftSidebar();
          store_.SetSidebarWidth(store_.sidebar_width() + (grow ? 20 : -20));
          Resize(width_, height_, caption_inset_);
        });
    browsing_.Children().Append(divider_);

    background_.Attach(root_);
    root_.Children().Append(browsing_);
    root_.Children().Append(library_.tabs.root());
    root_.Children().Append(title_bar_.Root());
    reopen_status_.Foreground(style.secondary());
    reopen_status_.FontSize(12);
    reopen_status_.TextTrimming(TextTrimming::CharacterEllipsis);
    reopen_status_.VerticalAlignment(VerticalAlignment::Top);
    reopen_status_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        reopen_status_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(reopen_status_);
    root_.Children().Append(library_.LockedSpaceRoot());
    root_.Children().Append(library_.Root());
    library_.BindBrowsing({browsing_});
    drawer_preview_.Visibility(Visibility::Collapsed);
    drawer_preview_.IsHitTestVisible(false);
    drawer_preview_.HorizontalAlignment(HorizontalAlignment::Left);
    Automation::AutomationProperties::SetAccessibilityView(
        drawer_preview_, Automation::Peers::AccessibilityView::Raw);
    root_.Children().Append(drawer_preview_);
    root_.Children().Append(command_bar_.Root());
    root_.Children().Append(space_editor_.Root());
    // A constrained popup falls back to an inline editor. The Library
    // itself can be collapsed when the sidebar invoked it.
    root_.Children().Append(library_.SpaceEditorHost());
    root_.Children().Append(toast_.Root());
    if (auto recent_root = recent_tabs_.Root())
      root_.Children().Append(recent_root);

    const auto recent_key = [this](VirtualKey key,
                                   VirtualKeyModifiers modifiers,
                                   RecentTabsAction action) {
      KeyboardAccelerator shortcut;
      shortcut.Key(key);
      shortcut.Modifiers(modifiers);
      shortcut.Invoked(
          [this, action](auto&&,
                         const KeyboardAcceleratorInvokedEventArgs& args) {
            if (recent_action_ && CanShowRecentTabs()) {
              args.Handled(true);
              recent_action_(recent_context_, action, "");
            }
          });
      shortcut.IsEnabled(!browser_shortcut_routing_);
      root_.KeyboardAccelerators().Append(shortcut);
    };
    const auto ctrl = VirtualKeyModifiers::Control;
    recent_key(VirtualKey::Tab, ctrl, RecentTabsAction::kForward);
    recent_key(VirtualKey::Tab, ctrl | VirtualKeyModifiers::Shift,
               RecentTabsAction::kBackward);
    recent_key(static_cast<VirtualKey>(VK_OEM_3), ctrl,
               RecentTabsAction::kBackward);

    Shortcut(VirtualKey::T, VirtualKeyModifiers::Control, Action::kNewTab);
    Shortcut(VirtualKey::L, VirtualKeyModifiers::Control, Action::kLocation);
    Shortcut(VirtualKey::W, VirtualKeyModifiers::Control, Action::kClose);
    Shortcut(VirtualKey::R, VirtualKeyModifiers::Control, Action::kReload,
             kRegularExplicitReloadArgument);
    Automation::AutomationProperties::SetAcceleratorKey(back_, L"Alt+Left");
    Automation::AutomationProperties::SetAcceleratorKey(forward_, L"Alt+Right");
    spaces_.BindSwipeTheme(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
            const std::string& target) {
          if (life.expired())
            return;
          const auto* theme =
              target.empty() ? nullptr : library_.SwipeTheme(target);
          if (background_.PreviewSwipeTheme(theme))
            ApplyTheme();
        },
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
            double progress, bool settle) {
          if (!life.expired())
            PreviewDrawer(progress, settle);
        });
    spaces_.Root().AddHandler(
        UIElement::PointerWheelChangedEvent(),
        box_value(Input::PointerEventHandler(
            [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
                auto&&, const Input::PointerRoutedEventArgs& args) {
              if (life.expired())
                return;
              const auto point = args.GetCurrentPoint(spaces_.Root());
              const auto properties = point.Properties();
              if (args.KeyModifiers() !=
                      Windows::System::VirtualKeyModifiers::None ||
                  !CanSwipeSpace() || !InsideSpace(point.Position())) {
                spaces_.RejectSwipeInput();
                return;
              }
              const bool across = properties.IsHorizontalMouseWheel();
              if (across && properties.MouseWheelDelta() > 0 &&
                  SpaceSwipe::Clock::now() < library_momentum_) {
                library_momentum_ = SpaceSwipe::Clock::now() + SpaceSwipe::idle;
                args.Handled(true);
                return;
              }
              if (!spaces_.AcceptSwipeInput(across,
                                            properties.MouseWheelDelta())) {
                if (!across && spaces_.Swiping())
                  args.Handled(true);
                return;
              }
              if (drawer_motion_)
                PreviewDrawer(0);
              if (spaces_.SwipeSpace(
                      properties.MouseWheelDelta(),
                      downloads_.CanSwipeToLibrary(),
                      [this](const std::string& id) {
                        return library_.CanPreview(id);
                      },
                      [this](const std::string& id) {
                        return library_.PreviewSpace(id, spaces_);
                      },
                      [this, life](std::string source, std::string target,
                                   double progress) {
                        if (life.expired())
                          return;
                        if (!CanSwipeSpace()) {
                          spaces_.CancelSpaceSwipe();
                          return;
                        }
                        if (!target.empty()) {
                          if (library_.CanPreview(target))
                            space_picker_.ChooseAdjacent(source, target);
                          else
                            spaces_.CancelSpaceSwipe();
                        } else if (downloads_.CanSwipeToLibrary()) {
                          drawer_progress_ = progress;
                          downloads_.Toggle();
                          if (!life.expired())
                            drawer_progress_ = 0;
                        }
                      }))
                args.Handled(true);
            })),
        true);
    library_.BindSwipeBack(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)] {
          return !life.expired() && pinned_sidebar_pointer_ && native_ &&
                         GetForegroundWindow() == native_ &&
                         IsWindowEnabled(native_) && !GetCapture() &&
                         !application_quit_key_ &&
                         !HasCompetingCommandSurface() &&
                         !command_bar_.presented() && !recent_tabs_.open() &&
                         !ShortcutMenuOpen(root_)
                     ? SidebarWidth()
                     : 0.0;
        },
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)] {
          if (life.expired())
            return;
          library_momentum_ = SpaceSwipe::Clock::now() + SpaceSwipe::idle;
          if (!store_.sidebar_visible()) {
            CancelReveal();
            reveal_.Hold(true);
            store_.SetSidebarRevealed(true);
            POINT point{};
            if (GetCursorPos(&point))
              return_pointer_ = point;
            Resize(width_, height_, caption_inset_);
          }
        },
        [this,
         life = std::weak_ptr<int>(sidebar_motion_lifetime_)](bool preview) {
          if (!life.expired() && !store_.sidebar_visible() &&
              !store_.sidebar_revealed())
            sidebar_.Visibility(preview ? Visibility::Visible
                                        : Visibility::Collapsed);
        });
    drawer_preview_.SizeChanged(
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
            auto&&, const SizeChangedEventArgs& args) {
          if (!life.expired() && drawer_motion_ &&
              args.NewSize().Width != drawer_width_) {
            drawer_width_ = args.NewSize().Width;
            LayoutPage();
          }
        });
    root_.AddHandler(UIElement::PointerPressedEvent(),
                     box_value(Input::PointerEventHandler(
                         [this, life = std::weak_ptr<int>(
                                    sidebar_motion_lifetime_)](auto&&, auto&&) {
                           if (!life.expired())
                             spaces_.CancelSpaceSwipe();
                         })),
                     true);
    root_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      if (FolderEditor())
        return;
      if (args.Key() == VirtualKey::Escape &&
          (downloads_.DismissFocusedHover() ||
           spaces_.DismissEssentialPreview() ||
           update_ready_.DismissFocused())) {
        args.Handled(true);
        return;
      }
      if (spaces_.CancelSpaceSwipe() && args.Key() == VirtualKey::Escape) {
        args.Handled(true);
        return;
      }
      if (browser_shortcut_routing_)
        return;
      const auto key = args.OriginalKey();
      if (key == VirtualKey::Escape && !find_open_ &&
          !spaces_.InlineTabRenameActive() && !spaces_.DragActive() &&
          BrowsingFocusAvailable(true) && DismissSidebarReveal()) {
        args.Handled(true);
        return;
      }
      if ((key != VirtualKey::Left && key != VirtualKey::Right) ||
          args.KeyStatus().WasKeyDown || !(GetKeyState(VK_MENU) & 0x8000) ||
          ((GetKeyState(VK_CONTROL) | GetKeyState(VK_SHIFT) |
            GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) &
           0x8000) ||
          (native_ &&
           (GetForegroundWindow() != native_ || !IsWindowEnabled(native_))) ||
          !CanUsePageHistory()) {
        return;
      }
      const bool back = key == VirtualKey::Left;
      if (!(back ? back_ : forward_).IsEnabled())
        return;
      const auto focus = FocusManager::GetFocusedElement(root_.XamlRoot());
      if (!focus || focus.try_as<TextBox>() || focus.try_as<PasswordBox>() ||
          focus.try_as<RichEditBox>()) {
        return;
      }
      args.Handled(true);
      Perform(back ? Action::kBack : Action::kForward);
    });
    Shortcut(VirtualKey::S, VirtualKeyModifiers::Control,
             Action::kToggleSidebar);
    Shortcut(VirtualKey::F12, VirtualKeyModifiers::None, Action::kDevTools);
    if (callbacks_.find) {
      Shortcut(VirtualKey::F, VirtualKeyModifiers::Control, Action::kFind);
      Shortcut(VirtualKey::G, VirtualKeyModifiers::Control, Action::kFind, 1);
      Shortcut(VirtualKey::G,
               VirtualKeyModifiers::Control | VirtualKeyModifiers::Shift,
               Action::kFind, 2);
    }
    if (callbacks_.workspace_action) {
      const auto control = VirtualKeyModifiers::Control;
      const auto alt = VirtualKeyModifiers::Menu;
      KeyboardAccelerator split;
      split.Key(static_cast<VirtualKey>(VK_OEM_PLUS));
      split.Modifiers(control | VirtualKeyModifiers::Shift);
      split.Invoked(
          [this](auto&&, const KeyboardAcceleratorInvokedEventArgs& args) {
            if (command_bar_.presented() || unload_prompt_presented_ ||
                naming_presented_ || editing_presented_)
              return;
            callbacks_.workspace_action(
                callbacks_.context, WorkspaceCommand::kAddTabToSplit, "", L"");
            args.Handled(true);
          });
      split.IsEnabled(!browser_shortcut_routing_);
      root_.KeyboardAccelerators().Append(split);
      const auto navigation = [this](
                                  VirtualKey key, VirtualKeyModifiers modifiers,
                                  SidebarNavigation shortcut, int ordinal = 0) {
        Shortcut(key, modifiers, Action::kNavigateSidebar,
                 SidebarNavigationArgument(shortcut, ordinal));
      };
      navigation(VirtualKey::Down, control | alt, SidebarNavigation::kNextTab);
      navigation(VirtualKey::Up, control | alt,
                 SidebarNavigation::kPreviousTab);
      for (int number = 1; number <= 9; ++number) {
        const auto key = static_cast<VirtualKey>(
            static_cast<int>(VirtualKey::Number0) + number);
        navigation(key, control,
                   number == 9 ? SidebarNavigation::kLastTab
                               : SidebarNavigation::kNumberedTab,
                   number == 9 ? 0 : number);
      }
    }
    if (callbacks_.workspace_action || pinned_primary_footer) {
      const auto control = VirtualKeyModifiers::Control;
      const auto alt = VirtualKeyModifiers::Menu;
      Shortcut(VirtualKey::Right, control | alt, Action::kNavigateSidebar,
               SidebarNavigationArgument(SidebarNavigation::kNextSpace));
      Shortcut(VirtualKey::Left, control | alt, Action::kNavigateSidebar,
               SidebarNavigationArgument(SidebarNavigation::kPreviousSpace));
      for (int number = 1; number <= 9; ++number) {
        Shortcut(static_cast<VirtualKey>(static_cast<int>(VirtualKey::Number0) +
                                         number),
                 alt, Action::kNavigateSidebar,
                 SidebarNavigationArgument(SidebarNavigation::kNumberedSpace,
                                           number));
      }
    }
    sidebar_.RenderTransform(sidebar_offset_);
    sidebar_.Unloaded([this, life = std::weak_ptr<int>(
                                 sidebar_motion_lifetime_)](auto&&, auto&&) {
      if (!life.expired()) {
        spaces_.SetControlsHovered(false);
        StopSidebarMotion();
      }
    });
    if (Windows::Foundation::Metadata::ApiInformation::IsEventPresent(
            L"Windows.UI.ViewManagement.UISettings",
            L"AnimationsEnabledChanged"))
      sidebar_animations_changed_ =
          sidebar_motion_settings_.AnimationsEnabledChanged(
              auto_revoke,
              [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_),
               queue = sidebar_.DispatcherQueue()](auto&&, auto&&) {
                queue.TryEnqueue([this, life] {
                  if (!life.expired() &&
                      !sidebar_motion_settings_.AnimationsEnabled())
                    space_picker_.SettleMotion();
                  if (!life.expired() &&
                      !sidebar_motion_settings_.AnimationsEnabled()) {
                    update_ready_.SettleMotion();
                    background_.SettleMotion();
                    PreviewDrawer(0);
                    library_.CancelReturn();
                  }
                  if (!life.expired()) {
                    downloads_.MotionChanged();
                    StopSidebarMotion();
                  }
                });
              });
    Update(nullptr, 0, L"Search or Enter URL…", false, false, false, false);
  }

  ~AvenView() {
    if (auto current = std::move(developer_capture_))
      current->Close();
    spaces_.FolderDismiss();
    sidebar_motion_lifetime_.reset();
    sidebar_animations_changed_.revoke();
    StopSidebarMotion(false);
    space_profile_lifetime_.reset();
    split_resize_.Bind(nullptr, {}, {});
    split_board_.ClearControls();
    toast_.Close();
    pinned_create_lifetime_.reset();
    pinned_create_unloaded_.revoke();
    pinned_create_page_shield_.Close();
    ClosePinnedCreateMenu();
  }

  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    if (!key || (application_quit_key_ && application_quit_key_ != key))
      return false;
    const bool editor = space_editor_.SetApplicationQuit(key, pending);
    const bool library = library_.SetApplicationQuit(key, pending);
    const bool command = command_bar_.SetApplicationQuit(key, pending);
    if (!editor || !library || !command) {
      if (pending) {
        space_editor_.SetApplicationQuit(key, false);
        library_.SetApplicationQuit(key, false);
        command_bar_.SetApplicationQuit(key, false);
      }
      return false;
    }
    application_quit_key_ = pending ? key : PreparedCloseKey{};
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    if (pending)
      split_resize_.Hide();
    if (life.expired())
      return false;
    root_.IsHitTestVisible(!pending);
    const auto layout_lifetime = std::weak_ptr<int>(sidebar_motion_lifetime_);
    LayoutPage();
    return !layout_lifetime.expired();
  }
  bool SnapshotApplicationQuit(PreparedCloseKey key,
                               void* context,
                               void (*visit)(void*,
                                             const SpaceStyleDisplay*,
                                             const SpaceStyleDisplay*)) const {
    return application_quit_key_ == key &&
           space_editor_.SnapshotApplicationQuit(key, context, visit) &&
           library_.SnapshotApplicationQuit(key, context, visit);
  }
  void BindApplicationQuit(std::function<void()> request) {
    title_bar_.quit = std::move(request);
  }

  Microsoft::UI::Xaml::XamlRoot ApplicationQuitRoot() const {
    return root_.XamlRoot();
  }

  void SetBrowserShortcutLabels(std::map<std::string, std::wstring> labels) {
    title_bar_.SetShortcutLabels(std::move(labels));
    page_actions_.SetReaderShortcut(title_bar_.ShortcutLabel("reader"));
    find_bar_.SetShortcutHints(title_bar_);
    const auto binding = title_bar_.ShortcutLabel("newTab");
    const auto title = hstring(L"Search or enter a URL") +
                       (binding.empty() ? hstring() : L" (" + binding + L")");
    title_bar_.SetButtonHint(add_, L"New Tab", "newTab");
    spaces_.SetNewTabShortcut(binding);
    if (footer_new_tab_ && !pinned_create_query_)
      title_bar_.SetButtonHint(footer_new_tab_, L"New Tab", "newTab");
    if (empty_label_)
      return;
    title_bar_.SetButtonHint(empty_search_, L"Search or enter a URL", "newTab");
    empty_search_.Content(box_value(title));
    Name(empty_search_, title);
  }
  void RefreshTitleAvailability() {
    title_bar_.SetBlocked(!CanShowRecentTabs() || recent_tabs_.open() ||
                          library_.blocks_page());
  }

  bool CanStartDeveloperCapture() const {
    // Find owns a persistent popup. Do not park a preview over it or
    // let a later close compete with its page layout.
    return !developer_capture_ && !find_open_ && !find_bar_.composing() &&
           PageFocusAvailable(true);
  }

  bool ShowDeveloperCapture(ShortcutRouteKey key, const CaptureDisplay& data) {
    auto current = developer_capture_;
    if (current && !current->Matches(key, data.serial))
      return false;
    if (data.event == CaptureEvent::kClose) {
      const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
      developer_capture_.reset();
      if (current) {
        current->Close();
        if (!life.expired() && !developer_capture_)
          LayoutPage();
      }
      return true;
    }
    if (!data.act || !data.serial || application_quit_key_)
      return false;
    if (!current) {
      if ((data.event != CaptureEvent::kPick &&
           data.event != CaptureEvent::kSelect &&
           data.event != CaptureEvent::kPreview &&
           data.event != CaptureEvent::kFullPagePreview) ||
          !CanShowRecentTabs() || recent_tabs_.open() ||
          library_.blocks_page() || page_actions_.open() || !root_.IsLoaded() ||
          !root_.XamlRoot() || GetForegroundWindow() != native_ ||
          capture_shield_.input_pending())
        return false;
      const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
      if (spaces_.FolderYieldsToClick())
        spaces_.FolderDismiss();
      if (life.expired())
        return false;
      downloads_.Close();
      if (life.expired() || !CanStartDeveloperCapture())
        return false;
      current = developer_capture_ =
          std::make_shared<DeveloperCapture>(key, data, root_, capture_shield_);
      RefreshTitleAvailability();
      if (life.expired() || developer_capture_ != current)
        return false;
    }
    return current->Receive(data);
  }

  void SetDeveloperMode(bool enabled,
                        std::function<void()> toggle,
                        std::function<void()> source) {
    title_bar_.developer_enabled = enabled;
    title_bar_.developer_mode = std::move(toggle);
    title_bar_.view_source = std::move(source);
    spaces_.SetDeveloperMode(enabled);
  }
  void BindBrowserShortcutRouting() {
    browser_shortcut_routing_ = true;
    DisableLegacyBrowserAccelerators(root_);
  }
  const FolderPreview* FolderEditor() const {
    if (const auto editor = spaces_.FolderEditor())
      return editor;
    return library_.FolderEditor();
  }
  bool FocusedSpaceEditorPopup() const {
    const auto root = root_.XamlRoot();
    if (!root)
      return false;
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root)) {
      const auto child = popup.Child();
      if (library_.OwnsSpaceEditorPopup(child) &&
          ShortcutFocusedElement(child.try_as<FrameworkElement>()))
        return true;
    }
    return false;
  }
  bool CanBrowserShortcut(std::string_view command,
                          bool editor_popup = false) const {
    if (command_bar_.presented() &&
        (command == "zoomIn" || command == "zoomOut" || command == "resetZoom"))
      return false;
    if (command == "dismissFeature" &&
        (ShortcutMenuOpen(root_) || library_.SpacesPickerOpen() ||
         space_editor_.PickerOpen() || page_actions_.composing() ||
         spaces_.FolderComposing() || space_editor_.composing()))
      return false;
    if (application_quit_key_)
      return false;
    if (!browser_shortcut_routing_ || !native_ || !root_.IsLoaded() ||
        (!editor_popup && GetForegroundWindow() != native_) ||
        !IsWindowVisible(native_) || !IsWindowEnabled(native_) ||
        GetCapture() || command_bar_.composing() || find_bar_.composing() ||
        library_.composing())
      return false;
    if (developer_capture_)
      return !editor_popup && command == "dismissFeature" &&
             !unload_prompt_presented_ && developer_capture_->CanDismiss();
    // Only Space navigation can leave a focused sidebar draft. Core chooses
    // the destination and the native selectSpace path flushes before switching.
    const bool space_navigation =
        command == "nextSpace" || command == "previousSpace" ||
        (command.size() == 6 && command.starts_with("space") &&
         command.back() >= '1' && command.back() <= '9');
    if (editor_popup || (space_navigation && library_.SidebarEditorPresented()))
      return space_navigation && pinned_space_editor_ &&
             library_.SidebarEditorPresented() &&
             library_.SpaceAutosavePresented() &&
             !library_.SpacesPickerOpen() && !FolderEditor() &&
             !spaces_.InlineTabRenameActive() &&
             !library_.InlineTabRenameActive() && !recent_tabs_.open() &&
             !command_bar_.presented() && !page_actions_.open() &&
             !HasCompetingCommandSurface(false, true) &&
             !ShortcutMenuOpen(root_) && library_.CanInvokeSpacesManager(0) &&
             (!editor_popup || FocusedSpaceEditorPopup());
    // Let WinUI route Escape to the inline field or the dialog. A folder
    // edit is not a competing surface for its own validation callbacks.
    if (const auto editor = FolderEditor())
      return IsShortcutEditing(command) && !HasCompetingCommandSurface() &&
             ShortcutHasTextFocus(editor->EditField());
    if (IsShortcutEditing(command))
      return true;
    // An inline title field owns Escape. Keep text editing available and
    // let WinUI deliver cancellation to the field before browser dismissal.
    if (spaces_.InlineTabRenameActive() || library_.InlineTabRenameActive())
      return false;
    if (command == "dismissFeature" || command == "closeTab")
      return !unload_prompt_presented_ && !naming_presented_;
    if (HasCompetingCommandSurface() || recent_tabs_.open())
      return false;
    if (command == "reader")
      return has_page_ && !ShortcutMenuOpen(root_) &&
             BrowsingSurfaceAvailable(
                 /*allow_tooltips=*/true, /*allow_current_quick_view=*/false,
                 /*allow_current_folder=*/false,
                 /*allow_current_command=*/false,
                 /*allow_current_media_preview=*/false,
                 /*allow_current_page_actions=*/false, /*allow_reader=*/true,
                 /*allow_current_find=*/true);
    if (ShortcutHasTextFocus(root_) &&
        (command == "back" || command == "forward" || command == "nextTab" ||
         command == "previousTab" || space_navigation ||
         command == "renameSpace" || command.starts_with("space") ||
         command.starts_with("tab") || command == "lastTab"))
      return false;
    return true;
  }
  bool DismissFocusedDownloadHover() {
    return downloads_.DismissFocusedHover();
  }
  bool PerformBrowserShortcut(std::string_view command) {
    if (!CanBrowserShortcut(command))
      return false;
    if (IsShortcutEditing(command)) {
      // Dialog fields can live outside the main visual tree.
      if (const auto editor = FolderEditor())
        return PerformShortcutEditing(editor->EditField(), command);
      return PerformShortcutEditing(root_, command);
    }
    if (command == "newTab") {
      Perform(Action::kNewTab);
      return true;
    }
    if (command == "openLocation") {
      Perform(Action::kLocation);
      return true;
    }
    if (!command_bar_.presented() && !developer_capture_ &&
        !quick_view_.presented() && !ShortcutMenuOpen(root_) &&
        library_.DownloadPdfShortcut(command))
      return true;
    if (command == "closeWindow") {
      Perform(Action::kCloseWindow);
      return true;
    }
    if (command == "sidebar") {
      Perform(Action::kToggleSidebar);
      return true;
    }
    if (command == "closeTab") {
      if (library_.DismissSpacesModal() || library_.DismissMediaPreview())
        return true;
      if (CloseSidebarSelection())
        return true;
      if (selected_close_) {
        const auto result =
            selected_close_(command_bar_.presented(), library_.open());
        if (result == SelectedCloseResult::kCommandBar)
          command_bar_.Dismiss();
        else if (result == SelectedCloseResult::kLibrary)
          library_.Dismiss();
      } else if (command_bar_.presented())
        command_bar_.Dismiss();
      else
        Perform(Action::kClose, tabs_.SelectedIndex());
      return true;
    }
    if (command == "dismissFeature") {
      if (auto current = developer_capture_) {
        current->Dismiss();
        return true;
      }
      if (library_.CancelSpacesDrag() || library_.CancelReturn() ||
          spaces_.CancelSpaceSwipe())
        return true;
      if (library_.SpacesModalPresented())
        return library_.DismissSpacesModal();
      if (spaces_.DismissEssentialPreview())
        return true;
      if (quick_view_.presented())
        quick_view_.Close();
      else if (command_bar_.presented())
        command_bar_.Dismiss();
      else if (library_.open())
        library_.Escape();
      else if (space_editor_.presented())
        space_editor_.Close();
      else if (page_actions_.open())
        page_actions_.Escape();
      else if (spaces_.CancelDrag() || spaces_.DismissFolderPreview())
        return true;
      else if (!find_open_ &&
               (page_actions_.DismissReader() ||
                update_ready_.DismissFocused() || spaces_.DeselectTabs() ||
                DismissSidebarReveal()))
        return true;
      else if (callbacks_.dismiss_find)
        callbacks_.dismiss_find(callbacks_.context);
      return true;
    }
    if (command == "reopenTab" && title_bar_.reopen_archive &&
        title_bar_.archive_available && title_bar_.archive_available()) {
      title_bar_.reopen_archive();
      return true;
    }
    if (command == "newWindow" && title_bar_.new_window) {
      title_bar_.new_window();
      return true;
    }
    if (command == "privateWindow" && title_bar_.private_window) {
      title_bar_.private_window();
      return true;
    }
    if (command == "settings" && title_bar_.settings) {
      title_bar_.settings();
      return true;
    }
    if (command == "glance" && title_bar_.glance) {
      title_bar_.glance();
      return true;
    }
    if (command == "newFolder" || command == "newSpace" ||
        command == "newProfile") {
      if (pinned_create_space_.empty() || !pinned_create_query_)
        return false;
      const auto kind = command == "newFolder"  ? PinnedCreateKind::kFolder
                        : command == "newSpace" ? PinnedCreateKind::kSpace
                                                : PinnedCreateKind::kProfile;
      const auto options =
          pinned_create_query_(pinned_create_context_,
                               pinned_create_space_.c_str(), nullptr, nullptr);
      if (!(options & static_cast<uint32_t>(kind)))
        return false;
      OpenPinnedCreateDialog(kind, pinned_create_space_,
                             pinned_create_lifetime_);
      return true;
    }
    if (command == "renameSpace" || command == "spaceTheme" ||
        command == "spaceIcon") {
      const auto entry = command == "spaceTheme"  ? SpaceEditor::Entry::kTheme
                         : command == "spaceIcon" ? SpaceEditor::Entry::kIcon
                                                  : SpaceEditor::Entry::kName;
      OpenSpaceEditor(spaces_.SpaceEditorAnchor(), entry);
      return true;
    }
    return false;
  }

  Grid Root() const { return root_; }
  WebsitePresentation website;
  bool ShowWebsite(ShortcutRouteKey key,
                   const WebsiteFullscreenDisplay& data,
                   const Microsoft::UI::Windowing::AppWindow& app) {
    // Settling a Ctrl+S slide here can publish ordinary page bounds and
    // synchronously revoke the Chromium grant before Show owns its serial.
    const bool check = data.event == WebsiteFullscreenEvent::kEnter ||
                       data.event == WebsiteFullscreenEvent::kCheck;
    return website.Show(key, data, app, root_,
                        check && !sidebar_motion_ && !store_.sidebar_revealed() &&
                            !resizing_ && !spaces_.Swiping() && !drawer_width_ &&
                            !application_quit_key_ && !SidebarEditorOpen() &&
                            PageFocusAvailable(true));
  }

  Grid TakeBackdrop() { return background_.Detach(root_); }
  Grid TitleBar() const { return title_bar_.Root(); }
  Windows::UI::Color CaptionForeground() const {
    return background_.caption_foreground();
  }

  template <class Host>
  void InstallBackdrop(const Host& window) {
    background_.Install(window);
  }

  void ApplyTheme() {
    background_.Apply(root_, sidebar_, native_ != nullptr);
    space_picker_.ApplyTheme();
    spaces_.ApplyTheme(background_.command_surface());
    title_bar_.ApplyTheme(CaptionForeground());
    address_.Theme(root_.ActualTheme() == ElementTheme::Dark,
                   background_.style().high_contrast());
    page_actions_.Theme(
        background_.command_surface(), root_.ActualTheme(),
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast());
    command_bar_.ApplyTheme(background_.command_surface());
    if (empty_label_)
      command_bar_.StyleEmptySearch(empty_search_);
    find_bar_.ApplyTheme(background_.command_surface());
    downloads_.ApplyTheme(background_.command_surface(), background_.surface());
    library_.ApplyTheme(background_.command_surface(), root_.ActualTheme());
    space_editor_.ApplyTheme(background_.command_surface(),
                             root_.RequestedTheme());
    quick_view_.ApplyTheme(background_.command_surface(),
                           root_.RequestedTheme());
    recent_tabs_.ApplyTheme(background_.command_surface(),
                            root_.RequestedTheme());
    split_board_.ApplyTheme(
        background_.command_surface(), root_.RequestedTheme(),
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast());
    toast_.ApplyTheme(
        background_.command_surface(), root_.RequestedTheme(),
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast());
  }

  bool ShowToast(const wchar_t* message,
                 PinnedToastSymbol symbol,
                 ToastTabAction tab = {}) {
    try {
      return toast_.Show(root_.XamlRoot(), message, symbol, std::move(tab));
    } catch (const hresult_error& error) {
      toast_.Close();
      OutputDebugStringW(error.message().c_str());
      return false;
    }
  }

  bool TryFrequentShortcut(uint64_t ticket, uint32_t key, bool repeat) {
    return command_bar_.TryFrequentShortcut(ticket, key, repeat);
  }

  bool BindCommandPresentation(const CommandPresentationCallbacks& callbacks) {
    return command_bar_.BindPresentation(callbacks);
  }

  void BindRecentTabs(void* context, RecentTabsActionCallback action) {
    recent_context_ = context;
    recent_action_ = action;
  }

  void BindSettings(void* context, void (*open)(void*)) {
    auto show = [context, open] { open(context); };
    spaces_.BindSettings(show);
    BindSettingsEntry(std::move(show));
  }

  void BindGettingStarted(std::function<void()> show) {
    title_bar_.getting_started = std::move(show);
  }

  void BindSettingsEntry(std::function<void()> show) {
    if (show && !settings_shortcut_installed_) {
      Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
      shortcut.Key(static_cast<Windows::System::VirtualKey>(VK_OEM_COMMA));
      shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control);
      shortcut.Invoked([this](auto&&, const auto& args) {
        if (const auto open = title_bar_.settings) {
          open();
          args.Handled(true);
        }
      });
      shortcut.IsEnabled(!browser_shortcut_routing_);
      root_.KeyboardAccelerators().Append(shortcut);
      settings_shortcut_installed_ = true;
    }
    title_bar_.settings = std::move(show);
  }

  bool PrepareSettings(bool pinned) {
    if (pinned
            ? spaces_.InlineTabRenameActive() || !BrowsingFocusAvailable(true)
            : !CanShowRecentTabs() || recent_tabs_.open()) {
      return false;
    }
    downloads_.Close();
    ResetReveal();
    return true;
  }

  void BindPageActions(void* context, PageActionCallback action) {
    page_actions_.Bind(context, action);
    title_bar_.AttachPageActions(
        page_actions_.CopyAnchor(), page_actions_.ExtensionStrip(),
        page_actions_.ReaderAnchor(), page_actions_.Anchor(),
        [this](double width) { page_actions_.FitExtensions(width); });
    page_actions_.can_use_extensions = [this] {
      return !command_bar_.composing() && !spaces_.InlineTabRenameActive() &&
             BrowsingSurfaceAvailable(true, false, false, false, false, false,
                                      true);
    };
    title_bar_.menu_opening = [this] { page_actions_.Retire(); };
  }

  void SetPdfToolbar(void* context,
                     const PdfDisplay* display,
                     PdfCommand command) {
    if (display && pdf_ && pdf_->document() == display->document) {
      pdf_->Update(*display);
      return;
    }
    if (!pdf_ && !display)
      return;
    pdf_.reset();
    pdf_host_.Children().Clear();
    if (display) {
      auto toolbar = std::make_shared<PdfToolbar>(context, command);
      auto controls = toolbar->Build();
      toolbar->Update(*display);
      pdf_host_.Children().Append(controls);
      pdf_ = std::move(toolbar);
    }
    LayoutPage();
  }

  void BindPinnedPageActions(void* context, PageActionCallback action) {
    const auto anchor = page_actions_.Anchor();
    if (action) {
      if (!anchor.Parent())
        BindPageActions(nullptr, nullptr);
      anchor.Visibility(Visibility::Visible);
      if (!detached_window_) {
        title_bar_.open_file = [context, action] {
          action(context, PageAction::kOpenFile);
        };
      }
      page_actions_.Bind(context, action);
    } else {
      title_bar_.open_file = {};
      title_bar_.can_share = {};
      title_bar_.share_page = {};
      page_actions_.Bind(nullptr, nullptr);
      page_actions_.Update(nullptr);
      anchor.Visibility(Visibility::Collapsed);
      SetPdfToolbar(nullptr, nullptr, nullptr);
    }
  }

  void UpdatePageActions(const PageActionDisplay* display,
                         const PageConnectionDisplay* connection = nullptr,
                         const PageToolsDisplay* tools = nullptr) {
    page_actions_.Update(display, connection, tools);
  }

  void SetPasswordPrompt(const PasswordPromptDisplay* request,
                         PasswordPromptCallback action) {
    page_actions_.SetPassword(request, action);
  }

  void SetSitePermission(const SitePermissionDisplay* request,
                         SitePermissionCallback action) {
    page_actions_.SetPermission(request, action);
  }

  void SetPageActionCopy(bool available) { page_actions_.SetCopy(available); }

  void SetPageActionCertificate(bool available) {
    page_actions_.SetCertificate(available);
  }

  bool SetReader(const ReaderDisplay& data, const ReaderBlockDisplay* blocks) {
    return page_actions_.SetReader(data, blocks);
  }

  void SetPageTools(const PageToolBinding* binding) {
    // BuildMenu copies the binding for the document present on opening.
    // A navigation during menu dismissal must not retarget Share.
    if (!binding || (binding->toolbar && !binding->perform)) {
      title_bar_.share_page = {};
      title_bar_.can_share = {};
    } else if (binding->toolbar) {
      title_bar_.can_share = [source = *binding] {
        return source.perform(source.owner, source.generation,
                              PageTool::kCanShare, L"", false, nullptr, nullptr);
      };
      title_bar_.share_page = [source = *binding] {
        source.perform(source.owner, source.generation, PageTool::kShare, L"",
                       false, nullptr, nullptr);
      };
    }
    page_actions_.SetTools(binding);
  }

  void SetPageActionDevTools(bool available) {
    page_actions_.SetDevTools(available);
  }

  bool OpenPageActions() {
    if (!CanShowRecentTabs() || recent_tabs_.open() || library_.blocks_page())
      return false;
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    if (spaces_.FolderYieldsToClick())
      spaces_.FolderDismiss();
    if (life.expired() || !CanShowRecentTabs())
      return false;
    downloads_.Close();
    ResetReveal();
    return page_actions_.Open();
  }

  bool PageActionsOpen() const { return page_actions_.open(); }

  bool CanRestorePageFocus() const { return PageFocusAvailable(false); }

  bool SidebarTabFocused() const {
    if (!store_.sidebar_visible() && !store_.sidebar_revealed())
      return false;
    const auto focus = ShortcutFocusedElement(root_);
    return focus && spaces_.IsFocusedTab(focus.try_as<Button>());
  }

  void OfferSetupImport(void* context, void (*open)(void*)) {
    if (setup_import_)
      return;
    setup_import_ = Button();
    setup_import_.Content(box_value(L"Import Browser Data…"));
    Name(setup_import_, L"Import Browser Data during setup");
    setup_import_.HorizontalAlignment(HorizontalAlignment::Center);
    setup_import_.Click(
        [this, context, open,
         life = std::weak_ptr<int>(sidebar_motion_lifetime_)](auto&&, auto&&) {
          if (!life.expired() && !has_page_ &&
              empty_.Visibility() == Visibility::Visible &&
              browsing_.IsHitTestVisible() && BrowsingFocusAvailable(true)) {
            open(context);
          }
        });
    empty_.Children().Append(setup_import_);
  }

  void SetupImportOpened() {
    if (setup_import_)
      setup_import_.Visibility(Visibility::Collapsed);
  }

  bool CanUsePageHistory(bool opening_page_actions = false) const {
    return !command_bar_.composing() && !spaces_.InlineTabRenameActive() &&
           !release_.selected() && has_page_ &&
           BrowsingSurfaceAvailable(
               /*allow_tooltips=*/true, /*allow_current_quick_view=*/false,
               /*allow_current_folder=*/opening_page_actions &&
                   spaces_.FolderYieldsToClick(),
               /*allow_current_command=*/false,
               /*allow_current_media_preview=*/false,
               /*allow_current_page_actions=*/false,
               /*allow_reader=*/opening_page_actions);
  }

  bool CanActivateToastTab() const {
    if (!library_.open() || library_.media_open())
      return CanUsePageHistory();
    return library_.CanSwipeBack() && !command_bar_.composing() &&
           !spaces_.InlineTabRenameActive() && !GetCapture() &&
           BrowsingSurfaceAvailable(/*allow_tooltips=*/true,
                                    /*allow_current_quick_view=*/false,
                                    /*allow_current_folder=*/false,
                                    /*allow_current_command=*/false,
                                    /*allow_current_media_preview=*/false,
                                    /*allow_current_page_actions=*/false,
                                    /*allow_reader=*/false,
                                    /*allow_current_find=*/false,
                                    /*allow_current_library=*/true);
  }

  using FormPopupOwner = bool (*)(HWND, const XamlRoot&, const UIElement&);
  void BindFormPopupOwner(FormPopupOwner owns) { owns_form_popup_ = owns; }

  bool CanPresentRegularPages() const {
    return (!command_bar_.composing() || command_bar_.covers_page()) &&
           BrowsingSurfaceAvailable(/*allow_tooltips=*/true,
                                    /*allow_current_quick_view=*/true,
                                    /*allow_current_folder=*/true,
                                    /*allow_current_command=*/true,
                                    /*allow_current_media_preview=*/true,
                                    /*allow_current_page_actions=*/true,
                                    /*allow_reader=*/false,
                                    /*allow_current_find=*/true,
                                    /*allow_current_library=*/false,
                                    /*allow_current_form=*/true,
                                    /*allow_current_tab_menu=*/true,
                                    /*allow_space_editor=*/true,
                                    /*allow_website=*/true,
                                    /*allow_current_recent=*/true);
  }
  void ClosePageActions() { page_actions_.Close(); }

  void BindRegularChild(void* context, void (*open)(void*)) {
    regular_window_binding_lifetime_.reset();
    if (open && !regular_window_shortcut_installed_) {
      Input::KeyboardAccelerator shortcut;
      shortcut.Key(Windows::System::VirtualKey::N);
      shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control);
      shortcut.Invoked([this](auto&&, const auto& args) {
        if (const auto show = title_bar_.new_window) {
          show();
          args.Handled(true);
        }
      });
      shortcut.IsEnabled(!browser_shortcut_routing_);
      root_.KeyboardAccelerators().Append(shortcut);
      regular_window_shortcut_installed_ = true;
    }
    title_bar_.new_window = {};
    if (open) {
      regular_window_binding_lifetime_ = std::make_shared<int>(0);
      const auto lifetime =
          std::weak_ptr<int>(regular_window_binding_lifetime_);
      title_bar_.new_window = [this, lifetime, context, open] {
        if (!lifetime.expired() && CanOpenPrivate())
          open(context);
      };
    }
  }

  void ConfigureRegularChild(bool right, bool sidebar_visible) {
    regular_child_ = true;
    tabs_.SetCloseAvailable(false);
    title_bar_.new_tab = {};
    footer_.Visibility(Visibility::Collapsed);
    sidebar_toggle_.ContextFlyout(nullptr);
    ConfigureRegularWindow(right, sidebar_visible);
  }

  void ConfigureRegularWindow(bool right, bool sidebar_visible) {
    store_.SetSidebarPosition(right ? desktop::SidebarPosition::kRight
                                    : desktop::SidebarPosition::kLeft);
    if (store_.sidebar_visible() != sidebar_visible)
      store_.ToggleSidebar();
    Resize(width_, height_, caption_inset_);
  }

  void ConfigureDetachedWindow(bool right, bool sidebar_visible) {
    detached_window_ = true;
    title_bar_.open_file = {};
    spaces_.SetTabsOnly(true);
    space_picker_.Strip().Visibility(Visibility::Collapsed);
    space_picker_.Control().Visibility(Visibility::Collapsed);
    title_bar_.spaces.clear();
    ConfigureRegularWindow(right, sidebar_visible);
  }

  void UpdatePinnedRegularChildFooter(std::span<const SidebarRowDisplay> rows,
                                      void* context,
                                      SelectSpaceFromPicker select) {
    if (!footer_new_tab_) {
      BuildPinnedFooter(true);
      Grid::SetColumn(footer_new_tab_, LeftSidebar() ? 2 : 0);
      footer_.Visibility(Visibility::Visible);
      footer_new_tab_.Visibility(has_page_ ? Visibility::Collapsed
                                           : Visibility::Visible);
    }
    UpdatePinnedCreateSpace(rows, !!select);
    spaces_.SetSpaceOrder(rows);
    space_picker_.Update(rows, context, select, true, [this] {
      downloads_.Close();
      return CanActOnPinnedRegularChildFooter();
    });
  }

  bool EnablePinnedRegularChildFooter2() {
    const auto footer = footer_.Child().try_as<Grid>();
    if (!regular_child_ || !callbacks_.download_action || !footer ||
        !footer_new_tab_) {
      return false;
    }
    if (!pinned_regular_child_footer2_) {
      const auto downloads = downloads_.Control();
      downloads.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(downloads, LeftSidebar() ? 0 : 2);
      footer.Children().Append(downloads);
      pinned_regular_child_footer2_ = true;
      downloads_.BindAvailability([this] {
        return CanActOnPinnedRegularChildFooter(/*allow_downloads_popup=*/true);
      });
      title_bar_.new_tab = [this] { Perform(Action::kNewTab); };
    }
    footer_new_tab_.Visibility(Visibility::Visible);
    return true;
  }

  void ClosePinnedRegularChildDownloads() { downloads_.Close(); }

  bool UpdatePinnedRegularChildDownloads(const DownloadDisplay* rows,
                                         size_t count,
                                         size_t active,
                                         double progress) {
    if (!pinned_regular_child_footer2_ || (count && !rows))
      return false;
    UpdateDownloads(rows, count, active, progress);
    return true;
  }

  bool CanActOnPinnedRegularChildDownloads() const {
    if (!regular_child_ || !pinned_regular_child_footer2_ ||
        !callbacks_.download_action || !native_ || !IsWindowVisible(native_) ||
        !IsWindowEnabled(native_) || !CanOpenPinnedChildCommand()) {
      return false;
    }
    const auto root = root_.XamlRoot();
    if (!root)
      return false;
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root)) {
      const auto child = popup.Child();
      if (toast_.OwnsPopup(child) || split_resize_.OwnsPopup(child))
        continue;
      if (!child || (!child.try_as<ToolTip>() && !downloads_.OwnsPopup(child)))
        return false;
    }
    return true;
  }

  void FocusPinnedRegularChildEmptyPage() {
    if (BrowsingFocusAvailable(true))
      FocusEmptyPage();
  }

  void BindShowTabInWindow(std::function<bool(const char*)> can_show) {
    spaces_.BindShowTabInWindow(std::move(can_show));
  }

  void BindInlineTabRename(HWND owner, InlineTabRenameCallbacks callbacks) {
    spaces_.BindInlineTabRename(callbacks, [this, owner] {
      return GetForegroundWindow() == owner && IsWindowEnabled(owner) &&
             (store_.sidebar_visible() || store_.sidebar_revealed()) &&
             CanShowRecentTabs() && !recent_tabs_.open() && !library_.open() &&
             !page_actions_.open();
    });
  }

  void BindPinnedInlineTabRename(HWND owner,
                                 InlineTabRenameCallbacks callbacks,
                                 ValidatePinnedInlineTabRename validate,
                                 std::function<bool()> owns_menu,
                                 PinnedInlineRenameText text = nullptr) {
    if (!validate) {
      spaces_.BindPinnedInlineTabRename({}, nullptr, {}, {});
      return;
    }
    spaces_.BindPinnedInlineTabRename(
        callbacks, validate,
        [this, owns_menu] {
          return owns_menu() &&
                 (store_.sidebar_visible() || store_.sidebar_revealed()) &&
                 CanShowRecentTabs() && !recent_tabs_.open() &&
                 !library_.open() && !page_actions_.open();
        },
        [this, owner, owns_menu] {
          return owns_menu() && GetForegroundWindow() == owner &&
                 (store_.sidebar_visible() || store_.sidebar_revealed()) &&
                 BrowsingFocusAvailable(true);
        },
        text);
  }

  void BindPinnedDuplicateTab(HWND owner,
                              void* context,
                              PinnedDuplicateTab action,
                              std::function<bool()> owns_menu) {
    SidebarSpaces::DuplicateTab send;
    if (action) {
      send = [this, owner, context, action, owns_menu](
                 const std::string& id, uint64_t ticket,
                 PinnedDuplicateTabAction operation) {
        if (!owns_menu() || GetForegroundWindow() != owner ||
            !CanShowRecentTabs() || recent_tabs_.open() || library_.open() ||
            page_actions_.open() || spaces_.InlineTabRenameActive() ||
            (operation == PinnedDuplicateTabAction::kDuplicate &&
             !BrowsingFocusAvailable(true)))
          return false;
        return action(context, owner, id.c_str(), ticket, operation);
      };
    }
    spaces_.BindPinnedDuplicateTab(std::move(send));
    title_bar_.duplicate_tab =
        action ? std::function<std::function<void()>()>(
                     [this] { return spaces_.PrepareSelectedDuplicate(); })
               : std::function<std::function<void()>()>();
  }

  void BindPinnedSidebarPin(HWND owner,
                            void* context,
                            PreparePinnedSidebarPin prepare,
                            CommitPinnedSidebarPin commit,
                            std::function<bool()> owns_menu) {
    if (!prepare) {
      spaces_.BindPinnedSidebarPin({}, {}, {});
      return;
    }
    spaces_.BindPinnedSidebarPin(
        [this, context, owner, prepare, owns_menu](const std::string& id,
                                                   uint64_t ticket) {
          if (!owns_menu() || !CanShowRecentTabs() || recent_tabs_.open() ||
              library_.open() || page_actions_.open() ||
              !(store_.sidebar_visible() || store_.sidebar_revealed())) {
            return uint64_t{0};
          }
          return prepare(context, owner, id.c_str(), ticket);
        },
        [context, owner, commit](uint64_t ticket) {
          return commit(context, owner, ticket);
        },
        [this, owner, owns_menu] {
          return owns_menu() && GetForegroundWindow() == owner &&
                 BrowsingFocusAvailable(true) &&
                 (store_.sidebar_visible() || store_.sidebar_revealed());
        });
  }

  void BindPinnedSidebarPlacement(HWND owner,
                                  void* context,
                                  QueryPinnedSidebarPlacementFolders query,
                                  PreparePinnedSidebarPlacement prepare,
                                  CommitPinnedSidebarPlacement commit,
                                  std::function<bool()> owns_menu) {
    if (!query || !prepare || !commit) {
      spaces_.BindPinnedSidebarPlacement({}, {}, {}, {});
      return;
    }
    const auto available = [this, owner, owns_menu] {
      return owns_menu() && GetForegroundWindow() == owner &&
             !command_bar_.composing() && !spaces_.InlineTabRenameActive() &&
             SidebarDragSurfaceAvailable() &&
             (store_.sidebar_visible() || store_.sidebar_revealed());
    };
    spaces_.BindPinnedSidebarPlacement(
        [this, owner, context, query, owns_menu](const std::string& id,
                                                 uint64_t ticket)
            -> std::optional<
                std::vector<std::pair<std::string, std::wstring>>> {
          if (!owns_menu() || !CanShowRecentTabs() || recent_tabs_.open() ||
              library_.open() || page_actions_.open() ||
              !(store_.sidebar_visible() || store_.sidebar_revealed()))
            return std::nullopt;
          struct Snapshot {
            bool valid = true;
            std::vector<std::pair<std::string, std::wstring>> folders;
          } snapshot;
          const bool complete = query(
              context, owner, id.c_str(), ticket, &snapshot,
              [](void* context, const char* id, const wchar_t* name) {
                auto& value = *static_cast<Snapshot*>(context);
                if (!id || !*id || !name ||
                    std::ranges::any_of(value.folders, [&](const auto& row) {
                      return row.first == id;
                    })) {
                  value.valid = false;
                  return;
                }
                value.folders.emplace_back(id, name);
              });
          return complete && snapshot.valid
                     ? std::optional(std::move(snapshot.folders))
                     : std::nullopt;
        },
        [this, owner, context, prepare, owns_menu](
            const std::string& id, uint64_t ticket,
            PinnedTabPlacement placement, const std::string& folder) {
          if (!owns_menu() || !CanShowRecentTabs() || recent_tabs_.open() ||
              library_.open() || page_actions_.open() ||
              !(store_.sidebar_visible() || store_.sidebar_revealed()))
            return uint64_t{0};
          return prepare(context, owner, id.c_str(), ticket, placement,
                         folder.c_str());
        },
        [context, owner, commit, available](uint64_t ticket) {
          return available() && commit(context, owner, ticket);
        },
        available);
  }

  void RefreshClearAvailability() { spaces_.RefreshClearAvailability(); }

  bool FolderAvailable(HWND owner, bool interactive) const {
    const auto xaml = root_.XamlRoot();
    const auto foreground = GetForegroundWindow();
    if (!xaml || !IsWindowVisible(owner) || !IsWindowEnabled(owner) ||
        (foreground != owner && !spaces_.FolderOwnsFocusedPopup(foreground)) ||
        !spaces_.pinned() || !spaces_.FolderInputAvailable(interactive) ||
        command_bar_.presented() || command_bar_.composing() ||
        HasCompetingCommandSurface() || recent_tabs_.open() ||
        library_.open() || page_actions_.open() ||
        !(store_.sidebar_visible() || store_.sidebar_revealed()))
      return false;
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml)) {
      const auto child = popup.Child();
      if (toast_.OwnsPopup(child) || split_resize_.OwnsPopup(child) ||
          spaces_.FolderOwnsPopup(child))
        continue;
      if (!child || !child.try_as<ToolTip>())
        return false;
    }
    return true;
  }
  bool BindFolderDrop(HWND owner,
                      void* context,
                      PreparePinnedFolderDrop prepare) {
    return spaces_.BindFolderDrop(owner, context, prepare);
  }
  bool BindFolder(HWND owner, const PinnedFolderCallbacks& callbacks) {
    return spaces_.BindFolder(owner, callbacks,
                              [this, owner](bool interactive) {
                                return FolderAvailable(owner, interactive);
                              });
  }
  bool FolderCanPresent(const char* id, uint64_t ticket, uint64_t token) const {
    return spaces_.FolderCanPresent(id, ticket, token);
  }
  bool FolderCanInvoke(uint64_t token) const {
    return spaces_.FolderCanInvoke(token);
  }
  bool FolderRetire(uint64_t token) { return spaces_.FolderRetire(token); }
  bool FolderRefresh(uint64_t old,
                     uint64_t replacement,
                     std::span<const PinnedFolderRow> rows) {
    return spaces_.FolderRefresh(old, replacement, rows);
  }
  bool FolderOwnsFocusedPopup(HWND foreground) const {
    return spaces_.FolderOwnsFocusedPopup(foreground);
  }
  bool EscapeMemberDrag(HWND owner, const MSG& message) {
    if (message.message != WM_KEYDOWN || message.wParam != VK_ESCAPE ||
        owner != native_ || !owner || !IsWindowEnabled(owner))
      return false;
    const auto foreground = GetForegroundWindow();
    return (foreground == owner ||
            spaces_.FolderOwnsFocusedPopup(foreground)) &&
           spaces_.EscapeMemberDrag();
  }
  void FolderObserveOutside(const MSG& message) {
    spaces_.FolderObserveOutside(message);
  }

  bool CanInvokeSidebarTabAction() const {
    // Dismissing the menu can reveal the hovered pane's own control strip.
    // Keep it distinct from a competing menu or a live divider gesture.
    return native_ && GetForegroundWindow() == native_ &&
           IsWindowEnabled(native_) && !GetCapture() && !library_.open() &&
           !split_board_.GestureActive() && !split_board_.MenuOpen() &&
           !split_resize_.Active() && spaces_.PinnedReturnInputAvailable() &&
           (store_.sidebar_visible() || store_.sidebar_revealed()) &&
           BrowsingFocusAvailable(true);
  }

  bool CanInvokePinnedReturn(HWND owner) const {
    const auto xaml = root_.XamlRoot();
    if (GetForegroundWindow() != owner || !IsWindowEnabled(owner) || !xaml ||
        !CanShowRecentTabs() || recent_tabs_.open() || library_.open() ||
        page_actions_.open() || !spaces_.PinnedReturnInputAvailable() ||
        !(store_.sidebar_visible() || store_.sidebar_revealed())) {
      return false;
    }
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml)) {
      const auto child = popup.Child();
      if (toast_.OwnsPopup(child) || split_resize_.OwnsPopup(child))
        continue;
      if (!child || !child.try_as<ToolTip>())
        return false;
    }
    return true;
  }

  void UpdatePinnedReturns(HWND owner,
                           std::span<const PinnedReturnDisplay> rows,
                           void* context,
                           RequestPinnedReturn request) {
    spaces_.UpdatePinnedReturns(rows, context, request, [this, owner] {
      return CanInvokePinnedReturn(owner);
    });
  }

  void BindSidebarDragOverlay(SidebarSpaces::DragOverlay present,
                              std::function<void()> hide) {
    spaces_.BindDragOverlay(std::move(present), std::move(hide));
  }

  void BindTabWindowDrag(HWND owner, TabWindowDragCallbacks callbacks) {
    spaces_.BindTabWindowDrag(
        owner, callbacks,
        [this, owner](const UIElement& origin, Windows::Foundation::Point point)
            -> std::optional<POINT> {
          if (!origin || origin.XamlRoot() != root_.XamlRoot() ||
              !IsWindow(owner))
            return std::nullopt;
          const auto offset =
              origin.TransformToVisual(root_).TransformPoint(point);
          const UINT dpi = GetDpiForWindow(owner);
          if (!dpi || !std::isfinite(offset.X) || !std::isfinite(offset.Y))
            return std::nullopt;
          const double scale = dpi / 96.0;
          const double x = offset.X * scale;
          const double y = offset.Y * scale;
          if (!std::isfinite(x) || !std::isfinite(y) ||
              x < std::numeric_limits<LONG>::min() ||
              x > std::numeric_limits<LONG>::max() ||
              y < std::numeric_limits<LONG>::min() ||
              y > std::numeric_limits<LONG>::max())
            return std::nullopt;
          POINT screen{static_cast<LONG>(std::lround(x)),
                       static_cast<LONG>(std::lround(y))};
          return ClientToScreen(owner, &screen) ? std::optional(screen)
                                                : std::nullopt;
        });
  }

  bool OwnsTabWindowDrag(uint64_t serial, HWND capture, bool released) const {
    return spaces_.OwnsTabWindowDrag(serial, capture, released);
  }

  bool TabWindowMenuIdle() const { return spaces_.TabWindowMenuIdle(); }

  bool TabWindowDragOutside() const { return spaces_.TabWindowDragOutside(); }

  bool SetTabWindowSnapshot(uint64_t serial,
                            const TabWindowDragSnapshot* snapshot) {
    return spaces_.SetTabWindowSnapshot(serial, snapshot);
  }

  bool InvalidateTabWindowDrag(uint64_t serial) {
    return spaces_.InvalidateTabWindowDrag(serial);
  }

  bool PickTabWindowDrop(POINT screen,
                         aven::TabWindowDropTarget* output) const {
    if (!output || !native_ || HasCompetingCommandSurface() ||
        command_bar_.presented() || library_.blocks_page() ||
        spaces_.InlineTabRenameActive() || spaces_.DragActive() ||
        !ScreenToClient(native_, &screen))
      return false;
    const double scale = GetDpiForWindow(native_) / 96.0;
    if (scale <= 0 || screen.x < 0 || screen.y < title_height_ * scale ||
        screen.x >= width_ * scale || screen.y >= height_ * scale)
      return false;
    std::string before;
    uint64_t ticket = 0;
    Windows::Foundation::Rect cue;
    if (!store_.sidebar_visible() && !store_.sidebar_revealed()) {
      // Keep the append cue in XAML chrome above the native page's airspace.
      cue = {12, float(std::max(0.0, title_height_ - 3)),
             float(std::max(1.0, width_ - 24)), 2};
    } else {
      const Windows::Foundation::Point root_point{float(screen.x / scale),
                                                  float(screen.y / scale)};
      auto local =
          root_.TransformToVisual(spaces_.Root()).TransformPoint(root_point);
      if (!std::isfinite(local.X) || !std::isfinite(local.Y))
        return false;
      if (local.X < 0 || local.X >= spaces_.Root().ActualWidth() ||
          local.Y < 0 || local.Y >= spaces_.Root().ActualHeight())
        local.Y = std::numeric_limits<float>::max();
      if (!spaces_.PickTabWindowDrop(local, before, ticket, cue) ||
          before.size() >= sizeof(output->before_tab))
        return false;
      cue = spaces_.Root().TransformToVisual(root_).TransformBounds(cue);
    }
    // Use the same destination scale for the hit and the painted cue.
    // A reflow or monitor change cannot authorize an invisible insertion.
    if (!std::isfinite(cue.X) || !std::isfinite(cue.Y) ||
        !std::isfinite(cue.Width) || !std::isfinite(cue.Height) || cue.X < 0 ||
        cue.Y < 0 || cue.Width <= 0 || cue.Height <= 0 ||
        (cue.X + cue.Width) * scale > std::numeric_limits<LONG>::max() ||
        (cue.Y + cue.Height) * scale > std::numeric_limits<LONG>::max() ||
        GetDpiForWindow(native_) / 96.0 != scale)
      return false;
    POINT first{LONG(std::lround(cue.X * scale)),
                LONG(std::lround(cue.Y * scale))};
    POINT last{LONG(std::lround((cue.X + cue.Width) * scale)),
               LONG(std::lround((cue.Y + cue.Height) * scale))};
    if (!ClientToScreen(native_, &first) || !ClientToScreen(native_, &last))
      return false;
    *output = {};
    std::memcpy(output->before_tab, before.c_str(), before.size() + 1);
    output->row_ticket = ticket;
    output->screen_cue = {first.x, first.y, last.x, last.y};
    return !IsRectEmpty(&output->screen_cue);
  }

  void PresentForeignTabCue(const RECT* client) {
    if (!client) {
      foreign_tab_cue_.Visibility(Visibility::Collapsed);
      return;
    }
    const double scale = GetDpiForWindow(native_) / 96.0;
    if (scale <= 0 || IsRectEmpty(client))
      return;
    if (!foreign_tab_cue_.Parent()) {
      foreign_tab_cue_.Background(background_.style().drop_border());
      foreign_tab_cue_.IsHitTestVisible(false);
      Automation::AutomationProperties::SetAccessibilityView(
          foreign_tab_cue_, Automation::Peers::AccessibilityView::Raw);
      foreign_tab_cue_.HorizontalAlignment(HorizontalAlignment::Left);
      foreign_tab_cue_.VerticalAlignment(VerticalAlignment::Top);
      Canvas::SetZIndex(foreign_tab_cue_, 100);
      root_.Children().Append(foreign_tab_cue_);
    }
    foreign_tab_cue_.Margin({client->left / scale, client->top / scale, 0, 0});
    foreign_tab_cue_.Width((client->right - client->left) / scale);
    foreign_tab_cue_.Height((client->bottom - client->top) / scale);
    foreign_tab_cue_.Visibility(Visibility::Visible);
  }

  bool SidebarDragSurfaceAvailable() const {
    // Only the folder panel opened by this gesture can coexist with it.
    return BrowsingSurfaceAvailable(true, false,
                                    spaces_.FolderDwellPresented());
  }

  void BindPinnedOrdinaryTabReorder(HWND owner,
                                    OrdinaryTabReorderCallbacks callbacks,
                                    std::function<bool()> owns_sidebar) {
    spaces_.BindPinnedOrdinaryTabReorder(
        callbacks,
        [this, owner, owns_sidebar] {
          return owns_sidebar() && GetForegroundWindow() == owner &&
                 spaces_.pinned() &&
                 (store_.sidebar_visible() || store_.sidebar_revealed()) &&
                 !spaces_.InlineTabRenameActive() &&
                 SidebarDragSurfaceAvailable();
        },
        [this] { return background_.command_surface(); });
    if (callbacks.move)
      InstallSidebarDragEscape();
  }

  void BindOrdinaryTabReorder(HWND owner,
                              OrdinaryTabReorderCallbacks callbacks) {
    spaces_.BindOrdinaryTabReorder(
        callbacks,
        [this, owner] {
          const auto xaml = root_.XamlRoot();
          if (GetForegroundWindow() != owner || !xaml || !CanShowRecentTabs() ||
              recent_tabs_.open() || library_.open() || page_actions_.open()) {
            return false;
          }
          for (const auto& popup :
               Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml)) {
            const auto child = popup.Child();
            if (toast_.OwnsPopup(child) || split_resize_.OwnsPopup(child))
              continue;
            if (!child || !child.try_as<ToolTip>())
              return false;
          }
          return true;
        },
        [this] { return background_.command_surface(); });
    InstallSidebarDragEscape();
  }

  void InstallSidebarDragEscape() {
    if (sidebar_drag_escape_installed_)
      return;
    sidebar_drag_escape_installed_ = true;
    root_.PreviewKeyDown([this](auto&&, const Input::KeyRoutedEventArgs& args) {
      if (FolderEditor())
        return;
      if (args.Key() == Windows::System::VirtualKey::Escape &&
          (library_.CancelSpacesDrag() || library_.HandleLockedSpaceEscape())) {
        args.Handled(true);
        return;
      }
      if (args.Key() == Windows::System::VirtualKey::Escape)
        spaces_.CancelMotion();
      if (args.Key() == Windows::System::VirtualKey::Escape &&
          spaces_.CancelDrag()) {
        args.Handled(true);
      }
    });
  }

  void SetRelease(const hstring& version,
                  const hstring& engine,
                  std::span<const ReleaseBlockDisplay> blocks,
                  void* context,
                  OpenReleaseLink open,
                  bool first_delivery) {
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    const bool select = release_idle_ && !command_bar_.presented() &&
                        !library_.open() && !HasCompetingCommandSurface() &&
                        !application_quit_key_;
    title_bar_.about = [this, life, version, engine] {
      if (!life.expired() && native_ && !application_quit_key_)
        about_.Show(native_, version, engine);
    };
    if (!blocks.empty()) {
      title_bar_.whats_new = [this, life] {
        if (!life.expired() && !application_quit_key_)
          release_.Select();
      };
      release_.Install(version, blocks, context, open, first_delivery, select);
    }
  }

  void SetUpdateReady(void* context,
                      const UpdateReadyDisplay& display,
                      UpdateReadyRequest request) {
    update_ready_.Update(
        background_.style(), native_, context, display, request,
        [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)] {
          return !life.expired() && !regular_child_ && !application_quit_key_ &&
                 native_ && GetForegroundWindow() == native_ &&
                 IsWindowVisible(native_) && IsWindowEnabled(native_) &&
                 (store_.sidebar_visible() || store_.sidebar_revealed()) &&
                 BrowsingFocusAvailable(true);
        },
        sidebar_toggle_);
  }

  void SetPlayback(void* owner,
                   PlaybackAction send,
                   std::span<const PlaybackRow> rows) {
    playback_.Update(background_.style(), owner, send, rows);
  }

  void UpdateCaptures(void* context,
                      DeviceCaptureCallback action,
                      std::span<const DeviceCaptureDisplay> sources) {
    captures_.Update(background_.style(), context, action, sources);
  }

  bool PrepareCaptureSelection() {
    if (HasCompetingCommandSurface() || recent_tabs_.open() ||
        spaces_.FolderEditing())
      return false;
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    if (command_bar_.presented())
      command_bar_.Dismiss(false);
    if (!life.expired() && library_.open()) {
      if (!library_.FlushFolios() || life.expired())
        return false;
      CloseLibrary(false);
    }
    return !life.expired() && CanShowRecentTabs() && !library_.open();
  }

  void CloseRegularChildCommand() { command_bar_.Dismiss(false); }

  void BindPrivate(void* context, void (*open)(void*)) {
    title_bar_.private_available = [this] {
      return library_.PrivateWindowAvailable();
    };
    const auto show = [this, context, open] {
      if (open && library_.PrivateWindowAvailable())
        open(context);
    };
    title_bar_.private_window = show;
    spaces_.BindPrivate(show);
    Input::KeyboardAccelerator shortcut;
    shortcut.Key(Windows::System::VirtualKey::N);
    shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control |
                       Windows::System::VirtualKeyModifiers::Shift);
    shortcut.Invoked([show](auto&&, const auto& args) {
      show();
      args.Handled(true);
    });
    shortcut.IsEnabled(!browser_shortcut_routing_);
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void BindGlance(void* context, void (*open)(void*)) {
    const auto show = [context, open] { open(context); };
    title_bar_.glance = show;
    Input::KeyboardAccelerator shortcut;
    shortcut.Key(Windows::System::VirtualKey::N);
    shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control |
                       Windows::System::VirtualKeyModifiers::Menu);
    shortcut.Invoked([show](auto&&, const auto& args) {
      show();
      args.Handled(true);
    });
    shortcut.IsEnabled(!browser_shortcut_routing_);
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void BindPinnedGlance(std::function<void()> open,
                        std::function<bool()> available,
                        std::wstring shortcut) {
    title_bar_.glance = std::move(open);
    title_bar_.pinned_glance_available = std::move(available);
    title_bar_.pinned_glance_shortcut = std::move(shortcut);
  }

  bool CanOpenPrivate() const {
    return CanShowRecentTabs() && !recent_tabs_.open() && !library_.blocks_page();
  }

  bool CanOpenPinnedChildCommand(bool full_regular = false) const {
    return (regular_child_ || full_regular) && !HasCompetingCommandSurface() &&
           !recent_tabs_.open() && !library_.blocks_page() && !page_actions_.open();
  }

  void BindPinnedArchive(void* context, ArchiveActionCallback action) {
    BindArchive(context, action);
    title_bar_.archived_tabs = [context, action] {
      action(context, ArchiveAction::kOpen, L"");
    };
  }

  void BindClearArchive(void* context, ClearArchiveMenuCallback clear) {
    title_bar_.clear_archive = [context, clear](bool activate) {
      return clear(context, activate);
    };
  }

  void BindArchive(void* context, ArchiveActionCallback action) {
    library_.Bind(context, action);
    spaces_.BindArchive(
        [context, action] { action(context, ArchiveAction::kOpen, L""); });
  }

  void BindDownloadLibrary(void* context, DownloadLibraryCallback action) {
    library_.BindDownloads(context, action);
    downloads_.BindLibrary(
        [context, action] {
          return action(context, DownloadLibraryAction::kPrepare, L"");
        },
        [context, action] {
          action(context, DownloadLibraryAction::kOpen, L"");
        });
  }

  void BindMediaLibrary(void* context, MediaLibraryCallback action) {
    library_.BindMedia(context, action, native_);
  }

  bool BindSidebarSelection(void* context, SidebarSelectionCallback callback) {
    if (detached_window_)
      return false;
    spaces_.BindSelection(context, callback);
    return true;
  }

  bool CloseSidebarSelection() {
    if (command_bar_.presented() || library_.open() || quick_view_.presented())
      return false;
    if (release_.selected()) {
      release_.Close();
      return true;
    }
    return spaces_.CloseSelection();
  }

  void BindSpacesManager(void* context, SpacesManagerCallback action,
                         SpacesManagerCommitStyle save) {
    if (detached_window_)
      return;
    library_.SetSpacesPreview([this](const SpaceStyleDisplay& style) {
      if (background_.SetSpaceStyle(style))
        ApplyTheme();
    });
    spaces_.BindBatch(
        action
            ? SidebarSpaces::BatchCommand(
                  [this, context, action](const SpacesManagerRequest& request) {
                    if (request.action == SpacesManagerAction::kCheckSelection)
                      return action(context, request);
                    if (!native_ || !BatchSurfaceAvailable() ||
                        GetForegroundWindow() != native_ ||
                        !IsWindowEnabled(native_))
                      return false;
                    const auto life =
                        std::weak_ptr<int>(sidebar_motion_lifetime_);
                    batch_request_ = request.request;
                    const bool accepted = action(context, request);
                    if (!life.expired())
                      batch_request_ = 0;
                    return accepted;
                  })
            : SidebarSpaces::BatchCommand{});
    library_.BindSpacesManager(
        native_, context, action, save,
        [this, lifetime = std::weak_ptr<int>(sidebar_motion_lifetime_)] {
          if (!lifetime.expired())
            SpaceEditorLayoutChanged();
        });
  }
  bool SpacesManagerBound() const { return library_.SpacesManagerBound(); }
  bool CanInvokeSpacesManager(uint64_t request) const {
    return (batch_request_ && request == batch_request_) ||
           library_.CanInvokeSpacesManager(request);
  }
  bool UpdateSpacesManager(const SpacesManagerColumn* columns, size_t count,
                           const SpacesManagerProfile* profiles, size_t profile_count,
                           const SpacesManagerProtectionState& protection,
                           const SpacesManagerResult& result, const wchar_t* status) {
    spaces_.UpdateBatch({columns, count}, result);
    const bool updated = library_.UpdateSpacesManager(columns, count, profiles,
        profile_count, protection, result, status);
    if (updated) {
      const auto locked = library_.LockedSpaces();
      toast_.RetireLocked(locked);
      spaces_.CheckSwipeProtection(locked);
      space_picker_.SetSpaceProtection(library_.ProtectedSpaces(), locked);
      LayoutPage();
    } else {
      spaces_.CancelSpaceSwipe();
    }
    return updated;
  }

  void BindMediaPanel(void* context, MediaPanelCallback action) {
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    library_.BindMediaPanel(
        native_, context, action,
        [this, life] {
          if (!life.expired())
            LayoutPage();
        },
        [this, life](HWND owner, const auto& popup) {
          return !life.expired() && owner == native_ &&
                 !application_quit_key_ && SplitSurfaceAvailable() &&
                 !split_board_.GestureActive() && !split_board_.MenuOpen() &&
                 !split_resize_.Active() &&
                 (split_resize_.OwnsIdlePopup(owner, popup) ||
                  split_board_.OwnsIdlePopup(owner, popup));
        });
  }
  bool MediaPanelBound() const { return library_.MediaPanelBound(); }
  void UpdateMediaPanel(const MediaPanelRow* rows,
                        size_t count,
                        bool loading,
                        bool paused,
                        bool has_clipboard_entries,
                        bool private_window,
                        const wchar_t* notice) {
    library_.UpdateMediaPanel(rows, count, loading, paused,
                              has_clipboard_entries, private_window, notice);
  }
  bool PreviewMediaPanel(uint64_t token,
                         MediaPreviewState state,
                         const wchar_t* name,
                         const wchar_t* detail,
                         const wchar_t* mime,
                         IStream* stream,
                         bool thumbnail,
                         bool immediate) {
    const bool presented = library_.PreviewMediaPanel(
        token, state, name, detail, mime, stream, thumbnail, immediate);
    LayoutPage();
    return presented;
  }

  void UpdateMediaLibrary(LibrarySection section,
                          const MediaLibraryRow* rows,
                          size_t count,
                          const MediaLibraryProfile* profiles,
                          size_t profile_count,
                          const wchar_t* kind,
                          int32_t state,
                          const wchar_t* message,
                          bool more) {
    library_.UpdateMedia(section, rows, count, profiles, profile_count, kind,
                         state, message, more);
  }

  void PreviewMediaLibrary(uint64_t token,
                           MediaPreviewState state,
                           const wchar_t* name,
                           const wchar_t* detail,
                           const wchar_t* mime,
                           IStream* stream,
                           bool thumbnail) {
    library_.PreviewMedia(token, state, name, detail, mime, stream, thumbnail);
  }

  void SetDownloadLibraryAvailable(bool available) {
    downloads_.SetLibraryAvailable(available);
    library_.SetDownloadsAvailable(available);
  }

  void BindSpaceProfiles(void* context,
                         QueryPinnedSpaceProfiles query,
                         AssignPinnedSpaceProfile assign,
                         CreateAssignedPinnedProfile create) {
    space_profile_lifetime_.reset();
    space_profile_context_ = context;
    space_profile_query_ = query;
    space_profile_assign_ = assign;
    space_profile_create_ = create;
    if (!query || !assign || !create) {
      spaces_.BindSpaceSettings({});
      space_picker_.BindSpaceSettings({});
      return;
    }
    space_profile_lifetime_ = std::make_shared<int>(0);
    spaces_.BindSpaceSettings(
        [this, lifetime = std::weak_ptr<int>(space_profile_lifetime_)](
            const Button& anchor, const std::string& space,
            std::function<bool()> current) {
          return MakeSpaceSettingsMenu(anchor, space, lifetime,
                                       std::move(current));
        });
    space_picker_.BindSpaceSettings(
        [this, lifetime = std::weak_ptr<int>(space_profile_lifetime_)](
            const Button& anchor, const std::string& space,
            std::function<bool()> current) -> MenuFlyout {
          if (lifetime.expired() || !library_.SpacesManagerBound())
            return nullptr;
          return MakeSpaceSettingsMenu(anchor, space, lifetime,
                                       std::move(current));
        });
  }

  bool BindFolios(HWND owner,
                  void* context,
                  HMODULE module,
                  FolioOwner resolve) {
    return library_.BindFolios(owner, context, module, resolve);
  }

  bool BindFolioLinks(FolioLinkActions actions) {
    return library_.tabs.BindLinks(actions, page_actions_.CopyAnchor());
  }

  bool BindFolioTabs(FolioTabsChanged changed) {
    return library_.BindFolioTabs(changed);
  }
  bool UpdateFolioTabs(const FolioTabDisplay* rows, size_t count) {
    return library_.UpdateFolioTabs(rows, count);
  }
  FolioTabs& folio_tabs() { return library_.tabs; }
  bool FlushFolios() { return library_.FlushFolios(); }

  void ActivateFolios(bool active) { library_.ActivateFolios(active); }

  bool CanPresentFolios() const { return library_.CanPresentFolios(); }

  void BindLibraryRail(void* context, LibrarySectionCallback action) {
    library_.BindRail(context, action);
  }

  bool UpdateDownloadsQuery(const wchar_t* query) {
    return library_.UpdateDownloadsQuery(query);
  }

  void SelectLibrarySection(LibrarySection section, const wchar_t* query) {
    library_.SelectSection(section, query);
    LayoutPage();
  }

  void BindReopenArchive(void* context,
                         void (*reopen)(void*),
                         bool (*available)(void*)) {
    title_bar_.archive_available = [context, available] {
      return available(context);
    };
    title_bar_.reopen_archive = [this, context, reopen] {
      if (CanReopenArchive())
        reopen(context);
    };
    Input::KeyboardAccelerator accelerator;
    accelerator.Key(Windows::System::VirtualKey::T);
    accelerator.Modifiers(Windows::System::VirtualKeyModifiers::Control |
                          Windows::System::VirtualKeyModifiers::Shift);
    accelerator.Invoked([this](auto&&, const auto& event) {
      if (!CanReopenArchive())
        return;
      title_bar_.reopen_archive();
      event.Handled(true);
    });
    accelerator.IsEnabled(!browser_shortcut_routing_);
    root_.KeyboardAccelerators().Append(accelerator);
  }

  bool CanReopenArchive() const {
    return CanShowRecentTabs() && !recent_tabs_.open() && !library_.blocks_page();
  }

  void ReopenArchiveStatus(const wchar_t* message) {
    if (reopen_status_.Text() != message) {
      reopen_status_.Text(message);
      ToolTipService::SetToolTip(reopen_status_, box_value(hstring(message)));
      LayoutPage();
    }
  }

  bool OpenArchive() { return OpenLibrary(false); }

  bool OpenDownloadLibrary() { return OpenLibrary(true); }

  bool WatchLibraryPopup() const {
    // The fallback Media grid uses the same row actions as Downloads.
    return (library_.downloads_open() && !library_.media_open()) ||
           library_.archive_restoring() || library_.ShowingFolios() ||
           !library_.tabs.bounds().empty();
  }

  bool OpenLibrarySection(LibrarySection section) {
    return OpenLibrary(section != LibrarySection::kArchive, section);
  }

  bool OpenLibrary(bool downloads, std::optional<LibrarySection> initial = {}) {
    if (!CanShowRecentTabs() || recent_tabs_.open() || library_.open() ||
        page_actions_.open())
      return false;
    downloads_.Close();
    ResetReveal();
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    try {
      SetBrowsingInputBlocked(true);
      if (life.expired())
        return false;
      const bool opened = library_.Open(
          downloads,
          (store_.sidebar_visible() || drawer_progress_ > 0) ? SidebarWidth()
                                                             : 0,
          native_, initial, drawer_progress_);
      if (life.expired())
        return false;
      LayoutPage();
      return !life.expired() && opened && library_.open();
    } catch (const hresult_error& error) {
      if (life.expired())
        return false;
      OutputDebugStringW(error.message().c_str());
      library_.AbortOpen();
      LayoutPage();
      return false;
    }
  }

  void BindSelectedClose(std::function<SelectedCloseResult(bool, bool)> close) {
    selected_close_ = std::move(close);
  }

  void CloseArchive() {
    if (library_.open() && !library_.downloads_open())
      CloseLibrary(true);
  }

  void CloseDownloadLibrary(bool focus_empty) {
    if (library_.downloads_open())
      CloseLibrary(focus_empty);
  }

  void CloseLibrary(bool focus_empty) {
    const bool was_open = library_.open();
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    try {
      library_.Close();
    } catch (const hresult_error& error) {
      if (life.expired())
        return;
      OutputDebugStringW(error.message().c_str());
      library_.AbortOpen();
    }
    if (life.expired())
      return;
    LayoutPage();
    if (!life.expired() && was_open && focus_empty)
      FocusEmptyPage();
  }

  void UpdateArchive(const ArchiveRowDisplay* rows,
                     size_t count,
                     const wchar_t* message,
                     bool restoring,
                     const SidebarFaviconDisplay* icons = nullptr,
                     const double* closed = nullptr) {
    library_.Update(rows, count, message, restoring, icons, closed);
  }

  void UpdateDownloadLibrary(const CompletedDownloadDisplay* rows,
                             size_t count,
                             const wchar_t* message,
                             bool more,
                             const uint64_t* reveal_tokens = nullptr,
                             const double* started = nullptr) {
    library_.UpdateDownloads(rows, count, message, more, reveal_tokens,
                             started);
  }

  bool HasPage() const { return has_page_; }

  bool OpenRecentTabs() {
    if (!CanShowRecentTabs() || !recent_action_ ||
        !recent_tabs_.Open(root_.XamlRoot(), recent_context_, recent_action_))
      return false;
    LayoutPage();
    return true;
  }

  bool CanOpenPinnedRecentTabs() const {
    return !command_bar_.composing() && !find_bar_.composing() &&
           !library_.composing() && !spaces_.InlineTabRenameActive() &&
           !HasCompetingCommandSurface() && !recent_tabs_.open();
  }

  bool OpenPinnedRecentTabs(void* context, RecentTabsActionCallback action) {
    if (!action || command_bar_.composing() || find_bar_.composing() ||
        library_.composing() || spaces_.InlineTabRenameActive() ||
        HasCompetingCommandSurface() || recent_tabs_.open())
      return false;
    command_bar_.Dismiss(false, false);
    command_bar_.FinishClosingForMenu();
    if (!library_.media_open()) CloseLibrary(false);
    page_actions_.Retire();
    downloads_.Close();
    if (!CanShowRecentTabs() ||
        !recent_tabs_.Open(root_.XamlRoot(), context, action, false))
      return false;
    find_bar_.BlockForRecentTabs(true);
    LayoutPage();
    return true;
  }

  void UpdateRecentTabs(const RecentTabDisplay* rows, size_t count) {
    recent_tabs_.Update(std::span(rows, count));
  }

  bool RestoreRecentFindFocus() {
    return native_ && GetForegroundWindow() == native_ &&
           IsWindowVisible(native_) && IsWindowEnabled(native_) &&
           !IsIconic(native_) && !GetCapture() && !recent_tabs_.open() &&
           !command_bar_.presented() && !library_.blocks_page() &&
           !HasCompetingCommandSurface() && find_bar_.RestoreRecentFocus();
  }

  void CloseRecentTabs() {
    if (!recent_tabs_.open())
      return;
    recent_tabs_.Close();
    find_bar_.BlockForRecentTabs(false);
    LayoutPage();
  }

  void HoldSidebarReveal() {
    // Keep the current presentation and any leave-before-reopen latch.
    reveal_.Hold(store_.sidebar_revealed());
  }

  void InterruptSelectedTabReveal() {
    spaces_.InterruptReveal();
    InterruptSidebarGestures();
  }

  void InterruptSidebarGestures() {
    spaces_.CancelSpaceSwipe();
    library_.CancelReturn();
    if (drawer_motion_)
      PreviewDrawer(0);
    if (return_pointer_) {
      return_pointer_.reset();
      CancelReveal();
      store_.SetSidebarRevealed(false);
      Resize(width_, height_, caption_inset_);
    }
  }

  void Deactivate(bool left_owner = false) {
    if (auto current = developer_capture_)
      current->OnOwnerDeactivated();
    if (application_quit_key_)
      return;
    split_resize_.Hide();
    split_board_.Hide();
    StopSidebarMotion();
    spaces_.CancelMotion();
    spaces_.CancelDrag();
    title_bar_.Dismiss();
    if (left_owner) {
      spaces_.FolderDismiss();
      ClosePinnedCreateMenu();
      spaces_.CancelInlineTabRename();
      page_actions_.Retire();
      DeactivateSpaceEditor();
      downloads_.Close();
    } else {
      page_actions_.OnOwnerDeactivated();
      downloads_.OnOwnerDeactivated();
      DeactivatePinnedCreateMenu();
    }
    if (recent_tabs_.open() && (left_owner || !recent_tabs_.OwnsForeground()))
      recent_tabs_.Cancel();
    ResetReveal();
  }

  bool CanOpenPinnedQuickView() const { return PageFocusAvailable(true); }

  HWND OpenPinnedQuickView(void* context,
                           void (*close)(void*),
                           void (*promote)(void*),
                           const RECT& source,
                           bool motion = false,
                           const POINT* origin = nullptr) {
    if (!CanOpenPinnedQuickView())
      return nullptr;
    quick_view_.BindPromotion(context, promote);
    const auto window =
        OpenQuickView(context, close, source, true, motion, origin);
    if (!window)
      quick_view_.ClosePinned();
    return window;
  }

  bool SetPinnedQuickViewPrompt(bool presented) {
    const bool changed =
        quick_view_.SetPromptPresentedWithoutActivation(presented);
    if (changed)
      LayoutPage();
    return changed;
  }

  void ClosePinnedQuickView() {
    quick_view_.ClosePinned();
    LayoutPage();
  }

  bool OwnsPinnedQuickViewInputSite(HWND target) const {
    return quick_view_.OwnsInputSite(target);
  }

  bool FrameQuickView(PinnedQuickViewMotionFrame frame) {
    return quick_view_.Frame(frame);
  }

  bool SettleQuickViewMotion() { return quick_view_.SettleMotion(); }

  bool QuickViewViewport(HWND window, RECT& viewport) const {
    return quick_view_.Viewport(window, viewport);
  }

  HWND OpenQuickView(void* context,
                     void (*close)(void*),
                     const RECT& source,
                     bool external_actions = false,
                     bool motion = false,
                     const POINT* origin = nullptr) {
    if (naming_presented_ || editing_presented_ || unload_prompt_presented_ ||
        command_bar_.presented() || recent_tabs_.open())
      return nullptr;
    downloads_.Close();
    if (const auto window = quick_view_.Open(
            context, close, source, external_actions, motion, origin)) {
      LayoutPage();
      return window;
    }
    return nullptr;
  }

  void PositionQuickView(const RECT& source) { quick_view_.Position(source); }
  void SetQuickViewOrigin(const wchar_t* origin) {
    quick_view_.SetOrigin(origin);
  }
  void SetQuickViewPrompt(bool presented) {
    quick_view_.SetPromptPresented(presented);
  }

  void BindQuickViewPromotion(void* context, void (*promote)(void*)) {
    quick_view_.BindPromotion(context, promote);
  }

  void UpdateQuickViewPromotion(bool ready, const wchar_t* error) {
    quick_view_.UpdatePromotion(ready, error);
  }

  void CloseQuickView() {
    if (quick_view_.open()) {
      quick_view_.Close();
      LayoutPage();
    }
  }

  bool ShowFind(bool focus) {
    if (developer_capture_ || quick_view_.presented())
      return false;
    space_editor_.Close();
    downloads_.Close();
    if (command_bar_.presented())
      command_bar_.Dismiss(false);
    ResetReveal();
    find_open_ = find_bar_.Show(root_.XamlRoot(), focus);
    return find_open_;
  }

  void HideFind() {
    find_open_ = false;
    find_bar_.Hide();
  }
  void UpdateFind(int total, int active) {
    find_bar_.UpdateCount(total, active);
  }

  uint64_t Recent(const RecentDownloads& update) {
    return downloads_.Recent(update);
  }

  void DownloadStarted(POINT origin) { downloads_.DownloadStarted(origin); }

  void UpdateDownloadOpenability(std::span<const uint64_t> tokens) {
    downloads_.SetOpenable(tokens);
  }

  void UpdateDownloads(const DownloadDisplay* rows,
                       size_t count,
                       size_t active,
                       double progress) {
    downloads_.Update(std::span(rows, count), active, progress);
  }

  bool SplitDropSurfaceAvailable() const {
    return CanShowRecentTabs() && !recent_tabs_.open() &&
           !library_.blocks_page() && !page_actions_.open() &&
           !command_bar_.composing() && !spaces_.InlineTabRenameActive();
  }

  bool SplitSurfaceAvailable() const {
    return SplitDropSurfaceAvailable() && !spaces_.DragActive() &&
           !GetCapture();
  }

  void BindPinnedSplitDrop(HWND owner,
                           void* context,
                           PreviewPinnedSplitDrop preview,
                           CommitPinnedSplitDrop commit,
                           CancelPinnedSplitDrop cancel) {
    SplitDropActions actions;
    if (preview && commit && cancel) {
      actions.screen =
          [this, owner](
              const UIElement& origin,
              Windows::Foundation::Point point) -> std::optional<POINT> {
        if (!origin || origin.XamlRoot() != root_.XamlRoot() ||
            !IsWindow(owner))
          return std::nullopt;
        const auto offset =
            origin.TransformToVisual(root_).TransformPoint(point);
        const UINT dpi = GetDpiForWindow(owner);
        if (!dpi || !std::isfinite(offset.X) || !std::isfinite(offset.Y))
          return std::nullopt;
        POINT screen{static_cast<LONG>(std::lround(offset.X * dpi / 96.0)),
                     static_cast<LONG>(std::lround(offset.Y * dpi / 96.0))};
        return ClientToScreen(owner, &screen) ? std::optional(screen)
                                              : std::nullopt;
      };
      actions.preview = [this, owner, context, preview](
                            const std::string& id, uint64_t row,
                            uint64_t serial, POINT point, bool released) {
        const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
        split_resize_.Hide();
        if (life.expired())
          return uint64_t{0};
        if (!pinned_split_owner_ || !pinned_split_owner_() ||
            GetForegroundWindow() != owner || !SplitDropSurfaceAvailable())
          return uint64_t{0};
        return preview(context, owner, id.c_str(), row, serial, point,
                       released);
      };
      actions.commit = [context, owner, commit](uint64_t serial,
                                                uint64_t ticket) {
        return commit(context, owner, serial, ticket);
      };
      actions.cancel = [this,
                        life = std::weak_ptr<int>(sidebar_motion_lifetime_),
                        context, owner, cancel](uint64_t serial) {
        cancel(context, owner, serial);
        if (!life.expired())
          split_resize_.Refresh();
      };
    }
    pinned_split_drop_actions_ = std::move(actions);
    ApplySplitDropActions();
  }

  void ApplySplitDropActions() {
    spaces_.BindSplitDrop(pinned_split_drop_actions_);
    split_board_.BindDrop(pinned_split_drop_actions_);
    SplitGripActions grip;
    if (pinned_split_drop_actions_.source &&
        pinned_split_drop_actions_.sidebar) {
      grip.begin = [this](const std::string& id, const Button& source,
                          const Input::PointerRoutedEventArgs& args,
                          uint64_t serial) {
        if (!store_.sidebar_visible() && !store_.sidebar_revealed())
          return false;
        const auto info = pinned_split_drop_actions_.source(id, serial);
        return info && spaces_.BeginSplitGrip(id, *info, source, args, serial);
      };
      grip.move = [this](const Input::PointerRoutedEventArgs& args) {
        spaces_.TrackSplitGrip(args);
      };
      grip.release = [this](const Input::PointerRoutedEventArgs& args) {
        spaces_.ReleaseSplitGrip(args);
      };
      grip.cancel = [this] { spaces_.CancelSplitGrip(); };
    }
    split_board_.BindGrip(std::move(grip));
  }

  void BindPinnedSplitSidebar(HWND owner,
                              void* context,
                              ReadPinnedSplitDragSource source,
                              PreparePinnedSplitSidebarDrop prepare) {
    auto& actions = pinned_split_drop_actions_;
    actions.source = {};
    actions.sidebar = {};
    actions.finished = [this](uint64_t serial, bool restore_focus) {
      split_board_.FinishGrip(serial);
      if (restore_focus && pinned_split_actions_.can_commit &&
          pinned_split_actions_.can_commit() && pinned_split_actions_.dismiss)
        pinned_split_actions_.dismiss();
    };
    if (source && prepare) {
      actions.source = [context, owner, source](const std::string& id,
                                                uint64_t serial) {
        std::optional<SplitDragSource> result;
        const bool read = source(
            context, owner, id.c_str(), serial, &result,
            [](void* opaque, const PinnedSplitDragSourceDisplay* value) {
              if (value && value->key && *value->key && value->profile &&
                  *value->profile && value->ticket)
                *static_cast<std::optional<SplitDragSource>*>(opaque) =
                    SplitDragSource{value->key, value->profile, value->ticket};
            });
        return read ? result : std::nullopt;
      };
      actions.sidebar = [this, context, owner, prepare](
                            const std::string& id, uint64_t serial,
                            int32_t placement, const std::string& anchor,
                            uint64_t ticket, bool released) {
        return pinned_split_owner_ && pinned_split_owner_() &&
                       SplitDropSurfaceAvailable()
                   ? prepare(context, owner, id.c_str(), serial, placement,
                             anchor.c_str(), ticket, released)
                   : 0;
      };
    }
    ApplySplitDropActions();
  }

  bool OwnsSplitDropCapture(uint64_t serial,
                            HWND capture,
                            bool released) const {
    if (!SplitDropSurfaceAvailable())
      return false;
    const auto gesture = serial ? serial : split_board_.GestureSerial();
    if (split_board_.DelegatedGesture(gesture))
      return spaces_.OwnsSplitDropCapture(gesture, capture, released);
    return (!serial || (serial & (uint64_t{1} << 63)))
               ? split_board_.OwnsDropCapture(serial, capture, released)
               : spaces_.OwnsSplitDropCapture(serial, capture, released);
  }

  bool CanUsePinnedSplit() const {
    return pinned_split_owner_ && pinned_split_owner_() &&
           GetForegroundWindow() == native_ && SplitSurfaceAvailable() &&
           BrowsingFocusAvailable(true);
  }

  void BindPinnedSplit(HWND owner,
                       void* context,
                       QueryPinnedSplit query,
                       PreparePinnedSplit prepare,
                       CommitPinnedSplit commit,
                       std::function<bool()> owns) {
    pinned_split_owner_ = std::move(owns);
    pinned_split_actions_ = {};
    if (query && prepare && commit) {
      const auto available = [this] {
        return pinned_split_owner_ && pinned_split_owner_() &&
               SplitSurfaceAvailable();
      };
      pinned_split_actions_.query =
          [available, context, owner, query](
              const std::string& id, uint64_t row_ticket,
              PinnedSplitAction action, const std::string& layout) {
            return available() && query(context, owner, id.c_str(), row_ticket,
                                        action, layout.c_str());
          };
      pinned_split_actions_.prepare =
          [available, context, owner, prepare](
              const std::string& id, uint64_t row_ticket,
              PinnedSplitAction action, const std::string& layout) {
            return available() ? prepare(context, owner, id.c_str(), row_ticket,
                                         action, layout.c_str())
                               : uint64_t{0};
          };
      pinned_split_actions_.commit = [context, owner, commit](uint64_t ticket) {
        return commit(context, owner, ticket);
      };
      pinned_split_actions_.can_commit = [this, available, owner] {
        return available() && GetForegroundWindow() == owner;
      };
      pinned_split_actions_.dismiss = [this, available, owner] {
        if (available() && GetForegroundWindow() == owner)
          Perform(Action::kDismiss);
      };
    }
    split_board_.Bind(pinned_split_actions_);
    spaces_.BindPinnedSplit(pinned_split_actions_);
  }

  bool CanUsePinnedSplitResize() const {
    if (!resize_owner_ || !resize_owner_() || application_quit_key_ || !native_)
      return false;
    const HWND foreground = GetForegroundWindow();
    return (foreground == native_ ||
            split_resize_.OwnsFocusedPopup(foreground)) &&
           SplitDropSurfaceAvailable() &&
           BrowsingSurfaceAvailable(true, false) && !spaces_.DragActive() &&
           !split_board_.GestureActive() && !split_board_.MenuOpen() &&
           (!GetCapture() || split_resize_.Active());
  }

  void BindPinnedSplitResize(HWND owner,
                             SplitResizeCallbacks callbacks,
                             std::function<bool()> available) {
    resize_owner_ = std::move(available);
    split_resize_.Bind(owner, callbacks,
                       [this] { return CanUsePinnedSplitResize(); });
  }

  bool UpdatePinnedSplitResize(uint64_t generation,
                               std::span<const SplitResizeDisplay> dividers) {
    return split_resize_.Update(root_.XamlRoot(), generation, dividers);
  }

  bool OwnsPinnedSplitResizeCapture(uint64_t serial,
                                    HWND capture,
                                    bool released) const {
    return split_resize_.Captured(serial, capture, released);
  }

  bool InvalidatePinnedSplitResize(uint64_t serial) {
    return split_resize_.Invalidate(serial);
  }

  bool UpdatePinnedSplit(std::span<const PinnedSplitPaneDisplay> panes) {
    return split_board_.UpdateControls(root_.XamlRoot(), native_, panes);
  }

  bool HoverPinnedSplit(const char* id) {
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    split_resize_.Refresh();
    if (life.expired())
      return false;
    if (split_board_.GestureActive() && SplitDropSurfaceAvailable())
      return true;
    if (!id || !pinned_split_owner_ || !pinned_split_owner_() ||
        !SplitSurfaceAvailable()) {
      split_board_.Hide();
      return false;
    }
    if (!*id)
      return split_board_.Hover("");
    if (split_board_.MenuOpen())
      return true;
    if (!CanUsePinnedSplit()) {
      split_board_.Hide();
      return false;
    }
    return split_board_.Hover(id);
  }

  void HidePinnedSplit() { split_board_.Hide(); }

  void UpdateSplitRing(double x,
                       double y,
                       double width,
                       double height,
                       bool visible) {
    split_board_.Update(x, y, width, height, visible);
  }

  bool UpdateFavicons(std::span<const SidebarFaviconDisplay> rows) {
    return spaces_.active() ? spaces_.SetFavicons(rows)
                            : tabs_.SetFavicons(rows);
  }

  void UpdateReleaseNavigation() {
    const bool page = !release_.selected();
    address_.Update(page ? page_address_ : hstring(L"What’s New"),
                    page && page_insecure_);
    back_.IsEnabled(page && page_back_);
    forward_.IsEnabled(page && page_forward_);
    reload_.IsEnabled(page && has_page_ && reload_eligible_);
  }

  void SetReloadEligibility(bool enabled) { reload_eligible_ = enabled; }

  void Update(const TabDisplay* tabs,
              size_t count,
              const wchar_t* address,
              bool back,
              bool forward,
              bool loading,
              bool has_page) {
    constexpr std::wstring_view kInsecure = L"Not secure  ·  ";
    std::wstring_view text(address);
    const bool insecure = text.starts_with(kInsecure);
    if (insecure)
      text.remove_prefix(kInsecure.size());
    if (has_page_ && std::wstring_view(page_address_) != text)
      release_idle_ = false;
    page_address_ = hstring(text);
    page_insecure_ = insecure;
    page_back_ = back;
    page_forward_ = forward;
    const hstring reload_label(loading ? L"Stop Loading" : L"Reload");
    Name(reload_, reload_label);
    title_bar_.SetLoading(loading);
    reload_.Content(Glyph(loading ? L"\uE711" : L"\uE72C"));
    if (!spaces_.active()) {
      tabs_.Update(tabs, count);
    }
    uintptr_t selected = 0;
    for (size_t i = 0; i < count; ++i) {
      if (tabs[i].selected) {
        selected = tabs[i].id;
        break;
      }
    }
    const bool same_source =
        has_page_ == has_page && selected == sidebar_page_id_;
    if (has_page_ && !same_source)
      release_idle_ = false;
    sidebar_page_id_ = selected;
    has_page_ = has_page;
    if (!same_source)
      release_.Browse(false);
    UpdateReleaseNavigation();
    if (regular_child_) {
      const auto visibility =
          has_page ? Visibility::Collapsed : Visibility::Visible;
      add_.Visibility(visibility);
      if (footer_new_tab_)
        footer_new_tab_.Visibility(
            pinned_regular_child_footer2_ ? Visibility::Visible : visibility);
    }
    LayoutPage(same_source);
  }

  void UpdateWorkspace(const SidebarRowDisplay* rows, size_t count) {
    if (!callbacks_.workspace_action)
      return;
    const std::span<const SidebarRowDisplay> display(rows, count);
    spaces_.Update(display);
    menu_workspace_ = true;
    title_bar_.spaces.clear();
    title_bar_.tabs.clear();
    const auto add_tab = [this](const char* id, const wchar_t* title,
                                bool selected) {
      title_bar_.tabs.push_back({title, selected, [this, id = std::string(id)] {
                                   callbacks_.workspace_action(
                                       callbacks_.context,
                                       WorkspaceCommand::kSelectTab, id.c_str(),
                                       L"");
                                 }});
    };
    for (const auto& row : display) {
      switch (row.kind) {
        case SidebarRowKind::kSpace:
          title_bar_.spaces.push_back(
              {row.title, row.selected, [this, id = std::string(row.id)] {
                 callbacks_.workspace_action(callbacks_.context,
                                             WorkspaceCommand::kSelectSpace,
                                             id.c_str(), L"");
               }});
          break;
        case SidebarRowKind::kEssential:
        case SidebarRowKind::kPin:
        case SidebarRowKind::kFolderTab:
        case SidebarRowKind::kRegular:
          add_tab(row.id, row.title, row.selected);
          break;
        case SidebarRowKind::kSplit:
          for (size_t i = 0; i < row.split_pane_count; ++i) {
            const auto& pane = row.split_panes[i];
            add_tab(pane.id, pane.title, pane.selected);
          }
          break;
        default:
          break;
      }
    }
    const bool active = spaces_.active();
    add_.Visibility(active ? Visibility::Collapsed : Visibility::Visible);
    tabs_.Root().Visibility(active ? Visibility::Collapsed
                                   : Visibility::Visible);
    bool layout_changed = false;
    for (const auto& row : display) {
      if (row.kind != SidebarRowKind::kSidebar)
        continue;
      if (store_.sidebar_visible() != row.selected) {
        store_.ToggleSidebar();
        layout_changed = true;
      }
      const auto side = row.collapsed ? desktop::SidebarPosition::kRight
                                      : desktop::SidebarPosition::kLeft;
      if (store_.sidebar_position() != side) {
        store_.SetSidebarPosition(side);
        layout_changed = true;
      }
      break;
    }
    if (layout_changed) {
      CancelReveal();
      Resize(width_, height_, caption_inset_);
    }
  }

  void UpdateSplitTabs(const TabDisplay* tabs,
                       size_t count,
                       const TabSplitDisplay* groups,
                       size_t group_count,
                       void* context,
                       SplitTabAction action) {
    if (!spaces_.pinned())
      tabs_.UpdateSplits(tabs, count, groups, group_count, context, action);
    if (!menu_workspace_ && !spaces_.pinned()) {
      title_bar_.tabs.clear();
      for (const auto& tab : std::span(tabs, count)) {
        if (action && tab.id) {
          title_bar_.tabs.push_back(
              {tab.title, tab.selected, [context, action, id = tab.id] {
                 action(context, Action::kSelect, id);
               }});
        }
      }
    }
  }

  void UpdatePinnedSidebar(std::span<const SidebarRowDisplay> rows,
                           std::span<const PinnedSidebarTarget> targets,
                           void* context,
                           PinnedSidebarDispatch dispatch) {
    toast_.UpdateTargets(rows, targets);
    SidebarSpaces::PinnedAction send;
    const bool was_pinned = spaces_.pinned();
    if (dispatch) {
      send = [this, context, dispatch](PinnedSidebarAction action,
                                       uint64_t ticket) {
        if (ticket && native_ && GetForegroundWindow() == native_ &&
            IsWindowEnabled(native_) &&
            (action == PinnedSidebarAction::kClear
                 ? CanInvokePinnedReturn(native_)
                 : BrowsingSurfaceAvailable(
                       true,
                       /*allow_current_quick_view=*/true))) {
          if (action == PinnedSidebarAction::kSelect) {
            release_idle_ = false;
            release_.Browse();
          }
          dispatch(context, action, ticket);
        }
      };
      title_bar_.tabs.clear();
      const auto add_tab = [&](const char* id, const wchar_t* title,
                               bool selected) {
        const auto target =
            std::ranges::find_if(targets, [id](const auto& candidate) {
              return std::string_view(id) == candidate.id;
            });
        if (target != targets.end() && target->ticket) {
          title_bar_.tabs.push_back(
              {title, selected, [send, ticket = target->ticket] {
                 send(PinnedSidebarAction::kSelect, ticket);
               }});
        }
      };
      for (const auto& row : rows) {
        if (detached_window_ &&
            (row.pinned || (row.kind != SidebarRowKind::kRegular &&
                            row.kind != SidebarRowKind::kSplit)))
          continue;
        switch (row.kind) {
          case SidebarRowKind::kEssential:
          case SidebarRowKind::kPin:
          case SidebarRowKind::kFolderTab:
          case SidebarRowKind::kRegular:
            add_tab(row.id, row.title, row.selected);
            break;
          case SidebarRowKind::kSplit:
            for (size_t i = 0; i < row.split_pane_count; ++i) {
              const auto& pane = row.split_panes[i];
              add_tab(pane.id, pane.title, pane.selected);
            }
            break;
          default:
            break;
        }
      }
    } else if (was_pinned) {
      title_bar_.tabs.clear();
    }
    spaces_.Update(rows, targets, std::move(send), native_);
    add_.Visibility(rows.empty() ? Visibility::Visible : Visibility::Collapsed);
    tabs_.Root().Visibility(rows.empty() ? Visibility::Visible
                                         : Visibility::Collapsed);
  }

  bool ConfigurePinnedSidebarPreferences(void* context,
                                         bool visible,
                                         bool right,
                                         SavePinnedSidebarPreference save) {
    if (restoring_pinned_sidebar_)
      return false;
    pending_pinned_dock_.reset();
    if (!save) {
      pinned_sidebar_save_ = nullptr;
      pinned_sidebar_context_ = nullptr;
      return true;
    }
    const bool old_visible = store_.sidebar_visible();
    const auto old_side = store_.sidebar_position();
    const auto side = right ? desktop::SidebarPosition::kRight
                            : desktop::SidebarPosition::kLeft;
    if (visible != old_visible || side != old_side) {
      restoring_pinned_sidebar_ = true;
      if (visible != old_visible)
        store_.ToggleSidebar();
      store_.SetSidebarPosition(side);
      try {
        CancelReveal();
        Resize(width_, height_, caption_inset_);
      } catch (...) {
        if (visible != old_visible)
          store_.ToggleSidebar();
        store_.SetSidebarPosition(old_side);
        try {
          Resize(width_, height_, caption_inset_);
        } catch (const hresult_error& error) {
          OutputDebugStringW(error.message().c_str());
        }
        restoring_pinned_sidebar_ = false;
        throw;
      }
      restoring_pinned_sidebar_ = false;
    }
    pinned_sidebar_context_ = context;
    pinned_sidebar_save_ = save;
    return true;
  }

  void UpdateSpacePicker(const SidebarRowDisplay* rows,
                         size_t count,
                         void* context,
                         SelectSpaceFromPicker select) {
    if (detached_window_) {
      title_bar_.spaces.clear();
      return;
    }
    for (const auto& row : std::span(rows, count)) {
      if (row.kind == SidebarRowKind::kSpace && row.selected && row.id) {
        release_.SetSpace(row.id);
        break;
      }
    }
    spaces_.SetSpaceOrder(std::span(rows, count));
    space_picker_.Update(std::span<const SidebarRowDisplay>(rows, count),
                         context, select, footer_new_tab_ && !regular_child_);
    if (footer_new_tab_ && !regular_child_)
      UpdatePinnedCreateSpace(std::span(rows, count), !!select);
    if (!menu_workspace_) {
      title_bar_.spaces.clear();
      for (const auto& row : std::span(rows, count)) {
        if (row.kind == SidebarRowKind::kSpace && select) {
          title_bar_.spaces.push_back(
              {row.title, row.selected,
               [context, select, id = std::string(row.id)] {
                 select(context, id.c_str());
               }});
        }
      }
    }
  }

  bool BindPinnedCreateMenu(
      void* context,
      QueryPinnedCreateNew query,
      CreatePinnedWorkspaceItem create,
      std::function<bool()> can_use,
      std::function<bool()> has_island_focus,
      CreatePinnedWorkspaceItem2 create_with_icon = nullptr,
      FirstPinnedProfileIconLength first_icon_length = nullptr) {
    if (detached_window_ || !footer_new_tab_ ||
        (regular_child_ && !pinned_regular_child_footer2_) ||
        (query && !context))
      return false;
    void* bound_context = query ? context : nullptr;
    if (bound_context == pinned_create_context_ &&
        query == pinned_create_query_ && create == pinned_create_action_ &&
        create_with_icon == pinned_create_action_with_icon_ &&
        first_icon_length == pinned_create_first_icon_length_) {
      return true;
    }
    pinned_create_lifetime_.reset();
    pinned_create_unloaded_.revoke();
    pinned_create_page_shield_.Close();
    ClosePinnedCreateMenu();
    if (pinned_create_dialog_) {
      const auto dialog = std::exchange(pinned_create_dialog_, nullptr);
      dialog.Hide();
      naming_presented_ = false;
      LayoutPage();
    }
    footer_new_tab_.Flyout(nullptr);
    pinned_create_context_ = bound_context;
    pinned_create_query_ = query;
    pinned_create_action_ = create;
    pinned_create_action_with_icon_ = create_with_icon;
    pinned_create_first_icon_length_ = first_icon_length;
    if (query)
      pinned_create_lifetime_ = std::make_shared<int>(0);
    const auto lifetime = std::weak_ptr<int>(pinned_create_lifetime_);
    SpaceEditor::FirstIconLength icon_length;
    if (first_icon_length) {
      icon_length = [bound_context, first_icon_length,
                     lifetime](const wchar_t* text) {
        return lifetime.expired() ? 0 : first_icon_length(bound_context, text);
      };
    }
    library_.SetFirstIconLength(icon_length);
    space_editor_.SetFirstIconLength(std::move(icon_length));
    pinned_create_can_use_ = std::move(can_use);
    const auto* label = query ? L"Create New" : L"New Tab";
    Name(footer_new_tab_, label);
    if (!query) {
      title_bar_.SetButtonHint(footer_new_tab_, L"New Tab", "newTab");
      return true;
    }
    SetButtonShortcutHint(footer_new_tab_, label, L"");

    MenuFlyout menu;
    menu.Placement(Controls::Primitives::FlyoutPlacementMode::Top);
    pinned_create_unloaded_ =
        root_.Unloaded(auto_revoke, [this, lifetime](auto&&, auto&&) {
          if (!lifetime.expired()) {
            pinned_create_page_shield_.Close();
            ClosePinnedCreateMenu();
          }
        });
    menu.Opening([this, lifetime](const auto& sender, auto&&) {
      if (lifetime.expired())
        return;
      command_bar_.FinishClosingForMenu();
      page_actions_.Retire();
      downloads_.Close();
      BuildPinnedCreateMenu(sender.template as<MenuFlyout>());
      if (pinned_create_page_visible_ &&
          !pinned_create_page_shield_.Open(false)) {
        ClosePinnedCreateMenu();
      }
    });
    menu.Opened(
        [this, lifetime, has_island_focus = std::move(has_island_focus)](
            const auto& sender, auto&&) {
          if (lifetime.expired())
            return;
          const auto opening =
              std::exchange(pinned_create_opening_serial_, std::nullopt);
          if (!opening || *opening != pinned_create_serial_)
            return;
          try {
            FocusOpenedPinnedCreateMenu(sender.template as<MenuFlyout>(),
                                        has_island_focus);
          } catch (const hresult_error& error) {
            OutputDebugStringW(error.message().c_str());
          }
        });
    menu.Closed([this, lifetime](auto&&, auto&&) {
      if (lifetime.expired())
        return;
      pinned_create_page_shield_.CloseAfterInput();
      pinned_create_opening_serial_.reset();
      const auto choice = std::exchange(pinned_create_choice_, std::nullopt);
      const auto split =
          std::exchange(pinned_create_split_ticket_, uint64_t{0});
      if (split) {
        footer_new_tab_.DispatcherQueue().TryEnqueue(
            [this, lifetime, split, serial = pinned_create_serial_] {
              if (!lifetime.expired() && serial == pinned_create_serial_ &&
                  pinned_split_actions_.can_commit &&
                  pinned_split_actions_.can_commit())
                pinned_split_actions_.commit(split);
            });
        return;
      }
      if (!choice)
        return;
      footer_new_tab_.DispatcherQueue().TryEnqueue(
          [this, lifetime, kind = *choice, serial = pinned_create_serial_,
           space = pinned_create_space_] {
            if (lifetime.expired() || serial != pinned_create_serial_ ||
                !pinned_create_can_use_() || spaces_.InlineTabRenameActive() ||
                !BrowsingFocusAvailable(true)) {
              return;
            }
            if (kind == PinnedCreateKind::kNewTab)
              Perform(Action::kNewTab);
            else
              OpenPinnedCreateDialog(kind, space, lifetime);
          });
    });
    footer_new_tab_.Flyout(menu);
    return true;
  }

  void FocusEmptyPage() {
    if (!has_page_ &&
        library_.LockedSpaceRoot().Visibility() == Visibility::Visible) {
      if (!library_.open() && !space_editor_.presented() &&
          BrowsingFocusAvailable(true))
        library_.FocusLockedSpace();
      return;
    }
    if (!has_page_)
      empty_search_.Focus(FocusState::Programmatic);
  }

  bool UpdateSpaceStyle(const SpaceStyleDisplay& style) {
    space_editor_.UpdateSaved(style);
    return !space_editor_.presented() && SetSpaceBackdrop(style);
  }

  bool SetSpaceBackdrop(const SpaceStyleDisplay& style) {
    if (style.id && library_.PreviewingSpace(style.id))
      return false;
    return background_.SetSpaceStyle(style, /*animate=*/true);
  }

  bool EnableSpaceEditorAutosave() {
    return callbacks_.edit_space_style && space_editor_.EnableAutosave();
  }

  void BindPinnedSpaceEditor(void* context,
                             CanEditPinnedSpace can_edit,
                             std::function<bool()> owns_focus) {
    pinned_space_editor_ = can_edit != nullptr;
    space_editor_.SetPinnedOwner(pinned_space_editor_ ? native_ : nullptr,
                                 std::move(owns_focus));
    if (can_edit) {
      spaces_.BindPinnedSpaceEditor([this, context, can_edit](const auto& id) {
        return space_editor_.SavedSpaceMatches(id) &&
               can_edit(context, native_, id.c_str());
      });
    } else {
      spaces_.BindPinnedSpaceEditor({});
    }
  }

  bool FinishSpaceEdit() {
    return library_.FinishSpaceEdit() && space_editor_.Finish(false);
  }

  bool SpaceAutosavePresented() const {
    return library_.SpaceAutosavePresented() ||
           (space_editor_.autosave() && space_editor_.presented());
  }

  void DeactivateSpaceEditor() {
    library_.DeactivateSpaceEditor();
    space_editor_.Deactivate();
  }

  void ShowWorkspaceStatus(const wchar_t* message) {
    spaces_.ShowStatus(message);
  }

  void OpenCommandBar(bool new_tab,
                      const wchar_t* text,
                      HWND island_owner = nullptr) {
    page_actions_.Retire();
    if (quick_view_.presented())
      return;
    space_editor_.Close();
    downloads_.Close();
    CancelReveal();
    release_idle_ = false;
    store_.ShowCommandBar(!new_tab, has_page_);
    pinned_regular_child_command_ =
        regular_child_ && native_ && island_owner == native_;
    const bool empty = std::exchange(activating_empty_, false) && new_tab &&
                       !has_page_ && !*text &&
                       empty_.Visibility() == Visibility::Visible;
    command_bar_.Open(text, regular_child_ && !has_page_, island_owner, empty);
  }

  void FocusPinnedChildCommand(std::function<bool()> can_focus) {
    if (regular_child_ && !has_page_)
      command_bar_.FocusInlineInput(std::move(can_focus));
  }

  bool RefreshPinnedChildCommand(bool full_regular = false) {
    if ((!regular_child_ && !full_regular) || !command_bar_.presented() ||
        command_bar_.composing())
      return false;
    command_bar_.RefreshResults();
    return true;
  }

  void RefreshCommandResults() { command_bar_.RefreshResults(); }
  void UpdateSplitCommandPreview(bool adding,
                                 double x,
                                 double y,
                                 double width,
                                 double height) {
    command_bar_.SetAddingSplit(adding);
    command_bar_.PreviewSplit(x, y, width, height);
  }
  void RepositionCommandScrim() {
    library_.RepositionPreview();
    if (native_ && (!IsWindowVisible(native_) || IsIconic(native_)))
      toast_.Close();
    else
      toast_.Reposition();
    page_actions_.Reposition();
    command_bar_.RepositionScrim();
    downloads_.RepositionPageShield();
    space_picker_.RepositionPageShield();
    RepositionPinnedCreatePageShield();
    space_editor_.Reposition();
    quick_view_.Reposition();
    recent_tabs_.Reposition();
    if (auto current = developer_capture_)
      current->Reposition();
  }

  void CloseCommandOverlay() {
    page_actions_.Retire();
    CloseRecentTabs();
    if (quick_view_.presented())
      CloseQuickView();
    space_editor_.Close(false);
    command_bar_.Close();
  }

  void ToggleSidebar() {
    if (library_.open() || command_bar_.presented() ||
        quick_view_.presented() || recent_tabs_.open() ||
        restoring_pinned_sidebar_ || SidebarEditorOpen())
      return;
    const bool return_to_toggle =
        store_.sidebar_visible() && SidebarOrDividerFocused();
    const bool from_title = pinned_sidebar_save_ && !regular_child_ &&
                            ChromeHasFocus() &&
                            ShortcutFocusedElement(sidebar_toggle_);
    if (pinned_sidebar_save_ &&
        !RequestPinnedSidebarPreference(PinnedSidebarPreference::kVisible,
                                        !store_.sidebar_visible())) {
      return;
    }
    downloads_.Close();
    if (callbacks_.workspace_action) {
      callbacks_.workspace_action(
          callbacks_.context, WorkspaceCommand::kSetSidebarVisible, "",
          store_.sidebar_visible() ? L"false" : L"true");
    } else {
      store_.ToggleSidebar();
    }
    CancelReveal();
    Resize(width_, height_, caption_inset_);
    if (return_to_toggle && !store_.sidebar_visible())
      return;
    if (has_page_)
      Perform(Action::kDismiss, from_title ? kRegularSidebarFocusArgument : 0);
    else if (store_.sidebar_visible())
      address_.Control().Focus(FocusState::Programmatic);
    else
      empty_search_.Focus(FocusState::Programmatic);
  }

  void SetUnloadPromptPresented(bool presented) {
    if (application_quit_key_) {
      unload_prompt_presented_ = presented;
      LayoutPage();
      return;
    }
    if (presented) {
      StopSidebarMotion(false);
      spaces_.CancelMotion();
      spaces_.CancelDrag();
      spaces_.CancelInlineTabRename();
      page_actions_.Retire();
      DeactivateSpaceEditor();
      if (!space_editor_.autosave())
        space_editor_.Close();
      downloads_.Close();
      ClosePinnedCreateMenu();
    }
    unload_prompt_presented_ = presented;
    if (presented && pinned_sidebar_pointer_)
      ResetReveal();
    LayoutPage();
  }

  bool SidebarEditorOpen() const {
    return editing_presented_ || library_.SidebarEditorPresented();
  }

  void SpaceEditorLayoutChanged() {
    // Transfer a temporary reveal from the pointer to the editor. Never
    // write a pin preference, including when an autosave refreshes the UI.
    const bool hold = !store_.sidebar_visible() && SidebarEditorOpen();
    if (std::exchange(editor_holds_sidebar_, hold) != hold) {
      CancelReveal();
      if (hold && store_.sidebar_revealed() && !sidebar_motion_ &&
          library_.SidebarEditorPresented()) {
        LayoutPage();
        return;
      }
      store_.SetSidebarRevealed(hold);
      Resize(width_, height_, caption_inset_);
      return;
    }
    LayoutPage();
  }

  void ResetReveal() {
    return_pointer_.reset();
    PreviewDrawer(0);
    library_.CancelReturn();
    const bool moving = sidebar_motion_.has_value();
    StopSidebarMotion(false);
    spaces_.CancelMotion();
    spaces_.CancelDrag();
    CancelReveal();
    if (store_.sidebar_revealed() && !SidebarEditorOpen()) {
      store_.SetSidebarRevealed(false);
      sidebar_motion_shown_.reset();
      Resize(width_, height_, caption_inset_);
    } else if (moving) {
      LayoutPage();
    }
  }

  bool DismissSidebarReveal() {
    if (store_.sidebar_visible() || SidebarEditorOpen() ||
        (!store_.sidebar_revealed() && !sidebar_motion_ && !reveal_.deadline))
      return false;
    ResetReveal();
    reveal_.Dismiss();
    return true;
  }

  void CancelFailedPinnedSidebarReveal() {
    ResetReveal();
    reveal_.Dismiss();
  }

  void PreviewDrawer(double progress, bool settle = false) {
    if (drawer_motion_) {
      drawer_motion_.Stop();
      drawer_motion_ = nullptr;
    }
    if (settle && drawer_preview_.Child() && SidebarAnimationsEnabled()) {
      drawer_motion_ =
          LibraryView::DrawerReturn(drawer_preview_, browsing_, SidebarWidth());
      drawer_motion_.Completed(
          [this, life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
              const auto& sender, auto&&) {
            if (!life.expired() && drawer_motion_ == sender)
              PreviewDrawer(0);
          });
      try {
        drawer_motion_.Begin();
        return;
      } catch (const hresult_error&) {
        drawer_motion_ = nullptr;
      }
    }
    if (progress <= 0) {
      if (!drawer_preview_.Child())
        return;
      drawer_preview_.Visibility(Visibility::Collapsed);
      drawer_preview_.Child(nullptr);
      browsing_.Opacity(1);
      drawer_width_ = 0;
    } else {
      if (!drawer_preview_.Child())
        drawer_preview_.Child(
            spaces_.DownloadsPreview(background_.command_surface()));
      drawer_width_ = 80 + SpaceSwipe::DrawerWidth(
                               SidebarWidth(),
                               library_.DownloadsWidth(width_) - 80, progress);
      drawer_preview_.Width(drawer_width_);
      drawer_preview_.Opacity(progress);
      browsing_.Opacity(1 - progress);
      drawer_preview_.Visibility(Visibility::Visible);
    }
    LayoutPage();
  }

  bool InsideSpace(Windows::Foundation::Point point) const {
    const auto viewport = spaces_.Root();
    return point.X >= 0 && point.Y >= 0 && point.X < viewport.ActualWidth() &&
           point.Y < viewport.ActualHeight();
  }

  bool CanSwipeSpace() const {
    return pinned_sidebar_pointer_ && native_ &&
           GetForegroundWindow() == native_ && IsWindowEnabled(native_) &&
           !sidebar_motion_ && !resizing_ && !application_quit_key_ &&
           library_.LockedSpaceRoot().Visibility() != Visibility::Visible &&
           (store_.sidebar_visible() || store_.sidebar_revealed()) &&
           !library_.open() && !space_editor_.presented() && !GetCapture() &&
           !spaces_.DragActive() && !spaces_.InlineTabRenameActive() &&
           BrowsingSurfaceAvailable(true, false, spaces_.FolderHoverCanYield());
  }

  // Track the divider and reveal corridor even while Chromium owns mouse input.
  void TrackSidebarPointer(double x, double y, bool pressed) {
    if (website)
      return;
    if (RetryDeferredSidebarLayout())
      return;
    const bool began_press = pressed && !pointer_pressed_ &&
                             (!pinned_sidebar_pointer_ || pointer_armed_);
    pointer_pressed_ = pressed;
    if (spaces_.Swiping()) {
      if (!pressed && CanSwipeSpace() &&
          InsideSpace(root_.TransformToVisual(spaces_.Root())
                          .TransformPoint({float(x), float(y)})))
        return;
      spaces_.CancelSpaceSwipe();
    }
    if (return_pointer_) {
      POINT point{};
      if (!pressed && GetCursorPos(&point) && point.x == return_pointer_->x &&
          point.y == return_pointer_->y)
        return;
      return_pointer_.reset();
    }
    if (SidebarEditorOpen() || !callbacks_.clip_page ||
        (!pinned_sidebar_pointer_ &&
         (command_bar_.presented() || unload_prompt_presented_ ||
          naming_presented_ || editing_presented_))) {
      return;
    }
    const double edge = LeftSidebar() ? x : width_ - x;
    if (pinned_sidebar_pointer_) {
      const bool blocked = !IsWindowEnabled(native_) ||
                           GetForegroundWindow() != native_ ||
                           !BrowsingFocusAvailable(true);
      if (blocked) {
        reveal_.Hold(store_.sidebar_revealed());
        StopPinnedSidebarResize();
        return;
      }
      pointer_armed_ = !pressed;
    }
    if (!store_.sidebar_visible() &&
        (pressed || GetCapture() || ShortcutMenuOpen(root_) ||
         ((GetAsyncKeyState(VK_RBUTTON) | GetAsyncKeyState(VK_MBUTTON) |
           GetAsyncKeyState(VK_XBUTTON1) | GetAsyncKeyState(VK_XBUTTON2)) &
          0x8000))) {
      reveal_.Hold(store_.sidebar_revealed());
      return;
    }
    if (store_.sidebar_visible()) {
      const double outer = SidebarWidth();
      const bool over_divider =
          !sidebar_motion_ &&
          edge >= outer - appearance::kSidebarDividerWidth && edge < outer &&
          y >= title_height_ && y < height_;
      if (over_divider && began_press &&
          (!pinned_sidebar_pointer_ || !GetCapture())) {
        resizing_ = true;
        resize_origin_ = edge;
        resize_start_ = store_.sidebar_width();
      }
      if (!pressed)
        resizing_ = false;
      divider_.Background(over_divider || resizing_
                              ? background_.style().divider()
                              : background_.style().clear());
      if (resizing_) {
        const double old_width = store_.sidebar_width();
        store_.SetSidebarWidth(resize_start_ + edge - resize_origin_);
        if (!pinned_sidebar_pointer_ || old_width != store_.sidebar_width())
          Resize(width_, height_, caption_inset_);
      }
      return;
    }
    if (spaces_.InlineTabRenameActive() || spaces_.DragActive() ||
        (store_.sidebar_revealed() && SidebarKeyboardFocus())) {
      reveal_.Hold(store_.sidebar_revealed());
      return;
    }
    const double corridor = store_.sidebar_revealed() ? SidebarWidth() : 8;
    const bool over =
        edge >= -24 && edge < corridor && y >= title_height_ && y < height_ + 8;
    if (reveal_.Ready(over, SidebarReveal::Clock::now()) &&
        over != store_.sidebar_revealed()) {
      store_.SetSidebarRevealed(over);
      Resize(width_, height_, caption_inset_);
    }
  }

  void Resize(double width, double height, double caption_inset) {
    PresentForeignTabCue(nullptr);
    width_ = width;
    height_ = height;
    caption_inset_ = caption_inset;
    const bool left = LeftSidebar();
    const bool shown = store_.sidebar_visible() || store_.sidebar_revealed();
    spaces_.FolderResize(width, height, left);
    if (!shown) {
      spaces_.FolderDismiss();
      spaces_.CancelInlineTabRename();
      space_picker_.CloseSpaceSettings();
    }
    const double sidebar_width = SidebarWidth();
    sidebar_.Width(sidebar_width);
    sidebar_.HorizontalAlignment(left ? HorizontalAlignment::Left
                                      : HorizontalAlignment::Right);
    sidebar_.Margin({0, 0, 0, 0});
    sidebar_host_.Width(sidebar_width);
    sidebar_host_.HorizontalAlignment(left ? HorizontalAlignment::Left
                                           : HorizontalAlignment::Right);
    sidebar_host_.Margin({0, title_height_, 0, 0});
    PresentSidebar(shown, left, sidebar_width);
    spaces_.SetLeft(left);
    downloads_.SetLeft(left);
    sidebar_icon_scale_.ScaleX(left ? 1 : -1);
    if (footer_new_tab_) {
      Grid::SetColumn(footer_new_tab_, left ? 2 : 0);
      if (callbacks_.download_action)
        Grid::SetColumn(downloads_.Control(), left ? 0 : 2);
    }
    if (!shown) {
      downloads_.Close();
      ClosePinnedCreateMenu();
    }
    const auto label =
        store_.sidebar_visible() ? L"Hide Sidebar" : L"Show Sidebar";
    Name(sidebar_toggle_, label);
    Automation::AutomationProperties::SetItemStatus(
        sidebar_toggle_, !shown                      ? L"Hidden"
                         : !store_.sidebar_visible() ? L"Temporarily shown"
                         : left                      ? L"Docked left"
                                                     : L"Docked right");
    Automation::AutomationProperties::SetItemStatus(
        divider_, to_hstring(static_cast<int>(std::round(
                      sidebar_width - appearance::kSidebarDividerWidth))) +
                      L" DIPs");
    ToolTipService::SetToolTip(sidebar_toggle_, box_value(label));
    divider_.HorizontalAlignment(left ? HorizontalAlignment::Left
                                      : HorizontalAlignment::Right);
    const double divider_position =
        std::max(0.0, sidebar_width - appearance::kSidebarDividerWidth);
    divider_.Margin(left ? Thickness{divider_position, title_height_, 0, 0}
                         : Thickness{0, title_height_, divider_position, 0});
    divider_.Visibility(!sidebar_motion_ && store_.sidebar_visible()
                            ? Visibility::Visible
                            : Visibility::Collapsed);
    command_bar_.Resize(width, height);
    space_editor_.Layout(width, height, shown ? sidebar_width : 0, left);
    recent_tabs_.Resize(width, height);
    LayoutPage();
  }

  std::vector<FrameworkElement> TitleControls() const {
    return title_bar_.Controls();
  }

  void SetCaptionMetrics(double left, double height) {
    left_caption_inset_ = left;
    title_height_ = std::max(double(kCaptionHeight), height);
  }

 private:
  friend struct SidebarSpacesTest;

  void SetSidebarInteraction(bool shown) {
    sidebar_host_.IsHitTestVisible(shown);
    sidebar_.IsHitTestVisible(shown);
    if (!shown)
      update_ready_.Collapse();
    sidebar_host_.IsEnabled(shown);
    Automation::AutomationProperties::SetAccessibilityView(
        sidebar_host_, shown ? Automation::Peers::AccessibilityView::Content
                             : Automation::Peers::AccessibilityView::Raw);
  }

  bool ChromeHasFocus() const {
    if (!root_.XamlRoot() || !native_ || GetForegroundWindow() != native_ ||
        !IsWindowEnabled(native_) ||
        GetWindowThreadProcessId(native_, nullptr) != GetCurrentThreadId())
      return false;
    const HWND focus = GetFocus();
    if (!focus || GetAncestor(focus, GA_ROOT) != native_ ||
        GetWindowThreadProcessId(focus, nullptr) != GetCurrentThreadId())
      return false;
    wchar_t name[64]{};
    return focus == native_ ||
           (GetClassNameW(focus, name, 64) &&
            (std::wstring_view(name) == L"InputSiteWindowClass" ||
             std::wstring_view(name) ==
                 L"Microsoft.UI.Content.DesktopChildSiteBridge"));
  }

  bool SidebarOrDividerFocused() const {
    return ChromeHasFocus() && (ShortcutFocusedElement(sidebar_host_) ||
                                ShortcutFocusedElement(divider_));
  }

  bool SidebarKeyboardFocus() const {
    if (!ChromeHasFocus())
      return false;
    const auto control =
        ShortcutFocusedElement(sidebar_host_).try_as<Control>();
    // Rename and Return restore the row with programmatic focus.
    if (!control)
      return false;
    const auto state = control.FocusState();
    return state == FocusState::Keyboard || state == FocusState::Programmatic;
  }

  void StopSidebarMotion(bool publish_layout = true) {
    const bool held = sidebar_motion_.has_value();
    ++sidebar_motion_generation_;
    sidebar_rendering_.revoke();
    sidebar_motion_.reset();
    sidebar_offset_.X(0);
    sidebar_.Opacity(1);
    divider_.Visibility(store_.sidebar_visible() ? Visibility::Visible
                                                 : Visibility::Collapsed);
    const bool shown = store_.sidebar_visible() || store_.sidebar_revealed();
    sidebar_.Visibility(shown ? Visibility::Visible : Visibility::Collapsed);
    SetSidebarInteraction(shown);
    if (held && publish_layout)
      LayoutPage();
  }

  void RenderSidebarFrame() {
    // Publishing a frame while a popup blocks page presentation would hide
    // the native child. Keep the last painted geometry until admission
    // returns, then settle once without replaying the rest of the slide.
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    const auto generation = sidebar_motion_generation_;
    const bool admitted = !has_page_ || CanPresentRegularPages();
    if (life.expired() || generation != sidebar_motion_generation_ ||
        !sidebar_motion_)
      return;
    if (!admitted) {
      sidebar_motion_->deferred = true;
      return;
    }
    const auto previous = sidebar_motion_->current;
    if (sidebar_motion_->deferred ||
        !sidebar_motion_->Advance(SidebarSlide::Clock::now())) {
      StopSidebarMotion();
      return;
    }
    const auto frame = sidebar_motion_->current;
    if (previous.opacity != frame.opacity)
      sidebar_.Opacity(frame.opacity);
    if (previous.inset == frame.inset && previous.clip == frame.clip)
      return;
    sidebar_offset_.X(
        frame.Offset(sidebar_motion_width_, sidebar_motion_left_));
    LayoutPage();
  }

  void PresentSidebar(bool shown, bool left, double width) {
    spaces_.SetScrollPresented(shown);
    const UINT dpi = native_ ? GetDpiForWindow(native_) : 96;
    const bool owner_changed =
        sidebar_motion_left_ != left || sidebar_motion_owner_width_ != width_ ||
        sidebar_motion_height_ != height_ || sidebar_motion_dpi_ != dpi;
    const bool geometry = owner_changed || sidebar_motion_width_ != width;
    if (owner_changed && sidebar_motion_shown_) {
      // Never keep a drag origin or a delayed reveal in obsolete screen units.
      StopPinnedSidebarResize();
      reveal_.Hold(store_.sidebar_revealed());
    }
    const bool changed =
        !sidebar_motion_shown_ || *sidebar_motion_shown_ != shown;
    const bool was_shown = sidebar_motion_shown_.value_or(false);
    const bool was_pinned = sidebar_motion_pinned_;
    sidebar_motion_pinned_ = store_.sidebar_visible();
    sidebar_motion_left_ = left;
    sidebar_motion_width_ = width;
    sidebar_motion_owner_width_ = width_;
    sidebar_motion_height_ = height_;
    sidebar_motion_dpi_ = dpi;
    const bool first = !sidebar_motion_shown_;
    if (changed && !shown) {
      spaces_.InterruptReveal();
      if (SidebarOrDividerFocused())
        sidebar_toggle_.Focus(FocusState::Programmatic);
    }
    sidebar_motion_shown_ = shown;
    const bool fade = !SidebarAnimationsEnabled();
    if (geometry || first || restoring_pinned_sidebar_ ||
        (fade && (was_pinned || sidebar_motion_pinned_ ||
                  (sidebar_motion_ && !sidebar_motion_->Overlay()))) ||
        library_.open() || command_bar_.presented() ||
        quick_view_.presented() || recent_tabs_.open() ||
        unload_prompt_presented_ || naming_presented_ || editing_presented_ ||
        SidebarEditorOpen()) {
      if (geometry)
        spaces_.CancelMotion();
      StopSidebarMotion(false);
      return;
    }
    if (!changed && was_pinned == sidebar_motion_pinned_)
      return;
    const auto initial = sidebar_motion_
                             ? sidebar_motion_->current
                             : SidebarFrame::For(width, was_shown, was_pinned);
    ++sidebar_motion_generation_;
    sidebar_rendering_.revoke();
    if (!shown)
      spaces_.CancelMotion();
    try {
      sidebar_motion_.emplace(
          initial, SidebarFrame::For(width, shown, sidebar_motion_pinned_),
          fade);
      sidebar_offset_.X(sidebar_motion_->current.Offset(width, left));
      sidebar_.Opacity(sidebar_motion_->current.opacity);
      sidebar_.Visibility(Visibility::Visible);
      SetSidebarInteraction(shown);
      sidebar_rendering_ = CompositionTarget::Rendering(
          auto_revoke, [this, generation = sidebar_motion_generation_,
                        life = std::weak_ptr<int>(sidebar_motion_lifetime_)](
                           auto&&, auto&&) {
            if (life.expired() || generation != sidebar_motion_generation_ ||
                !sidebar_motion_)
              return;
            RenderSidebarFrame();
          });
    } catch (const hresult_error&) {
      StopSidebarMotion(false);
    } catch (...) {
      StopSidebarMotion(false);
      throw;
    }
  }

  void MoveSidebar(desktop::SidebarPosition side) {
    spaces_.CancelMotion();
    StopSidebarMotion();
    store_.SetSidebarPosition(side);
    CancelReveal();
    Resize(width_, height_, caption_inset_);
  }

  bool RequestPinnedSidebarPreference(PinnedSidebarPreference preference,
                                      bool value) {
    return !restoring_pinned_sidebar_ && native_ &&
           GetForegroundWindow() == native_ && IsWindowEnabled(native_) &&
           BrowsingFocusAvailable(true) &&
           pinned_sidebar_save_(pinned_sidebar_context_, native_, preference,
                                value);
  }

  double SidebarWidth() const {
    return std::min(store_.sidebar_width(), std::max(0.0, width_ - 160.0)) +
           appearance::kSidebarDividerWidth;
  }

  bool LeftSidebar() const {
    return store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  }

  void Perform(Action action, size_t index = 0) {
    release_idle_ = false;
    // A native reader has no navigable address. Treat Location like New
    // Tab and keep the reader selected until a tab actually opens.
    if (action == Action::kLocation && release_.selected())
      action = Action::kNewTab;
    if (action == Action::kSelect)
      release_.Browse();
    if (action == Action::kReload && index == kRegularExplicitReloadArgument &&
        (!CanUsePageHistory() ||
         (native_ &&
          (GetForegroundWindow() != native_ || !IsWindowVisible(native_) ||
           !IsWindowEnabled(native_))))) {
      return;
    }
    if (regular_child_ &&
        (action == Action::kDevTools || action == Action::kClose ||
         (action == Action::kNewTab && has_page_ &&
          (!pinned_regular_child_footer2_ || !native_ ||
           GetForegroundWindow() != native_ || !IsWindowVisible(native_) ||
           !IsWindowEnabled(native_) || !BrowsingFocusAvailable(true)))))
      return;
    callbacks_.action(callbacks_.context, action, index);
  }

  bool CanActOnPinnedRegularChildFooter(
      bool allow_downloads_popup = false) const {
    return regular_child_ && native_ && GetForegroundWindow() == native_ &&
           IsWindowVisible(native_) && IsWindowEnabled(native_) &&
           (store_.sidebar_visible() || store_.sidebar_revealed()) &&
           (allow_downloads_popup ? !command_bar_.presented() &&
                                        CanActOnPinnedRegularChildDownloads()
                                  : BrowsingFocusAvailable(true));
  }

  void BuildPinnedFooter(bool regular_child) {
    Grid pinned_footer;
    pinned_footer.Height(36);
    pinned_footer.Margin({12, 0, 12, 8});
    for (int column = 0; column < 3; ++column) {
      ColumnDefinition definition;
      if (column != 1)
        definition.Width({28, GridUnitType::Pixel});
      pinned_footer.ColumnDefinitions().Append(definition);
    }
    const auto spaces = space_picker_.Strip();
    Grid::SetColumn(spaces, 1);
    footer_new_tab_ =
        NavigationButton(L"New Tab", L"\uE710", Action::kNewTab, regular_child);
    title_bar_.SetButtonHint(footer_new_tab_, L"New Tab", "newTab");
    footer_new_tab_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(footer_new_tab_, 2);
    if ((!regular_child || pinned_regular_child_footer2_) &&
        callbacks_.download_action) {
      const auto downloads = downloads_.Control();
      downloads.VerticalAlignment(VerticalAlignment::Center);
      pinned_footer.Children().Append(downloads);
    }
    pinned_footer.Children().Append(spaces);
    pinned_footer.Children().Append(footer_new_tab_);
    footer_.Child(pinned_footer);
  }

  void UpdatePinnedCreateSpace(std::span<const SidebarRowDisplay> projection,
                               bool available) {
    const auto selected = std::ranges::find_if(projection, [](const auto& row) {
      return row.kind == SidebarRowKind::kSpace && row.selected && row.id;
    });
    std::string space =
        available && selected != projection.end() ? selected->id : "";
    if (space != pinned_create_space_) {
      pinned_create_space_ = std::move(space);
      ClosePinnedCreateMenu();
      if (command_bar_.empty_search() || activating_empty_) {
        // A prepared quit may suspend dismissal until a later veto. Even
        // switching away and back must retire the old draft.
        empty_search_retired_ = true;
        if (command_bar_.empty_search() && !application_quit_key_)
          command_bar_.Dismiss(false, false);
      }
    }
  }

  void FocusOpenedPinnedCreateMenu(
      const MenuFlyout& menu,
      const std::function<bool()>& has_island_focus) {
    if (!pinned_create_query_ || !pinned_create_context_ ||
        !pinned_create_can_use_() || !footer_new_tab_ ||
        footer_new_tab_.Flyout() != menu ||
        !(store_.sidebar_visible() || store_.sidebar_revealed()) ||
        !CanShowRecentTabs() || recent_tabs_.open() || library_.open() ||
        page_actions_.open() || spaces_.InlineTabRenameActive() ||
        !has_island_focus()) {
      return;
    }
    const auto xaml = footer_new_tab_.XamlRoot();
    if (!xaml ||
        Input::FocusManager::GetFocusedElement(xaml) != footer_new_tab_)
      return;

    for (const auto& entry : menu.Items()) {
      const auto item = entry.try_as<MenuFlyoutItem>();
      if (!item || !item.IsEnabled() ||
          item.Visibility() != Visibility::Visible) {
        continue;
      }
      // The Island can leave logical focus on the button that opened the menu.
      const auto menu_root = item.XamlRoot();
      if (item.IsLoaded() && menu_root &&
          (menu_root == xaml ||
           !Input::FocusManager::GetFocusedElement(menu_root))) {
        item.Focus(FocusState::Programmatic);
      }
      return;
    }
  }

  void ClosePinnedCreateMenu(bool focus = false) {
    InvalidatePinnedCreateMenu();
    pinned_create_page_shield_.CloseAfterInput();
    const auto menu = footer_new_tab_ ? footer_new_tab_.Flyout() : nullptr;
    if (!menu)
      return;
    const auto lifetime = std::weak_ptr<int>(pinned_create_lifetime_);
    const auto serial = pinned_create_serial_;
    const bool restore = focus && !lifetime.expired() &&
                         pinned_create_can_use_ && pinned_create_can_use_();
    menu.Hide();
    if (restore && !lifetime.expired() && serial == pinned_create_serial_ &&
        footer_new_tab_.Flyout() == menu && pinned_create_can_use_()) {
      footer_new_tab_.Focus(FocusState::Programmatic);
    }
  }

  void DeactivatePinnedCreateMenu() {
    const auto menu = footer_new_tab_ ? footer_new_tab_.Flyout() : nullptr;
    if (!menu || !menu.IsOpen())
      return;
    const auto lifetime = std::weak_ptr<int>(pinned_create_lifetime_);
    const auto serial = pinned_create_serial_;
    const auto check = [this, lifetime, serial] {
      if (lifetime.expired() || serial != pinned_create_serial_)
        return;
      const auto foreground = GetForegroundWindow();
      DWORD process = 0;
      const auto thread = GetWindowThreadProcessId(foreground, &process);
      const bool owned =
          foreground == native_ ||
          (process == GetCurrentProcessId() && thread == GetCurrentThreadId() &&
           (GetWindow(foreground, GW_OWNER) == native_ ||
            GetAncestor(foreground, GA_ROOTOWNER) == native_));
      if (!owned || !IsWindowVisible(native_) || !IsWindowEnabled(native_))
        ClosePinnedCreateMenu();
    };
    // The existing Activated callback can precede the foreground HWND update.
    if (!footer_new_tab_.DispatcherQueue().TryEnqueue(check))
      ClosePinnedCreateMenu();
  }

  void SetPinnedCreatePageBounds(RECT bounds, bool visible) {
    space_picker_.SetPageBounds(bounds, visible);
    pinned_create_page_visible_ = visible;
    pinned_create_page_shield_.SetClientBounds(bounds);
    if (!visible && pinned_create_page_shield_.visible()) {
      ClosePinnedCreateMenu();
      return;
    }
    const auto menu = footer_new_tab_ ? footer_new_tab_.Flyout() : nullptr;
    if (visible && menu && menu.IsOpen() &&
        !pinned_create_page_shield_.visible()) {
      ClosePinnedCreateMenu();
      return;
    }
    RepositionPinnedCreatePageShield();
  }

  void RepositionPinnedCreatePageShield() {
    if (pinned_create_page_shield_.visible() &&
        !pinned_create_page_shield_.Place()) {
      ClosePinnedCreateMenu();
    }
  }

  void InvalidatePinnedCreateMenu() {
    pinned_create_split_ticket_ = 0;
    ++pinned_create_serial_;
    pinned_create_opening_serial_.reset();
    pinned_create_choice_.reset();
  }

  void BuildPinnedCreateMenu(const MenuFlyout& menu) {
    InvalidatePinnedCreateMenu();
    pinned_create_opening_serial_ = pinned_create_serial_;
    auto items = menu.Items();
    items.Clear();
    const auto append = [&](PinnedCreateKind kind, const wchar_t* title) {
      MenuFlyoutItem item;
      item.Text(title);
      if (kind == PinnedCreateKind::kNewTab)
        title_bar_.SetMenuHint(item, "newTab", L"Ctrl+T");
      else if (kind == PinnedCreateKind::kFolder)
        title_bar_.SetMenuHint(item, "newFolder");
      else if (kind == PinnedCreateKind::kSpace)
        title_bar_.SetMenuHint(item, "newSpace");
      else if (kind == PinnedCreateKind::kProfile)
        title_bar_.SetMenuHint(item, "newProfile");
      item.Click([this, kind, serial = pinned_create_serial_,
                  lifetime = std::weak_ptr<int>(pinned_create_lifetime_)](
                     auto&&, auto&&) {
        if (!lifetime.expired() && serial == pinned_create_serial_)
          pinned_create_choice_ = kind;
      });
      items.Append(item);
    };
    append(PinnedCreateKind::kNewTab, L"New Tab");
    if (pinned_split_actions_.query &&
        pinned_split_actions_.query("", 0, PinnedSplitAction::kAddPane, "")) {
      MenuFlyoutItem split;
      split.Text(L"Add a Tab to Split View…");
      title_bar_.SetMenuHint(split, "addSplit");
      split.Click([this, serial = pinned_create_serial_,
                   lifetime = std::weak_ptr<int>(pinned_create_lifetime_)](
                      auto&&, auto&&) {
        if (!lifetime.expired() && serial == pinned_create_serial_ &&
            pinned_split_actions_.prepare)
          pinned_create_split_ticket_ = pinned_split_actions_.prepare(
              "", 0, PinnedSplitAction::kAddPane, "");
      });
      items.Append(split);
    }
    if (pinned_create_space_.empty())
      return;
    const uint32_t options = pinned_create_query_(
        pinned_create_context_, pinned_create_space_.c_str(), nullptr, nullptr);
    if (options & static_cast<uint32_t>(PinnedCreateKind::kFolder))
      append(PinnedCreateKind::kFolder, L"New Folder…");
    if (options & static_cast<uint32_t>(PinnedCreateKind::kSpace))
      append(PinnedCreateKind::kSpace, L"New Space…");
    if (options & static_cast<uint32_t>(PinnedCreateKind::kProfile))
      append(PinnedCreateKind::kProfile, L"New Profile…");
  }

  static bool HasPinnedCreateText(std::wstring_view text) {
    // Match AvenCore's Foundation whitespacesAndNewlines, including U+200B.
    constexpr std::wstring_view whitespace =
        L"\t\n\v\f\r \u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004"
        L"\u2005\u2006\u2007\u2008\u2009\u200a\u200b\u2028\u2029\u202f"
        L"\u205f\u3000";
    return text.find_first_not_of(whitespace) != std::wstring_view::npos;
  }

  void OpenPinnedCreateDialog(
      PinnedCreateKind kind,
      const std::string& space,
      const std::weak_ptr<int>& lifetime,
      std::function<bool(const wchar_t*, const wchar_t*)> assigned_profile =
          {}) {
    if (kind == PinnedCreateKind::kSpace && library_.SpacesManagerBound()) {
      library_.NewSpace(space);
      return;
    }
    if (space.empty() || space != pinned_create_space_)
      return;
    const auto bit = static_cast<uint32_t>(kind);
    const bool new_space = kind == PinnedCreateKind::kSpace;
    const auto xaml = root_.XamlRoot();
    if (!xaml)
      return;
    struct Profile {
      std::string id;
      std::wstring name;
      bool current;
    };
    std::vector<Profile> profiles;
    VisitPinnedCreateProfile visit = nullptr;
    if (new_space) {
      visit = [](void* context, const char* id, const wchar_t* name,
                 bool current) {
        if (id && *id && name)
          static_cast<std::vector<Profile>*>(context)->push_back(
              {id, name, current});
      };
    }
    const auto options =
        pinned_create_query_(pinned_create_context_, space.c_str(),
                             new_space ? &profiles : nullptr, visit);
    if (!(options & bit) ||
        (new_space &&
         std::ranges::count(profiles, true, &Profile::current) != 1))
      return;

    ContentDialog dialog;
    dialog.XamlRoot(xaml);
    dialog.Title(box_value(kind == PinnedCreateKind::kFolder ? L"New Folder"
                           : new_space                       ? L"New Space"
                                                             : L"New Profile"));
    winui::AvenPrompt::Decorate(dialog, PromptKind::kNormal, true);
    TextBox input;
    Name(input, L"Name");
    input.Header(box_value(L"Name"));
    StackPanel form;
    form.Spacing(8);
    form.Children().Append(input);
    ComboBox picker{nullptr};
    if (new_space) {
      picker = ComboBox();
      Name(picker, L"Profile");
      picker.Header(box_value(L"Profile"));
      for (size_t index = 0; index < profiles.size(); ++index) {
        picker.Items().Append(box_value(hstring(profiles[index].name)));
        if (profiles[index].current)
          picker.SelectedIndex(static_cast<int>(index));
      }
      form.Children().Append(picker);
    }
    const auto icon_bit = static_cast<uint32_t>(PinnedCreateKind::kProfileIcon);
    std::shared_ptr<IconPicker> profile_icon;
    if (kind == PinnedCreateKind::kProfile && (options & icon_bit) &&
        pinned_create_first_icon_length_) {
      profile_icon = IconPicker::Create(L"", L"Use Default");
      const auto emoji = profile_icon->emoji;
      Name(emoji, L"Emoji (optional)");
      emoji.MaxLength(64);
      const auto composing = std::make_shared<bool>(false);
      const auto limit = [this, lifetime](const TextBox& field) {
        if (lifetime.expired())
          return;
        const auto text = field.Text();
        const auto value = std::wstring_view(text);
        if (value.empty() || value.find(L'\0') != std::wstring_view::npos)
          return;
        const auto length = pinned_create_first_icon_length_(
            pinned_create_context_, text.c_str());
        if (length && length < value.size())
          field.Text(hstring(value.substr(0, length)));
      };
      input.TextCompositionStarted(
          [composing](auto&&, auto&&) { *composing = true; });
      input.TextCompositionEnded(
          [composing](auto&&, auto&&) { *composing = false; });
      dialog.PrimaryButtonClick(
          [composing, profile_icon](auto&&, const auto& event) {
            if (*composing || profile_icon->EmojiPopupOpen())
              event.Cancel(true);
          });
      emoji.TextCompositionStarted(
          [composing](auto&&, auto&&) { *composing = true; });
      emoji.TextCompositionEnded(
          [composing, limit](const TextBox& field, auto&&) {
            *composing = false;
            limit(field);
          });
      emoji.TextChanged([composing, limit](const auto& sender, auto&&) {
        if (!*composing)
          limit(sender.template as<TextBox>());
      });
      form.Children().Append(profile_icon->view);
    }
    if (assigned_profile) {
      TextBlock notice;
      notice.Text(
          L"This Space's tabs will reopen in the new Profile, with "
          L"separate cookies and logins.");
      notice.TextWrapping(TextWrapping::Wrap);
      notice.Foreground(background_.style().secondary());
      form.Children().Append(notice);
    }
    dialog.Content(form);
    dialog.PrimaryButtonText(L"Create");
    dialog.CloseButtonText(L"Cancel");
    dialog.DefaultButton(ContentDialogButton::Primary);
    dialog.IsPrimaryButtonEnabled(false);
    input.TextChanged([weak = make_weak(dialog)](const auto& sender, auto&&) {
      if (const auto current = weak.get()) {
        const auto name = sender.template as<TextBox>().Text();
        current.IsPrimaryButtonEnabled(
            std::wstring_view(name).find(L'\0') == std::wstring_view::npos &&
            HasPinnedCreateText(std::wstring_view(name)));
      }
    });
    dialog.Opened([weak = make_weak(input)](auto&&, auto&&) {
      if (const auto field = weak.get())
        field.Focus(FocusState::Programmatic);
    });
    downloads_.Close();
    spaces_.CancelDrag();
    pinned_create_dialog_ = dialog;
    naming_presented_ = true;
    LayoutPage();
    try {
      dialog.Closed([this, lifetime, kind, bit, icon_bit, space, input, picker,
                     serial = pinned_create_serial_, profile_icon,
                     assigned_profile = std::move(assigned_profile),
                     profiles = std::move(profiles)](
                        auto&&, const ContentDialogClosedEventArgs& args) {
        if (lifetime.expired())
          return;
        pinned_create_dialog_ = nullptr;
        naming_presented_ = false;
        LayoutPage();
        if (lifetime.expired() || !pinned_create_can_use_())
          return;
        // A later menu opening owns its focus while this dialog finishes
        // closing.
        if (serial == pinned_create_serial_)
          footer_new_tab_.Focus(FocusState::Programmatic);
        if (lifetime.expired() || args.Result() != ContentDialogResult::Primary)
          return;
        const int index = picker ? picker.SelectedIndex() : -1;
        if (picker &&
            (index < 0 || static_cast<size_t>(index) >= profiles.size())) {
          return;
        }
        const auto name = input.Text();
        const auto icon = profile_icon ? profile_icon->Value() : hstring{};
        const auto name_view = std::wstring_view(name);
        const auto icon_view = std::wstring_view(icon);
        const bool has_icon = HasPinnedCreateText(icon_view);
        bool created = false;
        if (space == pinned_create_space_ && BrowsingFocusAvailable(true) &&
            name_view.find(L'\0') == std::wstring_view::npos &&
            HasPinnedCreateText(name_view)) {
          const auto options = pinned_create_query_(
              pinned_create_context_, space.c_str(), nullptr, nullptr);
          const char* profile = picker ? profiles[index].id.c_str() : nullptr;
          const bool valid_icon =
              !has_icon ||
              ((options & icon_bit) &&
               icon_view.find(L'\0') == std::wstring_view::npos &&
               (IconPreset(icon_view) ||
                pinned_create_first_icon_length_(pinned_create_context_,
                                                 icon.c_str()) == icon.size()));
          if ((options & bit) && valid_icon) {
            if (assigned_profile) {
              created = assigned_profile(name.c_str(),
                                         has_icon ? icon.c_str() : nullptr);
            } else if (pinned_create_action_with_icon_) {
              created = pinned_create_action_with_icon_(
                  pinned_create_context_, kind, space.c_str(), profile,
                  name.c_str(), has_icon ? icon.c_str() : nullptr);
            } else {
              created =
                  pinned_create_action_(pinned_create_context_, kind,
                                        space.c_str(), profile, name.c_str());
            }
          }
        }
        if (!created && !lifetime.expired() && pinned_create_can_use_())
          ShowWorkspaceStatus(L"Could not create this item.");
      });
      dialog.ShowAsync();
    } catch (const hresult_error&) {
      pinned_create_dialog_ = nullptr;
      naming_presented_ = false;
      LayoutPage();
      if (pinned_create_can_use_())
        footer_new_tab_.Focus(FocusState::Programmatic);
    }
  }

  Button NavigationButton(const wchar_t* title,
                          const wchar_t* icon,
                          Action action,
                          bool child_footer = false) {
    auto button = background_.style().MakeButton(title, true);
    button.Content(Glyph(icon));
    button.IsEnabledChanged([](const auto& sender, const auto&) {
      const auto button = sender.template as<Button>();
      button.Opacity(button.IsEnabled() ? 1 : 0.42);
    });
    button.Click([this, action, child_footer](const auto& sender, auto&&) {
      if (pinned_create_query_ && action == Action::kNewTab &&
          sender.template as<Button>() == footer_new_tab_) {
        return;
      }
      if (!child_footer || CanActOnPinnedRegularChildFooter())
        Perform(action);
    });
    return button;
  }

  void OpenSpaceEditor(const Button& anchor,
                       SpaceEditor::Entry entry = SpaceEditor::Entry::kName) {
    if (!callbacks_.workspace_action && !spaces_.pinned())
      return;
    if (command_bar_.presented() || unload_prompt_presented_ ||
        naming_presented_ || quick_view_.presented() || recent_tabs_.open())
      return;
    if (spaces_.pinned() &&
        (!pinned_space_editor_ || !native_ ||
         GetForegroundWindow() != native_ || !IsWindowEnabled(native_) ||
         !BrowsingFocusAvailable(true))) {
      return;
    }
    downloads_.Close();
    if (callbacks_.dismiss_find)
      callbacks_.dismiss_find(callbacks_.context);
    CancelReveal();
    if (library_.SpacesManagerBound()) {
      library_.EditSidebarSpace(
          spaces_, anchor, entry,
          !store_.sidebar_visible() && !store_.sidebar_revealed());
      return;
    }
    space_editor_.Open(anchor, entry);
  }

  MenuFlyout MakeSpaceSettingsMenu(const Button& anchor,
                                   const std::string& space,
                                   const std::weak_ptr<int>& lifetime,
                                   std::function<bool()> current) {
    if (library_.SpacesManagerBound())
      return library_.SpacesSettingsMenu(
          space, anchor, [lifetime, current = std::move(current)] {
            return !lifetime.expired() && current();
          });
    MenuFlyout menu;
    MenuFlyoutItem edit;
    edit.Text(L"Edit Space…");
    menu.Items().Append(edit);
    MenuFlyoutSubItem profiles;
    profiles.Text(L"Set Profile");
    menu.Items().Append(profiles);
    struct Choice {
      enum class Kind { kEdit, kExisting, kNew } kind;
      std::string profile;
    };
    const auto chosen = std::make_shared<std::optional<Choice>>();
    const auto ticket = std::make_shared<uint64_t>(0);
    const auto weak_anchor = make_weak(anchor);
    const auto weak_menu = make_weak(menu);
    const auto opening_lifetime = std::make_shared<std::shared_ptr<int>>();
    edit.Click([lifetime, current, chosen, weak_menu](auto&&, auto&&) {
      const auto menu = weak_menu.get();
      if (!lifetime.expired() && menu && menu.IsOpen() && current())
        *chosen = Choice{Choice::Kind::kEdit, {}};
    });
    menu.Opening([this, lifetime, current, chosen, ticket, space,
                  opening_lifetime, weak_menu, edit = make_weak(edit),
                  profiles = make_weak(profiles)](auto&&, auto&&) {
      *opening_lifetime = std::make_shared<int>(0);
      const auto opening = std::weak_ptr<int>(*opening_lifetime);
      chosen->reset();
      *ticket = 0;
      const bool available = !lifetime.expired() && current();
      if (const auto item = edit.get())
        item.IsEnabled(available);
      const auto submenu = profiles.get();
      if (!submenu)
        return;
      submenu.Items().Clear();
      submenu.IsEnabled(false);
      if (!available)
        return;
      std::vector<PinnedCreateProfileRow> rows;
      const uint64_t queried = space_profile_query_(
          space_profile_context_, native_, space.c_str(), &rows,
          [](void* context, const char* id, const wchar_t* name,
             bool selected) {
            if (id && *id && name)
              static_cast<std::vector<PinnedCreateProfileRow>*>(context)
                  ->push_back({id, name, selected});
          });
      if (lifetime.expired() || opening.expired() || !current())
        return;
      *ticket = queried;
      const bool valid =
          *ticket &&
          std::ranges::count(rows, true, &PinnedCreateProfileRow::current) == 1;
      submenu.IsEnabled(valid);
      if (!valid)
        return;
      for (const auto& row : rows) {
        ToggleMenuFlyoutItem item;
        item.Text(row.name);
        item.IsChecked(row.current);
        item.Click([lifetime, current, chosen, opening, weak_menu, id = row.id,
                    selected = row.current](auto&&, auto&&) {
          const auto menu = weak_menu.get();
          if (!lifetime.expired() && !opening.expired() && menu &&
              menu.IsOpen() && current() && !selected)
            *chosen = Choice{Choice::Kind::kExisting, id};
        });
        submenu.Items().Append(item);
      }
      submenu.Items().Append(MenuFlyoutSeparator());
      MenuFlyoutItem create;
      create.Text(L"New Profile…");
      create.IsEnabled(pinned_create_query_ && pinned_create_can_use_);
      create.Click(
          [lifetime, current, chosen, opening, weak_menu](auto&&, auto&&) {
            const auto menu = weak_menu.get();
            if (!lifetime.expired() && !opening.expired() && menu &&
                menu.IsOpen() && current())
              *chosen = Choice{Choice::Kind::kNew, {}};
          });
      submenu.Items().Append(create);
    });
    menu.Closed([this, lifetime, current, chosen, ticket, space, weak_anchor,
                 opening_lifetime](auto&&, auto&&) {
      if (!*chosen)
        return;
      const auto action = std::exchange(*chosen, std::nullopt).value();
      const uint64_t captured = std::exchange(*ticket, 0);
      const auto opening = std::weak_ptr<int>(*opening_lifetime);
      if (lifetime.expired() || opening.expired() || !current())
        return;
      root_.DispatcherQueue().TryEnqueue(
          [this, lifetime, current, action, captured, space, weak_anchor,
           opening] {
            if (lifetime.expired() || opening.expired() || !current())
              return;
            const auto anchor = weak_anchor.get();
            if (!anchor)
              return;
            if (action.kind == Choice::Kind::kEdit) {
              OpenSpaceEditor(anchor);
            } else if (action.kind == Choice::Kind::kExisting) {
              if (!space_profile_assign_(space_profile_context_, native_,
                                         captured, action.profile.c_str()))
                ShowWorkspaceStatus(
                    L"This Space changed. Open its settings and try again.");
            } else {
              OpenPinnedCreateDialog(
                  PinnedCreateKind::kProfile, space, lifetime,
                  [this, lifetime, current, captured, opening](
                      const wchar_t* name, const wchar_t* icon) {
                    return !lifetime.expired() && !opening.expired() &&
                           current() &&
                           space_profile_create_(space_profile_context_,
                                                 native_, captured, name, icon);
                  });
            }
          });
    });
    return menu;
  }

  bool HasCompetingCommandSurface(bool allow_current_quick_view = false,
                                  bool allow_space_editor = false) const {
    return developer_capture_ || unload_prompt_presented_ ||
           naming_presented_ || editing_presented_ ||
           (!allow_space_editor && library_.SpacesModalPresented()) ||
           (!allow_current_quick_view && quick_view_.presented());
  }

  bool CanShowRecentTabs() const {
    return !command_bar_.presented() && !HasCompetingCommandSurface() &&
           !spaces_.FolderEditing();
  }

  bool PageFocusAvailable(bool allow_tooltips) const {
    return !release_.selected() && has_page_ &&
           BrowsingFocusAvailable(allow_tooltips);
  }

  bool BrowsingFocusAvailable(bool allow_tooltips) const {
    return BrowsingSurfaceAvailable(allow_tooltips,
                                    /*allow_current_quick_view=*/false);
  }

  bool BatchSurfaceAvailable() const {
    return !find_bar_.composing() &&
           BrowsingSurfaceAvailable(
               /*allow_tooltips=*/true, /*allow_current_quick_view=*/false,
               /*allow_current_folder=*/false, /*allow_current_command=*/false,
               /*allow_current_media_preview=*/false,
               /*allow_current_page_actions=*/false, /*allow_reader=*/false,
               /*allow_current_find=*/true);
  }

  bool BrowsingSurfaceAvailable(bool allow_tooltips,
                                bool allow_current_quick_view,
                                bool allow_current_folder = false,
                                bool allow_current_command = false,
                                bool allow_current_media_preview = false,
                                bool allow_current_page_actions = false,
                                bool allow_reader = false,
                                bool allow_current_find = false,
                                bool allow_current_library = false,
                                bool allow_current_form = false,
                                bool allow_current_tab_menu = false,
                                bool allow_space_editor = false,
                                bool allow_website = false,
                                bool allow_current_recent = false) const {
    const auto root = root_.XamlRoot();
    const bool command_popup =
        allow_current_command && command_bar_.covers_page();
    if (!root || (command_bar_.presented() && !command_popup) ||
        HasCompetingCommandSurface(allow_current_quick_view,
                                   allow_space_editor) ||
        (recent_tabs_.open() && !allow_current_recent) ||
        (library_.blocks_page() && !allow_current_library &&
         !(allow_current_media_preview && library_.media_open())) ||
        (!allow_current_page_actions && page_actions_.open()) ||
        (!allow_current_folder && spaces_.FolderEditing())) {
      return false;
    }
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root)) {
      const auto child = popup.Child();
      if ((allow_website && website.OwnsPopup(child)) ||
          (allow_current_recent && recent_tabs_.OwnsPopup(child)) ||
          toast_.OwnsPopup(child) || split_board_.OwnsPopup(child) ||
          split_resize_.OwnsPopup(child) ||
          (allow_current_find && find_open_ && find_bar_.OwnsPopup(child)) ||
          (allow_reader && page_actions_.OwnsReader(child)) ||
          (allow_current_page_actions && page_actions_.OwnsPopup(child)) ||
          (allow_space_editor && library_.OwnsSpaceEditorPopup(child)) ||
          (allow_current_form && owns_form_popup_ &&
           owns_form_popup_(native_, root, child)) ||
          (allow_current_tab_menu && spaces_.TabMenuOwnsPopup(child)) ||
          (allow_current_folder && spaces_.FolderOwnsPopup(child)) ||
          (command_popup && command_bar_.OwnsPopup(child)) ||
          (allow_current_media_preview &&
           library_.OwnsMediaPreviewPopup(child)))
        continue;
      if (!allow_tooltips || !child || !child.try_as<ToolTip>())
        return false;
    }
    return true;
  }

  void BuildEmptySearch(const SidebarStyle& style) {
    empty_.VerticalAlignment(VerticalAlignment::Top);
    empty_search_ = style.MakeButton(L"Search or enter a URL");
    ToolTipService::SetToolTip(empty_search_, nullptr);
    empty_search_.Padding({0, 0, 0, 0});
    empty_search_.Height(EmptySearchLayout::kHeight);
    empty_search_.BorderThickness({0.5, 0.5, 0.5, 0.5});
    empty_search_.CornerRadius(Radius(appearance::kCommandBarCornerRadius));
    empty_search_.Shadow(ThemeShadow());
    empty_search_.Translation({0, 0, 12});
    empty_search_.HorizontalAlignment(HorizontalAlignment::Center);
    empty_search_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    empty_search_.VerticalContentAlignment(VerticalAlignment::Stretch);
    Grid surface;
    auto hover = Border();
    hover.CornerRadius(empty_search_.CornerRadius());
    hover.Background(style.primary());
    hover.Opacity(0);
    surface.Children().Append(hover);
    empty_contents_ = StackPanel();
    empty_contents_.Orientation(Orientation::Horizontal);
    empty_contents_.Spacing(10);
    empty_contents_.VerticalAlignment(VerticalAlignment::Center);
    const auto glass = Glyph(L"\uE721", 17);
    glass.Foreground(style.secondary());
    empty_contents_.Children().Append(glass);
    empty_label_ = TextBlock();
    empty_label_.FontSize(16);
    empty_label_.Foreground(style.secondary());
    empty_label_.TextTrimming(TextTrimming::CharacterEllipsis);
    empty_contents_.Children().Append(empty_label_);
    surface.Children().Append(empty_contents_);
    Automation::AutomationProperties::SetAccessibilityView(
        surface, Automation::Peers::AccessibilityView::Raw);
    empty_search_.Content(surface);
    empty_search_.PointerEntered(
        [hover](auto&&, auto&&) { SidebarOpacity(hover, 0.04); });
    empty_search_.PointerExited(
        [hover](auto&&, auto&&) { SidebarOpacity(hover, 0); });
    empty_search_.Click([this, life = std::weak_ptr<int>(
                                   sidebar_motion_lifetime_)](auto&&, auto&&) {
      if (life.expired() || activating_empty_ || has_page_ ||
          empty_.Visibility() != Visibility::Visible ||
          !browsing_.IsHitTestVisible() || !BrowsingFocusAvailable(true))
        return;
      // The regular owner synchronously re-enters OpenCommandBar only
      // after it has admitted the new, profile-scoped command session.
      activating_empty_ = true;
      empty_search_retired_ = false;
      Perform(Action::kNewTab);
      if (!life.expired())
        activating_empty_ = false;
    });
  }

  void SetBrowsingInputBlocked(bool blocked) {
    const bool entering = blocked && browsing_.IsHitTestVisible();
    browsing_.IsHitTestVisible(!blocked);
    if (setup_import_)
      setup_import_.IsEnabled(!blocked);
    if (regular_child_)
      empty_search_.IsEnabled(!blocked);
    using Microsoft::UI::Xaml::Input::KeyboardNavigationMode;
    browsing_.TabFocusNavigation(blocked ? KeyboardNavigationMode::Cycle
                                         : KeyboardNavigationMode::Local);
    Automation::AutomationProperties::SetAccessibilityView(
        browsing_, blocked ? Automation::Peers::AccessibilityView::Raw
                           : Automation::Peers::AccessibilityView::Content);
    if (!entering)
      return;
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    spaces_.FolderDismiss();
    if (life.expired())
      return;
    spaces_.CancelDrag();
    if (life.expired())
      return;
    spaces_.CancelInlineTabRename();
  }

  void CommandBarVisibilityChanged(bool presented, bool restore_focus) {
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    const bool from_empty = command_bar_.from_empty_page();
    if (!presented)
      store_.DismissCommandBar();
    Resize(width_, height_, caption_inset_);
    if (presented || life.expired() || command_bar_.presented())
      return;

    const auto can_restore = [this] {
      return !pinned_regular_child_command_ ||
             (GetForegroundWindow() == native_ && IsWindowVisible(native_) &&
              IsWindowEnabled(native_) && BrowsingFocusAvailable(true));
    };
    restore_focus = restore_focus && can_restore();
    Perform(Action::kDismiss, restore_focus ? 0 : 1);
    if (restore_focus && !life.expired() && !has_page_ &&
        !command_bar_.presented() && can_restore()) {
      if (from_empty) {
        if (empty_.Visibility() == Visibility::Visible &&
            BrowsingFocusAvailable(true))
          empty_search_.Focus(FocusState::Programmatic);
      } else if (store_.sidebar_visible())
        address_.Control().Focus(FocusState::Programmatic);
      else
        empty_search_.Focus(FocusState::Programmatic);
    }
  }

  // Ordinary loading and title updates also reach LayoutPage between
  // rendering ticks. Never publish half of a held clip/layout pair.
  bool DeferSidebarLayout(bool visible, bool same_source) {
    if (!visible || !same_source || !pinned_sidebar_pointer_ ||
        (!sidebar_motion_ && !store_.sidebar_revealed() &&
         !sidebar_layout_pending_) ||
        !native_ || !IsWindowVisible(native_) || IsIconic(native_) ||
        !IsWindowEnabled(native_) || !root_.IsLoaded() ||
        application_quit_key_ || library_.open() || command_bar_.presented() ||
        SidebarEditorOpen() || unload_prompt_presented_ || naming_presented_) {
      sidebar_layout_pending_ = false;
      return false;
    }
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    const auto generation = sidebar_motion_generation_;
    const bool blocked = !CanPresentRegularPages();
    if (life.expired() || generation != sidebar_motion_generation_)
      return true;
    sidebar_layout_pending_ = blocked;
    if (blocked && sidebar_motion_)
      sidebar_motion_->deferred = true;
    return blocked;
  }

  // A settled overlay has no render callback. The existing owner-scoped
  // pointer timer can retry without retaining a rectangle, page or focus.
  bool RetryDeferredSidebarLayout() {
    if (!sidebar_layout_pending_ || sidebar_motion_)
      return false;
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    const bool admitted = CanPresentRegularPages();
    if (life.expired())
      return true;
    if (!admitted || !sidebar_layout_pending_ || sidebar_motion_)
      return false;
    LayoutPage();
    return true;
  }

  // A title or loading update must not ask native presentation to readmit
  // the page through its own screenshot popup or a parked Save dialog.
  struct CaptureLayout {
    double width, height, left, right, top, left_clip, right_clip;
    UINT dpi;
    bool operator==(const CaptureLayout&) const = default;
  };

  bool HoldCaptureLayout(CaptureLayout next, bool visible, bool same_source) {
    if (auto current = developer_capture_) {
      // Invalidation synchronously closes the surface and lays out the
      // current page again. Never replay a saved rectangle after reentry.
      if (!same_source || !visible || !next.width || !next.height ||
          capture_layout_ != next)
        current->Invalidate();
      return true;
    }
    capture_layout_ = next;
    return false;
  }

  void LayoutPage(bool same_source = true) {
    if (website) {
      pdf_host_.Visibility(Visibility::Collapsed);
      const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
      website.Resize();
      if (life.expired() || !website)
        return;
      if (!same_source || !has_page_ || library_.blocks_page() ||
          command_bar_.presented() || unload_prompt_presented_ ||
          application_quit_key_ || recent_tabs_.open() ||
          library_.LockedSpaceRoot().Visibility() == Visibility::Visible)
        return website.Exit();
      split_board_.Hide();
      if (!life.expired() && callbacks_.clip_page)
        callbacks_.clip_page(callbacks_.context, 0, 0);
      if (!life.expired() && website)
        callbacks_.layout(callbacks_.context, 0, 0, static_cast<int>(width_),
                          static_cast<int>(height_), has_page_);
      return;
    }
    const auto life = std::weak_ptr<int>(sidebar_motion_lifetime_);
    SetBrowsingInputBlocked(command_bar_.presented() ||
                            command_bar_.covers_page() || library_.open() ||
                            SidebarEditorOpen() || recent_tabs_.open());
    if (life.expired())
      return;
    if (sidebar_motion_ &&
        (!same_source || (!has_page_ && sidebar_motion_->deferred) ||
         library_.open() || command_bar_.presented() ||
         quick_view_.presented() || recent_tabs_.open() ||
         unload_prompt_presented_ || naming_presented_ || editing_presented_ ||
         SidebarEditorOpen()))
      StopSidebarMotion(false);
    if ((!split_board_.GestureActive() && !SplitSurfaceAvailable()) ||
        !SplitDropSurfaceAvailable() ||
        (pinned_split_owner_ && !pinned_split_owner_()))
      split_board_.Hide();
    split_resize_.Refresh();
    if (life.expired())
      return;
    const bool left = LeftSidebar();
    const bool pinned = store_.sidebar_visible();
    const auto frame =
        sidebar_motion_
            ? sidebar_motion_->current
            : SidebarFrame::For(SidebarWidth(),
                                pinned || store_.sidebar_revealed(), pinned);
    const double inset = frame.inset;
    const bool status_visible = !reopen_status_.Text().empty() &&
                                (regular_child_ || CanReopenArchive());
    const bool status_reserved =
        !reopen_status_.Text().empty() &&
        (regular_child_ || (CanShowRecentTabs() && !recent_tabs_.open()));
    reopen_status_.Margin({12, title_height_ + 3, 12, 0});
    reopen_status_.Visibility(status_visible ? Visibility::Visible
                                             : Visibility::Collapsed);
    const double top = title_height_ + (status_reserved ? 24 : 0);
    spaces_.Root().Margin({0, top - title_height_, 0, 0});
    RefreshTitleAvailability();
    drawer_preview_.Margin({0, top, 0, 0});
    const bool dock = !library_.open() && (pinned || store_.sidebar_revealed());
    library_.SetEditorDock(dock ? SidebarWidth() : 0, left);
    library_.Layout(width_, top);
    const auto [left_inset, right_inset] =
        library_.PageInsets(left ? inset : 0, left ? 0 : inset);
    title_bar_.Layout(width_, left_caption_inset_, caption_inset_,
                      title_height_, std::round(left_inset),
                      width_ - std::round(right_inset));
    find_bar_.Layout(left_inset, width_ - right_inset, height_);
    toast_.Layout(left_inset, width_ - right_inset, top, height_);
    const auto locked = library_.LockedSpaceRoot();
    locked.Margin({left_inset, top, right_inset, 0});
    const bool reading =
        release_.selected() && locked.Visibility() != Visibility::Visible;
    release_.Reader().Margin({left_inset, top, right_inset, 0});
    release_.Reader().Visibility(reading ? Visibility::Visible
                                         : Visibility::Collapsed);
    const bool empty =
        !reading && !has_page_ && locked.Visibility() != Visibility::Visible;
    if (command_bar_.empty_search() && (!empty || empty_search_retired_)) {
      // A tab may also be selected from another surface during this session.
      empty_search_retired_ = true;
      if (!application_quit_key_) {
        command_bar_.Dismiss(false, has_page_);
        return;
      }
    }
    empty_.Visibility(empty && !command_bar_.empty_search()
                          ? Visibility::Visible
                          : Visibility::Collapsed);
    if (empty_label_) {
      const auto field = EmptySearchLayout::Page(width_, height_, left_inset,
                                                 right_inset, top);
      empty_.Margin({left_inset, field.y, right_inset, 0});
      empty_search_.Width(field.width);
      const hstring label(field.label());
      empty_label_.Text(label);
      empty_label_.Visibility(label.empty() ? Visibility::Collapsed
                                            : Visibility::Visible);
      empty_contents_.HorizontalAlignment(label.empty()
                                              ? HorizontalAlignment::Center
                                              : HorizontalAlignment::Left);
      empty_contents_.Margin({label.empty() ? 0.0 : 16.0, 0, 0, 0});
      command_bar_.PlaceEmptySearch(field);
    } else {
      empty_.Margin({left_inset, top, right_inset, 0});
    }
    const bool page_visible =
        !reading && has_page_ && locked.Visibility() != Visibility::Visible &&
        !library_.takeover() &&
        (!command_bar_.presented() || command_bar_.covers_page()) &&
        !unload_prompt_presented_ && !naming_presented_ &&
        (!editing_presented_ || editing_covers_page_);
    const bool show_pdf = pdf_ && page_visible && height_ > top + kPdfHeight;
    pdf_host_.Visibility(show_pdf ? Visibility::Visible
                                  : Visibility::Collapsed);
    if (show_pdf) {
      pdf_host_.Margin({left_inset, top, right_inset, 0});
      pdf_->Layout(width_ - left_inset - right_inset);
    }
    const double page_top = top + (show_pdf ? kPdfHeight : 0);
    const double hidden_edge =
        native_ && !library_.MediaPresented() ? frame.clip : 0;
    const double left_clip =
        std::max(left ? hidden_edge : 0, drawer_width_ - left_inset);
    const double right_clip = left ? 0 : hidden_edge;
    if (HoldCaptureLayout(
            {width_, height_, left_inset, right_inset, page_top, left_clip,
             right_clip, native_ ? GetDpiForWindow(native_) : 96u},
            page_visible && !application_quit_key_ && !library_.open() &&
                !command_bar_.presented(),
            same_source))
      return;
    if (!width_ || !height_) {
      sidebar_layout_pending_ = false;
      downloads_.SetPageBounds({}, page_visible);
      SetPinnedCreatePageBounds({}, page_visible);
      return;
    }
    if (DeferSidebarLayout(page_visible, same_source))
      return;
    if (callbacks_.clip_page)
      callbacks_.clip_page(callbacks_.context, left_clip, right_clip);
    // Match the integer-DIP layout callback before its native scale.
    const int page_x = static_cast<int>(std::round(left_inset));
    const int page_y = static_cast<int>(std::round(page_top));
    const int page_width = static_cast<int>(
        std::round(std::max(0.0, width_ - left_inset - right_inset)));
    const int page_height =
        static_cast<int>(std::round(std::max(0.0, height_ - page_top)));
    const double scale = native_ ? GetDpiForWindow(native_) / 96.0 : 1;
    const auto pixels = [scale](int value) {
      return static_cast<LONG>(std::lround(value * scale));
    };
    RECT page_bounds{}, client{};
    if (scale > 0 && GetClientRect(native_, &client)) {
      const LONG x = pixels(page_x), width = pixels(page_width);
      page_bounds = {x, pixels(page_y), x + width,
                     pixels(page_y) + pixels(page_height)};
      if (callbacks_.clip_page) {
        const auto clipped = [scale, width](double edge) {
          return static_cast<LONG>(std::ceil(
              std::clamp(edge * scale, 0.0, static_cast<double>(width))));
        };
        page_bounds.left += clipped(left_clip);
        page_bounds.right =
            std::max(page_bounds.left, page_bounds.right - clipped(right_clip));
      }
      page_bounds.left = std::clamp(page_bounds.left, 0L, client.right);
      page_bounds.top = std::clamp(page_bounds.top, 0L, client.bottom);
      page_bounds.right = std::clamp(page_bounds.right, 0L, client.right);
      page_bounds.bottom = std::clamp(page_bounds.bottom, 0L, client.bottom);
    }
    downloads_.SetPageBounds(page_bounds, page_visible);
    SetPinnedCreatePageBounds(page_bounds, page_visible);
    callbacks_.layout(callbacks_.context, page_x, page_y, page_width,
                      page_height, page_visible);
  }

  void CancelReveal() {
    reveal_.Hold(false);
    if (pinned_sidebar_pointer_)
      StopPinnedSidebarResize();
  }

  void StopPinnedSidebarResize() {
    pointer_armed_ = false;
    resizing_ = false;
    divider_.Background(background_.style().clear());
  }

  void Shortcut(Windows::System::VirtualKey key,
                Windows::System::VirtualKeyModifiers modifiers,
                Action action,
                size_t argument = 0) {
    using namespace Microsoft::UI::Xaml::Input;
    KeyboardAccelerator shortcut;
    shortcut.Key(key);
    shortcut.Modifiers(modifiers);
    shortcut.Invoked(
        [this, action, argument](
            auto&&, const KeyboardAcceleratorInvokedEventArgs& args) {
          const auto navigation = static_cast<SidebarNavigation>(argument >> 4);
          const bool space_shortcut =
              action == Action::kNavigateSidebar &&
              (navigation == SidebarNavigation::kNextSpace ||
               navigation == SidebarNavigation::kPreviousSpace ||
               navigation == SidebarNavigation::kNumberedSpace);
          const bool flush_space_editor =
              space_shortcut && pinned_space_editor_ &&
              SpaceAutosavePresented() && !library_.open();
          if (FolderEditor() || command_bar_.composing() ||
              unload_prompt_presented_ || naming_presented_ ||
              (SidebarEditorOpen() && !flush_space_editor) ||
              library_.composing() ||
              (flush_space_editor && space_editor_.composing()) ||
              recent_tabs_.open())
            return;
          if (action == Action::kNavigateSidebar &&
              !callbacks_.workspace_action &&
              (!native_ || GetForegroundWindow() != native_ ||
               !IsWindowVisible(native_) || !IsWindowEnabled(native_) ||
               spaces_.InlineTabRenameActive() || quick_view_.presented() ||
               find_open_ || library_.blocks_page() || page_actions_.open() ||
               (!flush_space_editor &&
                (command_bar_.presented() || command_bar_.covers_page() ||
                 !CanPresentRegularPages())))) {
            return;
          }
          if (action == Action::kClose &&
              (library_.DismissSpacesModal() || library_.DismissMediaPreview())) {
            args.Handled(true);
            return;
          }
          if (action == Action::kClose && CloseSidebarSelection()) {
            args.Handled(true);
            return;
          }
          if (action == Action::kClose && selected_close_) {
            const auto close =
                selected_close_(command_bar_.presented(), library_.open());
            if (close == SelectedCloseResult::kCommandBar)
              command_bar_.Dismiss();
            else if (close == SelectedCloseResult::kLibrary)
              library_.Dismiss();
          } else if (command_bar_.presented() && action == Action::kClose)
            command_bar_.Dismiss();
          else if (!command_bar_.presented() || action == Action::kNewTab ||
                   action == Action::kLocation || action == Action::kFind)
            Perform(action, action == Action::kClose ? tabs_.SelectedIndex()
                                                     : argument);
          args.Handled(true);
        });
    shortcut.IsEnabled(!browser_shortcut_routing_);
    root_.KeyboardAccelerators().Append(shortcut);
  }

  const UiCallbacks& callbacks_;
  const HWND native_;
  FormPopupOwner owns_form_popup_ = nullptr;
  const bool pinned_sidebar_pointer_;
  bool regular_child_ = false;
  bool detached_window_ = false;
  Border foreign_tab_cue_;
  PreparedCloseKey application_quit_key_;
  bool browser_shortcut_routing_ = false;
  bool find_open_ = false;
  uint64_t batch_request_ = 0;
  std::function<SelectedCloseResult(bool, bool)> selected_close_;
  bool pinned_regular_child_footer2_ = false;
  bool pinned_regular_child_command_ = false;
  bool pinned_space_editor_ = false;
  bool restoring_pinned_sidebar_ = false;
  void* pinned_sidebar_context_ = nullptr;
  SavePinnedSidebarPreference pinned_sidebar_save_ = nullptr;
  std::optional<desktop::SidebarPosition> pending_pinned_dock_;
  bool menu_workspace_ = false;
  bool naming_presented_ = false;
  bool editing_presented_ = false;
  bool editor_holds_sidebar_ = false;
  bool editing_covers_page_ = false;
  desktop::AvenStore store_;
  bool sidebar_drag_escape_installed_ = false;
  BrowserBackground background_;
  std::shared_ptr<int> sidebar_motion_lifetime_ = std::make_shared<int>(0);
  Windows::UI::ViewManagement::UISettings sidebar_motion_settings_;
  Windows::UI::ViewManagement::UISettings::AnimationsEnabledChanged_revoker
      sidebar_animations_changed_;
  Microsoft::UI::Xaml::Media::TranslateTransform sidebar_offset_;
  std::optional<SidebarSlide> sidebar_motion_;
  bool sidebar_layout_pending_ = false;
  uintptr_t sidebar_page_id_ = 0;
  CompositionTarget::Rendering_revoker sidebar_rendering_;
  uint64_t sidebar_motion_generation_ = 0;
  std::optional<bool> sidebar_motion_shown_;
  double sidebar_motion_owner_width_ = 0;
  bool sidebar_motion_pinned_ = false;
  bool sidebar_motion_left_ = true;
  double sidebar_motion_width_ = 0;
  double sidebar_motion_height_ = 0;
  UINT sidebar_motion_dpi_ = 0;
  ContentControl sidebar_host_;
  Grid root_, browsing_, sidebar_;
  ContentControl divider_;
  Border footer_;
  Button footer_new_tab_{nullptr};
  CommandScrim pinned_create_page_shield_;
  CommandScrim capture_shield_;
  CaptureLayout capture_layout_{};
  std::shared_ptr<DeveloperCapture> developer_capture_;
  bool pinned_create_page_visible_ = false;
  FrameworkElement::Unloaded_revoker pinned_create_unloaded_;
  std::string pinned_create_space_;
  // The bound adapter owns this context. View callbacks use the WinUI owner.
  void* pinned_create_context_ = nullptr;
  uint64_t pinned_create_split_ticket_ = 0;
  QueryPinnedCreateNew pinned_create_query_ = nullptr;
  CreatePinnedWorkspaceItem pinned_create_action_ = nullptr;
  CreatePinnedWorkspaceItem2 pinned_create_action_with_icon_ = nullptr;
  FirstPinnedProfileIconLength pinned_create_first_icon_length_ = nullptr;
  std::function<bool()> pinned_create_can_use_;
  uint64_t pinned_create_serial_ = 0;
  std::optional<uint64_t> pinned_create_opening_serial_;
  std::optional<PinnedCreateKind> pinned_create_choice_;
  ContentDialog pinned_create_dialog_{nullptr};
  std::shared_ptr<int> pinned_create_lifetime_;
  struct PinnedCreateProfileRow {
    std::string id;
    hstring name;
    bool current;
  };
  void* space_profile_context_ = nullptr;
  QueryPinnedSpaceProfiles space_profile_query_ = nullptr;
  AssignPinnedSpaceProfile space_profile_assign_ = nullptr;
  CreateAssignedPinnedProfile space_profile_create_ = nullptr;
  std::shared_ptr<int> space_profile_lifetime_;
  AddressBar address_;
  BrowserTitleBar title_bar_;
  Toast toast_;
  PageActions page_actions_;
  TextBlock reopen_status_;
  SplitActions pinned_split_actions_;
  SplitDropActions pinned_split_drop_actions_;
  std::function<bool()> pinned_split_owner_;
  SplitBoard split_board_;
  SplitResizeControls split_resize_;
  std::function<bool()> resize_owner_;
  TabSidebar tabs_;
  DeviceCaptureList captures_;
  SidebarPlayback playback_;
  bool release_idle_ = true;
  AboutAven about_;
  AppRelease release_;
  UpdateReadyBadge update_ready_;
  DownloadViews downloads_;
  SidebarSpaces spaces_;
  SpaceEditor space_editor_;
  SpacePicker space_picker_{background_.style(), native_};
  QuickView quick_view_;
  RecentTabs recent_tabs_;
  LibraryView library_;
  bool settings_shortcut_installed_ = false;
  bool regular_window_shortcut_installed_ = false;
  std::shared_ptr<int> regular_window_binding_lifetime_;
  void* recent_context_ = nullptr;
  RecentTabsActionCallback recent_action_ = nullptr;
  CommandBar command_bar_;
  PageFindBar find_bar_;
  static constexpr double kPdfHeight = 44;
  Grid pdf_host_;
  std::shared_ptr<PdfToolbar> pdf_;
  Button sidebar_toggle_{nullptr}, back_{nullptr}, forward_{nullptr},
      reload_{nullptr};
  ScaleTransform sidebar_icon_scale_;
  Button setup_import_{nullptr};
  StackPanel empty_;
  StackPanel empty_contents_{nullptr};
  TextBlock empty_label_{nullptr};
  bool activating_empty_ = false;
  bool empty_search_retired_ = false;
  Button empty_search_{nullptr}, add_{nullptr};
  SidebarReveal reveal_;
  double width_ = 0;
  double height_ = 0;
  double caption_inset_ = 0;
  double left_caption_inset_ = 0;
  double title_height_ = kCaptionHeight;
  double resize_origin_ = 0;
  double resize_start_ = 0;
  bool has_page_ = false;
  hstring page_address_;
  bool page_insecure_ = false, page_back_ = false, page_forward_ = false;
  bool reload_eligible_ = true;
  bool unload_prompt_presented_ = false;
  bool resizing_ = false;
  SpaceSwipe::Clock::time_point library_momentum_{};
  std::optional<POINT> return_pointer_;
  Border drawer_preview_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard drawer_motion_{nullptr};
  double drawer_width_ = 0, drawer_progress_ = 0;
  bool pointer_pressed_ = false;
  bool pointer_armed_ = false;
};

}  // namespace aven::winui

#endif
