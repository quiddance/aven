#ifndef AVEN_WINDOWS_WINUI_AVEN_VIEW_H_
#define AVEN_WINDOWS_WINUI_AVEN_VIEW_H_

#include <algorithm>
#include <chrono>
#include <optional>
#include <utility>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Media.h>
#include <winrt/Windows.System.h>

#include "../../desktop/prototype/aven_store.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "AddressBar.h"
#include "BrowserBackground.h"
#include "CommandBar.h"
#include "DownloadViews.h"
#include "LibraryView.h"
#include "PageActions.h"
#include "PageFindBar.h"
#include "QuickView.h"
#include "RecentTabs.h"
#include "SidebarSpaces.h"
#include "SpaceEditor.h"
#include "SpacePicker.h"
#include "SplitBoard.h"
#include "TabSidebar.h"
#include "TitleBar.h"

#include "../chromium/space_editor_bridge.h"

namespace aven::winui {

class AvenView {
 public:
  AvenView(const UiCallbacks& callbacks,
           HWND native,
           bool pinned_sidebar_pointer)
      : callbacks_(callbacks),
        native_(native),
        pinned_sidebar_pointer_(pinned_sidebar_pointer),
        address_(background_.style()),
        title_bar_(background_.style()),
        page_actions_(background_.style(), native),
        split_board_(background_.style()),
        tabs_(background_.style(),
              [this](Action action, size_t index) { Perform(action, index); }),
        downloads_(background_.style(),
                   [this](DownloadAction action, uint64_t id) {
                     callbacks_.download_action(callbacks_.context, action, id);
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
            callbacks.download_action ? downloads_.Control() : nullptr),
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
              SetBrowsingInputBlocked(presented);
              LayoutPage();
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
    using namespace Microsoft::UI::Xaml::Input;
    using Windows::System::VirtualKey;
    using Windows::System::VirtualKeyModifiers;
    const auto& style = background_.style();

    empty_.Spacing(16);
    empty_.HorizontalAlignment(HorizontalAlignment::Center);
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
    empty_.Children().Append(empty_search_);
    browsing_.Children().Append(split_board_.Root());
    browsing_.Children().Append(empty_);

    sidebar_.HorizontalAlignment(HorizontalAlignment::Left);
    Name(sidebar_, L"Sidebar");
    sidebar_.Padding({0, 0, appearance::kSidebarDividerWidth, 0});
    for (int index = 0; index < 3; ++index) {
      RowDefinition row;
      row.Height(index == 1 ? GridLength{1, GridUnitType::Star}
                            : GridLength{0, GridUnitType::Auto});
      sidebar_.RowDefinitions().Append(row);
    }
    sidebar_toggle_ = style.MakeButton(L"Hide Sidebar", true);
    sidebar_toggle_.HorizontalAlignment(HorizontalAlignment::Left);
    sidebar_toggle_.VerticalAlignment(VerticalAlignment::Center);
    sidebar_toggle_.Content(Glyph(L"\uE89F", 15));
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
    workspace_tabs.Margin({8, 8, 8, 0});
    Grid::SetRow(workspace_tabs, 1);
    sidebar_.Children().Append(workspace_tabs);

    footer_.MinHeight(appearance::kSidebarFooterReservedHeight);
    if (callbacks_.workspace_action) {
      footer_.Child(spaces_.Footer());
    } else {
      footer_.Child(space_picker_.Control());
    }
    Grid::SetRow(footer_, 2);
    sidebar_.Children().Append(footer_);
    browsing_.Children().Append(sidebar_);

    divider_.Width(appearance::kSidebarDividerWidth);
    divider_.Background(style.clear());
    Name(divider_, L"Sidebar resize divider");
    browsing_.Children().Append(divider_);

    background_.Attach(root_);
    root_.Children().Append(browsing_);
    root_.Children().Append(title_bar_.Root());
    reopen_status_.Foreground(style.secondary());
    reopen_status_.FontSize(12);
    reopen_status_.TextTrimming(TextTrimming::CharacterEllipsis);
    reopen_status_.VerticalAlignment(VerticalAlignment::Top);
    reopen_status_.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        reopen_status_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(reopen_status_);
    root_.Children().Append(library_.Root());
    root_.Children().Append(command_bar_.Root());
    root_.Children().Append(space_editor_.Root());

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
    Shortcut(VirtualKey::R, VirtualKeyModifiers::Control, Action::kReload);
    Automation::AutomationProperties::SetAcceleratorKey(back_, L"Alt+Left");
    Automation::AutomationProperties::SetAcceleratorKey(forward_, L"Alt+Right");
    root_.PreviewKeyDown([this](auto&&, const KeyRoutedEventArgs& args) {
      const auto key = args.OriginalKey();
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
      navigation(VirtualKey::Right, control | alt,
                 SidebarNavigation::kNextSpace);
      navigation(VirtualKey::Left, control | alt,
                 SidebarNavigation::kPreviousSpace);
      for (int number = 1; number <= 9; ++number) {
        const auto key = static_cast<VirtualKey>(
            static_cast<int>(VirtualKey::Number0) + number);
        navigation(key, control,
                   number == 9 ? SidebarNavigation::kLastTab
                               : SidebarNavigation::kNumberedTab,
                   number == 9 ? 0 : number);
        navigation(key, alt, SidebarNavigation::kNumberedSpace, number);
      }
    }
    Update(nullptr, 0, L"Search or Enter URL…", false, false, false, false);
  }

  Grid Root() const { return root_; }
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
    title_bar_.ApplyTheme(CaptionForeground());
    page_actions_.Theme(background_.command_surface(), root_.ActualTheme(),
                        Windows::UI::ViewManagement::AccessibilitySettings()
                            .HighContrast());
    command_bar_.ApplyTheme(background_.command_surface());
    find_bar_.ApplyTheme(background_.command_surface());
    downloads_.ApplyTheme(background_.command_surface());
    space_editor_.ApplyTheme(background_.command_surface(),
                             root_.RequestedTheme());
    quick_view_.ApplyTheme(background_.command_surface(),
                           root_.RequestedTheme());
    recent_tabs_.ApplyTheme(background_.command_surface(),
                            root_.RequestedTheme());
  }

  void BindRecentTabs(void* context, RecentTabsActionCallback action) {
    recent_context_ = context;
    recent_action_ = action;
  }

  void BindSettings(void* context, void (*open)(void*)) {
    auto show = [context, open] { open(context); };
    title_bar_.settings = show;
    spaces_.BindSettings(show);
    Microsoft::UI::Xaml::Input::KeyboardAccelerator shortcut;
    shortcut.Key(static_cast<Windows::System::VirtualKey>(VK_OEM_COMMA));
    shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control);
    shortcut.Invoked([show](auto&&, const auto& args) {
      show();
      args.Handled(true);
    });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  bool PrepareSettings() {
    if (!CanShowRecentTabs() || recent_tabs_.open())
      return false;
    downloads_.Close();
    ResetReveal();
    return true;
  }

  void BindPageActions(void* context, PageActionCallback action) {
    page_actions_.Bind(context, action);
    title_bar_.AttachPageActions(page_actions_.Anchor());
    title_bar_.menu_opening = [this] { page_actions_.Close(); };
  }

  void UpdatePageActions(const PageActionDisplay* display) {
    page_actions_.Update(display);
  }

  void SetPageActionDevTools(bool available) {
    page_actions_.SetDevTools(available);
  }

  bool OpenPageActions() {
    if (!CanShowRecentTabs() || recent_tabs_.open() || library_.open())
      return false;
    downloads_.Close();
    ResetReveal();
    return page_actions_.Open();
  }

  bool PageActionsOpen() const { return page_actions_.open(); }

  bool CanRestorePageFocus() const { return PageFocusAvailable(false); }

  bool CanUsePageHistory() const {
    return !command_bar_.composing() && !spaces_.InlineTabRenameActive() &&
           PageFocusAvailable(true);
  }
  void ClosePageActions() { page_actions_.Close(); }

  void BindRegularChild(void* context, void (*open)(void*)) {
    const auto show = [this, context, open] {
      if (CanOpenPrivate())
        open(context);
    };
    title_bar_.new_window = show;
    Input::KeyboardAccelerator shortcut;
    shortcut.Key(Windows::System::VirtualKey::N);
    shortcut.Modifiers(Windows::System::VirtualKeyModifiers::Control);
    shortcut.Invoked([show](auto&&, const auto& args) {
      show();
      args.Handled(true);
    });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  void ConfigureRegularChild(bool right, bool sidebar_visible) {
    regular_child_ = true;
    tabs_.SetCloseAvailable(false);
    title_bar_.new_tab = {};
    footer_.Visibility(Visibility::Collapsed);
    sidebar_toggle_.ContextFlyout(nullptr);
    store_.SetSidebarPosition(right ? desktop::SidebarPosition::kRight
                                    : desktop::SidebarPosition::kLeft);
    if (store_.sidebar_visible() != sidebar_visible)
      store_.ToggleSidebar();
    Resize(width_, height_, caption_inset_);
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

  void UpdatePinnedReturns(HWND owner,
                           std::span<const PinnedReturnDisplay> rows,
                           void* context,
                           RequestPinnedReturn request) {
    spaces_.UpdatePinnedReturns(rows, context, request, [this, owner] {
      const auto xaml = root_.XamlRoot();
      if (GetForegroundWindow() != owner || !IsWindowEnabled(owner) || !xaml ||
          !CanShowRecentTabs() || recent_tabs_.open() || library_.open() ||
          page_actions_.open() ||
          !(store_.sidebar_visible() || store_.sidebar_revealed())) {
        return false;
      }
      for (const auto& popup :
           Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml)) {
        const auto child = popup.Child();
        if (!child || !child.try_as<ToolTip>())
          return false;
      }
      return true;
    });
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
            if (!child || !child.try_as<ToolTip>())
              return false;
          }
          return true;
        },
        [this] { return background_.command_surface(); });
    root_.PreviewKeyDown([this](auto&&, const Input::KeyRoutedEventArgs& args) {
      if (args.Key() == Windows::System::VirtualKey::Escape &&
          spaces_.CancelDrag()) {
        args.Handled(true);
      }
    });
  }

  void CloseRegularChildCommand() { command_bar_.Dismiss(false); }

  void BindPrivate(void* context, void (*open)(void*)) {
    const auto show = [context, open] { open(context); };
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
    root_.KeyboardAccelerators().Append(shortcut);
  }

  bool CanOpenPrivate() const {
    return CanShowRecentTabs() && !recent_tabs_.open() && !library_.open();
  }

  bool CanOpenPinnedChildCommand() const {
    return regular_child_ && !HasCompetingCommandSurface() &&
           !recent_tabs_.open() && !library_.open() && !page_actions_.open();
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

  void SetDownloadLibraryAvailable(bool available) {
    downloads_.SetLibraryAvailable(available);
    library_.SetDownloadsAvailable(available);
  }

  void BindLibraryRail(void* context, LibrarySectionCallback action) {
    library_.BindRail(context, action);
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
    root_.KeyboardAccelerators().Append(accelerator);
  }

  bool CanReopenArchive() const {
    return CanShowRecentTabs() && !recent_tabs_.open() && !library_.open();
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

  bool OpenLibrary(bool downloads) {
    if (!CanShowRecentTabs() || recent_tabs_.open() || library_.open())
      return false;
    downloads_.Close();
    ResetReveal();
    browsing_.Visibility(Visibility::Collapsed);
    library_.Open(downloads);
    LayoutPage();
    return true;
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
    if (!library_.open())
      return;
    library_.Close();
    browsing_.Visibility(Visibility::Visible);
    LayoutPage();
    if (focus_empty)
      FocusEmptyPage();
  }

  void UpdateArchive(const ArchiveRowDisplay* rows,
                     size_t count,
                     const wchar_t* message,
                     bool restoring) {
    library_.Update(rows, count, message, restoring);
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
    SetBrowsingInputBlocked(true);
    LayoutPage();
    return true;
  }

  void UpdateRecentTabs(const RecentTabDisplay* rows, size_t count) {
    recent_tabs_.Update(std::span(rows, count));
  }

  void CloseRecentTabs() {
    if (!recent_tabs_.open())
      return;
    recent_tabs_.Close();
    SetBrowsingInputBlocked(command_bar_.presented() || editing_presented_ ||
                            quick_view_.open());
    LayoutPage();
  }

  void Deactivate(bool left_owner = false) {
    spaces_.CancelDrag();
    title_bar_.Dismiss();
    if (left_owner) {
      spaces_.CancelInlineTabRename();
      page_actions_.Close();
      space_editor_.Deactivate();
    } else {
      page_actions_.OnOwnerDeactivated();
    }
    if (recent_tabs_.open() && recent_action_)
      recent_action_(recent_context_, RecentTabsAction::kCancel, "");
    ResetReveal();
  }

  bool QuickViewViewport(HWND window, RECT& viewport) const {
    return quick_view_.Viewport(window, viewport);
  }

  HWND OpenQuickView(void* context,
                     void (*close)(void*),
                     const RECT& source,
                     bool external_actions = false) {
    if (naming_presented_ || editing_presented_ || unload_prompt_presented_ ||
        command_bar_.presented() || recent_tabs_.open())
      return nullptr;
    downloads_.Close();
    if (const auto window =
            quick_view_.Open(context, close, source, external_actions)) {
      SetBrowsingInputBlocked(true);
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
      SetBrowsingInputBlocked(command_bar_.presented() || editing_presented_);
      LayoutPage();
    }
  }

  bool ShowFind(bool focus) {
    if (quick_view_.open())
      return false;
    space_editor_.Close();
    downloads_.Close();
    if (command_bar_.presented())
      command_bar_.Dismiss(false);
    ResetReveal();
    return find_bar_.Show(root_.XamlRoot(), focus);
  }

  void HideFind() { find_bar_.Hide(); }
  void UpdateFind(int total, int active) {
    find_bar_.UpdateCount(total, active);
  }

  void UpdateDownloads(const DownloadDisplay* rows,
                       size_t count,
                       size_t active,
                       double progress) {
    downloads_.Update(std::span(rows, count), active, progress);
  }

  void UpdateSplitRing(double x,
                       double y,
                       double width,
                       double height,
                       bool visible) {
    split_board_.Update(x, y, width, height, visible);
  }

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
    address_.Update(hstring(text), insecure);
    back_.IsEnabled(back);
    forward_.IsEnabled(forward);
    reload_.IsEnabled(has_page);
    const hstring reload_label(loading ? L"Stop Loading" : L"Reload");
    Name(reload_, reload_label);
    ToolTipService::SetToolTip(reload_, box_value(reload_label));
    reload_.Content(Glyph(loading ? L"\uE711" : L"\uE72C"));
    if (!spaces_.active()) {
      tabs_.Update(tabs, count);
    }
    has_page_ = has_page;
    if (regular_child_)
      add_.Visibility(has_page ? Visibility::Collapsed : Visibility::Visible);
    LayoutPage();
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
    SidebarSpaces::PinnedAction send;
    const bool was_pinned = spaces_.pinned();
    if (dispatch) {
      send = [this, context, dispatch](PinnedSidebarAction action,
                                       uint64_t ticket) {
        if (ticket && native_ && GetForegroundWindow() == native_ &&
            IsWindowEnabled(native_) && BrowsingFocusAvailable(true)) {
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
      CancelReveal();
      try {
        Resize(width_, height_, caption_inset_);
      } catch (...) {
        if (visible != old_visible)
          store_.ToggleSidebar();
        store_.SetSidebarPosition(old_side);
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
    space_picker_.Update(std::span<const SidebarRowDisplay>(rows, count),
                         context, select);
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

  void FocusEmptyPage() {
    if (!has_page_)
      empty_search_.Focus(FocusState::Programmatic);
  }

  bool UpdateSpaceStyle(const SpaceStyleDisplay& style) {
    space_editor_.UpdateSaved(style);
    return !space_editor_.presented() && SetSpaceBackdrop(style);
  }

  bool SetSpaceBackdrop(const SpaceStyleDisplay& style) {
    return background_.SetSpaceStyle(style);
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

  bool FinishSpaceEdit() { return space_editor_.Finish(false); }

  bool SpaceAutosavePresented() const {
    return space_editor_.autosave() && space_editor_.presented();
  }

  void DeactivateSpaceEditor() { space_editor_.Deactivate(); }

  void ShowWorkspaceStatus(const wchar_t* message) {
    spaces_.ShowStatus(message);
  }

  void OpenCommandBar(bool new_tab,
                      const wchar_t* text,
                      HWND island_owner = nullptr) {
    page_actions_.Close();
    if (quick_view_.open())
      return;
    space_editor_.Close();
    downloads_.Close();
    CancelReveal();
    store_.ShowCommandBar(!new_tab, has_page_);
    pinned_regular_child_command_ =
        regular_child_ && native_ && island_owner == native_;
    command_bar_.Open(text, regular_child_ && !has_page_, island_owner);
  }

  void FocusPinnedChildCommand(std::function<bool()> can_focus) {
    if (regular_child_ && !has_page_)
      command_bar_.FocusInlineInput(std::move(can_focus));
  }

  bool RefreshPinnedChildCommand() {
    if (!regular_child_ || !command_bar_.presented() ||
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
    split_board_.Preview(x, y, width, height);
  }
  void RepositionCommandScrim() {
    page_actions_.Reposition();
    command_bar_.RepositionScrim();
    space_editor_.Reposition();
    quick_view_.Reposition();
    recent_tabs_.Reposition();
  }

  void CloseCommandOverlay() {
    page_actions_.Close();
    CloseRecentTabs();
    CloseQuickView();
    space_editor_.Close(false);
    command_bar_.Close();
  }

  void ToggleSidebar() {
    if (library_.open() || command_bar_.presented() || quick_view_.open() ||
        recent_tabs_.open() || restoring_pinned_sidebar_ ||
        (pinned_space_editor_ && editing_presented_))
      return;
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
    if (has_page_)
      Perform(Action::kDismiss);
    else if (store_.sidebar_visible())
      address_.Control().Focus(FocusState::Programmatic);
    else
      empty_search_.Focus(FocusState::Programmatic);
  }

  void SetUnloadPromptPresented(bool presented) {
    if (presented) {
      spaces_.CancelDrag();
      spaces_.CancelInlineTabRename();
      page_actions_.Close();
      if (space_editor_.autosave())
        space_editor_.Deactivate();
      else
        space_editor_.Close();
      downloads_.Close();
    }
    unload_prompt_presented_ = presented;
    if (presented && pinned_sidebar_pointer_)
      ResetReveal();
    LayoutPage();
  }

  void ResetReveal() {
    spaces_.CancelDrag();
    CancelReveal();
    if (store_.sidebar_revealed()) {
      store_.SetSidebarRevealed(false);
      Resize(width_, height_, caption_inset_);
    }
  }

  void CancelFailedPinnedSidebarReveal() {
    ResetReveal();
    pointer_inside_ = true;
  }

  // Track the divider and reveal corridor even while Chromium owns mouse input.
  void TrackSidebarPointer(double x, double y, bool pressed) {
    const bool began_press = pressed && !pointer_pressed_ &&
                             (!pinned_sidebar_pointer_ || pointer_armed_);
    pointer_pressed_ = pressed;
    if (!callbacks_.clip_page ||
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
        pointer_inside_ = store_.sidebar_revealed();
        pending_reveal_ = {};
        StopPinnedSidebarResize();
        return;
      }
      pointer_armed_ = !pressed;
      if (!store_.sidebar_visible() &&
          (pressed || GetCapture() ||
           ((GetAsyncKeyState(VK_RBUTTON) | GetAsyncKeyState(VK_MBUTTON) |
             GetAsyncKeyState(VK_XBUTTON1) | GetAsyncKeyState(VK_XBUTTON2)) &
            0x8000))) {
        return;
      }
    }
    if (store_.sidebar_visible()) {
      const double outer = SidebarWidth();
      const bool over_divider =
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
    if (spaces_.InlineTabRenameActive()) {
      pending_reveal_ = {};
      pointer_inside_ = true;
      return;
    }
    const double corridor = store_.sidebar_revealed() ? SidebarWidth() : 8;
    ScheduleReveal(edge >= -24 && edge < corridor && y >= title_height_ &&
                   y < height_ + 8);
    const auto now = std::chrono::steady_clock::now();
    if (pending_reveal_ != std::chrono::steady_clock::time_point{} &&
        now >= pending_reveal_) {
      pending_reveal_ = {};
      store_.SetSidebarRevealed(pointer_inside_);
      Resize(width_, height_, caption_inset_);
    }
  }

  void Resize(double width, double height, double caption_inset) {
    width_ = width;
    height_ = height;
    caption_inset_ = caption_inset;
    const bool left = LeftSidebar();
    const bool shown = store_.sidebar_visible() || store_.sidebar_revealed();
    if (!shown)
      spaces_.CancelInlineTabRename();
    const double sidebar_width = SidebarWidth();
    sidebar_.Width(sidebar_width);
    sidebar_.Padding(
        left ? Thickness{0, 0, appearance::kSidebarDividerWidth, 0}
             : Thickness{appearance::kSidebarDividerWidth, 0, 0, 0});
    sidebar_.HorizontalAlignment(left ? HorizontalAlignment::Left
                                      : HorizontalAlignment::Right);
    sidebar_.Margin({0, title_height_, 0, 0});
    title_bar_.Layout(width, left_caption_inset_, caption_inset_, title_height_,
                      left && store_.sidebar_visible() ? sidebar_width : 0);
    sidebar_.Visibility(shown ? Visibility::Visible : Visibility::Collapsed);
    spaces_.SetLeft(left);
    downloads_.SetLeft(left);
    if (!shown)
      downloads_.Close();
    const auto label =
        store_.sidebar_visible() ? L"Hide Sidebar" : L"Show Sidebar";
    Name(sidebar_toggle_, label);
    ToolTipService::SetToolTip(sidebar_toggle_, box_value(label));
    divider_.HorizontalAlignment(left ? HorizontalAlignment::Left
                                      : HorizontalAlignment::Right);
    const double divider_position =
        std::max(0.0, sidebar_width - appearance::kSidebarDividerWidth);
    divider_.Margin(left ? Thickness{divider_position, title_height_, 0, 0}
                         : Thickness{0, title_height_, divider_position, 0});
    divider_.Visibility(store_.sidebar_visible() ? Visibility::Visible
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
  void MoveSidebar(desktop::SidebarPosition side) {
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
    if (regular_child_ &&
        (action == Action::kDevTools || action == Action::kClose ||
         (action == Action::kNewTab && has_page_)))
      return;
    callbacks_.action(callbacks_.context, action, index);
  }

  Button NavigationButton(const wchar_t* title,
                          const wchar_t* icon,
                          Action action) {
    auto button = background_.style().MakeButton(title, true);
    button.Content(Glyph(icon));
    button.IsEnabledChanged([](const auto& sender, const auto&) {
      const auto button = sender.template as<Button>();
      button.Opacity(button.IsEnabled() ? 1 : 0.42);
    });
    button.Click([this, action](auto&&, auto&&) { Perform(action); });
    return button;
  }

  void OpenSpaceEditor(const Button& anchor) {
    if (!callbacks_.workspace_action && !spaces_.pinned())
      return;
    if (command_bar_.presented() || unload_prompt_presented_ ||
        naming_presented_ || quick_view_.open() || recent_tabs_.open())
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
    space_editor_.Open(anchor);
  }

  bool HasCompetingCommandSurface() const {
    return unload_prompt_presented_ || naming_presented_ ||
           editing_presented_ || quick_view_.open();
  }

  bool CanShowRecentTabs() const {
    return !command_bar_.presented() && !HasCompetingCommandSurface();
  }

  bool PageFocusAvailable(bool allow_tooltips) const {
    return has_page_ && BrowsingFocusAvailable(allow_tooltips);
  }

  bool BrowsingFocusAvailable(bool allow_tooltips) const {
    const auto root = root_.XamlRoot();
    if (!root || !CanShowRecentTabs() || recent_tabs_.open() ||
        library_.open() || page_actions_.open()) {
      return false;
    }
    for (const auto& popup :
         Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root)) {
      const auto child = popup.Child();
      if (!allow_tooltips || !child || !child.try_as<ToolTip>())
        return false;
    }
    return true;
  }

  void SetBrowsingInputBlocked(bool blocked) {
    if (blocked) {
      spaces_.CancelDrag();
      spaces_.CancelInlineTabRename();
    }
    browsing_.IsHitTestVisible(!blocked);
    if (regular_child_)
      empty_search_.IsEnabled(!blocked);
    using Microsoft::UI::Xaml::Input::KeyboardNavigationMode;
    browsing_.TabFocusNavigation(blocked ? KeyboardNavigationMode::Cycle
                                         : KeyboardNavigationMode::Local);
    Automation::AutomationProperties::SetAccessibilityView(
        browsing_, blocked ? Automation::Peers::AccessibilityView::Raw
                           : Automation::Peers::AccessibilityView::Content);
  }

  void CommandBarVisibilityChanged(bool presented, bool restore_focus) {
    if (!presented)
      store_.DismissCommandBar();
    SetBrowsingInputBlocked(presented || editing_presented_);
    Resize(width_, height_, caption_inset_);
    if (presented)
      return;

    const auto can_restore = [this] {
      return !pinned_regular_child_command_ ||
             (GetForegroundWindow() == native_ && IsWindowVisible(native_) &&
              IsWindowEnabled(native_) && BrowsingFocusAvailable(true));
    };
    restore_focus = restore_focus && can_restore();
    Perform(Action::kDismiss, restore_focus ? 0 : 1);
    if (restore_focus && !has_page_ && can_restore()) {
      if (store_.sidebar_visible())
        address_.Control().Focus(FocusState::Programmatic);
      else
        empty_search_.Focus(FocusState::Programmatic);
    }
  }

  void LayoutPage() {
    const bool left = LeftSidebar();
    const bool pinned = store_.sidebar_visible();
    const double inset = pinned ? SidebarWidth() : 0;
    const bool status_visible = !reopen_status_.Text().empty() &&
                                (regular_child_ || CanReopenArchive());
    reopen_status_.Margin({12, title_height_ + 3, 12, 0});
    reopen_status_.Visibility(status_visible ? Visibility::Visible
                                             : Visibility::Collapsed);
    const double top = title_height_ + (status_visible ? 24 : 0);
    title_bar_.SetBlocked(!CanShowRecentTabs() || recent_tabs_.open() ||
                          library_.open());
    library_.Layout(width_, top);
    find_bar_.Layout(left ? inset : 0, left ? width_ : width_ - inset, height_);
    empty_.Visibility(has_page_ ? Visibility::Collapsed : Visibility::Visible);
    empty_.Margin(left ? Thickness{inset, top, 0, 0}
                       : Thickness{0, top, inset, 0});
    if (!width_ || !height_)
      return;
    const double hidden_edge =
        !pinned && native_ && store_.sidebar_revealed() ? SidebarWidth() : 0;
    if (callbacks_.clip_page) {
      callbacks_.clip_page(callbacks_.context, left ? hidden_edge : 0,
                           left ? 0 : hidden_edge);
    }
    callbacks_.layout(
        callbacks_.context, static_cast<int>(std::round(left ? inset : 0)),
        static_cast<int>(std::round(top)),
        static_cast<int>(std::round(std::max(0.0, width_ - inset))),
        static_cast<int>(std::round(std::max(0.0, height_ - top))),
        has_page_ && !library_.open() &&
            (!command_bar_.presented() || command_bar_.covers_page()) &&
            !unload_prompt_presented_ && !naming_presented_ &&
            (!editing_presented_ || editing_covers_page_));
  }

  void ScheduleReveal(bool reveal) {
    if (pointer_inside_ == reveal)
      return;
    pointer_inside_ = reveal;
    pending_reveal_ = std::chrono::steady_clock::now() +
                      std::chrono::milliseconds(reveal ? 100 : 220);
  }

  void CancelReveal() {
    pointer_inside_ = false;
    pending_reveal_ = {};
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
          if (command_bar_.composing() || unload_prompt_presented_ ||
              naming_presented_ || editing_presented_ || recent_tabs_.open())
            return;
          if (command_bar_.presented() && action == Action::kClose)
            command_bar_.Dismiss();
          else if (!command_bar_.presented() || action == Action::kNewTab ||
                   action == Action::kLocation || action == Action::kFind)
            Perform(action, action == Action::kClose ? tabs_.SelectedIndex()
                                                     : argument);
          args.Handled(true);
        });
    root_.KeyboardAccelerators().Append(shortcut);
  }

  const UiCallbacks& callbacks_;
  const HWND native_;
  const bool pinned_sidebar_pointer_;
  bool regular_child_ = false;
  bool pinned_regular_child_command_ = false;
  bool pinned_space_editor_ = false;
  bool restoring_pinned_sidebar_ = false;
  void* pinned_sidebar_context_ = nullptr;
  SavePinnedSidebarPreference pinned_sidebar_save_ = nullptr;
  std::optional<desktop::SidebarPosition> pending_pinned_dock_;
  bool menu_workspace_ = false;
  bool naming_presented_ = false;
  bool editing_presented_ = false;
  bool editing_covers_page_ = false;
  desktop::AvenStore store_;
  BrowserBackground background_;
  Grid root_, browsing_, sidebar_;
  Border divider_;
  Border footer_;
  AddressBar address_;
  BrowserTitleBar title_bar_;
  PageActions page_actions_;
  TextBlock reopen_status_;
  SplitBoard split_board_;
  TabSidebar tabs_;
  DownloadViews downloads_;
  SidebarSpaces spaces_;
  SpaceEditor space_editor_;
  SpacePicker space_picker_{background_.style()};
  QuickView quick_view_;
  RecentTabs recent_tabs_;
  LibraryView library_;
  void* recent_context_ = nullptr;
  RecentTabsActionCallback recent_action_ = nullptr;
  CommandBar command_bar_;
  PageFindBar find_bar_;
  Button sidebar_toggle_{nullptr}, back_{nullptr}, forward_{nullptr},
      reload_{nullptr};
  StackPanel empty_;
  Button empty_search_{nullptr}, add_{nullptr};
  std::chrono::steady_clock::time_point pending_reveal_{};
  double width_ = 0;
  double height_ = 0;
  double caption_inset_ = 0;
  double left_caption_inset_ = 0;
  double title_height_ = kCaptionHeight;
  double resize_origin_ = 0;
  double resize_start_ = 0;
  bool has_page_ = false;
  bool unload_prompt_presented_ = false;
  bool resizing_ = false;
  bool pointer_inside_ = false;
  bool pointer_pressed_ = false;
  bool pointer_armed_ = false;
};

}  // namespace aven::winui

#endif
