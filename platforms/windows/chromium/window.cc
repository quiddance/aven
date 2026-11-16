#include "aven_desktop/desktop.h"
#include "aven_desktop/ui_bridge.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <iterator>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <utility>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/page_actions_bridge.h"
#include "aven_desktop/pinned_browser_bridge.h"
#include "aven_desktop/pinned_return_bridge.h"
#include "aven_desktop/pinned_sidebar_bridge.h"
#include "aven_desktop/primary_placement_bridge.h"
#include "aven_desktop/regular_child_bridge.h"
#include "aven_desktop/space_editor_bridge.h"
#include "aven_desktop/space_picker_bridge.h"
#include "base/auto_reset.h"
#include "base/base_paths.h"
#include "base/command_line.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/logging.h"
#include "base/memory/weak_ptr.h"
#include "base/native_library.h"
#include "base/path_service.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/current_thread.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/win/scoped_gdi_object.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/javascript_dialogs/chrome_javascript_app_modal_dialog_view_factory.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/web_contents.h"
#include "ui/aura/window.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/color/color_id.h"
#include "ui/compositor/layer.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/views/background.h"
#include "ui/views/border.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/focus/focus_manager.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"
#include "ui/views/win/hwnd_util.h"

// The Windows SDK macro conflicts with Aven's factory.
#undef CreateWindow

namespace aven {
namespace {

namespace appearance = desktop::appearance;
constexpr int kSplitFrameInset = 6;

std::optional<RECT> NativePrimaryFrame(const PrimaryWindowPlacement& frame) {
  const double left = std::round(frame.x);
  const double top = std::round(frame.y);
  const double right = std::round(frame.x + frame.width);
  const double bottom = std::round(frame.y + frame.height);
  constexpr double minimum = std::numeric_limits<LONG>::lowest();
  constexpr double maximum = std::numeric_limits<LONG>::max();
  if (!(left >= minimum && top >= minimum && right <= maximum &&
        bottom <= maximum && left < right && top < bottom)) {
    return std::nullopt;
  }
  return RECT{static_cast<LONG>(left), static_cast<LONG>(top),
              static_cast<LONG>(right), static_cast<LONG>(bottom)};
}

class PageBoard final : public views::View {
  METADATA_HEADER(PageBoard, views::View)

 public:
  explicit PageBoard(base::RepeatingClosure layout)
      : layout_(std::move(layout)) {}

  void Layout(PassKey) override {
    layout_.Run();
    LayoutSuperclass<views::View>(this);
  }

 private:
  base::RepeatingClosure layout_;
};

BEGIN_METADATA(PageBoard)
END_METADATA

CommandRowKind WinUICommandRowKind(CommandRowType type) {
  switch (type) {
    case CommandRowType::kProvider:
      return CommandRowKind::kProvider;
    case CommandRowType::kNavigation:
      return CommandRowKind::kNavigation;
    case CommandRowType::kOpenTab:
      return CommandRowKind::kOpenTab;
    case CommandRowType::kClosedTab:
      return CommandRowKind::kClosedTab;
    case CommandRowType::kHistory:
      return CommandRowKind::kHistory;
  }
}

SpaceStyleDisplay WinUISpaceBackdrop(const SpaceBackdropStyle& backdrop,
                                     const std::wstring& tint) {
  SpaceStyleDisplay display{};
  display.tint = tint.c_str();
  display.appearance = !backdrop.dark   ? SpaceAppearance::kAutomatic
                       : *backdrop.dark ? SpaceAppearance::kDark
                                        : SpaceAppearance::kLight;
  display.opacity = -1;
  display.effective_opacity = backdrop.opacity;
  if (const auto& gradient = backdrop.gradient) {
    display.gradient_count = gradient->third ? 3 : 2;
    display.hue = gradient->hues[0];
    display.saturation = gradient->saturation;
    display.second_hue = gradient->hues[1];
    display.third_hue = gradient->hues[2];
  }
  return display;
}

class WindowsWindow final : public Desktop {
 public:
  WindowsWindow(Profile* profile, base::OnceClosure closed)
      : Desktop(profile), profile_(profile), closed_(std::move(closed)) {}

  ~WindowsWindow() override {
    primary_open_timeout_.Stop();
    StopPinnedPretranslation();
    weak_factory_.InvalidateWeakPtrs();
    if (regular_child_handle_ && !regular_child_context_->closed) {
      // The outer WinUI loop disposes its child after Chromium tears down.
      regular_child_context_.release()->abandoned = true;
    }
    if (pinned_api_)
      pinned_api_->cancel_primary_open(this);
    EndRankedCommand();
    ResetRenderer();
    if (pinned_api_)
      pinned_api_->retire_primary(this, nullptr, false);
    if (api_)
      api_->destroy();
  }

  bool Show() override {
    if (!LoadUi())
      return false;
    host_ = api_->open(MakeCallbacks(this));
    if (!host_) {
      LOG(ERROR) << "Could not open the WinUI shell. Error: " << GetLastError();
      return false;
    }
    return AttachRenderer();
  }

  void ShowPrimary(base::OnceCallback<void(bool)> ready) override {
    const auto& command = *base::CommandLine::ForCurrentProcess();
    if (!command.HasSwitch(kPinnedWinUiSwitch) ||
        command.HasSwitch("headless")) {
      Desktop::ShowPrimary(std::move(ready));
      return;
    }
    primary_ready_ = std::move(ready);
    if (!LoadUi() || !pinned_api_ || !QueuePrimaryOwner()) {
      FailPrimaryShow();
      return;
    }
    primary_open_timeout_.Start(FROM_HERE, base::Seconds(10),
                                base::BindOnce(&WindowsWindow::FailPrimaryShow,
                                               weak_factory_.GetWeakPtr()));
  }

 private:
  struct RegularChildContext {
    base::WeakPtr<WindowsWindow> window;
    bool closed = false;
    bool abandoned = false;
  };

  bool CanOpenNativeRegularChild() const override {
    return open_regular_child_ && pinned_pretranslator_installed_ &&
           regular_child_controls_ && !primary_ready_ &&
           !pinned_close_queued_ && !pinned_retire_failed_ && renderer_ &&
           !renderer_->IsClosed() && CanTraversePageFocus() &&
           CanRankCommands() && IsPrimaryOwner(host_) &&
           can_use_page_history_ &&
           (!active() || can_use_page_history_(host_)) &&
           regular_child_controls_->can_open(host_,
                                             const_cast<WindowsWindow*>(this));
  }

  void ShowRegularChild(Desktop& source,
                        base::OnceCallback<void(bool)> ready) override {
    auto& primary = static_cast<WindowsWindow&>(source);
    if (!primary.CanOpenNativeRegularChild()) {
      std::move(ready).Run(false);
      return;
    }
    regular_primary_ = primary.weak_factory_.GetWeakPtr();
    regular_child_api_ = primary.regular_child_api_;
    regular_child_island_ = primary.regular_child_island_;
    regular_child_controls_ = primary.regular_child_controls_;
    regular_child_appearance_ = primary.regular_child_appearance_;
    pinned_pretranslate_ = primary.pinned_pretranslate_;
    can_use_page_history_ = primary.can_use_page_history_;
    regular_child_context_ =
        std::make_unique<RegularChildContext>(weak_factory_.GetWeakPtr());
    regular_child_ready_ = std::move(ready);
    const auto preferences = primary.GetSidebarPreferences();
    const bool right = preferences && preferences->right;
    const bool visible = !preferences || preferences->visible;
    const auto callbacks = MakeCallbacks(regular_child_context_.get());
    if (regular_child_appearance_) {
      const auto backdrop = GetActiveSpaceBackdrop();
      const auto tint = backdrop ? base::UTF8ToWide(backdrop->tint) : L"";
      const auto display =
          backdrop ? std::optional(WinUISpaceBackdrop(*backdrop, tint))
                   : std::nullopt;
      regular_child_handle_ = regular_child_appearance_->open(
          primary.host_, &primary, callbacks, right, visible,
          display ? &*display : nullptr);
    } else {
      regular_child_handle_ = primary.open_regular_child_(
          primary.host_, &primary, callbacks, right, visible);
    }
    if (!regular_child_handle_) {
      std::move(regular_child_ready_).Run(false);
      return;
    }
    host_ = regular_child_api_->hwnd(regular_child_handle_);
    if (!IsRegularChildOwner(host_) || !AttachRenderer()) {
      CloseWindow();
      return;
    }
    if (GetForegroundWindow() != host_)
      ActivateRegularWindow();
    if (GetForegroundWindow() != host_) {
      CloseWindow();
      return;
    }
    primary.regular_child_ = weak_factory_.GetWeakPtr();
    std::move(regular_child_ready_).Run(true);
  }

  bool QueuePrimaryOwner() {
    const auto opened = [](void* self, HWND owner) {
      static_cast<WindowsWindow*>(self)->NativeOwnerReady(owner);
    };
    if (!open_primary_with_placement_)
      return pinned_api_->open_primary(MakeCallbacks(this), this, opened);

    const auto saved = GetPrimaryWindowPlacement();
    const auto frame = saved ? NativePrimaryFrame(*saved) : std::nullopt;
    return open_primary_with_placement_(
        MakeCallbacks(this), this, opened, frame ? &*frame : nullptr,
        [](void* self, HWND owner, RECT frame) {
          auto* window = static_cast<WindowsWindow*>(self);
          if (!window->pinned_close_queued_ && window->CanTraversePageFocus() &&
              window->IsPrimaryPlacementOwner(owner)) {
            window->SaveNativePrimaryFrame(frame);
          }
        });
  }

  bool LoadUi() {
    base::FilePath directory;
    if (!base::PathService::Get(base::DIR_EXE, &directory))
      return false;
    const auto path = directory.AppendASCII("AvenWinUI.dll");
    base::NativeLibrary library;
    if (primary_ready_) {
      // ChromeMain retains this exact module until ContentMain returns.
      library = ::GetModuleHandleW(path.value().c_str());
      if (!library) {
        PLOG(ERROR) << "Could not find the loaded app-local AvenWinUI.dll";
        return false;
      }
    } else {
      base::NativeLibraryLoadError error;
      library = base::LoadNativeLibrary(path, &error);
      if (!library) {
        LOG(ERROR) << "Could not load AvenWinUI.dll: " << error.ToString();
        return false;
      }
    }
    auto get_api = reinterpret_cast<GetUiApi>(
        base::GetFunctionPointerFromNativeLibrary(library, kGetUiApiSymbol));
    if (!get_api)
      return false;
    api_ = get_api();
    if (!api_)
      return false;
    if (primary_ready_) {
      const auto get_pinned = reinterpret_cast<GetPinnedBrowserUiApi>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kGetPinnedBrowserUiApiSymbol));
      const auto get_island = reinterpret_cast<GetPrimaryIslandApi>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kGetPrimaryIslandApiSymbol));
      const auto get_focus = reinterpret_cast<GetPinnedTabFocusApi>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kGetPinnedTabFocusApiSymbol));
      pinned_tab_focus_ = get_focus ? get_focus() : nullptr;
      pinned_api_ = get_pinned ? get_pinned() : nullptr;
      island_api_ = get_island ? get_island() : nullptr;
      pinned_pretranslate_ = reinterpret_cast<PreTranslatePinnedBrowserMessage>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kPreTranslatePinnedBrowserMessageSymbol));
      if (!pinned_api_ || !pinned_api_->open_primary ||
          !pinned_api_->cancel_primary_open || !pinned_api_->retire_primary ||
          !island_api_ || !island_api_->present_pages) {
        pinned_api_ = nullptr;
        return false;
      }
      const auto get_child = reinterpret_cast<GetRegularChildApi>(
          base::GetFunctionPointerFromNativeLibrary(library,
                                                    kGetRegularChildApiSymbol));
      const auto get_child_island = reinterpret_cast<GetRegularChildIslandApi>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kGetRegularChildIslandApiSymbol));
      const auto get_child_controls =
          reinterpret_cast<GetPinnedRegularChildControlsApi>(
              base::GetFunctionPointerFromNativeLibrary(
                  library, kGetPinnedRegularChildControlsApiSymbol));
      const auto open_child = reinterpret_cast<OpenPinnedRegularChild>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kOpenPinnedRegularChildSymbol));
      if (get_child && get_child_island && get_child_controls && open_child) {
        const auto* child = get_child();
        const auto* island = get_child_island();
        const auto* controls = get_child_controls();
        if (child && child->bind && child->hwnd && child->update &&
            child->command && child->sidebar && child->request_close &&
            child->retire && child->activate && island &&
            island->present_page && controls && controls->can_open &&
            controls->refresh) {
          open_regular_child_ = open_child;
          regular_child_api_ = child;
          regular_child_island_ = island;
          regular_child_controls_ = controls;
          const auto get_child_appearance =
              reinterpret_cast<GetPinnedRegularChildAppearanceApi>(
                  base::GetFunctionPointerFromNativeLibrary(
                      library, kGetPinnedRegularChildAppearanceApiSymbol));
          const auto* child_appearance =
              get_child_appearance ? get_child_appearance() : nullptr;
          if (child_appearance && child_appearance->open &&
              child_appearance->set)
            regular_child_appearance_ = child_appearance;
        }
      }
      if (SupportsPrimaryWindowPlacement()) {
        const auto open_with_placement =
            reinterpret_cast<OpenPinnedPrimaryWithPlacement>(
                base::GetFunctionPointerFromNativeLibrary(
                    library, kOpenPinnedPrimaryWithPlacementSymbol));
        const auto get_placement = reinterpret_cast<GetPrimaryPlacementApi>(
            base::GetFunctionPointerFromNativeLibrary(
                library, kGetPrimaryPlacementApiSymbol));
        const auto* placement =
            open_with_placement && get_placement ? get_placement() : nullptr;
        if (placement && placement->normal_frame) {
          open_primary_with_placement_ = open_with_placement;
          normal_primary_frame_ = placement->normal_frame;
        }
      }
      update_pinned_sidebar_ = reinterpret_cast<UpdatePinnedSidebar>(
          base::GetFunctionPointerFromNativeLibrary(
              library, kUpdatePinnedSidebarSymbol));
      configure_pinned_sidebar_preferences_ =
          reinterpret_cast<ConfigurePinnedSidebarPreferences>(
              base::GetFunctionPointerFromNativeLibrary(
                  library, kConfigurePinnedSidebarPreferencesSymbol));
      cancel_pinned_sidebar_reveal_ =
          reinterpret_cast<CancelPinnedSidebarReveal>(
              base::GetFunctionPointerFromNativeLibrary(
                  library, kCancelPinnedSidebarRevealSymbol));
      if (update_pinned_sidebar_) {
        update_pinned_return_ = reinterpret_cast<UpdatePinnedReturn>(
            base::GetFunctionPointerFromNativeLibrary(
                library, kUpdatePinnedReturnSymbol));
        bind_pinned_space_editor_ = reinterpret_cast<BindPinnedSpaceEditor>(
            base::GetFunctionPointerFromNativeLibrary(
                library, kBindPinnedSpaceEditorSymbol));
        const auto get_editor = reinterpret_cast<GetSpaceEditorAutosave>(
            base::GetFunctionPointerFromNativeLibrary(
                library, kGetSpaceEditorAutosaveSymbol));
        const auto* editor = get_editor ? get_editor() : nullptr;
        if (bind_pinned_space_editor_ && editor && editor->enable &&
            editor->finish && api_->space_style) {
          space_editor_ = editor;
        }
      }
    }
    refresh_command_results_ = reinterpret_cast<RefreshCommandResults>(
        base::GetFunctionPointerFromNativeLibrary(
            library, kRefreshCommandResultsSymbol));
    update_split_tabs_ = reinterpret_cast<UpdateSplitTabs>(
        base::GetFunctionPointerFromNativeLibrary(library,
                                                  kUpdateSplitTabsSymbol));
    update_space_picker_ = reinterpret_cast<UpdateSpacePicker>(
        base::GetFunctionPointerFromNativeLibrary(library,
                                                  kUpdateSpacePickerSymbol));
    focus_empty_page_ = reinterpret_cast<FocusEmptyPageControl>(
        base::GetFunctionPointerFromNativeLibrary(
            library, kFocusEmptyPageControlSymbol));
    can_use_page_history_ = reinterpret_cast<CanUsePageHistory>(
        base::GetFunctionPointerFromNativeLibrary(library,
                                                  kCanUsePageHistorySymbol));
    return true;
  }

  template <typename Context>
  static WindowsWindow* CallbackWindow(void* self) {
    if constexpr (std::is_same_v<Context, RegularChildContext>)
      return static_cast<RegularChildContext*>(self)->window.get();
    return static_cast<WindowsWindow*>(self);
  }

  template <typename Context>
  UiCallbacks MakeCallbacks(Context* context) {
    UiCallbacks callbacks{
        .context = context,
        .action =
            [](void* self, Action action, size_t index) {
              if (auto* window = CallbackWindow<Context>(self))
                window->OnAction(action, index);
            },
        .resolve = [](void* self, const wchar_t* text,
                      bool* valid) -> const wchar_t* {
          if (auto* window = CallbackWindow<Context>(self))
            return window->ResolveInput(text, valid);
          *valid = false;
          return L"";
        },
        .submit =
            [](void* self) {
              if (auto* window = CallbackWindow<Context>(self);
                  window && !window->primary_ready_ &&
                  !window->regular_child_ready_ &&
                  !window->pinned_close_queued_)
                window->SubmitInput();
            },
        .layout =
            [](void* self, int x, int y, int width, int height, bool visible) {
              if (auto* window = CallbackWindow<Context>(self))
                window->Layout(x, y, width, height, visible);
            },
        .closed =
            [](void* self) {
              if constexpr (std::is_same_v<Context, RegularChildContext>) {
                auto* child_context = static_cast<RegularChildContext*>(self);
                child_context->closed = true;
                if (child_context->abandoned) {
                  // WinUI destroys the native child and view before this ack.
                  delete child_context;
                  return;
                }
              }
              if (auto* window = CallbackWindow<Context>(self))
                window->OnClosed();
            },
        .find =
            [](void* self, const wchar_t* query, bool forward, bool next) {
              if (auto* window = CallbackWindow<Context>(self))
                window->FindText(base::WideToUTF16(query), forward, next);
            },
        .dismiss_find =
            [](void* self) {
              if (auto* window = CallbackWindow<Context>(self))
                window->DismissFind(true);
            },
    };
    if (cancel_pinned_sidebar_reveal_) {
      callbacks.clip_page = [](void* context, double left, double right) {
        if (auto* window = CallbackWindow<Context>(context)) {
          window->sidebar_clip_left_ = left;
          window->sidebar_clip_right_ = right;
        }
      };
    }
    if (space_editor_) {
      callbacks.edit_space_style = [](void* self,
                                      const SpaceStyleDisplay& edit) {
        auto* window = CallbackWindow<Context>(self);
        return window && window->SavePinnedSpaceEdit(edit);
      };
    }
    if (CanRankCommands()) {
      callbacks.command_results = [](void* self, const wchar_t* query, int move,
                                     bool clear_provider, void* sink,
                                     CommandResults results) {
        if (auto* window = CallbackWindow<Context>(self))
          window->GetCommandRows(query, move, clear_provider, sink, results);
        else
          results(sink, nullptr, 0, L"");
      };
      callbacks.command_submit = [](void* self, size_t index, bool use_index,
                                    bool provider_only) {
        auto* window = CallbackWindow<Context>(self);
        if (!window || window->primary_ready_ || window->regular_child_ready_ ||
            window->pinned_close_queued_)
          return CommandResult::kNone;
        return window->SubmitRankedCommand(
            use_index ? std::optional(index) : std::nullopt, provider_only);
      };
    }
    return callbacks;
  }

  static bool IsNativeOwner(HWND owner, std::wstring_view class_name) {
    DWORD process = 0;
    wchar_t name[64] = {};
    return owner &&
           GetWindowThreadProcessId(owner, &process) == GetCurrentThreadId() &&
           process == GetCurrentProcessId() &&
           GetClassNameW(owner, name, static_cast<int>(std::size(name))) &&
           name == class_name;
  }

  static bool IsPrimaryOwner(HWND owner) {
    return IsNativeOwner(owner, L"AvenPrimaryIslandWindow");
  }

  static bool IsRegularChildOwner(HWND owner) {
    return IsNativeOwner(owner, L"AvenRegularChildIslandWindow");
  }

  bool IsPrimaryPlacementOwner(HWND owner) const {
    return normal_primary_frame_ && !primary_ready_ && !pinned_retire_failed_ &&
           renderer_ && !renderer_->IsClosed() && owner == host_ &&
           IsPrimaryOwner(owner) && IsWindowVisible(owner);
  }

  void SaveNativePrimaryFrame(const RECT& frame) {
    if (IsRectEmpty(&frame))
      return;
    SavePrimaryWindowPlacement({static_cast<double>(frame.left),
                                static_cast<double>(frame.top),
                                static_cast<double>(frame.right) - frame.left,
                                static_cast<double>(frame.bottom) - frame.top});
  }

  void NativeOwnerReady(HWND owner) {
    if (!primary_ready_)
      return;
    if (!IsPrimaryOwner(owner)) {
      FailPrimaryShow();
      return;
    }
    host_ = owner;
    QueuePrimaryAttachment();
  }

  void QueuePrimaryAttachment() {
    if (!host_ || !primary_ready_ || !initial_layout_ ||
        primary_attach_queued_ || pinned_close_queued_) {
      return;
    }
    primary_attach_queued_ = true;
    // Leave the WinUI owner and layout callbacks before attaching Chromium.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WindowsWindow::AttachPrimary,
                                  weak_factory_.GetWeakPtr()));
  }

  void AttachPrimary() {
    primary_attach_queued_ = false;
    if (!primary_ready_ || pinned_close_queued_)
      return;
    if (!IsPrimaryOwner(host_)) {
      FailPrimaryShow();
      return;
    }
    if (!initial_layout_ || !LayoutFitsOwner(*initial_layout_))
      return;
    if (!AttachRenderer()) {
      FailPrimaryShow();
      return;
    }
    if (configure_pinned_sidebar_preferences_) {
      if (const auto preferences = GetSidebarPreferences()) {
        pinned_sidebar_preferences_bound_ =
            configure_pinned_sidebar_preferences_(
                host_, this, preferences->visible, preferences->right,
                [](void* context, HWND owner,
                   PinnedSidebarPreference preference, bool value) {
                  auto* window = static_cast<WindowsWindow*>(context);
                  return window->SaveSidebarPreference(owner, preference,
                                                       value);
                });
      }
    }
    if (!primary_ready_ || pinned_close_queued_)
      return;
    if (!IsPrimaryOwner(host_) || !renderer_ || renderer_->IsClosed()) {
      FailPrimaryShow();
      return;
    }
    primary_open_timeout_.Stop();
    StartPinnedPretranslation();
    if (pinned_pretranslator_installed_ && pinned_tab_focus_ &&
        pinned_tab_focus_->bind && pinned_tab_focus_->enter_island) {
      pinned_tab_focus_bound_ = pinned_tab_focus_->bind(
          this, host_, views::HWNDForWidget(renderer_.get()),
          [](void* self, bool reverse) {
            static_cast<WindowsWindow*>(self)->FocusPinnedPage(reverse);
          });
    }
    if (pinned_pretranslator_installed_ && open_regular_child_ &&
        can_use_page_history_ && SupportsSwiftRegularWindow() &&
        CanRankCommands()) {
      regular_child_api_->bind(this, [](void* context) {
        static_cast<WindowsWindow*>(context)->OpenRegularWindow();
      });
    }
    SetChromeBeforeUnloadParentResolver(base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> primary,
           content::WebContents* page) -> aura::Window* {
          if (!primary || !page || page->IsBeingDestroyed() ||
              page->IsCrashed()) {
            return nullptr;
          }
          auto* owner = primary->FindPendingBeforeUnloadWindow(page);
          if (owner == primary.get())
            return primary->PendingBeforeUnloadParent();
          auto* child = primary->regular_child_.get();
          return child && owner == child ? child->PendingBeforeUnloadParent()
                                         : nullptr;
        },
        weak_factory_.GetWeakPtr()));
    std::move(primary_ready_).Run(true);
  }

  aura::Window* PendingBeforeUnloadParent() {
    if (primary_ready_ || regular_child_ready_ || pinned_close_queued_ ||
        pinned_retire_failed_ || !renderer_ || renderer_->IsClosed() ||
        !(IsRegularChild() ? IsRegularChildOwner(host_)
                           : IsPrimaryOwner(host_)) ||
        GetAncestor(host_, GA_ROOT) != host_ || !IsWindowVisible(host_)) {
      return nullptr;
    }
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    if (!viewport || GetAncestor(viewport, GA_PARENT) != host_ ||
        GetWindowThreadProcessId(viewport, nullptr) != GetCurrentThreadId()) {
      return nullptr;
    }
    // Views resolves the renderer's Aura parent to the WinUI host's child HWND.
    auto* parent = renderer_->GetNativeWindow();
    return parent && parent->GetRootWindow() ? parent : nullptr;
  }

  void StartPinnedPretranslation() {
    if (!pinned_pretranslate_ || !base::CurrentUIThread::IsSet())
      return;
    pinned_pretranslator_installed_ =
        base::CurrentUIThread::Get()->SetNativeMessagePretranslator(
            base::BindRepeating(
                [](base::WeakPtr<WindowsWindow> owner, const MSG& message) {
                  return owner &&
                         ((owner->regular_child_ &&
                           owner->regular_child_->PreTranslate(message)) ||
                          owner->PreTranslate(message));
                },
                weak_factory_.GetWeakPtr()));
  }

  bool PreTranslate(const MSG& message) {
    if (!host_ || !renderer_ || renderer_->IsClosed() || pinned_close_queued_)
      return false;
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    return viewport && GetParent(viewport) == host_ &&
           pinned_pretranslate_(
               IsRegularChild()
                   ? static_cast<void*>(regular_child_context_.get())
                   : this,
               host_, viewport, &message);
  }

  void StopPinnedPretranslation() {
    if (std::exchange(pinned_pretranslator_installed_, false) &&
        base::CurrentUIThread::IsSet()) {
      base::CurrentUIThread::Get()->SetNativeMessagePretranslator({});
    }
  }

  void FailPrimaryShow() {
    if (!primary_ready_)
      return;
    LOG(ERROR) << "Could not prepare the exact Aven primary WinUI Island";
    primary_open_timeout_.Stop();
    if (pinned_api_)
      pinned_api_->cancel_primary_open(this);
    ResetRenderer();
    if (pinned_api_)
      pinned_api_->retire_primary(this, nullptr, false);
    host_ = nullptr;
    PostPrimaryCompletion(false);
  }

  void PostPrimaryCompletion(bool ready) {
    if (!primary_ready_)
      return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(std::move(primary_ready_), ready));
  }

  bool AttachRenderer() {
    const bool island = pinned_api_ || regular_child_handle_;
    if (island && (!initial_layout_ || !LayoutFitsOwner(*initial_layout_)))
      return false;
    renderer_ = std::make_unique<views::Widget>();
    views::Widget::InitParams params(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET,
        views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
    params.bounds = gfx::Rect(1, 1);
    renderer_->Init(std::move(params));
    board_ = renderer_->SetContentsView(
        std::make_unique<PageBoard>(base::BindRepeating(
            &WindowsWindow::LayoutPanes, weak_factory_.GetWeakPtr())));
    board_->SetBackground(
        views::CreateSolidBackground(ui::kColorWindowBackground));
    for (auto& pane : panes_) {
      pane.frame = board_->AddChildView(std::make_unique<views::View>());
      pane.frame->SetPaintToLayer();
      pane.frame->layer()->SetFillsBoundsOpaquely(false);
      pane.frame->SetVisible(false);
      pane.web =
          pane.frame->AddChildView(std::make_unique<views::WebView>(profile_));
      pane.web->SetPaintToLayer();
      pane.web->layer()->SetFillsBoundsOpaquely(false);
      pane.web->layer()->SetRoundedCornerRadius(
          gfx::RoundedCornersF(appearance::kPageCornerRadius));
      pane.focus = pane.web->AddWebContentsFocusedCallback(base::BindRepeating(
          &WindowsWindow::OnPaneFocused, weak_factory_.GetWeakPtr()));
    }
    HWND child = views::HWNDForWidget(renderer_.get());
    SetWindowLongPtrW(
        child, GWL_STYLE,
        (GetWindowLongPtrW(child, GWL_STYLE) & ~WS_POPUP) | WS_CHILD);
    SetLastError(ERROR_SUCCESS);
    if ((!SetParent(child, host_) && GetLastError() != ERROR_SUCCESS) ||
        (island && GetParent(child) != host_)) {
      return false;
    }
    if (island && !ApplyLayout(*initial_layout_))
      return false;
    Update();
    return true;
  }

  void Update() override {
    if (!board_ || !host_)
      return;
    auto* selected = active();
    bool complete_splits = false;
    const auto groups = GetSplitGroups(&complete_splits);
    const auto group =
        std::ranges::find(groups, selected, &SplitGroup::selected);
    UpdatePanes(selected && group != groups.end() ? &*group : nullptr);
    if (previous_selection_.get() != selected) {
      previous_selection_ = selected ? selected->GetWeakPtr() : nullptr;
      RefreshRankedCommand();
    }
    std::vector<std::wstring> titles;
    const auto pages = tabs();
    titles.reserve(pages.size());
    for (const auto& tab : pages) {
      auto title = tab->GetTitle();
      if (title.empty())
        title = base::UTF8ToUTF16(tab->GetVisibleURL().host());
      titles.push_back(title.empty() ? L"New Tab" : base::UTF16ToWide(title));
    }
    std::vector<TabDisplay> rows;
    if (update_split_tabs_) {
      std::erase_if(sidebar_tabs_, [&](const auto& tab) {
        return !tab.second ||
               std::ranges::find(pages, tab.second.get()) == pages.end();
      });
    }
    for (size_t index = 0; index < titles.size(); ++index)
      rows.push_back({titles[index].c_str(), pages[index].get() == selected,
                      SidebarTabToken(pages[index].get())});
    const GURL url = selected ? selected->GetVisibleURL() : GURL();
    std::wstring address =
        url.has_host() ? base::UTF8ToWide(url.host()) : L"Search or Enter URL…";
    if (url.SchemeIs("http"))
      address = L"Not secure  ·  " + address;
    const bool back = selected && selected->GetController().CanGoBack();
    const bool forward = selected && selected->GetController().CanGoForward();
    const bool loading = selected && selected->IsLoading();
    if (regular_child_handle_) {
      if (regular_child_appearance_ && !regular_child_ready_ &&
          !pinned_close_queued_) {
        const auto backdrop = GetActiveSpaceBackdrop().value_or(
            SpaceBackdropStyle{std::nullopt,
                               {},
                               appearance::kDefaultBackgroundOpacity,
                               std::nullopt});
        const auto tint = base::UTF8ToWide(backdrop.tint);
        regular_child_appearance_->set(regular_child_handle_,
                                       regular_child_context_.get(),
                                       WinUISpaceBackdrop(backdrop, tint));
      }
      regular_child_api_->update(regular_child_handle_, rows.data(),
                                 rows.size(), address.c_str(), back, forward,
                                 loading, selected != nullptr);
      return;
    }
    PublishPinnedSidebar(groups, complete_splits);
    if (update_split_tabs_)
      UpdateSidebar(rows, pages, groups);
    api_->update(rows.data(), rows.size(), address.c_str(), back, forward,
                 loading, selected != nullptr);
  }

  struct PinnedRow {
    SidebarRowKind kind;
    std::string id;
    std::wstring title;
    std::wstring icon;
    bool selected = false;
    bool collapsed = false;
    std::vector<PinnedRow> panes;
  };

  struct PinnedTarget {
    PinnedSidebarAction action;
    SidebarRowKind kind;
    std::string placement;
    base::WeakPtr<content::WebContents> page;
    std::vector<base::WeakPtr<content::WebContents>> group;
    bool collapsed = false;
    uint64_t ticket = 0;
    std::optional<SidebarPinReturn> pin_return = std::nullopt;
    uint64_t return_ticket = 0;

    bool Matches(const PinnedTarget& other) const {
      return action == other.action && kind == other.kind &&
             placement == other.placement && page.get() == other.page.get() &&
             collapsed == other.collapsed &&
             std::ranges::equal(group, other.group, {},
                                &base::WeakPtr<content::WebContents>::get,
                                &base::WeakPtr<content::WebContents>::get);
    }
  };

  struct PinnedProjection {
    std::string space;
    std::vector<PinnedRow> rows;
    std::map<std::string, PinnedTarget> targets;
  };

  std::optional<PinnedProjection> ProjectPinnedSidebar(
      const std::vector<SplitGroup>& groups,
      bool complete_splits) const {
    if (!complete_splits)
      return std::nullopt;
    const auto sidebar = Sidebar();
    const auto spaces = Spaces();
    const auto space =
        std::ranges::find(spaces, sidebar.space_id, &SpaceDisplay::id);
    using Kind = SidebarEntry::Kind;
    if (sidebar.space_id.empty() || space == spaces.end() || !space->selected ||
        std::ranges::count(sidebar.entries, Kind::kNewTab,
                           &SidebarEntry::kind) != 1) {
      return std::nullopt;
    }
    std::map<content::WebContents*, const SplitGroup*> membership;
    for (const auto& group : groups) {
      if (std::ranges::count_if(sidebar.entries, [&](const auto& row) {
            return row.kind == Kind::kTab && row.page.get() == group.anchor;
          }) != 1) {
        return std::nullopt;
      }
      for (auto page : group.pages)
        membership.emplace(page.get(), &group);
    }

    PinnedProjection projection{sidebar.space_id, {}, {}};
    auto& targets = projection.targets;
    bool unique = true;
    const auto tab =
        [&](SidebarRowKind kind, std::string id, std::u16string title,
            const std::u16string& icon,
            base::WeakPtr<content::WebContents> page, bool elsewhere,
            std::string placement = {}, const SplitGroup* split = nullptr,
            const std::optional<SidebarPinReturn>& pin_return = std::nullopt) {
          if (page && title.empty()) {
            title = page->GetTitle();
            if (title.empty())
              title = base::UTF8ToUTF16(page->GetVisibleURL().host());
          }
          if (title.empty())
            title = u"New Tab";
          if (elsewhere)
            title += u" · In another window";
          if (page) {
            auto [target, inserted] =
                targets.emplace(id, PinnedTarget{PinnedSidebarAction::kSelect,
                                                 kind,
                                                 std::move(placement),
                                                 page,
                                                 {}});
            unique &= inserted && !id.empty();
            target->second.pin_return = pin_return;
            if (split) {
              for (auto member : split->pages)
                target->second.group.push_back(member->GetWeakPtr());
            }
          }
          return PinnedRow{kind,
                           std::move(id),
                           base::UTF16ToWide(title),
                           base::UTF16ToWide(icon),
                           page && page.get() == active(),
                           false,
                           {}};
        };
    for (const auto& row : sidebar.essentials) {
      projection.rows.push_back(tab(SidebarRowKind::kEssential, row.id,
                                    row.title, row.icon, row.page,
                                    row.in_other_window));
    }
    projection.rows.push_back({SidebarRowKind::kSpace,
                               space->id,
                               base::UTF16ToWide(space->title),
                               base::UTF16ToWide(space->symbol),
                               true,
                               sidebar.pins_collapsed,
                               {}});
    unique &=
        targets
            .emplace(space->id, PinnedTarget{PinnedSidebarAction::kTogglePins,
                                             SidebarRowKind::kSpace,
                                             {},
                                             {},
                                             {},
                                             sidebar.pins_collapsed})
            .second;

    std::string folder_id;
    for (const auto& row : sidebar.entries) {
      if (row.IsTab() && !row.page && !row.in_other_window)
        return std::nullopt;
      switch (row.kind) {
        case Kind::kDivider:
          projection.rows.push_back(
              {SidebarRowKind::kDivider, "", L"", L"", false, false, {}});
          break;
        case Kind::kNewTab:
          projection.rows.push_back(
              {SidebarRowKind::kNewTab, "", L"", L"", false, false, {}});
          break;
        case Kind::kFolder:
          folder_id = row.id;
          projection.rows.push_back({SidebarRowKind::kFolder,
                                     row.id,
                                     base::UTF16ToWide(row.title),
                                     base::UTF16ToWide(row.icon),
                                     false,
                                     row.collapsed,
                                     {}});
          unique &=
              !row.id.empty() &&
              targets
                  .emplace(row.id,
                           PinnedTarget{PinnedSidebarAction::kToggleFolder,
                                        SidebarRowKind::kFolder,
                                        {},
                                        {},
                                        {},
                                        row.collapsed})
                  .second;
          break;
        case Kind::kPin:
        case Kind::kFolderTab:
        case Kind::kTab: {
          const auto group = membership.find(row.page.get());
          if (group != membership.end()) {
            if (row.page.get() != group->second->anchor)
              break;
            auto& split = projection.rows.emplace_back(
                PinnedRow{SidebarRowKind::kSplit,
                          row.id,
                          L"",
                          L"",
                          group->second->selected != nullptr,
                          false,
                          {}});
            for (auto pane : group->second->pages) {
              const auto key =
                  row.id + ":" + std::to_string(split.panes.size());
              split.panes.push_back(
                  tab(SidebarRowKind::kSplit, key,
                      pane.get() == group->second->anchor ? row.title
                                                          : std::u16string(),
                      {}, pane->GetWeakPtr(), false, row.id, group->second));
            }
            break;
          }
          const auto kind = row.kind == Kind::kFolderTab
                                ? SidebarRowKind::kFolderTab
                            : row.kind == Kind::kPin ? SidebarRowKind::kPin
                                                     : SidebarRowKind::kRegular;
          if (row.kind == Kind::kFolderTab && folder_id.empty())
            return std::nullopt;
          projection.rows.push_back(tab(
              kind, row.id, row.title, row.icon, row.page, row.in_other_window,
              row.kind == Kind::kFolderTab ? folder_id : std::string(), nullptr,
              row.IsPin() ? row.pin_return : std::nullopt));
          break;
        }
      }
    }
    return unique ? std::optional(std::move(projection)) : std::nullopt;
  }

  void PublishPinnedSidebar(const std::vector<SplitGroup>& groups,
                            bool complete_splits) {
    if (!update_pinned_sidebar_ || primary_ready_ || pinned_close_queued_ ||
        pinned_retire_failed_ || !IsPrimaryOwner(host_)) {
      return;
    }
    auto projection = ProjectPinnedSidebar(groups, complete_splits);
    if (projection) {
      std::vector<PinnedSidebarTarget> targets;
      bool returns_changed = false;
      for (auto& [id, target] : projection->targets) {
        const auto old = pinned_sidebar_.targets.find(id);
        const bool same_row = projection->space == pinned_sidebar_.space &&
                              old != pinned_sidebar_.targets.end() &&
                              target.Matches(old->second);
        target.ticket =
            same_row ? old->second.ticket : ++pinned_sidebar_ticket_;
        if (update_pinned_return_ && target.pin_return) {
          if (same_row && target.pin_return == old->second.pin_return)
            target.return_ticket = old->second.return_ticket;
          if (!target.return_ticket) {
            target.return_ticket = ++pinned_return_ticket_;
            returns_changed = true;
          }
        }
        targets.push_back({id.c_str(), target.ticket});
      }
      returns_changed |=
          std::ranges::any_of(pinned_sidebar_.targets, [&](const auto& old) {
            const auto target = projection->targets.find(old.first);
            return old.second.return_ticket &&
                   (target == projection->targets.end() ||
                    !target->second.return_ticket);
          });
      std::vector<SidebarRowDisplay> rows;
      std::vector<std::vector<SplitPaneDisplay>> panes;
      panes.reserve(groups.size());
      for (const auto& row : projection->rows) {
        SidebarRowDisplay display{row.kind,
                                  row.id.c_str(),
                                  row.title.c_str(),
                                  row.icon.c_str(),
                                  row.selected,
                                  row.collapsed,
                                  row.kind == SidebarRowKind::kPin ||
                                      row.kind == SidebarRowKind::kFolderTab};
        if (!row.panes.empty()) {
          auto& members = panes.emplace_back();
          for (const auto& pane : row.panes) {
            members.push_back(
                {pane.id.c_str(), pane.title.c_str(), pane.selected});
          }
          display.split_id = row.id.c_str();
          display.split_panes = members.data();
          display.split_pane_count = members.size();
        }
        rows.push_back(display);
      }
      if (update_pinned_sidebar_(
              host_, rows.data(), rows.size(), targets.data(), targets.size(),
              this,
              [](void* context, PinnedSidebarAction action, uint64_t ticket) {
                auto* host = static_cast<WindowsWindow*>(context);
                base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                    FROM_HERE,
                    base::BindOnce(&WindowsWindow::RunPinnedSidebarAction,
                                   host->weak_factory_.GetWeakPtr(), action,
                                   ticket));
              })) {
        pinned_sidebar_.space = std::move(projection->space);
        pinned_sidebar_.targets = std::move(projection->targets);
        if (returns_changed)
          PublishPinnedReturns();
        return;
      }
    }
    if (projection || !pinned_sidebar_.space.empty()) {
      pinned_sidebar_ = {};
      if (update_pinned_return_)
        PublishPinnedReturns();
      update_pinned_sidebar_(host_, nullptr, 0, nullptr, 0, this, nullptr);
    }
  }

  void PublishPinnedReturns() {
    std::vector<PinnedReturnDisplay> returns;
    for (const auto& [id, target] : pinned_sidebar_.targets) {
      if (target.return_ticket)
        returns.push_back({id.c_str(), target.return_ticket});
    }
    update_pinned_return_(
        host_, returns.data(), returns.size(), this,
        [](void* context, const char* id, uint64_t ticket) {
          if (!id || !ticket)
            return;
          auto* host = static_cast<WindowsWindow*>(context);
          base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
              FROM_HERE, base::BindOnce(&WindowsWindow::RunPinnedReturn,
                                        host->weak_factory_.GetWeakPtr(),
                                        std::string(id), ticket));
        });
  }

  bool CanRunPinnedSidebarAction() const {
    return IsPrimaryOwner(host_) && GetForegroundWindow() == host_ &&
           IsWindowEnabled(host_) && CanTraversePageFocus() && !command_open_ &&
           !primary_ready_ && !pinned_close_queued_ && !pinned_retire_failed_;
  }

  bool SaveSidebarPreference(HWND owner,
                             PinnedSidebarPreference preference,
                             bool value) {
    if (!pinned_sidebar_preferences_bound_ || owner != host_ ||
        !CanRunPinnedSidebarAction()) {
      return false;
    }
    switch (preference) {
      case PinnedSidebarPreference::kVisible:
        return SetSidebarVisible(value);
      case PinnedSidebarPreference::kRight:
        return SetSidebarOnRight(value);
    }
    return false;
  }

  void RunPinnedReturn(const std::string& id, uint64_t ticket) {
    if (!CanRunPinnedSidebarAction())
      return;
    const auto old = pinned_sidebar_.targets.find(id);
    if (old == pinned_sidebar_.targets.end() || !old->second.pin_return ||
        old->second.return_ticket != ticket) {
      return;
    }
    bool complete_splits = false;
    const auto groups = GetSplitGroups(&complete_splits);
    const auto current = ProjectPinnedSidebar(groups, complete_splits);
    if (!current || current->space != pinned_sidebar_.space)
      return;
    const auto target = current->targets.find(id);
    if (target == current->targets.end() ||
        !target->second.Matches(old->second) ||
        target->second.pin_return != old->second.pin_return) {
      return;
    }
    const auto& row = target->second;
    const auto kind = row.kind == SidebarRowKind::kFolderTab
                          ? SidebarEntry::Kind::kFolderTab
                          : SidebarEntry::Kind::kPin;
    ReturnToSidebarPin(current->space, row.page, kind, *row.pin_return);
  }

  void RunPinnedSidebarAction(PinnedSidebarAction action, uint64_t ticket) {
    if (!ticket || !CanRunPinnedSidebarAction()) {
      return;
    }
    const auto old = std::ranges::find_if(
        pinned_sidebar_.targets,
        [ticket](const auto& entry) { return entry.second.ticket == ticket; });
    if (old == pinned_sidebar_.targets.end())
      return;
    bool complete_splits = false;
    const auto groups = GetSplitGroups(&complete_splits);
    const auto current = ProjectPinnedSidebar(groups, complete_splits);
    if (!current || current->space != pinned_sidebar_.space)
      return;
    const auto target = current->targets.find(old->first);
    if (target == current->targets.end() ||
        !target->second.Matches(old->second)) {
      return;
    }
    const auto& row = target->second;
    if (action == PinnedSidebarAction::kClose &&
        row.action == PinnedSidebarAction::kSelect && row.page &&
        (row.kind == SidebarRowKind::kRegular ||
         row.kind == SidebarRowKind::kSplit)) {
      if (FinishPinnedSpaceEdit())
        CloseSidebarPage(row.page);
    } else if (action == row.action) {
      if (action == PinnedSidebarAction::kSelect && row.page)
        SelectSidebarPage(row.page);
      else if (action == PinnedSidebarAction::kTogglePins)
        ToggleSidebarDisclosure(current->space, "");
      else if (action == PinnedSidebarAction::kToggleFolder)
        ToggleSidebarDisclosure(current->space, target->first);
    }
  }

  void UpdateSidebar(const std::vector<TabDisplay>& rows,
                     const std::vector<raw_ptr<content::WebContents>>& pages,
                     const std::vector<SplitGroup>& groups) {
    std::map<content::WebContents*, size_t> index;
    for (size_t i = 0; i < pages.size(); ++i)
      index.emplace(pages[i].get(), i);
    std::vector<std::array<size_t, kSplitLimit>> panes;
    std::vector<TabSplitDisplay> display;
    panes.reserve(groups.size());
    display.reserve(groups.size());
    for (const auto& group : groups) {
      auto& order = panes.emplace_back();
      for (size_t i = 0; i < group.pages.size(); ++i)
        order[i] = index.find(group.pages[i].get())->second;
      display.push_back({index.find(group.anchor.get())->second, order.data(),
                         group.pages.size()});
    }
    update_split_tabs_(rows.data(), rows.size(), display.data(), display.size(),
                       this, [](void* context, Action action, uintptr_t token) {
                         static_cast<WindowsWindow*>(context)->OnSplitTabAction(
                             action, token);
                       });
  }

  uintptr_t SidebarTabToken(content::WebContents* page) {
    if (!update_split_tabs_)
      return 0;
    const auto found = std::ranges::find_if(
        sidebar_tabs_,
        [page](const auto& tab) { return tab.second.get() == page; });
    if (found != sidebar_tabs_.end())
      return found->first;
    const auto token = next_sidebar_token_++;
    sidebar_tabs_.emplace(token, page->GetWeakPtr());
    return token;
  }

  void OnSplitTabAction(Action action, uintptr_t token) {
    const auto tab = sidebar_tabs_.find(token);
    if (tab == sidebar_tabs_.end())
      return;
    if (action == Action::kSelect)
      SelectSidebarPage(tab->second);
    else if (action == Action::kClose) {
      const auto page = tab->second;
      if (FinishPinnedSpaceEdit())
        CloseSidebarPage(page);
    }
  }

  void UpdatePanes(const SplitGroup* split) {
    split_layout_ = split ? std::optional(split->layout) : std::nullopt;
    const auto page_at = [&](size_t index) -> content::WebContents* {
      if (split)
        return index < split->pages.size() ? split->pages[index].get()
                                           : nullptr;
      return index == 0 ? active() : nullptr;
    };
    // A retained WebContents can move slots when the active group changes.
    for (size_t index = 0; index < panes_.size(); ++index) {
      auto& pane = panes_[index];
      if (pane.web->web_contents() != page_at(index))
        pane.web->SetWebContents(nullptr);
    }
    for (size_t index = 0; index < panes_.size(); ++index) {
      auto& pane = panes_[index];
      auto* page = page_at(index);
      if (pane.web->web_contents() != page)
        pane.web->SetWebContents(page);
      pane.frame->SetVisible(page != nullptr);
      const bool selected = split && page && page == active();
      if (selected != pane.selected) {
        pane.selected = selected;
        pane.frame->SetBorder(selected ? views::CreateRoundedRectBorder(
                                             kSplitFrameInset,
                                             appearance::kPageCornerRadius,
                                             ui::kColorSysPrimary)
                                       : nullptr);
      }
    }
    board_->InvalidateLayout();
  }

  void LayoutPanes() {
    if (!board_)
      return;
    const auto bounds = board_->GetLocalBounds();
    const auto frames = split_layout_ ? SplitFrames(bounds, *split_layout_)
                                      : std::vector<gfx::Rect>{bounds};
    for (size_t index = 0; index < frames.size(); ++index) {
      auto& pane = panes_[index];
      pane.frame->SetBoundsRect(frames[index]);
      auto page = pane.frame->GetLocalBounds();
      if (split_layout_)
        page.Inset(gfx::Insets(kSplitFrameInset));
      pane.web->SetBoundsRect(page);
    }
  }

  void OnPaneFocused(views::WebView* view) {
    if (!split_layout_ || command_open_ || !view->web_contents())
      return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WindowsWindow::ConfirmPaneFocus,
                                  weak_factory_.GetWeakPtr(),
                                  view->web_contents()->GetWeakPtr()));
  }

  void ConfirmPaneFocus(base::WeakPtr<content::WebContents> page) {
    if (!page || !host_ || !renderer_ || !split_layout_ || command_open_)
      return;
    const HWND child = views::HWNDForWidget(renderer_.get());
    const HWND focus = GetFocus();
    const auto* focus_manager = renderer_->GetFocusManager();
    if (!IsWindowVisible(child) || !focus || !focus_manager ||
        (focus != child && !IsChild(child, focus)))
      return;
    for (const auto& pane : panes_) {
      if (pane.web == focus_manager->GetFocusedView() &&
          pane.frame->IsDrawn() && pane.web->web_contents() == page.get()) {
        SelectFocusedPane(page.get());
        return;
      }
    }
  }

  HWND PinnedFocusableViewport(content::WebContents* page) const {
    if (!pinned_tab_focus_bound_ || primary_ready_ || pinned_close_queued_ ||
        pinned_retire_failed_ || !CanTraversePageFocus() || command_open_ ||
        !renderer_ || !host_ || IsRegularChild() || split_layout_ || !page ||
        page != active() || page->GetDelegate() != this ||
        page->IsBeingDestroyed() || page->IsCrashed() ||
        page->GetVisibility() != content::Visibility::VISIBLE ||
        !page->GetRenderWidgetHostView() || !panes_[0].frame->IsDrawn() ||
        panes_[0].web->web_contents() != page ||
        GetForegroundWindow() != host_) {
      return nullptr;
    }
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    return viewport && GetParent(viewport) == host_ &&
                   IsWindowVisible(viewport) &&
                   GetWindowThreadProcessId(viewport, nullptr) ==
                       GetCurrentThreadId()
               ? viewport
               : nullptr;
  }

  void FocusPinnedPage(bool reverse) {
    auto* page = active();
    if (PinnedFocusableViewport(page)) {
      page->FocusThroughTabTraversal(reverse);
      page->Focus();
    }
  }

  bool TakeFocus(content::WebContents* source, bool reverse) override {
    const HWND viewport = PinnedFocusableViewport(source);
    return viewport &&
           pinned_tab_focus_->enter_island(this, host_, viewport, reverse);
  }

  content::KeyboardEventProcessingResult PreHandleKeyboardEvent(
      content::WebContents* page,
      const input::NativeWebKeyboardEvent& event) override {
    using Result = content::KeyboardEventProcessingResult;
    using Key = blink::WebInputEvent;
    const int key = event.windows_key_code;
    const int modifiers = event.GetModifiers();
    const int shortcut_modifiers = modifiers & Key::kKeyModifiers;
    const bool history = shortcut_modifiers == Key::kAltKey &&
                         (key == ui::VKEY_LEFT || key == ui::VKEY_RIGHT);
    const bool toggle_sidebar = pinned_sidebar_preferences_bound_ &&
                                shortcut_modifiers == Key::kControlKey &&
                                key == ui::VKEY_S;
    const bool new_window = open_regular_child_ &&
                            shortcut_modifiers == Key::kControlKey &&
                            key == ui::VKEY_N;
    if (event.GetType() != Key::Type::kRawKeyDown ||
        (!history && !toggle_sidebar && !new_window)) {
      return Desktop::PreHandleKeyboardEvent(page, event);
    }
    if ((modifiers & Key::kIsComposing) ||
        (!new_window && (modifiers & Key::kIsAutoRepeat)) || !page ||
        page != active() || page->GetDelegate() != this ||
        page->IsBeingDestroyed() || page->IsCrashed() ||
        page->GetVisibility() != content::Visibility::VISIBLE || !renderer_ ||
        !host_ || !CanTraversePageFocus() || command_open_ || primary_ready_ ||
        pinned_close_queued_ || pinned_retire_failed_ ||
        GetForegroundWindow() != host_ || !IsWindowEnabled(host_) ||
        (can_use_page_history_ && !can_use_page_history_(host_))) {
      return Result::NOT_HANDLED;
    }
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    const HWND focus = GetFocus();
    if (!viewport || GetParent(viewport) != host_ ||
        !IsWindowVisible(viewport) || !IsWindowEnabled(viewport) || !focus ||
        (focus != viewport && !IsChild(viewport, focus)) ||
        std::ranges::none_of(panes_, [page](const Pane& pane) {
          return pane.frame->IsDrawn() && pane.web->web_contents() == page;
        })) {
      return Result::NOT_HANDLED;
    }
    if (new_window) {
      if (!CanOpenRegularWindow())
        return Result::NOT_HANDLED;
      if (!(modifiers & Key::kIsAutoRepeat))
        OpenRegularWindow();
      return Result::HANDLED;
    }
    if (toggle_sidebar) {
      OnAction(Action::kToggleSidebar, 0);
      return Result::HANDLED;
    }
    auto& navigation = page->GetController();
    const bool back = key == ui::VKEY_LEFT;
    if (!(back ? navigation.CanGoBack() : navigation.CanGoForward()))
      return Result::NOT_HANDLED;
    Run(back ? Command::kBack : Command::kForward);
    return Result::HANDLED;
  }

  void OpenCommandBar(bool new_tab) override {
    if (!FinishPinnedSpaceEdit() ||
        (IsRegularChild() &&
         (!IsRegularChildOwner(host_) || GetForegroundWindow() != host_ ||
          !IsWindowEnabled(host_) || !IsWindowVisible(host_)))) {
      return;
    }
    command_open_ = true;
    new_tab_ = new_tab;
    last_command_query_.reset();
    ranked_command_open_ = BeginCommandBar(
        new_tab, base::BindRepeating(&WindowsWindow::RefreshRankedCommand,
                                     weak_factory_.GetWeakPtr()));
    const std::wstring address =
        new_tab || !active()
            ? L""
            : base::UTF8ToWide(active()->GetVisibleURL().spec());
    if (regular_child_handle_)
      regular_child_api_->command(regular_child_handle_, true, address.c_str());
    else
      api_->command_bar(new_tab, address.c_str());
  }

  void CloseWindow() override {
    if (IsRegularChild()) {
      if (!regular_child_handle_ || std::exchange(pinned_close_queued_, true))
        return;
      const HWND foreground = GetForegroundWindow();
      restore_primary_focus_ =
          IsRegularChildOwner(host_) && foreground &&
          (foreground == host_ || GetWindow(foreground, GW_OWNER) == host_);
      if (!regular_child_api_->request_close(regular_child_handle_)) {
        pinned_close_queued_ = false;
        LOG(ERROR) << "Could not request close of the Aven regular child";
        return;
      }
      EndRankedCommand();
      regular_child_island_->present_page(regular_child_handle_, nullptr);
      ResetRenderer();
      if (restore_primary_focus_ && regular_primary_ &&
          regular_primary_->parked_ &&
          IsPrimaryOwner(regular_primary_->host_)) {
        // Keep WinUI's native focus handoff eligible before the child retires.
        ShowWindow(regular_primary_->host_, SW_SHOWNOACTIVATE);
      }
      return;
    }
    EndRankedCommand();
    if (!pinned_api_) {
      api_->close();
      return;
    }
    if (std::exchange(pinned_close_queued_, true))
      return;
    RECT frame{};
    if (IsPrimaryPlacementOwner(host_) && normal_primary_frame_(host_, &frame))
      SaveNativePrimaryFrame(frame);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WindowsWindow::RetirePinnedOwner,
                                  weak_factory_.GetWeakPtr()));
  }

  void RetirePinnedOwner() {
    StopPinnedPretranslation();
    ResetRenderer();
    if (!pinned_api_->retire_primary(this, host_, true)) {
      pinned_close_queued_ = false;
      pinned_retire_failed_ = true;
      LOG(ERROR) << "Could not retire the Aven primary WinUI Island";
    }
  }

  void RetireRegularChild() {
    if (!regular_child_api_->retire(regular_child_handle_)) {
      LOG(ERROR) << "Could not retire the closed Aven regular child";
      return;
    }
    regular_child_handle_ = 0;
    regular_child_context_.reset();
    if (regular_child_ready_) {
      std::move(regular_child_ready_).Run(false);
      return;
    }
    auto primary = regular_primary_;
    const bool restore_focus = restore_primary_focus_;
    if (closed_)
      std::move(closed_).Run();
    if (primary && restore_focus)
      primary->RestoreRegularPageFocus();
  }

  void RestoreRegularPageFocus() {
    if (active() && renderer_ && IsPrimaryOwner(host_) &&
        GetForegroundWindow() == host_ && IsWindowEnabled(host_) &&
        can_use_page_history_ && can_use_page_history_(host_) &&
        CanTraversePageFocus()) {
      active()->Focus();
    }
  }

  void ActivateRegularWindow() override {
    if (regular_child_handle_) {
      regular_child_api_->activate(regular_child_handle_);
    } else if (IsPrimaryOwner(host_) && std::exchange(parked_, false)) {
      ShowWindow(host_, SW_SHOWNOACTIVATE);
    }
  }

  bool ParkPrimaryForRegularChild(Desktop& child) override {
    auto* regular = regular_child_.get();
    const HWND primary_owner = host_;
    const auto owns_primary = [this, primary_owner] {
      return host_ == primary_owner && IsPrimaryOwner(primary_owner);
    };
    if (!regular || regular != &child || !owns_primary() ||
        !IsWindowEnabled(primary_owner) || !IsWindowVisible(primary_owner) ||
        parked_) {
      return false;
    }
    const HWND child_owner = regular->host_;
    HWND foreground = GetForegroundWindow();
    if (foreground == primary_owner) {
      regular->ActivateRegularWindow();
      foreground = child_owner;
    } else if (!foreground ||
               GetAncestor(foreground, GA_ROOTOWNER) == primary_owner) {
      return false;
    }
    const auto child_visible = [this, child_owner] {
      auto* registered = regular_child_.get();
      return registered && registered->host_ == child_owner &&
             !registered->pinned_close_queued_ &&
             IsRegularChildOwner(child_owner) && IsWindowVisible(child_owner) &&
             IsWindowEnabled(child_owner) && !IsIconic(child_owner);
    };
    if (!owns_primary() || !child_visible() ||
        GetForegroundWindow() != foreground) {
      return false;
    }
    constexpr UINT position_flags =
        SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOMOVE | SWP_NOSIZE;
    const bool hide_requested = SetWindowPos(primary_owner, nullptr, 0, 0, 0, 0,
                                             position_flags | SWP_HIDEWINDOW);
    if (!owns_primary())
      return false;
    if ((!hide_requested || GetForegroundWindow() != foreground ||
         !child_visible()) &&
        !IsWindowVisible(primary_owner)) {
      SetWindowPos(primary_owner, nullptr, 0, 0, 0, 0,
                   position_flags | SWP_SHOWWINDOW);
    }
    parked_ = owns_primary() && !IsWindowVisible(primary_owner);
    return parked_;
  }

  bool SupportsCommandHistory() const override {
    return IsRegularChild() ? regular_child_controls_ != nullptr
                            : refresh_command_results_ != nullptr;
  }

  bool SupportsSplitView() const override { return !IsRegularChild(); }

  bool SupportsSpaceSwitching() const override {
    return update_split_tabs_ && Desktop::SupportsSpaceSwitching();
  }

  bool IsCommandBarOpen() const override { return command_open_; }

  bool CanFocusAfterSpaceSwitch() const override {
    return host_ && GetForegroundWindow() == host_;
  }

  bool PrepareSpaceSwitch() override { return FinishPinnedSpaceEdit(); }

  bool HandlePlatformShortcut(int key, bool shift) override {
    return key == ui::VKEY_W && !shift && !FinishPinnedSpaceEdit();
  }

  void FocusEmptyPage() override {
    if (!CanFocusAfterSpaceSwitch())
      return;
    if (focus_empty_page_)
      focus_empty_page_();
    else
      SetFocus(host_);
  }

  void SpaceChanged() override {
    if (!host_)
      return;
    const bool show_picker = update_space_picker_ && SupportsSpaceSwitching();
    const bool show_style = pinned_api_ && api_->space_style &&
                            !primary_ready_ && !pinned_close_queued_ &&
                            !pinned_retire_failed_ && renderer_ &&
                            !renderer_->IsClosed() && IsPrimaryOwner(host_);
    if (!show_style && !show_picker)
      return;

    const auto spaces = Spaces();
    const auto editable =
        show_style && space_editor_ ? GetActiveSpaceEdit() : std::nullopt;
    if (editable) {
      PublishSpaceStyle(editable->id, editable->name, editable->symbol,
                        editable->backdrop, editable->opacity,
                        editable->gradient_spread);
      if (!pinned_space_editor_bound_) {
        pinned_space_editor_bound_ = bind_pinned_space_editor_(
            host_, this, [](void* context, HWND owner, const char* id) {
              auto& window = *static_cast<WindowsWindow*>(context);
              if (!id || !*id || owner != window.host_ ||
                  !window.CanUsePinnedSpaceEditor() ||
                  !IsWindowEnabled(owner)) {
                return false;
              }
              const auto current = window.GetActiveSpaceEdit();
              return current && current->id == id;
            });
      }
    } else if (show_style) {
      const auto space =
          std::ranges::find(spaces, true, &SpaceDisplay::selected);
      PublishSpaceStyle(space == spaces.end() ? "" : space->id,
                        space == spaces.end() ? u"" : space->title,
                        space == spaces.end() ? u"" : space->symbol,
                        GetActiveSpaceBackdrop().value_or(SpaceBackdropStyle{
                            std::nullopt,
                            {},
                            appearance::kDefaultBackgroundOpacity,
                            std::nullopt}),
                        std::nullopt, 0);
    }

    if (!show_picker)
      return;
    struct SpaceLabels {
      std::wstring title;
      std::wstring symbol;
    };
    std::vector<SpaceLabels> labels;
    labels.reserve(spaces.size());
    std::vector<SidebarRowDisplay> rows;
    rows.reserve(spaces.size());
    for (const auto& space : spaces) {
      const auto& label = labels.emplace_back(base::UTF16ToWide(space.title),
                                              base::UTF16ToWide(space.symbol));
      rows.push_back({SidebarRowKind::kSpace, space.id.c_str(),
                      label.title.c_str(), label.symbol.c_str(), space.selected,
                      false, false});
    }
    update_space_picker_(rows.data(), rows.size(), this,
                         [](void* context, const char* id) {
                           auto* window = static_cast<WindowsWindow*>(context);
                           if (id && *id)
                             window->SelectSpaceFromFooter(id);
                         });
  }

  void PublishSpaceStyle(const std::string& id,
                         std::u16string_view name,
                         std::u16string_view symbol,
                         const SpaceBackdropStyle& backdrop,
                         std::optional<double> opacity,
                         double spread) {
    const auto wide_name = base::UTF16ToWide(name);
    const auto wide_symbol = base::UTF16ToWide(symbol);
    const auto tint = base::UTF8ToWide(backdrop.tint);
    auto display = WinUISpaceBackdrop(backdrop, tint);
    display.id = id.c_str();
    display.name = wide_name.c_str();
    display.symbol = wide_symbol.c_str();
    display.opacity = opacity.value_or(-1);
    if (backdrop.gradient)
      display.spread = spread;
    api_->space_style(display);
  }

  bool CanUsePinnedSpaceEditor() const {
    return pinned_space_editor_bound_ && !primary_ready_ &&
           !pinned_close_queued_ && !pinned_retire_failed_ &&
           IsPrimaryOwner(host_) && renderer_ && !renderer_->IsClosed();
  }

  bool SavePinnedSpaceEdit(const SpaceStyleDisplay& edit) {
    if (!CanUsePinnedSpaceEditor() || !edit.id || !edit.name || !edit.symbol ||
        !edit.tint ||
        (edit.gradient_count != 0 && edit.gradient_count != 2 &&
         edit.gradient_count != 3) ||
        (edit.appearance != SpaceAppearance::kAutomatic &&
         edit.appearance != SpaceAppearance::kLight &&
         edit.appearance != SpaceAppearance::kDark)) {
      return false;
    }
    auto draft = GetActiveSpaceEdit();
    if (!draft || draft->id != edit.id)
      return false;
    draft->name = base::WideToUTF16(edit.name);
    draft->symbol = base::WideToUTF16(edit.symbol);
    draft->backdrop.tint = base::WideToUTF8(edit.tint);
    draft->backdrop.dark =
        edit.appearance == SpaceAppearance::kAutomatic
            ? std::nullopt
            : std::optional(edit.appearance == SpaceAppearance::kDark);
    draft->opacity =
        edit.opacity == -1 ? std::nullopt : std::optional(edit.opacity);
    draft->gradient_spread = edit.spread;
    draft->backdrop.gradient.reset();
    if (edit.gradient_count > 1) {
      draft->backdrop.gradient = SpaceBackdropStyle::Gradient{
          {edit.hue, edit.second_hue, edit.third_hue},
          edit.saturation,
          edit.gradient_count == 3};
    }
    if (!SaveActiveSpaceEdit(*draft).empty())
      return false;
    // WinUI's synchronous Flush reads the authoritative saved style next.
    SpaceChanged();
    Update();
    return true;
  }

  bool FinishPinnedSpaceEdit() {
    return !pinned_space_editor_bound_ ||
           (CanUsePinnedSpaceEditor() && space_editor_->finish(host_));
  }

  void SelectSpaceFromFooter(std::string id) {
    // Finish dismissing the menu before a locally loaded Space repaints it.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](base::WeakPtr<WindowsWindow> window, std::string id) {
                         if (window && window->CanFocusAfterSpaceSwitch())
                           window->SelectSpace(std::move(id), true);
                       },
                       weak_factory_.GetWeakPtr(), std::move(id)));
  }

  bool ShowFind(bool focus) override {
    return host_ && api_ && FinishPinnedSpaceEdit() && api_->show_find(focus);
  }

  void HideFind() override {
    if (host_ && api_)
      api_->hide_find();
  }

  void UpdateFindCount(int total, int ordinal, bool final) override {
    if (host_ && api_)
      api_->find_result(total, ordinal);
  }

  const wchar_t* ResolveInput(const wchar_t* text, bool* valid) {
    destination_ = Resolve(base::WideToUTF16(text), new_tab_);
    label_ = base::UTF16ToWide(destination_.label);
    *valid = destination_.url.is_valid();
    return label_.c_str();
  }

  void SubmitInput() {
    if (destination_.url.is_valid())
      Submit(destination_.url, new_tab_);
  }

  void GetCommandRows(const wchar_t* query,
                      int move,
                      bool clear_provider,
                      void* sink,
                      CommandResults results) {
    if (!ranked_command_open_) {
      results(sink, nullptr, 0, L"");
      return;
    }
    auto text = base::WideToUTF16(query);
    if (last_command_query_ != text) {
      EditCommandBar(text);
      last_command_query_ = std::move(text);
    }
    if (clear_provider)
      ClearCommandProvider();
    if (move) {
      CommandRows();
      MoveCommandSelection(move);
    }
    const auto rows = CommandRows();
    const auto provider = base::UTF16ToWide(CommandProvider());
    if (rows.empty() && CommandHistoryUnavailable()) {
      const CommandRowDisplay unavailable{CommandRowKind::kHistory,
                                          L"History is unavailable.",
                                          L"",
                                          L"",
                                          false,
                                          false};
      results(sink, &unavailable, 1, provider.c_str());
      return;
    }
    struct Text {
      std::wstring title, detail, action;
    };
    std::vector<Text> labels;
    std::vector<CommandRowDisplay> display;
    labels.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      const auto& label = labels.emplace_back(base::UTF16ToWide(row.title),
                                              base::UTF16ToWide(row.detail),
                                              base::UTF16ToWide(row.action));
      display.push_back({WinUICommandRowKind(row.type), label.title.c_str(),
                         label.detail.c_str(), label.action.c_str(),
                         row.selected, row.enabled});
    }
    results(sink, display.data(), display.size(), provider.c_str());
  }

  CommandResult SubmitRankedCommand(std::optional<size_t> index,
                                    bool provider_only) {
    switch (SubmitCommand(index, provider_only)) {
      case CommandSubmission::kNone:
        return CommandResult::kNone;
      case CommandSubmission::kProvider:
        return CommandResult::kProvider;
      case CommandSubmission::kDismiss:
        return CommandResult::kDismiss;
    }
  }

  void RefreshRankedCommand() {
    if (!host_ || !ranked_command_open_)
      return;
    if (regular_child_handle_) {
      regular_child_controls_->refresh(regular_child_handle_,
                                       regular_child_context_.get());
    } else {
      refresh_command_results_();
    }
  }

  void EndRankedCommand() {
    ranked_command_open_ = false;
    last_command_query_.reset();
    EndCommandBar();
  }

  struct NativeLayout {
    int x;
    int y;
    int width;
    int height;
    bool visible;
  };

  bool LayoutFitsOwner(const NativeLayout& layout) const {
    RECT client{};
    return host_ && GetClientRect(host_, &client) && layout.x >= 0 &&
           layout.y >= 0 && layout.width > 0 && layout.height > 0 &&
           layout.x < client.right && layout.y < client.bottom &&
           layout.width <= client.right - layout.x + 1 &&
           layout.height <= client.bottom - layout.y + 1;
  }

  void Layout(int x, int y, int width, int height, bool visible) {
    if (resetting_sidebar_reveal_)
      return;
    const NativeLayout layout{x, y, width, height, visible};
    if (renderer_) {
      ApplyLayout(layout);
    } else if (primary_ready_ || regular_child_ready_) {
      if (x < 0 || y < 0 || width <= 0 || height <= 0) {
        initial_layout_.reset();
        return;
      }
      initial_layout_ = layout;
      if (primary_ready_)
        QueuePrimaryAttachment();
    }
  }

  bool ApplyLayout(const NativeLayout& layout) {
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    const bool island = pinned_api_ || regular_child_handle_;
    constexpr UINT position_flags = SWP_NOACTIVATE | SWP_NOZORDER;
    if (!island) {
      const UINT visibility = layout.visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW;
      return SetWindowPos(viewport, nullptr, layout.x, layout.y, layout.width,
                          layout.height, position_flags | visibility);
    }
    const HWND owner = host_;
    const auto window = weak_factory_.GetWeakPtr();
    const auto widget = renderer_->GetWeakPtr();
    const auto owns_viewport = [&] {
      return window && widget && !widget->IsClosed() && host_ == owner &&
             renderer_.get() == widget.get() &&
             (regular_child_handle_ ? IsRegularChildOwner(owner)
                                    : IsPrimaryOwner(owner)) &&
             viewport && views::HWNDForWidget(widget.get()) == viewport &&
             GetParent(viewport) == owner &&
             GetWindowThreadProcessId(viewport, nullptr) ==
                 GetCurrentThreadId();
    };
    if (!owns_viewport())
      return false;
    bool positioned = false;
    if (cancel_pinned_sidebar_reveal_) {
      RECT current{};
      if (!GetWindowRect(viewport, &current))
        return false;
      MapWindowPoints(nullptr, owner, reinterpret_cast<POINT*>(&current), 2);
      const RECT desired{layout.x, layout.y, layout.x + layout.width,
                         layout.y + layout.height};
      positioned = EqualRect(&current, &desired);
    }
    if (!positioned) {
      positioned = SetWindowPos(viewport, nullptr, layout.x, layout.y,
                                layout.width, layout.height, position_flags);
    }
    if (!owns_viewport())
      return false;
    const auto visibility_matches = [&] {
      const auto* content = widget->GetNativeWindow();
      const bool native_visible =
          (GetWindowLongPtrW(viewport, GWL_STYLE) & WS_VISIBLE) != 0;
      return content && content->TargetVisibility() == layout.visible &&
             native_visible == layout.visible;
    };
    // Views also changes the Aura content and compositor visibility.
    if (positioned && !visibility_matches()) {
      if (!layout.visible) {
        widget->Hide();
      } else if (widget->GetFocusManager() && widget->widget_delegate()) {
        widget->ShowInactive();
      }
      if (!owns_viewport())
        return false;
      positioned = visibility_matches();
    }
    if (regular_child_handle_) {
      const bool visible = layout.visible && IsWindowVisible(viewport);
      if (positioned &&
          regular_child_island_->present_page(regular_child_handle_,
                                              visible ? viewport : nullptr)) {
        return true;
      }
      widget->Hide();
      if (!owns_viewport())
        return false;
      regular_child_island_->present_page(regular_child_handle_, nullptr);
      return false;
    }
    const bool visible = positioned && IsWindowVisible(viewport);
    const bool reveal =
        visible && (sidebar_clip_left_ > 0 || sidebar_clip_right_ > 0);
    if (positioned && SetSidebarPageShape(viewport, reveal) &&
        owns_viewport() &&
        island_api_->present_pages(owner, visible ? &viewport : nullptr,
                                   visible ? 1 : 0)) {
      return true;
    }
    if (!owns_viewport())
      return false;
    if (reveal) {
      // The ordinary viewport survives a failed reveal. Its reset publishes
      // the same layout synchronously, so finish this layout after it returns.
      base::AutoReset resetting(&resetting_sidebar_reveal_, true);
      if (cancel_pinned_sidebar_reveal_(owner, this) && owns_viewport() &&
          SetSidebarPageShape(viewport, false) && owns_viewport() &&
          island_api_->present_pages(owner, &viewport, 1)) {
        return true;
      }
    }
    if (!owns_viewport())
      return false;
    widget->Hide();
    if (!owns_viewport())
      return false;
    island_api_->present_pages(owner, nullptr, 0);
    return false;
  }

  bool SetSidebarPageShape(HWND viewport, bool reveal) {
    if (!reveal) {
      if (!sidebar_page_shape_)
        return true;
      renderer_->SetShape(nullptr);
      base::win::ScopedGDIObject<HRGN> region(CreateRectRgn(0, 0, 0, 0));
      if (viewport && (!region.is_valid() ||
                       GetWindowRgn(viewport, region.get()) != ERROR)) {
        return false;
      }
      sidebar_page_shape_.reset();
      return true;
    }
    const UINT dpi = GetDpiForWindow(host_);
    RECT frame{};
    if (!dpi || dpi != GetDpiForWindow(viewport) ||
        !GetWindowRect(viewport, &frame) ||
        !std::isfinite(sidebar_clip_left_) ||
        !std::isfinite(sidebar_clip_right_)) {
      return false;
    }
    const int width = frame.right - frame.left;
    const int height = frame.bottom - frame.top;
    if (width <= 0 || height <= 0)
      return false;
    const double scale = dpi / 96.0;
    const int left = std::ceil(std::clamp(sidebar_clip_left_ * scale, 0.0,
                                          static_cast<double>(width)));
    const int right =
        width - std::ceil(std::clamp(sidebar_clip_right_ * scale, 0.0,
                                     static_cast<double>(width)));
    // SetShape rounds out at the widget DPI. Move the covered edge inward
    // before that conversion, and keep the other edge at the full window.
    const int start = std::ceil(left / scale);
    const int end =
        right == width ? std::ceil(right / scale) : std::floor(right / scale);
    if (end <= start)
      return false;
    const gfx::Rect clip(start, 0, end - start, std::ceil(height / scale));
    if (sidebar_page_shape_ != clip || sidebar_page_shape_dpi_ != dpi) {
      auto shape = std::make_unique<views::Widget::ShapeRects>();
      shape->push_back(clip);
      sidebar_page_shape_ = clip;
      sidebar_page_shape_dpi_ = dpi;
      renderer_->SetShape(std::move(shape));
    }
    base::win::ScopedGDIObject<HRGN> region(CreateRectRgn(0, 0, 0, 0));
    RECT bounds{};
    return region.is_valid() &&
           GetWindowRgn(viewport, region.get()) == SIMPLEREGION &&
           GetRgnBox(region.get(), &bounds) == SIMPLEREGION && !bounds.top &&
           bounds.bottom >= height && bounds.left >= left &&
           (right == width ? bounds.right >= right : bounds.right <= right) &&
           bounds.right - bounds.left >= right - left - 2 * scale;
  }

  void OnAction(Action action, size_t index) {
    if (pinned_close_queued_)
      return;
    if (primary_ready_ || regular_child_ready_ || pinned_retire_failed_) {
      if (action == Action::kCloseWindow && (host_ || regular_child_handle_))
        CloseWindow();
      return;
    }
    switch (action) {
      case Action::kNewTab:
        Run(Command::kNewTab);
        break;
      case Action::kLocation:
        Run(Command::kLocation);
        break;
      case Action::kSelect:
        Select(index);
        break;
      case Action::kClose:
        if (FinishPinnedSpaceEdit())
          CloseTab(index);
        break;
      case Action::kBack:
        Run(Command::kBack);
        break;
      case Action::kForward:
        Run(Command::kForward);
        break;
      case Action::kReload:
        Run(Command::kReload);
        break;
      case Action::kDevTools:
        Run(Command::kDevTools);
        break;
      case Action::kEndCommandSession:
        EndRankedCommand();
        break;
      case Action::kDismiss:
        command_open_ = false;
        if (!index && active() && host_ && GetForegroundWindow() == host_ &&
            IsWindowVisible(host_) && IsWindowEnabled(host_) &&
            CanTraversePageFocus()) {
          active()->Focus();
        }
        break;
      case Action::kCloseWindow:
        if (FinishPinnedSpaceEdit() && !HandleRegularChildOnPrimaryClose() &&
            RequestClose()) {
          CloseWindow();
        }
        break;
      case Action::kToggleSidebar:
        if (regular_child_handle_)
          regular_child_api_->sidebar(regular_child_handle_);
        else
          api_->toggle_sidebar();
        break;
      case Action::kFind:
        Run(Command::kFind);
        break;
      case Action::kNavigateSidebar: {
        const auto shortcut = static_cast<SidebarNavigation>(index >> 4);
        const int ordinal = index & 15;
        if (shortcut == SidebarNavigation::kNextSpace) {
          HandleSpaceShortcut(ui::VKEY_RIGHT, true, true);
        } else if (shortcut == SidebarNavigation::kPreviousSpace) {
          HandleSpaceShortcut(ui::VKEY_LEFT, true, true);
        } else if (shortcut == SidebarNavigation::kNumberedSpace &&
                   ordinal >= 1 && ordinal <= 9) {
          HandleSpaceShortcut(ui::VKEY_0 + ordinal, false, true);
        }
        break;
      }
    }
  }

  void OnClosed() {
    pinned_sidebar_ = {};
    primary_open_timeout_.Stop();
    StopPinnedPretranslation();
    EndRankedCommand();
    DismissFind(false);
    ResetRenderer();
    host_ = nullptr;
    if (regular_child_handle_) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&WindowsWindow::RetireRegularChild,
                                    weak_factory_.GetWeakPtr()));
      return;
    }
    if (pinned_api_) {
      if (primary_ready_) {
        PostPrimaryCompletion(false);
      } else if (closed_) {
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, std::move(closed_));
      }
      return;
    }
    if (closed_)
      std::move(closed_).Run();
  }

  void ResetRenderer() {
    if (std::exchange(pinned_space_editor_bound_, false) && host_)
      bind_pinned_space_editor_(host_, this, nullptr);
    if (std::exchange(pinned_sidebar_preferences_bound_, false)) {
      configure_pinned_sidebar_preferences_(host_, this, false, false, nullptr);
    }
    if (std::exchange(pinned_tab_focus_bound_, false)) {
      pinned_tab_focus_->bind(this, host_,
                              views::HWNDForWidget(renderer_.get()), nullptr);
    }
    if (renderer_ && sidebar_page_shape_) {
      SetSidebarPageShape(nullptr, false);
      if (IsPrimaryOwner(host_))
        island_api_->present_pages(host_, nullptr, 0);
    }
    for (auto& pane : panes_)
      pane = {};
    board_ = nullptr;
    renderer_.reset();
  }

  struct Pane {
    raw_ptr<views::View> frame;
    raw_ptr<views::WebView> web;
    base::CallbackListSubscription focus;
    bool selected = false;
  };

  raw_ptr<Profile> profile_;
  base::OnceClosure closed_;
  raw_ptr<const UiApi> api_ = nullptr;
  raw_ptr<const PinnedBrowserUiApi> pinned_api_ = nullptr;
  OpenPinnedRegularChild open_regular_child_ = nullptr;
  raw_ptr<const RegularChildApi> regular_child_api_ = nullptr;
  raw_ptr<const RegularChildIslandApi> regular_child_island_ = nullptr;
  raw_ptr<const PinnedRegularChildControlsApi> regular_child_controls_ =
      nullptr;
  raw_ptr<const PinnedRegularChildAppearanceApi> regular_child_appearance_ =
      nullptr;
  RegularWindowHandle regular_child_handle_ = 0;
  std::unique_ptr<RegularChildContext> regular_child_context_;
  base::OnceCallback<void(bool)> regular_child_ready_;
  base::WeakPtr<WindowsWindow> regular_primary_;
  base::WeakPtr<WindowsWindow> regular_child_;
  bool restore_primary_focus_ = false;
  bool parked_ = false;
  OpenPinnedPrimaryWithPlacement open_primary_with_placement_ = nullptr;
  decltype(PrimaryPlacementApi::normal_frame) normal_primary_frame_ = nullptr;
  raw_ptr<const PinnedTabFocusApi> pinned_tab_focus_ = nullptr;
  bool pinned_tab_focus_bound_ = false;
  raw_ptr<const PrimaryIslandApi> island_api_ = nullptr;
  PreTranslatePinnedBrowserMessage pinned_pretranslate_ = nullptr;
  base::OnceCallback<void(bool)> primary_ready_;
  std::optional<NativeLayout> initial_layout_;
  base::OneShotTimer primary_open_timeout_;
  bool primary_attach_queued_ = false;
  bool pinned_close_queued_ = false;
  bool pinned_retire_failed_ = false;
  bool pinned_pretranslator_installed_ = false;
  HWND host_ = nullptr;
  std::unique_ptr<views::Widget> renderer_;
  raw_ptr<views::View> board_ = nullptr;
  std::array<Pane, kSplitLimit> panes_;
  std::optional<SplitLayout> split_layout_;
  base::WeakPtr<content::WebContents> previous_selection_;
  Destination destination_;
  std::wstring label_;
  std::optional<std::u16string> last_command_query_;
  RefreshCommandResults refresh_command_results_ = nullptr;
  UpdateSplitTabs update_split_tabs_ = nullptr;
  UpdatePinnedSidebar update_pinned_sidebar_ = nullptr;
  ConfigurePinnedSidebarPreferences configure_pinned_sidebar_preferences_ =
      nullptr;
  bool pinned_sidebar_preferences_bound_ = false;
  raw_ptr<const SpaceEditorAutosaveApi> space_editor_ = nullptr;
  BindPinnedSpaceEditor bind_pinned_space_editor_ = nullptr;
  bool pinned_space_editor_bound_ = false;
  CancelPinnedSidebarReveal cancel_pinned_sidebar_reveal_ = nullptr;
  double sidebar_clip_left_ = 0;
  double sidebar_clip_right_ = 0;
  std::optional<gfx::Rect> sidebar_page_shape_;
  UINT sidebar_page_shape_dpi_ = 0;
  bool resetting_sidebar_reveal_ = false;
  UpdatePinnedReturn update_pinned_return_ = nullptr;
  PinnedProjection pinned_sidebar_;
  uint64_t pinned_sidebar_ticket_ = 0;
  uint64_t pinned_return_ticket_ = 0;
  UpdateSpacePicker update_space_picker_ = nullptr;
  FocusEmptyPageControl focus_empty_page_ = nullptr;
  CanUsePageHistory can_use_page_history_ = nullptr;
  std::map<uintptr_t, base::WeakPtr<content::WebContents>> sidebar_tabs_;
  uintptr_t next_sidebar_token_ = 1;
  bool new_tab_ = true;
  bool ranked_command_open_ = false;
  bool command_open_ = false;
  base::WeakPtrFactory<WindowsWindow> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Desktop> CreateWindow(Profile* profile,
                                      base::OnceClosure closed) {
  return std::make_unique<WindowsWindow>(profile, std::move(closed));
}

}  // namespace aven
