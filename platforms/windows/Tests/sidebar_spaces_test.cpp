#include "../../desktop/prototype/aven_core_bridge.h"
#include "../chromium/ui_bridge.h"
#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/glance_bridge.h"

#include <commctrl.h>
#include <objbase.h>
#include <uiautomation.h>
#include <microsoft.ui.xaml.window.h>

#undef GetCurrentTime
#include <winrt/Microsoft.UI.Content.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Provider.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.Metadata.h>
#include <winrt/Windows.System.h>
#include <winrt/Windows.UI.Text.h>
#include <winrt/Windows.UI.Xaml.Interop.h>

#include <array>
#include <atomic>
#include <cstdio>
#include <cstdint>
#include <exception>
#include <filesystem>
#include <shlobj.h>
#include <fstream>
#include <iterator>
#include <limits>
#include <mutex>
#include <optional>
#include <set>
#include <stdexcept>
#include <thread>

#include "../../desktop/prototype/profile_settings_core_bridge.h"
#include "../WinUI/AvenView.h"
#include "../WinUI/PrivateWindow.h"
#include "../WinUI/SidebarSpaces.h"
#include "../WinUI/SpacePicker.h"
#include "../WinUI/AppRelease.h"
#include "../WinUI/ApplicationIconSettings.h"
#include "../WinUI/GeneralSettings.h"
#include "../WinUI/SettingsParity.h"
#include "../WinUI/ContentBlockingSettings.h"
#include "../WinUI/Onboarding.h"
#include "../WinUI/ShortcutSettings.h"
#include "../WinUI/ProfileSettings.h"
#include "../WinUI/ProfileSearchSettings.h"
#include "../WinUI/AutofillSettings.h"
#include "../WinUI/LinksSettings.h"
#include "../WinUI/GlanceQuickView.h"
#include "../WinUI/SiteTransparencySettings.h"
#include "../WinUI/QuitConfirmation.h"
#include "../WinUI/RecentTabs.h"
#include "../WinUI/TabSidebar.h"

// Keep the substituted inline class distinct from the product DLL's type.
namespace aven::winui {
namespace {
std::optional<bool> sidebar_join_motion_override;

bool SidebarJoinAnimationsEnabled() {
  return sidebar_join_motion_override ? *sidebar_join_motion_override
                                      : SidebarAnimationsEnabled();
}
}  // namespace
}  // namespace aven::winui

#undef AVEN_WINDOWS_WINUI_SIDEBAR_SPACES_H_
#define SidebarSpaces SidebarJoinMotionFixture
#define SidebarAnimationsEnabled SidebarJoinAnimationsEnabled
#include "../WinUI/SidebarSpaces.h"
#undef SidebarAnimationsEnabled
#undef SidebarSpaces

// Runs real WinUI components inside the existing DLL's application host. No
// browser, simulated WinUI peers, input injection or operating-system setting
// changes are involved. Construction checks include actual WinUI image
// decoding. The final owned-window check covers mounted focus/menu/lifecycle
// through native programmatic APIs; it does not establish physical input or
// compositor paint. Run beside the built self-contained AvenWinUI.dll.
namespace aven::winui {

struct SidebarSpacesTest {
  static void Check(bool condition, const char* message) {
    if (!condition)
      throw std::runtime_error(message);
  }

  static void Inert(const UIElement& element,
                    unsigned depth = 0,
                    unsigned child_index = 0) {
    try {
      Check(!element.IsHitTestVisible(),
            "Drag/snapshot receives pointer input");
    } catch (const std::runtime_error&) {
      try {
        const auto type = winrt::to_string(winrt::get_class_name(element));
        std::printf(
            "AVEN_SIDEBAR_INERT_POINTER_FAILURE depth=%u child=%u "
            "class=%.96s failed_hit_true=1\n",
            depth, child_index, type.c_str());
        const auto framework = element.try_as<FrameworkElement>();
        const auto control = element.try_as<Control>();
        std::printf(
            "AVEN_SIDEBAR_INERT_POINTER_STATE loaded=%d rooted=%u "
            "visibility=%u opacity=%.6f accessibility=%u tab_stop=%d\n",
            framework ? static_cast<int>(framework.IsLoaded()) : -1,
            static_cast<unsigned>(!!element.XamlRoot()),
            static_cast<unsigned>(element.Visibility()), element.Opacity(),
            static_cast<unsigned>(
                Automation::AutomationProperties::GetAccessibilityView(
                    element)),
            control ? static_cast<int>(control.IsTabStop()) : -1);
      } catch (const hresult_error& error) {
        std::printf(
            "AVEN_SIDEBAR_INERT_POINTER_OBSERVATION_UNAVAILABLE "
            "depth=%u child=%u hresult=0x%08lx\n",
            depth, child_index, static_cast<unsigned long>(error.code().value));
      } catch (...) {
        std::puts(
            "AVEN_SIDEBAR_INERT_POINTER_OBSERVATION_UNAVAILABLE unknown=1");
      }
      std::fflush(stdout);
      throw;
    }
    Check(Automation::AutomationProperties::GetAccessibilityView(element) ==
              Automation::Peers::AccessibilityView::Raw,
          "Drag/snapshot exposes an accessibility element");
    if (const auto control = element.try_as<Control>())
      Check(!control.IsTabStop(), "Drag/snapshot receives keyboard focus");
    if (const auto panel = element.try_as<Panel>()) {
      unsigned index = 0;
      for (const auto& child : panel.Children())
        Inert(child, depth + 1, index++);
    } else if (const auto viewbox = element.try_as<Viewbox>()) {
      if (const auto child = viewbox.Child())
        Inert(child, depth + 1, 0);
    } else if (const auto content = element.try_as<ContentControl>()) {
      if (const auto child = content.Content().try_as<UIElement>())
        Inert(child, depth + 1, 0);
    }
  }

  static bool UsesImage(const UIElement& element, const ImageSource& source) {
    if (const auto image = element.try_as<Image>())
      return image.Source() == source;
    if (const auto panel = element.try_as<Panel>()) {
      for (const auto& child : panel.Children())
        if (UsesImage(child, source))
          return true;
    } else if (const auto border = element.try_as<Border>()) {
      if (const auto child = border.Child())
        return UsesImage(child, source);
    } else if (const auto content = element.try_as<ContentControl>()) {
      if (const auto child = content.Content().try_as<UIElement>())
        return UsesImage(child, source);
    }
    return false;
  }

  // Normal Close reports errors; the destructor is only a failure cleanup.
  struct OwnedWindow {
    Window value;
    void Close() {
      value.Close();
      value = nullptr;
    }
    ~OwnedWindow() {
      if (value) {
        try {
          value.Close();
        } catch (const hresult_error&) {
        }
      }
    }
  };

  struct Fixtures {
    bool sidebar_only = false;
    bool protection_only = false;
    bool site_editor_only = false;
    bool getting_started_only = false;
    bool firefox_import_only = false;
    bool update_ready_only = false;
    bool about_release_only = false;
    bool site_appearance_only = false;
    bool chromium_tabs_only = false;
    bool split_import_only = false;
    bool general_settings_only = false;
    bool profile_autofill_only = false;
    bool search_providers_only = false;
    bool command_preview_only = false;
    bool library_motion_only = false;
    bool spaces_drag_only = false;
    bool frequent_sites_only = false;
    bool middle_click_only = false;
    bool application_icons_only = false;
    bool resize_pointer_only = false;
    bool folios_only = false;
    bool empty_search_only = false;
    std::vector<uint8_t> png, tiff, png64, png192, png_wide, png_tall;
  };

  struct ProtectionLiveEvents {
    struct State {
      HANDLE stop = CreateEventW(nullptr, TRUE, FALSE, nullptr);
      std::atomic<bool> ready = false, done = false;
      HRESULT registered = E_FAIL, removed = E_FAIL;
      HRESULT notification_registered = E_FAIL, notification_removed = E_FAIL;
      std::mutex mutex;
      std::vector<std::wstring> names;
      struct Notification {
        std::wstring display;
        std::string source;
      };
      std::vector<Notification> notifications;
      bool properties_valid = true, live_events_off = true;
      bool notifications_valid = true;
      ~State() {
        if (stop)
          CloseHandle(stop);
      }
    };
    struct Handler : winrt::implements<Handler,
                                       IUIAutomationEventHandler,
                                       IUIAutomationNotificationEventHandler> {
      explicit Handler(std::shared_ptr<State> state)
          : state_(std::move(state)) {}
      static const char* MessageLabel(std::wstring_view value) {
        if (value.empty())
          return "empty";
        if (value == L"Sealing… Waiting for private storage to close.")
          return "sealing";
        if (value ==
            L"Private storage could not close. Aven will retry automatically.")
          return "retrying";
        if (value == L"Private storage is sealed.")
          return "sealed";
        if (value == L"Wrong password. Try again.")
          return "wrong_proof";
        if (value == L"Restart Windows before using Private Spaces.")
          return "guidance";
        if (value == L"Storage setup was cancelled.")
          return "installation";
        if (value == L"Private changes need recovery. Unlock this Space again.")
          return "recovery";
        if (value == L"Private recovery is still required.")
          return "retained_reason";
        if (value == L"Hidden protection status must stay silent.")
          return "hidden";
        if (value == L"Transparent protection status must stay silent.")
          return "transparent";
        if (value == L"owned-passcode")
          return "password_input";
        if (value == L"owned-passcode-typing")
          return "password_typing";
        return "other";
      }
      static std::string SourceIdentity(IUIAutomationElement* sender) {
        char identity[256] = "unavailable";
        SAFEARRAY* runtime = nullptr;
        bool valid = false;
        if (SUCCEEDED(sender->GetRuntimeId(&runtime)) && runtime) {
          LONG lower = 0, upper = -1;
          if (SafeArrayGetDim(runtime) == 1 &&
              SUCCEEDED(SafeArrayGetLBound(runtime, 1, &lower)) &&
              SUCCEEDED(SafeArrayGetUBound(runtime, 1, &upper)) && lower == 0 &&
              upper >= 0 && upper < 16) {
            valid = true;
            size_t position = 0;
            for (LONG index = lower; index <= upper; ++index) {
              LONG value = 0;
              if (FAILED(SafeArrayGetElement(runtime, &index, &value))) {
                valid = false;
                break;
              }
              const int written = std::snprintf(identity + position,
                                                sizeof(identity) - position,
                                                index ? ":%ld" : "%ld", value);
              if (written <= 0 ||
                  static_cast<size_t>(written) >= sizeof(identity) - position) {
                valid = false;
                break;
              }
              position += static_cast<size_t>(written);
            }
          }
        }
        if (runtime)
          SafeArrayDestroy(runtime);
        return valid ? identity : "unavailable";
      }
      IFACEMETHODIMP HandleAutomationEvent(IUIAutomationElement* sender,
                                           EVENTID event) override {
        int process = 0;
        if (event != UIA_LiveRegionChangedEventId || !sender ||
            FAILED(sender->get_CurrentProcessId(&process)) ||
            process != static_cast<int>(GetCurrentProcessId()))
          return S_OK;
        BSTR name = nullptr;
        if (FAILED(sender->get_CurrentName(&name)))
          return S_OK;
        BSTR cached = nullptr;
        const HRESULT cached_result = sender->get_CachedName(&cached);
        int control_type = 0;
        const HRESULT type_result =
            sender->get_CachedControlType(&control_type);
        VARIANT live{};
        const HRESULT live_result =
            sender->GetCachedPropertyValue(UIA_LiveSettingPropertyId, &live);
        const long live_setting =
            SUCCEEDED(live_result) && live.vt == VT_I4 ? live.lVal : -1;
        const auto live_type = live.vt;
        VariantClear(&live);
        BOOL offscreen = FALSE;
        const HRESULT offscreen_result =
            sender->get_CachedIsOffscreen(&offscreen);
        try {
          const auto identity = SourceIdentity(sender);
          std::lock_guard lock(state_->mutex);
          state_->names.emplace_back(name ? name : L"");
          state_->properties_valid &=
              SUCCEEDED(cached_result) && SUCCEEDED(type_result) &&
              SUCCEEDED(live_result) && live_type == VT_I4 &&
              SUCCEEDED(offscreen_result);
          state_->live_events_off &= live_setting == 0;
          if (state_->names.size() <= 64)
            std::printf(
                "spaces_protection_live_source sequence=%zu runtime=%s "
                "cached=%s current=%s cache_hr=%08lx control_type=%d "
                "type_hr=%08lx live_setting=%ld live_vt=%u live_hr=%08lx "
                "offscreen=%d offscreen_hr=%08lx\n",
                state_->names.size(), identity.c_str(),
                SUCCEEDED(cached_result) ? MessageLabel(cached ? cached : L"")
                                         : "unavailable",
                MessageLabel(name ? name : L""),
                static_cast<unsigned long>(cached_result), control_type,
                static_cast<unsigned long>(type_result), live_setting,
                static_cast<unsigned>(live_type),
                static_cast<unsigned long>(live_result), offscreen,
                static_cast<unsigned long>(offscreen_result));
        } catch (...) {
          SysFreeString(cached);
          SysFreeString(name);
          return E_FAIL;
        }
        SysFreeString(cached);
        SysFreeString(name);
        return S_OK;
      }
      IFACEMETHODIMP HandleNotificationEvent(IUIAutomationElement* sender,
                                             NotificationKind kind,
                                             NotificationProcessing processing,
                                             BSTR display,
                                             BSTR activity) override {
        int process = 0, type = 0;
        VARIANT live{};
        const bool valid =
            sender && SUCCEEDED(sender->get_CurrentProcessId(&process)) &&
            process == static_cast<int>(GetCurrentProcessId()) &&
            SUCCEEDED(sender->get_CachedControlType(&type)) &&
            type == UIA_TextControlTypeId &&
            SUCCEEDED(sender->GetCachedPropertyValue(UIA_LiveSettingPropertyId,
                                                     &live)) &&
            live.vt == VT_I4 && live.lVal == 0 &&
            kind == NotificationKind_Other &&
            processing == NotificationProcessing_CurrentThenMostRecent &&
            std::wstring_view(activity ? activity : L"") ==
                L"Aven.PrivateSpaceStatus";
        VariantClear(&live);
        try {
          const auto identity = sender ? SourceIdentity(sender) : "unavailable";
          std::lock_guard lock(state_->mutex);
          state_->notifications_valid &= valid && identity != "unavailable";
          state_->notifications.push_back({display ? display : L"", identity});
          if (state_->notifications.size() <= 64)
            std::printf(
                "spaces_protection_notification sequence=%zu runtime=%s "
                "display=%s kind=%d processing=%d source_valid=%d\n",
                state_->notifications.size(), identity.c_str(),
                MessageLabel(display ? display : L""), static_cast<int>(kind),
                static_cast<int>(processing), valid);
        } catch (...) {
          return E_FAIL;
        }
        return S_OK;
      }
      std::shared_ptr<State> state_;
    };
    explicit ProtectionLiveEvents(HWND hwnd) {
      Check(state_->stop != nullptr, "Live-status listener signal unavailable");
      worker_ = std::thread([state = state_, hwnd] {
        const auto apartment = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        if (SUCCEEDED(apartment)) {
          {
            winrt::com_ptr<IUIAutomation> automation;
            winrt::com_ptr<IUIAutomation5> notifications;
            winrt::com_ptr<IUIAutomation6> client_options;
            winrt::com_ptr<IUIAutomationElement> root;
            winrt::com_ptr<IUIAutomationCacheRequest> cache;
            const auto handler = winrt::make_self<Handler>(state);
            const auto live_handler = handler.as<IUIAutomationEventHandler>();
            const auto notification_handler =
                handler.as<IUIAutomationNotificationEventHandler>();
            auto result = CoCreateInstance(__uuidof(CUIAutomation8), nullptr,
                                           CLSCTX_INPROC_SERVER,
                                           IID_PPV_ARGS(automation.put()));
            const HRESULT created = result;
            HRESULT queried6 = E_PENDING, coalesced = E_PENDING;
            HRESULT readback = E_PENDING;
            CoalesceEventsOptions coalescing = CoalesceEventsOptions_Disabled;
            if (SUCCEEDED(result))
              queried6 = result = automation->QueryInterface(
                  IID_PPV_ARGS(client_options.put()));
            if (SUCCEEDED(result))
              coalesced = result = client_options->put_CoalesceEvents(
                  CoalesceEventsOptions_Enabled);
            if (SUCCEEDED(result))
              readback = result =
                  client_options->get_CoalesceEvents(&coalescing);
            if (SUCCEEDED(result) &&
                coalescing != CoalesceEventsOptions_Enabled)
              result = E_UNEXPECTED;
            HRESULT rooted = E_PENDING, cached = E_PENDING;
            HRESULT live_registered = E_PENDING, queried = E_PENDING;
            HRESULT notification_registered = E_PENDING;
            if (SUCCEEDED(result))
              rooted = result = automation->ElementFromHandle(hwnd, root.put());
            if (SUCCEEDED(result))
              result = automation->CreateCacheRequest(cache.put());
            if (SUCCEEDED(result))
              result = cache->put_TreeScope(TreeScope_Element);
            if (SUCCEEDED(result))
              result = cache->AddProperty(UIA_NamePropertyId);
            if (SUCCEEDED(result))
              result = cache->AddProperty(UIA_ControlTypePropertyId);
            if (SUCCEEDED(result))
              result = cache->AddProperty(UIA_LiveSettingPropertyId);
            if (SUCCEEDED(result))
              result = cache->AddProperty(UIA_IsOffscreenPropertyId);
            if (SUCCEEDED(rooted))
              cached = result;
            if (SUCCEEDED(result))
              live_registered = result = automation->AddAutomationEventHandler(
                  UIA_LiveRegionChangedEventId, root.get(), TreeScope_Subtree,
                  cache.get(), live_handler.get());
            state->registered = result;
            if (SUCCEEDED(result))
              queried = result =
                  automation->QueryInterface(IID_PPV_ARGS(notifications.put()));
            if (SUCCEEDED(result))
              notification_registered = result =
                  notifications->AddNotificationEventHandler(
                      root.get(), TreeScope_Subtree, cache.get(),
                      notification_handler.get());
            std::printf(
                "spaces_protection_subscription create=%08lx query6=%08lx "
                "coalesce_put=%08lx coalesce_get=%08lx coalesce_value=%d "
                "root=%08lx cache=%08lx live=%08lx query5=%08lx "
                "notification=%08lx\n",
                static_cast<unsigned long>(created),
                static_cast<unsigned long>(queried6),
                static_cast<unsigned long>(coalesced),
                static_cast<unsigned long>(readback),
                static_cast<int>(coalescing),
                static_cast<unsigned long>(rooted),
                static_cast<unsigned long>(cached),
                static_cast<unsigned long>(live_registered),
                static_cast<unsigned long>(queried),
                static_cast<unsigned long>(notification_registered));
            state->notification_registered = result;
            state->ready = true;
            if (SUCCEEDED(result))
              WaitForSingleObject(state->stop, INFINITE);
            if (SUCCEEDED(state->notification_registered))
              state->notification_removed =
                  notifications->RemoveNotificationEventHandler(
                      root.get(), notification_handler.get());
            if (SUCCEEDED(state->registered))
              state->removed = automation->RemoveAutomationEventHandler(
                  UIA_LiveRegionChangedEventId, root.get(), live_handler.get());
          }
          CoUninitialize();
        } else {
          state->registered = apartment;
          state->ready = true;
        }
        state->done = true;
      });
    }
    ~ProtectionLiveEvents() {
      SetEvent(state_->stop);
      // Failure cleanup must not join a worker awaiting the Island dispatcher.
      if (worker_.joinable())
        worker_.detach();
    }
    size_t Count(std::wstring_view name) {
      std::lock_guard lock(state_->mutex);
      return static_cast<size_t>(
          std::count(state_->names.begin(), state_->names.end(), name));
    }
    size_t NotificationCount(std::wstring_view name) {
      std::lock_guard lock(state_->mutex);
      return static_cast<size_t>(std::ranges::count_if(
          state_->notifications,
          [&](const auto& event) { return event.display == name; }));
    }
    std::string NotificationSource(std::wstring_view name) {
      std::lock_guard lock(state_->mutex);
      const auto found = std::ranges::find_if(
          state_->notifications,
          [&](const auto& event) { return event.display == name; });
      return found == state_->notifications.end() ? "" : found->source;
    }
    void Close() {
      SetEvent(state_->stop);
      PumpUntil([&] { return state_->done.load(); },
                "Own-window live-status listener did not retire");
      worker_.join();
      Check(SUCCEEDED(state_->removed),
            "Own-window live-status subscription did not retire");
      Check(SUCCEEDED(state_->notification_removed),
            "Own-window status notification subscription did not retire");
      Check(state_->properties_valid && state_->live_events_off,
            "Framework status events lacked valid Off source properties");
      Check(state_->notifications_valid,
            "Status notification source, kind or processing was invalid");
    }
    std::shared_ptr<State> state_ = std::make_shared<State>();
    std::thread worker_;
  };

  static inline BOOL(WINAPI* protection_pretranslate_)(const MSG*) = nullptr;

  template <typename Ready>
  static void PumpUntil(
      Ready ready,
      const char* timeout_message = "Sidebar component readiness timed out") {
    const auto start = GetTickCount64();
    if (protection_pretranslate_) {
      if (ready())
        return;
      const auto queue =
          Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
      Check(queue && queue.HasThreadAccess(),
            "Protection component dispatcher is unavailable");
      const auto timer = queue.CreateTimer();
      timer.Interval(std::chrono::milliseconds(10));
      bool complete = false, exit_enqueued = false;
      unsigned ticks = 0;
      std::exception_ptr failure;
      std::printf("spaces_protection_wait_begin phase=%s ready=0\n",
                  timeout_message);
      auto tick = timer.Tick(auto_revoke, [&](auto&&, auto&&) {
        if (exit_enqueued)
          return;
        ++ticks;
        try {
          Check(GetTickCount64() - start < 10000, timeout_message);
          complete = ready();
        } catch (...) {
          failure = std::current_exception();
        }
        if (complete || failure) {
          exit_enqueued = true;
          queue.EnqueueEventLoopExit();
        }
      });
      timer.Start();
      try {
        // This wait owns only its recursive loop, not the application loop.
        queue.RunEventLoop(
            Microsoft::UI::Dispatching::DispatcherRunOptions::QuitOnlyLocalLoop,
            nullptr);
      } catch (...) {
        timer.Stop();
        tick.revoke();
        throw;
      }
      timer.Stop();
      tick.revoke();
      MSG quit_message{};
      const bool pending_quit =
          PeekMessageW(&quit_message, nullptr, WM_QUIT, WM_QUIT, PM_NOREMOVE);
      std::printf(
          "spaces_protection_wait_return phase=%s ticks=%u elapsed_ms=%llu "
          "ready=%d failure=%d exit_enqueued=%d pending_quit=%d\n",
          timeout_message, ticks, GetTickCount64() - start, complete,
          failure ? 1 : 0, exit_enqueued, pending_quit);
      if (failure)
        std::rethrow_exception(failure);
      Check(complete,
            "Protection loop returned without a requested completion");
      return;
    }
    while (!ready()) {
      Check(GetTickCount64() - start < 10000, timeout_message);
      MSG message;
      while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        if (message.message == WM_QUIT) {
          PostQuitMessage(static_cast<int>(message.wParam));
          throw std::runtime_error("Host retired during sidebar image decode");
        }
        if (!protection_pretranslate_ || !protection_pretranslate_(&message)) {
          TranslateMessage(&message);
          DispatchMessageW(&message);
        }
      }
      Sleep(10);
    }
  }

  static void Favicons(SidebarSpaces& sidebar, const Fixtures& fixtures) {
    const auto replace = [&](const uint8_t* live, size_t live_size,
                             const uint8_t* saved, size_t saved_size,
                             const wchar_t* custom = L"") {
      const SidebarFaviconDisplay row{"tab-a", 0,         27,    custom,
                                      live,    live_size, saved, saved_size};
      return sidebar.SetFavicons(std::span(&row, 1));
    };
    Check(replace(fixtures.png.data(), fixtures.png.size(), nullptr, 0),
          "Current live PNG row was refused");
    const SidebarIcons::Key key("tab-a", 0, 27);
    auto live = sidebar.icons_.state_->entries.at(key);
    const bool fresh_pending = !live->bitmap;
    const auto fresh_icon =
        sidebar.icons_.Make("tab-a", 0, 27, L"", 16).as<Grid>();
    const auto fresh_image = fresh_icon.Children().GetAt(1).as<Image>();
    Grid fresh_parent;
    fresh_parent.Children().Append(fresh_icon);
    size_t fresh_registered = 0;
    for (const auto& view : live->views) {
      if (view.image.get() == fresh_image) {
        Check(view.root.get() == fresh_icon,
              "A fresh pending image lost its exact decorative Grid");
        ++fresh_registered;
      }
    }
    Check(!fresh_pending || fresh_registered == 1,
          "A fresh pending Make view was not registered exactly once");
    std::printf(
        "AVEN_SIDEBAR_FAVICON_FRESH pending_at_make=%u "
        "registered_matches=%zu outer_child_same=%u\n",
        static_cast<unsigned>(fresh_pending), fresh_registered,
        static_cast<unsigned>(fresh_parent.Children().GetAt(0) == fresh_icon));
    std::function<void()> observe_favicon_failure;
    try {
      const auto icon = sidebar.controls_[1]
                            .button.Content()
                            .as<Grid>()
                            .Children()
                            .GetAt(0)
                            .as<Grid>();
      const auto image = icon.Children().GetAt(1).as<Image>();
      const auto fallback = icon.Children().GetAt(0).as<FontIcon>();
      const auto counts = std::make_shared<std::array<unsigned, 5>>();
      const size_t registered_total = live->views.size();
      const size_t registered_scanned = std::min(registered_total, size_t{8});
      size_t registered_matches = 0;
      winrt::weak_ref<Grid> registered_root;
      for (size_t index = 0; index < registered_scanned; ++index) {
        const auto& view = live->views[index];
        if (view.image.get() == image) {
          if (!registered_matches)
            registered_root = view.root;
          ++registered_matches;
        }
      }
      const auto initial_source = image.Source();
      const auto observe = [weak_icon = make_weak(icon),
                            weak_image = make_weak(image),
                            weak_fallback = make_weak(fallback),
                            registered_root, registered_total,
                            registered_scanned, registered_matches,
                            weak_entry = std::weak_ptr(live),
                            weak_cache = std::weak_ptr(sidebar.icons_.state_),
                            key, counts, initial_was_null = !initial_source,
                            weak_initial_source =
                                initial_source
                                    ? make_weak(initial_source)
                                    : winrt::weak_ref<ImageSource>{}](
                               unsigned stage) {
        if (stage && (*counts)[stage] < 8)
          ++(*counts)[stage];
        if ((*counts)[0] == 8)
          return;
        const unsigned sequence = ++(*counts)[0];
        try {
          const auto icon = weak_icon.get();
          const auto image = weak_image.get();
          const auto fallback = weak_fallback.get();
          const auto registered_grid = registered_root.get();
          const auto registered =
              SidebarIcons::FallbackForImage(registered_grid, image);
          const auto entry = weak_entry.lock();
          const ImageSource source = image ? image.Source() : nullptr;
          const auto initial = weak_initial_source.get();
          std::printf(
              "AVEN_SIDEBAR_FAVICON_EVENT sequence=%u stage=%u "
              "opened=%u failed=%u visibility_changes=%u image_alive=%u "
              "fallback_alive=%u "
              "initial_was_null=%u initial_alive=%u source_initial=%u "
              "source_current=%u bitmap_ready=%u entry_current=%u "
              "fallback_visibility=%u registered_total=%zu "
              "registered_scanned=%zu registered_matches=%zu "
              "registered_grid_alive=%u registered_grid_same=%u "
              "resolved_fallback_alive=%u resolved_fallback_same=%u "
              "resolved_fallback_visibility=%u current_children=%u "
              "pending_views=%zu\n",
              sequence, stage, (*counts)[1], (*counts)[2], (*counts)[3],
              static_cast<unsigned>(!!image), static_cast<unsigned>(!!fallback),
              static_cast<unsigned>(initial_was_null),
              static_cast<unsigned>(!!initial),
              static_cast<unsigned>(image && ((initial_was_null && !source) ||
                                              (initial && source == initial))),
              static_cast<unsigned>(image && entry && entry->bitmap &&
                                    source == entry->bitmap),
              static_cast<unsigned>(entry && entry->bitmap &&
                                    entry->bitmap.PixelWidth() > 0),
              static_cast<unsigned>(
                  entry && SidebarIcons::Current(weak_cache, key, entry)),
              fallback ? static_cast<unsigned>(fallback.Visibility())
                       : std::numeric_limits<unsigned>::max(),
              registered_total, registered_scanned, registered_matches,
              static_cast<unsigned>(!!registered_grid),
              static_cast<unsigned>(registered_grid && icon &&
                                    registered_grid == icon),
              static_cast<unsigned>(!!registered),
              static_cast<unsigned>(registered && fallback &&
                                    registered == fallback),
              registered ? static_cast<unsigned>(registered.Visibility())
                         : std::numeric_limits<unsigned>::max(),
              static_cast<unsigned>(icon && image && fallback &&
                                    icon.Children().Size() == 2 &&
                                    icon.Children().GetAt(0) == fallback &&
                                    icon.Children().GetAt(1) == image),
              entry ? entry->views.size() : 0);
        } catch (const hresult_error& error) {
          std::printf("AVEN_SIDEBAR_FAVICON_EVENT_HRESULT value=0x%08lx\n",
                      static_cast<unsigned long>(error.code().value));
        } catch (...) {
          std::puts("AVEN_SIDEBAR_FAVICON_EVENT_ERROR unknown=1");
        }
        std::fflush(stdout);
      };
      image.ImageOpened([observe](auto&&, auto&&) { observe(1); });
      image.ImageFailed([observe](auto&&, auto&&) { observe(2); });
      fallback.RegisterPropertyChangedCallback(
          UIElement::VisibilityProperty(),
          [observe](auto&&, auto&&) { observe(3); });
      observe_favicon_failure = [observe] { observe(4); };
      observe(0);
    } catch (const hresult_error& error) {
      std::printf("AVEN_SIDEBAR_FAVICON_EVENT_ATTACH_HRESULT value=0x%08lx\n",
                  static_cast<unsigned long>(error.code().value));
      std::fflush(stdout);
    } catch (...) {
      std::puts("AVEN_SIDEBAR_FAVICON_EVENT_ATTACH_ERROR unknown=1");
    }
    PumpUntil([&] { return live->bitmap && live->bitmap.PixelWidth() > 0; });
    Check(!live->bitmap.AutoPlay() && live->bitmap.PixelWidth() == 16 &&
              live->bitmap.PixelHeight() == 16,
          "The original small favicon was enlarged during decode");
    const auto normal = sidebar.controls_[1].button.Content().as<Grid>();
    auto ghost = sidebar.TabLabel("tab-a", 27, L"A document").as<Grid>();
    const auto normal_icon = normal.Children().GetAt(0).as<Grid>();
    const auto ghost_icon = ghost.Children().GetAt(0).as<Grid>();
    Check(
        normal_icon.Children().GetAt(1).as<Image>().Source() == live->bitmap &&
            ghost_icon.Children().GetAt(1).as<Image>().Source() == live->bitmap,
        "Normal and drag/snapshot builders did not share the decoded favicon");
    try {
      Check(normal_icon.Children().GetAt(0).as<FontIcon>().Visibility() ==
                    Visibility::Collapsed &&
                ghost_icon.Children().GetAt(0).as<FontIcon>().Visibility() ==
                    Visibility::Collapsed,
            "Decoded favicon still paints its fallback globe");
    } catch (...) {
      if (observe_favicon_failure)
        observe_favicon_failure();
      try {
        const auto normal_image = normal_icon.Children().GetAt(1).as<Image>();
        const auto ghost_image = ghost_icon.Children().GetAt(1).as<Image>();
        std::printf(
            "AVEN_SIDEBAR_FAVICON_FALLBACK after_failure=1 "
            "normal_visibility=%u ghost_visibility=%u normal_source_current=%u "
            "ghost_source_current=%u bitmap_width=%d bitmap_height=%d "
            "entry_current=%u pending_views=%zu normal_loaded=%u "
            "ghost_loaded=%u\n",
            static_cast<unsigned>(
                normal_icon.Children().GetAt(0).as<FontIcon>().Visibility()),
            static_cast<unsigned>(
                ghost_icon.Children().GetAt(0).as<FontIcon>().Visibility()),
            static_cast<unsigned>(normal_image.Source() == live->bitmap),
            static_cast<unsigned>(ghost_image.Source() == live->bitmap),
            static_cast<int>(live->bitmap.PixelWidth()),
            static_cast<int>(live->bitmap.PixelHeight()),
            static_cast<unsigned>(
                SidebarIcons::Current(sidebar.icons_.state_, key, live)),
            live->views.size(), static_cast<unsigned>(normal_icon.IsLoaded()),
            static_cast<unsigned>(ghost_icon.IsLoaded()));
      } catch (const hresult_error& error) {
        std::printf(
            "AVEN_SIDEBAR_FAVICON_FALLBACK_PROBE_HRESULT value=0x%08lx\n",
            static_cast<unsigned long>(error.code().value));
      } catch (...) {
        std::puts("AVEN_SIDEBAR_FAVICON_FALLBACK_PROBE_ERROR unknown=1");
      }
      std::fflush(stdout);
      throw;
    }
    Check(fresh_parent.Children().GetAt(0) == fresh_icon &&
              fresh_icon.Children().GetAt(1) == fresh_image &&
              fresh_image.Source() == live->bitmap &&
              fresh_icon.Children().GetAt(0).as<FontIcon>().Visibility() ==
                  Visibility::Collapsed &&
              !SidebarIcons::FallbackForImage(normal_icon, fresh_image) &&
              !SidebarIcons::FallbackForImage(
                  fresh_icon, normal_icon.Children().GetAt(1).as<Image>()),
          "Fresh attached favicon decode lost its identity or crossed Grids");
    Check(sidebar.icons_.Make("tab-a", 0, 27, L"Q", 16, nullptr, fresh_icon) ==
                  fresh_icon &&
              fresh_icon.Children().Size() == 1 &&
              !SidebarIcons::FallbackForImage(fresh_icon, fresh_image),
          "Retired image events could address replacement decoration");
    const SidebarRowDisplay rekey_rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kPin, "tab-a", L"A document", L"", true, false, true},
    };
    const PinnedSidebarTarget rekey_targets[] = {{"space-a", 1}, {"tab-a", 28}};
    sidebar.Update(rekey_rows, rekey_targets, [](auto, auto) {});
    const SidebarFaviconDisplay fresh{
        "tab-a", 0, 28, L"", fixtures.png.data(), fixtures.png.size(),
        nullptr, 0};
    Check(sidebar.SetFavicons(std::span(&fresh, 1)),
          "Fresh placement favicon payload was refused");
    const auto rekeyed = sidebar.icons_.state_->entries.at({"tab-a", 0, 28});
    Check(
        rekeyed != live && rekeyed->bitmap == live->bitmap &&
            rekeyed->generation > live->generation && rekeyed->views.empty() &&
            !SidebarIcons::Current(sidebar.icons_.state_, key, live),
        "Fresh equivalent bytes lost decoded pixels or retained old authority");
    const auto current_icon =
        sidebar.icons_.Make("tab-a", 0, 28, L"", 24).as<Grid>();
    Check(current_icon.Children().GetAt(0).as<FontIcon>().Visibility() ==
                  Visibility::Collapsed &&
              current_icon.Children().GetAt(1).as<Image>().Source() ==
                  live->bitmap &&
              !replace(fixtures.png.data(), fixtures.png.size(), nullptr, 0) &&
              sidebar.icons_.state_->entries.at({"tab-a", 0, 28}) == rekeyed,
          "Rekeyed pixels overlap fallback or accept an old row ticket");
    auto changed = fresh;
    changed.live = fixtures.tiff.data();
    changed.live_size = fixtures.tiff.size();
    Check(sidebar.SetFavicons(std::span(&changed, 1)) &&
              sidebar.icons_.state_->entries.at({"tab-a", 0, 28})->bitmap !=
                  live->bitmap,
          "Changed bytes reused an unrelated decoded image");
    const SidebarRowDisplay original_rows[] = {
        rekey_rows[0],
        {SidebarRowKind::kRegular, "tab-a", L"A document", L"", true, false,
         false},
    };
    const PinnedSidebarTarget original_targets[] = {{"space-a", 1},
                                                    {"tab-a", 27}};
    sidebar.Update(original_rows, original_targets, [](auto, auto) {});
    Check(replace(fixtures.png.data(), fixtures.png.size(), nullptr, 0),
          "Original favicon key could not be restored");
    PumpUntil([&] {
      return sidebar.icons_.state_->entries.at(key)->bitmap != nullptr;
    });
    live = sidebar.icons_.state_->entries.at(key);
    SidebarSpaces::RowControls essential;
    essential.button = sidebar.style_.MakeButton(L"Essential");
    sidebar.InitializeTabBodyBrushes(essential);
    sidebar.EssentialVisual(sidebar.last_[1], essential);
    Check(UsesImage(essential.button, live->bitmap),
          "Essential tile did not use the shared decoded favicon");
    sidebar.SnapshotSpace();
    Check(UsesImage(sidebar.outgoing_space_.Child(), live->bitmap),
          "Outgoing Space snapshot did not retain its real favicon");
    sidebar.StopSpaceMotion();

    // No live image: this is the saved TIFF path used by an unloaded tab.
    Check(replace(nullptr, 0, fixtures.tiff.data(), fixtures.tiff.size()),
          "Saved TIFF row was refused");
    auto saved = sidebar.icons_.state_->entries.at(key);
    PumpUntil([&] { return saved->bitmap && saved->bitmap.PixelWidth() > 0; });
    Check(saved->live.empty() && !saved->bitmap.AutoPlay() &&
              saved->bitmap.PixelWidth() <= 256 &&
              saved->bitmap.PixelHeight() <= 256,
          "Saved TIFF was not decoded within output bounds");
    const uint8_t invalid[] = {0, 1, 2, 3};
    Check(replace(invalid, sizeof(invalid), fixtures.tiff.data(),
                  fixtures.tiff.size()),
          "Saved fallback row was refused");
    auto fallback = sidebar.icons_.state_->entries.at(key);
    PumpUntil(
        [&] { return fallback->bitmap && fallback->bitmap.PixelWidth() > 0; });

    Check(replace(fixtures.png.data(), fixtures.png.size(),
                  fixtures.tiff.data(), fixtures.tiff.size(), L"Q"),
          "Custom icon row was refused");
    auto custom = sidebar.icons_.state_->entries.at(key);
    Check(!custom->bitmap &&
              !SidebarIcons::Current(sidebar.icons_.state_, key, saved),
          "Custom precedence or stale image identity guard failed");
    const auto custom_icon =
        sidebar.icons_.Make("tab-a", 0, 27, L"", 24).as<Grid>();
    Check(custom_icon.Children().Size() == 1 &&
              custom_icon.Children().GetAt(0).as<TextBlock>().Text() == L"Q",
          "Custom icon did not take precedence over live and saved images");
    Check(replace(fixtures.png.data(), fixtures.png.size(), nullptr, 0),
          "Pending image row was refused");
    auto retired = sidebar.icons_.state_->entries.at(key);
    const bool was_pending = !retired->bitmap;
    const auto retired_image = sidebar.controls_[1]
                                   .button.Content()
                                   .as<Grid>()
                                   .Children()
                                   .GetAt(0)
                                   .as<Grid>()
                                   .Children()
                                   .GetAt(1)
                                   .as<Image>();
    const auto retired_source = retired_image.Source();
    Check(replace(nullptr, 0, nullptr, 0, L"R"),
          "Replacing a pending image failed");
    Check(!SidebarIcons::Current(sidebar.icons_.state_, key, retired),
          "Retired image completion remained authorized");
    // Drain a real asynchronous decoder before inspecting the current row.
    Check(replace(nullptr, 0, fixtures.tiff.data(), fixtures.tiff.size()),
          "Final saved image row was refused");
    auto current = sidebar.icons_.state_->entries.at(key);
    PumpUntil([&] {
      return current->bitmap && current->bitmap.PixelWidth() > 0 &&
             retired.use_count() == 1;
    });
    Check(retired_image.Source() == retired_source,
          "Retired decode completion changed an old row");
    std::printf("sidebar_component=retired_decode_was_%s\n",
                was_pending ? "pending" : "completed");
    Check(sidebar.icons_.state_->entries.at(key) == current &&
              !SidebarIcons::Current(sidebar.icons_.state_, key, retired),
          "An old image completion replaced the current row");
    const SidebarFaviconDisplay stale{"tab-a",
                                      0,
                                      26,
                                      L"",
                                      nullptr,
                                      0,
                                      fixtures.tiff.data(),
                                      fixtures.tiff.size()};
    Check(!sidebar.SetFavicons(std::span(&stale, 1)) &&
              sidebar.icons_.state_->entries.at(key) == current,
          "Stale row ticket changed the current favicon");
    // Split pane IDs are synthetic UI keys. Images still belong to each real
    // underlying tab; the native producer resolves that before this API call.
    const SplitPaneDisplay panes[] = {{"tab-a:0", L"Live pane", true},
                                      {"tab-a:1", L"Saved pane", false}};
    const SidebarRowDisplay split_rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kSplit, "tab-a", L"", L"", true, false, false, "",
         "tab-a", panes, 2},
    };
    const PinnedSidebarTarget split_targets[] = {
        {"space-a", 1}, {"tab-a", 27}, {"tab-a:0", 31}, {"tab-a:1", 32}};
    sidebar.Update(split_rows, split_targets, [](auto, uint64_t) {});
    const SidebarFaviconDisplay split_images[] = {
        {"tab-a:0", 0, 31, L"", fixtures.png.data(), fixtures.png.size(),
         nullptr, 0},
        {"tab-a:1", 0, 32, L"", nullptr, 0, fixtures.tiff.data(),
         fixtures.tiff.size()},
    };
    Check(sidebar.SetFavicons(split_images),
          "Synthetic split favicon keys were refused");
    const auto split_live =
        sidebar.icons_.state_->entries.at({"tab-a:0", 0, 31});
    const auto split_saved =
        sidebar.icons_.state_->entries.at({"tab-a:1", 0, 32});
    PumpUntil([&] { return split_live->bitmap && split_saved->bitmap; });
    Check(sidebar.controls_[1].pane_buttons.size() == 2 &&
              UsesImage(sidebar.controls_[1].pane_buttons[0],
                        split_live->bitmap) &&
              UsesImage(sidebar.controls_[1].pane_buttons[1],
                        split_saved->bitmap),
          "A split pane lost its own live/saved favicon");
    const SidebarRowDisplay restored[] = {
        split_rows[0],
        {SidebarRowKind::kRegular, "tab-a", L"A document", L"", true, false,
         false},
    };
    const PinnedSidebarTarget restored_targets[] = {{"space-a", 1},
                                                    {"tab-a", 27}};
    sidebar.Update(restored, restored_targets, [](auto, uint64_t) {});
    std::puts(
        "sidebar_component=live_png_saved_tiff_custom_split_stale_checked");
  }

  static void HighResolutionFavicons(SidebarSpaces& sidebar,
                                     const Fixtures& fixtures) {
    struct Sample {
      const std::vector<uint8_t>* bytes;
      int width, height;
    };
    for (const auto& sample :
         {Sample{&fixtures.png, 16, 16}, Sample{&fixtures.png64, 64, 64},
          Sample{&fixtures.png192, 192, 192},
          Sample{&fixtures.png_wide, 384, 192},
          Sample{&fixtures.png_tall, 192, 384}}) {
      const SidebarFaviconDisplay payload{
          "tab-a", 0, 27, L"", sample.bytes->data(), sample.bytes->size(),
          nullptr, 0};
      Check(sidebar.SetFavicons(std::span(&payload, 1)),
            "High-resolution favicon payload was refused");
      const auto entry = sidebar.icons_.state_->entries.at({"tab-a", 0, 27});
      PumpUntil(
          [&] { return entry->bitmap && entry->bitmap.PixelWidth() > 0; });
      const auto bitmap = entry->bitmap;
      // BitmapImage reports the source dimensions even when WinUI
      // decodes just the longer edge at a bounded physical resolution.
      const bool wide = sample.width >= sample.height;
      Check(bitmap.DecodePixelType() == Microsoft::UI::Xaml::Media::Imaging::
                                            DecodePixelType::Physical &&
                bitmap.DecodePixelWidth() ==
                    (wide ? std::min(256, sample.width) : 0) &&
                bitmap.DecodePixelHeight() ==
                    (wide ? 0 : std::min(256, sample.height)) &&
                bitmap.PixelWidth() == sample.width &&
                bitmap.PixelHeight() == sample.height && !bitmap.AutoPlay() &&
                entry->live == *sample.bytes,
            "Favicon lost natural resolution, aspect ratio or original bytes");
      Check(sidebar.SetFavicons(std::span(&payload, 1)) &&
                sidebar.icons_.state_->entries.at({"tab-a", 0, 27}) == entry,
            "Identical high-resolution payload restarted its cached decode");
      const auto ghost = sidebar.TabLabel("tab-a", 27, L"A document");
      SidebarSpaces::RowControls essential;
      essential.button = sidebar.style_.MakeButton(L"Essential");
      sidebar.InitializeTabBodyBrushes(essential);
      sidebar.EssentialVisual(sidebar.last_[1], essential);
      Check(UsesImage(sidebar.controls_[1].button, bitmap) &&
                UsesImage(ghost, bitmap) && UsesImage(essential.button, bitmap),
            "Normal, Essential and drag views did not share cached high-res "
            "pixels");
      for (const double scale : {2.0, 3.0}) {
        ScaleTransform transform;
        transform.ScaleX(scale);
        transform.ScaleY(scale);
        essential.button.RenderTransform(transform);
        Check(UsesImage(essential.button, bitmap) && entry->bitmap == bitmap,
              "A scaled Essential replaced its cached favicon bitmap");
      }
      auto rekeyed = payload;
      rekeyed.ticket = 28;
      Check(sidebar.icons_.Replace(
                std::span(&rekeyed, 1),
                [](const auto& row) { return row.ticket == 28; }),
            "Equivalent high-resolution rekey was refused");
      const auto fresh = sidebar.icons_.state_->entries.at({"tab-a", 0, 28});
      Check(fresh != entry && fresh->bitmap == bitmap &&
                fresh->live == *sample.bytes &&
                !SidebarIcons::Current(sidebar.icons_.state_, {"tab-a", 0, 27},
                                       entry),
            "Rekey lost high-res pixels or revived stale decode authority");
      Check(!sidebar.icons_.Replace(
                std::span(&payload, 1),
                [](const auto& row) { return row.ticket == 28; }) &&
                sidebar.icons_.state_->entries.at({"tab-a", 0, 28}) == fresh,
            "A stale high-resolution ticket replaced the current cache");
    }
    const SidebarFaviconDisplay saved{"tab-a",
                                      0,
                                      27,
                                      L"",
                                      nullptr,
                                      0,
                                      fixtures.png192.data(),
                                      fixtures.png192.size()};
    Check(sidebar.SetFavicons(std::span(&saved, 1)),
          "Saved high-resolution favicon was refused");
    const auto saved_entry =
        sidebar.icons_.state_->entries.at({"tab-a", 0, 27});
    PumpUntil([&] { return saved_entry->bitmap != nullptr; });
    const auto saved_bitmap = saved_entry->bitmap;
    auto promoted = saved;
    promoted.live = fixtures.png192.data();
    promoted.live_size = fixtures.png192.size();
    Check(sidebar.SetFavicons(std::span(&promoted, 1)),
          "Identical saved-to-live favicon promotion was refused");
    const auto live_entry = sidebar.icons_.state_->entries.at({"tab-a", 0, 27});
    Check(live_entry != saved_entry && live_entry->bitmap == saved_bitmap &&
              UsesImage(sidebar.controls_[1].button, saved_bitmap) &&
              !SidebarIcons::Current(sidebar.icons_.state_, {"tab-a", 0, 27},
                                     saved_entry) &&
              SidebarIcons::Current(sidebar.icons_.state_, {"tab-a", 0, 27},
                                    live_entry),
          "Saved-to-live promotion lost cached pixels or retained stale "
          "decoding authority");
    const SidebarFaviconDisplay restored{
        "tab-a", 0, 27, L"", fixtures.png.data(), fixtures.png.size(),
        nullptr, 0};
    Check(sidebar.SetFavicons(std::span(&restored, 1)),
          "High-resolution fixture did not restore current row admission");
    PrivateWindow privacy({}, [] {}, true);
    OwnedWindow private_owner;
    HWND hwnd = nullptr;
    check_hresult(
        private_owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    privacy.window_ = private_owner.value;
    privacy.key_ = {hwnd, 1};
    privacy.tabs_synchronized_ = true;
    auto row = std::make_shared<PrivateWindow::TabRow>();
    row->id = "private-icon";
    privacy.tabs_.push_back(row);
    const SidebarFaviconDisplay private_payload{
        "private-icon",         0,       0, L"", fixtures.png192.data(),
        fixtures.png192.size(), nullptr, 0};
    auto saved_private = private_payload;
    saved_private.saved = fixtures.png.data();
    saved_private.saved_size = fixtures.png.size();
    Check(
        !privacy.SetFavicons({hwnd, 2}, std::span(&private_payload, 1)) &&
            !privacy.SetFavicons(privacy.key_, std::span(&saved_private, 1)) &&
            privacy.SetFavicons(privacy.key_, std::span(&private_payload, 1)),
        "Private favicon admission accepted a stale key or saved regular "
        "bytes");
    const auto private_entry =
        privacy.icons_.state_->entries.at({"private-icon", 0, 0});
    PumpUntil([&] { return private_entry->bitmap != nullptr; });
    Check(
        private_entry->live == fixtures.png192 && private_entry->saved.empty(),
        "Private high-resolution cache lost its live-only data scope");
    privacy.icons_.Clear();
    Check(!SidebarIcons::Current(privacy.icons_.state_, {"private-icon", 0, 0},
                                 private_entry),
          "Cleared private cache retained decoding authority");
    privacy.window_ = nullptr;
    private_owner.Close();
  }

  static void LiveFaviconEvents(OwnedWindow& owner,
                                const Grid& application_host,
                                const Fixtures& fixtures) {
    using Microsoft::UI::Xaml::Media::Imaging::BitmapImage;
    SidebarIcons icons;
    const SidebarFaviconDisplay payload{
        "live-event",        0,       1, L"", fixtures.png.data(),
        fixtures.png.size(), nullptr, 0};
    Check(icons.Replace(std::span(&payload, 1), [](auto&&) { return true; }),
          "Live favicon fixture payload was refused");
    const auto entry = icons.state_->entries.at({"live-event", 0, 1});
    PumpUntil([&] { return entry->bitmap != nullptr; });
    const auto icon = icons.Make("live-event", 0, 1, L"", 16).as<Grid>();
    const auto image = icon.Children().GetAt(1).as<Image>();
    const auto fallback = icon.Children().GetAt(0).as<FontIcon>();
    struct Events {
      std::array<unsigned, 4> count{};
      std::exception_ptr failure;
    };
    const auto events = std::make_shared<Events>();
    std::array<Image::ImageOpened_revoker, 2> opened;
    std::array<Image::ImageFailed_revoker, 2> failed;
    const auto watch = [&](const Image& target, unsigned index) {
      const auto observe = [events, weak = make_weak(target), index](
                               unsigned kind, const auto& sender) {
        try {
          const auto current = weak.get();
          Check(current && sender.template try_as<Image>() == current,
                "Live favicon event has a different or retired sender");
          auto& count = events->count[index * 2 + kind];
          Check(count < 8, "Live favicon event budget exceeded");
          ++count;
        } catch (...) {
          if (!events->failure)
            events->failure = std::current_exception();
        }
      };
      opened[index] = target.ImageOpened(
          auto_revoke,
          [observe](const auto& sender, auto&&) { observe(0, sender); });
      failed[index] = target.ImageFailed(
          auto_revoke,
          [observe](const auto& sender, auto&&) { observe(1, sender); });
    };
    const auto await = [&](unsigned index, unsigned kind, unsigned previous) {
      PumpUntil(
          [&] {
            if (events->failure)
              std::rethrow_exception(events->failure);
            return events->count[index * 2 + kind] > previous;
          },
          "A live favicon did not deliver its native image event");
    };
    // A cached BitmapImage need not raise another ImageOpened when
    // attached. Decode the same fixture after mounting and subscribing.
    const auto open = [&](const Image& target, unsigned index) {
      using namespace Windows::Storage::Streams;
      InMemoryRandomAccessStream stream;
      DataWriter writer(stream);
      writer.WriteBytes(fixtures.png);
      const auto write = writer.StoreAsync();
      PumpUntil([&] {
        return write.Status() != Windows::Foundation::AsyncStatus::Started;
      });
      Check(write.GetResults() == fixtures.png.size(),
            "Incomplete favicon fixture");
      writer.DetachStream();
      stream.Seek(0);
      const auto previous = events->count[index * 2];
      BitmapImage source;
      target.Source(source);
      const auto decode = source.SetSourceAsync(stream);
      await(index, 0, previous);
      PumpUntil([&] {
        return decode.Status() != Windows::Foundation::AsyncStatus::Started;
      });
      decode.GetResults();
      Check(target.Source() == source && source.PixelWidth() == 16,
            "A live favicon event changed the requested source");
    };
    const auto fail = [&](const Image& target, const ImageSource& source) {
      const auto previous = events->count[1];
      target.Source(source);
      await(0, 1, previous);
      Check(target.Source() == source,
            "A failed favicon event changed the requested source");
    };
    Grid host, retired_host;
    host.Children().Append(icon);
    host.Children().Append(retired_host);
    const auto restore = [&] {
      for (auto& subscription : opened)
        subscription.revoke();
      for (auto& subscription : failed)
        subscription.revoke();
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !host.IsLoaded() &&
                   !icon.IsLoaded() && !image.IsLoaded();
          },
          "Live favicon event fixture did not unload");
    };
    Check(image.Source() == entry->bitmap, "Live favicon lost cached pixels");
    image.Source(nullptr);
    watch(image, 0);
    try {
      owner.value.Content(host);
      PumpUntil([&] {
        return host.IsLoaded() && image.IsLoaded() && image.XamlRoot() &&
               image.XamlRoot() == host.XamlRoot();
      });
      open(image, 0);
      fallback.Visibility(Visibility::Visible);
      open(image, 0);
      Check(SidebarIcons::FallbackForImage(icon, image) == fallback &&
                fallback.Visibility() == Visibility::Collapsed,
            "A live ImageOpened did not collapse its exact current globe");
      std::array<wchar_t, 32768> executable{};
      const auto length = GetModuleFileNameW(
          nullptr, executable.data(), static_cast<DWORD>(executable.size()));
      const auto missing = L"aven-sidebar-live-event-missing-" +
                           std::to_wstring(GetCurrentProcessId()) + L".png";
      Check(length && length < executable.size(),
            "Could not resolve the owned favicon fixture path");
      const auto unavailable = [&](const std::wstring& name) {
        Check(
            !std::filesystem::exists(
                std::filesystem::path(executable.data()).parent_path() / name),
            "Expected a missing favicon resource");
        return BitmapImage{Windows::Foundation::Uri(L"ms-appx:///" + name)};
      };
      fallback.Visibility(Visibility::Collapsed);
      fail(image, unavailable(missing));
      Check(SidebarIcons::FallbackForImage(icon, image) == fallback &&
                fallback.Visibility() == Visibility::Visible,
            "A live ImageFailed did not restore its exact current globe");
      host.Children().RemoveAt(0);
      PumpUntil([&] { return !icon.IsLoaded() && !image.IsLoaded(); });
      icons.Make("live-event", 0, 1, L"", 16, nullptr, icon);
      const auto replacement = icon.Children().GetAt(1).as<Image>();
      const auto globe = icon.Children().GetAt(0).as<FontIcon>();
      Check(replacement.Source() == entry->bitmap,
            "Replacement favicon lost cached pixels");
      replacement.Source(nullptr);
      watch(replacement, 1);
      retired_host.Children().Append(image);
      host.Children().Append(icon);
      PumpUntil([&] {
        return image.IsLoaded() && replacement.IsLoaded() &&
               replacement.XamlRoot() == host.XamlRoot() &&
               image.XamlRoot() == host.XamlRoot();
      });
      open(replacement, 1);
      globe.Visibility(Visibility::Visible);
      open(image, 0);
      Check(replacement != image && globe != fallback &&
                SidebarIcons::FallbackForImage(icon, replacement) == globe &&
                !SidebarIcons::FallbackForImage(icon, image) &&
                retired_host.Children().GetAt(0) == image &&
                globe.Visibility() == Visibility::Visible,
            "A retired ImageOpened altered the replacement decoration");
      globe.Visibility(Visibility::Collapsed);
      // Reusing an already failed source need not raise ImageFailed again.
      fail(image, unavailable(L"retired-" + missing));
      Check(SidebarIcons::FallbackForImage(icon, replacement) == globe &&
                globe.Visibility() == Visibility::Collapsed,
            "A retired ImageFailed altered the replacement decoration");
      restore();
    } catch (...) {
      try {
        restore();
      } catch (...) {
        std::fputs("sidebar_component=live_favicon_restore_failed\n", stderr);
      }
      throw;
    }
    std::puts("sidebar_component=live_favicon_events_complete");
  }

  static void TabBodyBrushes() {
    Check(SpaceHue(1.0 / 12, 1, 1) == Windows::UI::Color{255, 255, 128, 0} &&
              SpaceHue(0.61, 0, 0.88) == Windows::UI::Color{255, 224, 224, 224},
          "Space HSB conversion lost orange or zero-saturation gray");
    SidebarStyle style;
    const auto accent = style.accent(), fill = style.drop_fill(),
               border = style.drop_border(), dash = style.drop_dash();
    const auto retained_accent = [&] {
      return style.accent() == accent && style.drop_fill() == fill &&
             style.drop_border() == border && style.drop_dash() == dash;
    };
    style.Apply({255, 40, 70, 100}, false,
                Windows::UI::Color{255, 200, 120, 40});
    Check(retained_accent() &&
              accent.Color() == Windows::UI::Color{255, 200, 120, 40} &&
              fill.Color() == Windows::UI::Color{23, 200, 120, 40} &&
              border.Color() == Windows::UI::Color{204, 200, 120, 40} &&
              dash.Color() == Windows::UI::Color{166, 200, 120, 40},
          "Space accent replaced cue brushes or retained old colors");
    style.Apply({255, 40, 70, 100}, true,
                Windows::UI::Color{255, 200, 120, 40});
    Check(retained_accent() &&
              accent.Color() == Windows::UI::Color{255, 40, 70, 100} &&
              fill.Color() == Windows::UI::Color{0, 40, 70, 100} &&
              border.Color() == Windows::UI::Color{255, 40, 70, 100} &&
              dash.Color() == Windows::UI::Color{255, 40, 70, 100},
          "High contrast retained the Space accent or replaced cue brushes");
    const auto fallback =
        Windows::UI::ViewManagement::UISettings().GetColorValue(
            Windows::UI::ViewManagement::UIColorType::Accent);
    style.Apply({255, 40, 70, 100}, false);
    Check(retained_accent() && accent.Color() == fallback &&
              fill.Color() ==
                  Windows::UI::Color{23, fallback.R, fallback.G, fallback.B} &&
              border.Color() ==
                  Windows::UI::Color{204, fallback.R, fallback.G, fallback.B} &&
              dash.Color() ==
                  Windows::UI::Color{166, fallback.R, fallback.G, fallback.B},
          "Legacy accent fallback replaced cue brushes or kept Space colors");
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    SidebarSpaces::Row row{};
    row.kind = SidebarRowKind::kPin;
    row.id = "pin";
    row.title = L"Pin";
    SidebarSpaces::RowControls control;
    sidebar.TabRow(row, control, false);
    const auto hover = control.body_hover_brush;
    const auto pressed = control.body_pressed_brush;
    const auto resources = control.button.Resources();
    const auto resource_count = resources.Size();
    const auto same_color = [](const SolidColorBrush& a,
                               const SolidColorBrush& b) {
      const auto x = a.Color(), y = b.Color();
      return x.A == y.A && x.R == y.R && x.G == y.G && x.B == y.B;
    };
    const auto retained = [&] {
      return resources.Size() == resource_count &&
             resources.Lookup(box_value(L"ButtonBackgroundPointerOver")) ==
                 hover &&
             resources.Lookup(box_value(L"ButtonBackgroundPressed")) ==
                 pressed &&
             control.body_hover_brush == hover &&
             control.body_pressed_brush == pressed;
    };
    Check(hover && pressed && hover != pressed && retained(),
          "A row has no independent stable hover resources");
    sidebar.RefreshTabVisual(row, control, false);
    Check(retained() && same_color(hover, style.clear()) &&
              same_color(pressed, style.clear()),
          "A home pin replaced its resources or added body hover");
    row.away = true;
    sidebar.RefreshTabVisual(row, control, false);
    Check(retained() && same_color(hover, style.hover()) &&
              same_color(pressed, style.pressed()),
          "An unselected away pin lost body hover or replaced resources");
    row.selected = true;
    sidebar.RefreshTabVisual(row, control, false);
    Check(retained() && same_color(hover, style.clear()) &&
              same_color(pressed, style.clear()),
          "A selected away pin lets body hover change its selection fill");
    row.selected = false;
    row.away = false;
    sidebar.RefreshTabVisual(row, control, false);
    Check(retained() && same_color(hover, style.clear()) &&
              same_color(pressed, style.clear()),
          "Returning home retained the away body brushes");
    row.away = true;
    sidebar.RefreshTabVisual(row, control, false);
    sidebar.last_ = {row};
    sidebar.controls_ = {control};
    const auto content = control.button.Content();
    style.Apply({255, 180, 130, 80}, true);
    sidebar.ApplyTheme({255, 235, 235, 235});
    Check(retained() && same_color(hover, style.hover()) &&
              same_color(pressed, style.pressed()) &&
              control.button.Content() == content &&
              sidebar.controls_[0].button == control.button,
          "Theme refresh retained stale row colors or rebuilt live content");

    SidebarRowDisplay tiles[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kEssential, "tile-a", L"Tile", L"A", false, false,
         false, "profile-a"},
    };
    const PinnedSidebarTarget tile_targets[] = {{"space-a", 1}, {"tile-a", 2}};
    sidebar.Update(tiles, tile_targets, [](auto, uint64_t) {});
    const auto tile = sidebar.controls_[1].button;
    const auto tile_root = sidebar.controls_[1].root;
    const auto tile_hover = sidebar.controls_[1].essential_hover;
    const auto tile_pressed = sidebar.controls_[1].essential_pressed;
    const auto tile_color = [](const LinearGradientBrush& brush,
                               const SolidColorBrush& expected) {
      return std::ranges::all_of(brush.GradientStops(), [&](const auto& stop) {
        return stop.Color() == expected.Color();
      });
    };
    const auto selected_steady = [&] {
      const auto fill = tile.Background().as<LinearGradientBrush>();
      for (uint32_t i = 0; i < 4; ++i)
        if (fill.GradientStops().GetAt(i).Color() !=
                tile_hover.GradientStops().GetAt(i).Color() ||
            fill.GradientStops().GetAt(i).Color() !=
                tile_pressed.GradientStops().GetAt(i).Color())
          return false;
      return tile.BorderThickness().Left == 2 &&
             Automation::AutomationProperties::GetItemStatus(tile) ==
                 L"Selected";
    };
    const auto tile_resources = tile.Resources();
    const auto tile_resource_count = tile_resources.Size();
    const auto tile_retained = [&] {
      return sidebar.controls_[1].button == tile &&
             sidebar.controls_[1].root == tile_root &&
             tile_resources.Size() == tile_resource_count &&
             tile_resources.Lookup(box_value(L"ButtonBackgroundPointerOver")) ==
                 tile_hover &&
             tile_resources.Lookup(box_value(L"ButtonBackgroundPressed")) ==
                 tile_pressed &&
             sidebar.controls_[1].essential_hover == tile_hover &&
             sidebar.controls_[1].essential_pressed == tile_pressed;
    };
    Check(tile_hover && tile_pressed && tile_hover != tile_pressed &&
              tile_retained() &&
              tile_color(tile_hover, style.essential_hover()) &&
              tile_color(tile_pressed, style.essential_pressed()) &&
              tile_color(tile.Background().as<LinearGradientBrush>(),
                         style.row_hover()),
          "Unselected Essential lost its independent hover/pressed palette");
    tiles[1].selected = true;
    sidebar.Update(tiles, tile_targets, [](auto, uint64_t) {});
    Check(tile_retained() && selected_steady(),
          "Selected Essential hover changes selection or replaces its tile");
    const auto tile_icon = tile.Content();
    const auto tile_tab_stop = tile.IsTabStop();
    const auto tile_accessibility =
        Automation::AutomationProperties::GetAccessibilityView(tile);
    style.Apply({255, 20, 50, 90}, false);
    sidebar.ApplyTheme({255, 235, 235, 235});
    Check(tile_retained() && tile.Content() == tile_icon && selected_steady() &&
              tile.IsTabStop() == tile_tab_stop &&
              Automation::AutomationProperties::GetAccessibilityView(tile) ==
                  tile_accessibility,
          "Essential theme refresh replaced content/AX or kept stale colors");
    tiles[1].selected = false;
    sidebar.Update(tiles, tile_targets, [](auto, uint64_t) {});
    style.Apply({255, 140, 100, 60}, true);
    sidebar.ApplyTheme({255, 235, 235, 235});
    Check(tile_retained() && tile_color(tile_hover, style.essential_hover()) &&
              tile_color(tile_pressed, style.essential_pressed()) &&
              tile_color(tile.Background().as<LinearGradientBrush>(),
                         style.row_hover()),
          "Essential high-contrast refresh retained an old state/palette");
    Check(sidebar.SetFavicons({}) && tile_retained(),
          "Essential favicon refresh replaced its control/resources");
    sidebar.SnapshotSpace();
    const auto copy = sidebar.outgoing_space_.Child()
                          .as<StackPanel>()
                          .Children()
                          .GetAt(0)
                          .as<Grid>()
                          .Children()
                          .GetAt(0)
                          .as<Button>();
    const auto copy_hover =
        copy.Resources()
            .Lookup(box_value(L"ButtonBackgroundPointerOver"))
            .as<LinearGradientBrush>();
    Check(copy != tile && copy_hover != tile_hover &&
              tile_color(copy_hover, style.essential_hover()),
          "Essential snapshot shares live resource objects or stale colors");
    Inert(copy);
    sidebar.StopSpaceMotion();
  }

  static void PinnedReturnInput() {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    Check(sidebar.PinnedReturnInputAvailable() &&
              sidebar.FolderInputAvailable(true),
          "An idle sidebar refuses Return input");
    sidebar.inline_rename_.emplace();
    Check(!sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "Inline rename admits Return input");
    sidebar.inline_rename_->finishing = true;
    Check(!sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "Finishing inline rename admits Return input");
    sidebar.inline_rename_.reset();
    sidebar.drag_ = SidebarSpaces::Drag{"tab", 1, {}, {}, 1, 1};
    Check(!sidebar.DragActive() && !sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "A pending drag admits Return input");
    sidebar.drag_->started = true;
    Check(!sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "A lifted drag admits Return input");
    sidebar.drag_->canceled = true;
    Check(!sidebar.DragActive() && !sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "A canceled gesture admits Return before teardown");
    sidebar.drag_->canceled = false;
    sidebar.drag_->finishing = true;
    Check(!sidebar.DragActive() && !sidebar.PinnedReturnInputAvailable() &&
              !sidebar.FolderInputAvailable(true),
          "A finishing drag admits Return before reconciliation");
    sidebar.drag_.reset();
    Check(sidebar.PinnedReturnInputAvailable() &&
              sidebar.FolderInputAvailable(true),
          "Gesture teardown did not restore Return input");
  }

  static void ClearControl() {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    bool normal_ui = true;
    sidebar.BindClearAvailability([&] { return normal_ui; });
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
        {SidebarRowKind::kRegular, "tab-a", L"Document", L"", true, false,
         false}};
    const auto clear_key = PinnedSidebarClearID("space-a");
    const PinnedSidebarTarget available[] = {
        {"space-a", 1}, {"tab-a", 2}, {clear_key.c_str(), 71}};
    unsigned actions = 0;
    uint64_t sent = 0;
    auto dispatch = [&](PinnedSidebarAction action, uint64_t ticket) {
      Check(action == PinnedSidebarAction::kClear,
            "Clear dispatched a tab placement/selection action");
      ++actions;
      sent = ticket;
    };
    sidebar.Update(rows, {}, dispatch);
    const auto button = sidebar.clear_;
    Check(!button.IsEnabled() && button.IsTabStop() &&
              Automation::AutomationProperties::GetName(button) ==
                  L"Clear Tabs in Home",
          "Missing producer capability enabled Clear or lost its native name");
    sidebar.InvokeClear();
    Check(actions == 0, "A legacy producer dispatched Clear");
    sidebar.Update(rows, available, dispatch);
    Check(sidebar.clear_ == button && button.IsEnabled() &&
              sidebar.clear_line_scale_.ScaleX() == 1 &&
              button.Opacity() == 0 && !button.IsHitTestVisible(),
          "Clear replaced its keyboard control or remained clickable when "
          "hidden");
    Check(!sidebar.Root().XamlRoot() && !button.IsLoaded(),
          "The Clear construction fixture unexpectedly became mounted");
    sidebar.SetControlsHovered(true);
    Check(button.Opacity() == 1 && !button.OpacityTransition() &&
              !sidebar.clear_motion_,
          "An unmounted Clear hover started native presentation animation");
    sidebar.RefreshClear(false);
    Check(button.DesiredSize().Width > 0 && std::isnan(button.Width()) &&
              button.MinHeight() == 20 && std::isnan(button.Height()) &&
              button.Opacity() == 1 && button.IsHitTestVisible(),
          "Sidebar hover did not reveal the existing Clear control");
    const auto width = button.DesiredSize().Width;
    button.Content().as<Grid>().Children().GetAt(1).as<TextBlock>().FontSize(
        20);
    sidebar.RefreshClear(false);
    Check(button.DesiredSize().Width > width && std::isnan(button.Height()),
          "Larger native Clear text lost intrinsic sizing");
    sidebar.SetControlsHovered(false);
    sidebar.RefreshClear(false);
    Check(button.Opacity() == 0 && !button.IsHitTestVisible(),
          "Leaving the full sidebar left a hidden Clear pointer hotspot");
    sidebar.SetControlsHovered(true);
    sidebar.RefreshClear(false);
    sidebar.InvokeClear();
    Check(actions == 1 && sent == 71, "Clear lost its current-Space ticket");
    const auto row_targets = sidebar.pinned_targets_;
    const PinnedSidebarTarget refreshed[] = {
        {"space-a", 1}, {"tab-a", 2}, {clear_key.c_str(), 73}};
    sidebar.Update(rows, refreshed, dispatch);
    Check(
        sidebar.clear_ == button && sidebar.pinned_targets_ == row_targets &&
            sidebar.ClearTicket() == 73,
        "Clear-only refresh replaced a control or changed drag row authority");
    sidebar.InvokeClear();
    Check(actions == 2 && sent == 73, "Clear used a retired capability ticket");
    sidebar.BindClearAvailability({});
    sidebar.InvokeClear();
    Check(!button.IsEnabled() && actions == 2,
          "Missing pure UI admission left Clear enabled or dispatched");
    sidebar.BindClearAvailability([&] { return normal_ui; });
    normal_ui = false;
    sidebar.RefreshClearAvailability();
    Check(!button.IsEnabled(), "Pure popup/input refusal left Clear enabled");
    sidebar.InvokeClear();
    Check(actions == 2, "Pure popup/input refusal dispatched Clear");
    normal_ui = true;
    sidebar.RefreshClearAvailability();
    Check(button.IsEnabled() && sidebar.clear_ == button &&
              sidebar.ClearTicket() == 73,
          "Pure UI readmission lost Clear control or native ticket");
    sidebar.inline_rename_.emplace();
    sidebar.RefreshClear(false);
    Check(!button.IsEnabled(), "Inline rename presented enabled Clear");
    sidebar.InvokeClear();
    sidebar.inline_rename_.reset();
    sidebar.drag_ = SidebarSpaces::Drag{"tab-a", 2, {}, {}, 1, 1};
    sidebar.RefreshClear(false);
    Check(!button.IsEnabled(), "Pending drag presented enabled Clear");
    sidebar.InvokeClear();
    sidebar.drag_.reset();
    sidebar.RefreshClear(false);
    Check(button.IsEnabled(), "Gesture teardown failed to restore Clear");
    Check(actions == 2, "Rename or a pending gesture dispatched Clear");
    const auto other_key = PinnedSidebarClearID("space-b");
    const PinnedSidebarTarget stale[] = {
        {"space-a", 1}, {"tab-a", 2}, {other_key.c_str(), 72}};
    sidebar.Update(rows, stale, dispatch);
    sidebar.InvokeClear();
    Check(!button.IsEnabled() && actions == 2,
          "A foreign-Space capability enabled or dispatched Clear");
    const SidebarRowDisplay fallback[] = {rows[2]};
    const auto empty_key = PinnedSidebarClearID("");
    const PinnedSidebarTarget orphan[] = {{empty_key.c_str(), 74}};
    sidebar.Update(fallback, orphan, dispatch);
    sidebar.InvokeClear();
    Check(!button.IsEnabled() && actions == 2,
          "Fallback rows without a selected Space admitted Clear");
    sidebar.Update({}, {}, {});
    sidebar.InvokeClear();
    Check(!button.IsEnabled() && actions == 2,
          "Retired sidebar retained its Clear command");
  }

  // WinUI can round a scalar to float when storing a visual property.
  static bool SameVisualValue(double actual, double expected) {
    return std::abs(actual - expected) < 1e-6;
  }

  static void ClearSnapshot(OwnedWindow& owner, const Grid& application_host) {
    SidebarStyle style;
    unsigned actions = 0;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    sidebar.BindClearAvailability([] { return true; });
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
    };
    const auto key = PinnedSidebarClearID("space-a");
    const PinnedSidebarTarget targets[] = {{"space-a", 1}, {key.c_str(), 71}};
    sidebar.Update(rows, targets, [&](auto, auto) { ++actions; });
    Grid mounted;
    const auto root = sidebar.Root();
    root.Width(240);
    root.Height(600);
    mounted.Children().Append(root);
    owner.value.Content(mounted);
    PumpUntil([&] { return root.IsLoaded() && root.ActualWidth() > 0; },
              "Clear sidebar did not mount");
    root.UpdateLayout();
    PumpUntil([&] { return sidebar.controls_[1].root.ActualHeight() > 0; },
              "Clear divider did not acquire mounted geometry");
    sidebar.SetControlsHovered(true);
    sidebar.RefreshClear(false);
    const auto source = sidebar.controls_[1].root;
    const auto copy = sidebar.SnapshotClearDivider(sidebar.controls_[1]);
    const auto line = copy.Children().GetAt(0).as<Border>();
    const auto clear = copy.Children().GetAt(1).as<Button>();
    Check(copy != source && copy.MinHeight() == 20 &&
              copy.Margin() == source.Margin() && source.ActualHeight() > 0 &&
              copy.Height() == source.ActualHeight() && line.Height() == 0.5 &&
              line.RenderTransform().as<ScaleTransform>().ScaleX() ==
                  sidebar.clear_line_scale_.ScaleX() &&
              clear != sidebar.clear_ &&
              clear.Opacity() == sidebar.clear_.Opacity() &&
              clear.IsEnabled() == sidebar.clear_.IsEnabled() &&
              !clear.ContextFlyout() && actions == 0,
          "Outgoing divider lost current geometry/Clear presentation or gained "
          "an action");
    Inert(copy);
    sidebar.SetControlsHovered(false);
    sidebar.RefreshClear(false);
    const auto hidden = sidebar.SnapshotClearDivider(sidebar.controls_[1]);
    Check(
        hidden.Children().GetAt(1).as<Button>().Opacity() == 0 && actions == 0,
        "Hidden Clear became visible/actionable in outgoing snapshot");
    Inert(hidden);
    owner.value.Content(application_host);
    PumpUntil([&] { return !root.IsLoaded(); },
              "Clear divider did not detach from its test host");
  }

  static void PrivateSplitControls() {
    Check(!GetCapture(), "Private Split component requires idle owned input");
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return false; },
        [](bool) {}, {}, false, nullptr);
    sidebar.SetPrivateMode();
    SplitActions actions;
    actions.query = [](const auto&, uint64_t, auto, const auto&) {
      return true;
    };
    actions.prepare = [](const auto&, uint64_t, auto, const auto&) {
      return uint64_t{17};
    };
    actions.commit = [](uint64_t) { return true; };
    actions.can_commit = [] { return true; };
    sidebar.BindPinnedSplit(actions);
    const SplitPaneDisplay panes[] = {{"private-a", L"First", true},
                                      {"private-b", L"Second", false}};
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kNewTab, "", L"New Tab", L"", false, false, false},
        {SidebarRowKind::kSplit, "private-a", L"Split View", L"", false, false,
         false, "private-generation:1", "split-private", panes, 2},
        {SidebarRowKind::kRegular, "private-c", L"Third", L"", false, false,
         false, "private-generation:1", nullptr, nullptr, 0, true}};
    const PinnedSidebarTarget targets[] = {
        {"private-a", 11}, {"private-b", 12}, {"private-c", 13}};
    sidebar.Update(rows, targets, [](auto, auto) {});
    Check(sidebar.active() && sidebar.pinned() && sidebar.private_mode_ &&
              sidebar.heading_row_.Visibility() == Visibility::Collapsed &&
              sidebar.essentials_.Visibility() == Visibility::Collapsed &&
              sidebar.Footer().Visibility() == Visibility::Collapsed,
          "Private sidebar exposed a regular Space, Essentials or footer");
    Check(sidebar.controls_[1].pane_buttons.size() == 2 &&
              sidebar.controls_[1].pane_buttons[0].IsEnabled() &&
              sidebar.controls_[1].pane_buttons[1].IsEnabled(),
          "Private Split did not use the shared segmented row controls");
    const auto menu =
        sidebar.controls_[2].button.ContextFlyout().as<MenuFlyout>();
    bool close = false;
    for (const auto& item : menu.Items()) {
      if (const auto entry = item.try_as<MenuFlyoutItem>()) {
        const auto text = entry.Text();
        close |= text == L"Close Tab";
        Check(text != L"Pin Tab" && text != L"Add to Essentials" &&
                  text != L"Move to Pins",
              "Private tab menu exposed persistent placement");
      }
    }
    Check(close, "Private shared tab menu lost its close action");
    auto& split = sidebar.controls_[1];
    Check(split.root.Height() == 37 && split.root.Padding().Top == 4 &&
              split.root.ColumnSpacing() == 4 &&
              split.pane_tiles[0].Height() == 29 &&
              split.pane_tiles[0].CornerRadius().TopLeft == 7 &&
              split.pane_buttons[0].Padding().Left == 6 &&
              split.pane_visuals[0]
                      .label.ColumnDefinitions()
                      .GetAt(0)
                      .Width()
                      .Value == 20,
          "Split strip lost full-height faces or split-specific icon spacing");
    const auto first = split.pane_buttons[0];
    const auto label = split.pane_visuals[0].label;
    const auto icon = label.Children().GetAt(0);
    sidebar.RefreshSplitHover(split.root, true);
    Check(split.pane_closes[0].Width() == 21 &&
              split.pane_closes[0].Height() == 21 &&
              split.pane_closes[0].Opacity() == 1 &&
              split.pane_closes[1].Opacity() == 1 &&
              split.pane_closes[0].IsHitTestVisible() &&
              split.pane_closes[1].IsHitTestVisible(),
          "Active strip hover did not reveal every pane close together");
    sidebar.RefreshSplitHover(split.root, false);
    Check(!split.pane_closes[0].IsHitTestVisible() &&
              !split.pane_closes[1].IsHitTestVisible(),
          "Hidden pane close controls retained pointer admission");
    sidebar.last_[1].panes[0].selected = false;
    sidebar.RefreshSplitHover(split.root, true);
    Check(split.pane_separators[0].Height() == 15 &&
              split.pane_separators[0].Visibility() == Visibility::Visible &&
              split.pane_closes[0].Visibility() == Visibility::Collapsed &&
              split.split_close.Width() == 24 &&
              split.split_close.Height() == 24 &&
              split.split_close.IsHitTestVisible(),
          "Inactive strip retained per-pane closes or lost the single group "
          "close");
    sidebar.Update(rows, targets, [](auto, auto) {});
    Check(sidebar.controls_[1].pane_visuals[0].label == label &&
              sidebar.controls_[1].pane_visuals[0].label.Children().GetAt(0) ==
                  icon,
          "Equivalent Split publication recreated cached label/icon controls");
    Check(sidebar.controls_[1].pane_buttons[0] == first,
          "Equivalent private publication recreated a pane control");
    std::puts("sidebar_component=private_split_shared_rows_and_scope_checked");
  }

  static void FrequentSitesControls(OwnedWindow& owner,
                                    const Grid& application_host) {
    using Windows::System::VirtualKey;
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    struct State {
      uint64_t ticket = 1;
      bool unavailable = false;
      bool empty = false;
      bool stale = false;
      bool only_tiles = false;
      bool preview = false;
      bool accept = false;
      std::vector<size_t> submitted;
    } state;
    UiCallbacks callbacks{};
    callbacks.action = [](void*, Action, size_t) {};
    SidebarStyle style;
    CommandBar bar(callbacks, style, [](bool, bool) {}, nullptr);
    style.Apply({255, 32, 32, 32}, false);
    bar.ApplyTheme({255, 243, 243, 243});
    CommandPresentationCallbacks presentation{};
    presentation.context = &state;
    presentation.query = [](void* context, const wchar_t* query, int, bool,
                            void* sink, CommandPresentationResults results) {
      const auto& source = *static_cast<State*>(context);
      if (source.stale)
        return;
      const auto ticket = source.ticket;
      const auto make = [ticket](const char* id, const wchar_t* title,
                                 CommandPresentationKind kind) {
        return CommandPresentationRow{
            id,         kind,
            title,      L"https://fixture.test/path",
            L"History", kind == CommandPresentationKind::kOpenTab,
            true,       {id, 0, ticket, L"", nullptr, 0, nullptr, 0}};
      };
      const CommandPresentationRow rows[] = {
          make("first", L"Open tab", CommandPresentationKind::kOpenTab),
          make("one", L"First site", CommandPresentationKind::kFrequent),
          make("two", L"Second site", CommandPresentationKind::kFrequent)};
      const size_t count = source.empty || source.unavailable ? 0
                           : *query                           ? 1
                                                              : 3;
      const size_t skip = source.only_tiles && count ? 1 : 0;
      results(sink,
              {ticket, rows + skip, count - skip, nullptr, source.unavailable,
               source.preview ? L"https://fixture.test/edit" : nullptr,
               source.preview});
    };
    presentation.split_state = [](void*) { return CommandSplitState::kReady; };
    presentation.hover = [](void*, uint64_t, size_t) { return false; };
    presentation.submit = [](void* context, uint64_t ticket, size_t index,
                             bool explicit_row, bool provider, bool split) {
      auto& source = *static_cast<State*>(context);
      Check(ticket == source.ticket && explicit_row && !provider &&
                split == source.only_tiles,
            "Tile used the selected list row or stale ticket");
      source.submitted.push_back(index);
      return source.accept ? CommandResult::kDismiss : CommandResult::kNone;
    };
    Check(bar.BindPresentation(presentation), "Tile callbacks refused");
    owner.value.Content(bar.Root());
    PumpUntil([&] { return bar.Root().IsLoaded(); });
    bar.Resize(700, 460);
    bar.Open(L"", true);
    bar.SettleOpening();
    bar.Root().UpdateLayout();
    Check(bar.input_.Focus(FocusState::Keyboard), "Command editor lost focus");
    bar.Root().UpdateLayout();
    const auto top =
        bar.input_.TransformToVisual(bar.Root()).TransformPoint({0, 0}).Y;
    Check(bar.frequent_.Visibility() == Visibility::Visible &&
              bar.frequent_.Children().Size() == 2 &&
              bar.controls_.size() == 1 && bar.ranked_scroll_.MaxHeight() >= 43,
          "Tiles crowded out the selected list row");
    const auto first = bar.frequent_.Children().GetAt(0).as<Button>();
    Check(
        Automation::AutomationProperties::GetAcceleratorKey(first) ==
                L"Ctrl+1" &&
            std::wstring_view(Automation::AutomationProperties::GetName(first))
                    .find(L"https://fixture.test/path") !=
                std::wstring_view::npos &&
            first.Content().as<Grid>().Children().Size() == 3 &&
            first.Content()
                    .as<Grid>()
                    .Children()
                    .GetAt(1)
                    .as<TextBlock>()
                    .Text() == L"First site",
        "Missing address, shortcut, title or fallback icon");
    bar.composing_ = true;
    Check(!bar.FrequentKey(VirtualKey::Number1, false),
          "IME lost its shortcut");
    bar.composing_ = false;
    Check(!bar.FrequentKey(VirtualKey::Number3, false) &&
              bar.FrequentKey(VirtualKey::Number2, true) &&
              state.submitted.empty(),
          "Undisplayed or repeated tile activated");
    state.preview = true;
    bar.RefreshResults();
    Check(bar.Query().empty() &&
              bar.input_.Text() == L"https://fixture.test/edit" &&
              bar.frequent_.Children().Size() == 2,
          "An empty-draft preview hid the numbered shortcuts");
    Check(!bar.TryFrequentShortcut(state.ticket + 1, '2', false) &&
              bar.TryFrequentShortcut(state.ticket, '2', false) &&
              state.submitted == std::vector<size_t>{2} && bar.presented(),
          "Tile cancellation changed selection or closed the editor");
    state.preview = false;
    bar.RefreshResults();
    Check(bar.input_.Text().empty(), "Restoring an empty draft failed");
    bar.Resize(320, 190);
    Check(bar.frequent_.Visibility() == Visibility::Collapsed &&
              !bar.FrequentKey(VirtualKey::Number1, false) &&
              bar.ranked_scroll_.MaxHeight() >= 43,
          "Small window consumed a hidden number shortcut");
    bar.Resize(700, 460);
    bar.input_.Text(L"typed");
    Check(!bar.frequent_.Children().Size(), "Typing retained old tiles");
    PumpUntil([&] {
      return bar.rendered_query_ && *bar.rendered_query_ == L"typed";
    });
    bar.Root().UpdateLayout();
    Check(
        std::abs(
            top -
            bar.input_.TransformToVisual(bar.Root()).TransformPoint({0, 0}).Y) <
            1,
        "The command field moved while typing");
    ++state.ticket;
    bar.input_.Text(L"");
    PumpUntil([&] { return bar.frequent_.Children().Size() == 2; });
    ButtonAutomationPeer(first)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    Check(state.submitted.size() == 1, "Detached tile dispatched");
    state.stale = true;
    bar.RefreshResults();
    Check(!bar.frequent_.Children().Size(), "Stale profile retained tiles");
    state.stale = false;
    state.unavailable = true;
    bar.RefreshResults();
    Check(!bar.frequent_.Children().Size() && bar.history_hint_.Parent(),
          "Unavailable history lost the status");
    state.unavailable = false;
    state.empty = true;
    bar.RefreshResults();
    Check(!bar.frequent_.Children().Size() && !bar.history_hint_.Parent(),
          "Empty history displayed the failure message");
    state.empty = false;
    state.only_tiles = true;
    ++state.ticket;
    bar.RefreshResults();
    Check(bar.controls_.empty() && bar.frequent_.Children().Size() == 2,
          "Tiles-only split fixture still has a list selection");
    bar.Submit(0, false, hstring(), state.ticket, true);
    Check(state.submitted == std::vector<size_t>{2, 0},
          "Alt+click on the first tile required a list row");
    state.only_tiles = false;
    ++state.ticket;
    state.accept = true;
    bar.RefreshResults();
    ButtonAutomationPeer(bar.frequent_.Children().GetAt(0).as<Button>())
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    Check(!bar.presented() && !bar.frequent_.Children().Size() &&
              state.submitted == std::vector<size_t>{2, 0, 1},
          "Accessible activation did not close exactly once");
    owner.value.Content(application_host);
    PumpUntil([&] { return !bar.Root().IsLoaded(); });
  }

  static void MiddleClickControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) { Check(false, "Unexpected selection"); },
        [] {}, [] { return true; }, [](bool) {}, {}, false, nullptr);
    SplitPaneDisplay panes[] = {{"a", L"Current", true},
                                {"b", L"Other", false}};
    SidebarRowDisplay rows[] = {
        {SidebarRowKind::kEssential, "tile", L"Essential", L"", false, false,
         true},
        {SidebarRowKind::kSpace, "space", L"Space", L"", true, false, false},
        {SidebarRowKind::kPin, "pin", L"Saved", L"", false, false, true},
        {SidebarRowKind::kSplit, "a", L"Split", L"", true, false, false,
         "profile", "split", panes, 2},
        {SidebarRowKind::kRegular, "draft", L"Draft", L"", false, false,
         false}};
    const auto remove = PinnedSidebarPinCloseID("pin", true);
    PinnedSidebarTarget targets[] = {
        {"tile", 1}, {"space", 2}, {"pin", 3},  {remove.c_str(), 4},
        {"a", 5},    {"b", 6},     {"draft", 7}};
    std::vector<uint64_t> closes;
    auto dispatch = [&](PinnedSidebarAction action, uint64_t ticket) {
      Check(action == PinnedSidebarAction::kCloseLive,
            "Used selection or shortcut command");
      closes.push_back(ticket);
    };
    sidebar.Update(rows, targets, dispatch);
    Grid mounted;
    mounted.Children().Append(sidebar.Root());
    owner.value.Content(mounted);
    PumpUntil([&] { return sidebar.controls_[4].button.IsLoaded(); });
    auto click = [](TabMiddleClick gesture) {
      Check(gesture.Press(1), "No middle-click target");
      gesture.Release(1);
      gesture.Release(1);
    };
    auto draft = sidebar.MiddleClickFor(sidebar.controls_[4].button, "draft");
    auto pin = sidebar.MiddleClickFor(sidebar.controls_[2].button, "pin");
    const auto current = sidebar.controls_[3].pane_buttons[0];
    Check(current.Focus(FocusState::Keyboard), "Current pane lost focus");
    sidebar.batch_ids_ = {"a", "draft"};
    click(draft);
    click(sidebar.MiddleClickFor(sidebar.controls_[3].pane_buttons[1], "b"));
    click(sidebar.MiddleClickFor(sidebar.controls_[0].button, "tile"));
    Check(!pin.Press(1) && closes == std::vector<uint64_t>{7, 6, 1} &&
              sidebar.batch_ids_.size() == 2 &&
              current.FocusState() != FocusState::Unfocused,
          "Pointed close selected, duplicated or removed a saved item");
    sidebar.batch_ids_.clear();
    sidebar.inline_rename_.emplace();
    Check(!draft.Press(1), "Rename admitted a middle click");
    sidebar.inline_rename_.reset();
    sidebar.drag_ = SidebarSpaces::Drag{"draft", 1, {}, {}, 1, 1};
    Check(!draft.Press(1), "Drag admitted a middle click");
    sidebar.drag_.reset();
    Check(draft.Press(1), "Draft did not arm");
    targets[6].ticket = 8;
    sidebar.Update(rows, targets, dispatch);
    draft.Release(1);
    Check(closes.size() == 3, "Stale ticket dispatched");

    size_t index = 0;
    TabSidebar classic(style, [&](Action action, size_t target) {
      Check(action == Action::kClose, "Classic selected before closing");
      index = target;
    });
    const TabDisplay tabs[] = {{L"Current", true, 10}, {L"Draft", false, 20}};
    classic.Update(tabs, 2);
    owner.value.Content(classic.Root());
    PumpUntil([&] { return classic.Root().IsLoaded(); });
    click(classic.MiddleClickFor(classic.rows_[1]));
    Check(index == 1 && classic.SelectedIndex() == 0,
          "Classic close moved selection");

    RecentTabs recent(style, nullptr);
    std::vector<std::string> ids;
    recent.context_ = &ids;
    recent.action_ = [](void* context, RecentTabsAction action,
                        const char* id) {
      Check(action == RecentTabsAction::kCloseLive,
            "Switcher used highlighted tab");
      static_cast<std::vector<std::string>*>(context)->push_back(id);
    };
    const RecentTabDisplay choices[] = {{"a", L"Current", L"Space", true},
                                        {"b", L"Draft", L"Space", false}};
    recent.Update(choices);
    auto other = recent.MiddleClickFor("b");
    click(other);
    Check(other.Press(1), "Switcher did not arm");
    recent.Close();
    other.Release(1);
    Check(ids == std::vector<std::string>{"b"}, "Stale recent tab dispatched");
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    unsigned manager_closes = 0;
    SpacesManager manager(style);
    manager.Bind(
        hwnd, &manager_closes,
        [](void* context, const SpacesManagerRequest& request) {
          Check(request.action == SpacesManagerAction::kCloseLiveTab &&
                    std::string_view(request.row) == "b" &&
                    request.ticket == 11,
                "Manager pane targeted the group, hidden fact or batch");
          ++*static_cast<unsigned*>(context);
          return true;
        },
        nullptr);
    SpacesManagerProfile profile{"profile", L"Profile", L""};
    SpacesManagerRow facts[2]{};
    facts[0].display = rows[3];
    facts[0].ticket = 11;
    facts[1].display = {SidebarRowKind::kSidebar,
                        "b",
                        L"Other",
                        L"",
                        false,
                        false,
                        false,
                        profile.id};
    facts[1].ticket = 12;
    SpacesManagerColumn column{};
    column.id = "space";
    column.name = L"Space";
    column.symbol = L"circle.fill";
    column.tint = L"";
    column.profile_id = profile.id;
    column.profile_name = profile.name;
    column.style = {column.id, column.name, column.symbol, column.tint};
    column.ticket = 10;
    column.selected = true;
    column.rows = facts;
    column.row_count = 2;
    Check(manager.Update(std::span(&column, 1), std::span(&profile, 1), {}, {},
                         L""),
          "Manager split did not publish");
    owner.value.Content(manager.Root());
    PumpUntil([&] { return manager.Root().IsLoaded(); });
    auto& managed = *manager.entries_.at("space")->sidebar;
    auto& pane = managed.controls_.at(1).pane_buttons.at(1);
    managed.batch_ids_ = {"a", "b"};
    click(managed.MiddleClickFor(pane, "b"));
    Check(
        manager_closes == 1 && managed.batch_ids_.size() == 2 &&
            !manager.Send("space", SpacesManagerAction::kCloseLiveTab, "b", {},
                          {}, {}, SpacesManagerProtectionMethod::kNone, 99) &&
            !manager.Send("space", SpacesManagerAction::kCloseLiveTab, "b", {},
                          {}, {}, SpacesManagerProtectionMethod::kNone, 12) &&
            manager_closes == 1,
        "Manager accepted a stale or hidden pane ticket");
    managed.batch_ids_.clear();
    owner.value.Content(application_host);
    PumpUntil([&] { return !manager.Root().IsLoaded(); });
  }

  static void SplitVisualControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        {}, false, nullptr);
    unsigned pane_closes = 0, group_prepares = 0, group_commits = 0;
    uint64_t pane_ticket = 0;
    SplitActions actions;
    bool group_available = true;
    actions.query = [&](const auto&, uint64_t, auto action, const auto&) {
      return action != PinnedSplitAction::kDuplicatePane &&
             (action != PinnedSplitAction::kCloseGroup || group_available);
    };
    actions.prepare = [&](const auto& id, uint64_t ticket, auto action,
                          const auto&) {
      if (action == PinnedSplitAction::kClosePane) {
        Check(id == "pane-b" && ticket == 12, "Close Tile retargeted");
        pane_ticket = ticket;
        return uint64_t{18};
      }
      Check(id == "pane-a" && ticket == 11 &&
                action == PinnedSplitAction::kCloseGroup,
            "Group close retargeted its source or action");
      ++group_prepares;
      return uint64_t{19};
    };
    actions.commit = [&](uint64_t ticket) {
      if (ticket == 18) {
        ++pane_closes;
        return true;
      }
      Check(ticket == 19, "Group close changed its prepared ticket");
      ++group_commits;
      return true;
    };
    actions.can_commit = [] { return true; };
    sidebar.BindPinnedSplit(actions);
    SplitPaneDisplay panes[] = {{"pane-a", L"First retained document", true},
                                {"pane-b", L"Second retained document", false}};
    SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space", L"Owned Space", L"", true, false,
         false},
        {SidebarRowKind::kSplit, "pane-a", L"Split View", L"", false, false,
         false, "profile", "split", panes, 2},
        {SidebarRowKind::kRegular, "other", L"Other page", L"", false, false,
         false, "profile"}};
    const PinnedSidebarTarget targets[] = {
        {"space", 1}, {"pane-a", 11}, {"pane-b", 12}, {"other", 13}};
    auto dispatch = [](PinnedSidebarAction, uint64_t) {
      Check(false, "Split close bypassed document-bound preparation");
    };
    sidebar.Update(rows, targets, dispatch);
    Grid mounted;
    mounted.Children().Append(sidebar.Root());
    owner.value.Content(mounted);
    PumpUntil(
        [&] { return sidebar.controls_[1].pane_tiles[1].ActualHeight() > 0; },
        "Split row did not mount");
    auto& control = sidebar.controls_[1];
    Check(control.root.ActualHeight() == 37 &&
              control.pane_tiles[0].ActualHeight() == 29 &&
              control.pane_tiles[1].ActualHeight() == 29,
          "Selected and unselected Split faces did not use the full inner row");
    Check(control.root.Background().as<SolidColorBrush>().Color().A ==
                  Byte(0.16) &&
              control.pane_tiles[0]
                      .Background()
                      .as<SolidColorBrush>()
                      .Color()
                      .A == Byte(0.15) &&
              control.pane_tiles[1]
                      .Background()
                      .as<SolidColorBrush>()
                      .Color()
                      .A == Byte(0.08),
          "Active Split group or segment treatment is inconsistent");
    const auto first_label = control.pane_visuals[0].label;
    const auto first_icon = first_label.Children().GetAt(0);
    sidebar.RefreshSplitHover(control.root, true);
    Check(control.pane_closes[0].IsHitTestVisible() &&
              control.pane_closes[1].IsHitTestVisible() &&
              control.split_close.Visibility() == Visibility::Collapsed,
          "Active Split did not reveal only per-pane close actions");
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    FrameworkElementAutomationPeer::CreatePeerForElement(control.pane_closes[1])
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    Check(pane_closes == 1 && pane_ticket == 12 && group_prepares == 0,
          "Pane close did not keep its exact existing consent callback");
    panes[0].selected = false;
    rows[2].selected = true;
    auto updated = std::to_array(targets);
    updated[2].ticket = 14;
    group_available = false;
    sidebar.Update(rows, updated, dispatch);
    group_available = true;
    PumpUntil(
        [&] {
          const auto& close = sidebar.controls_[1].split_close;
          return close && close.IsEnabled() &&
                 close.Visibility() == Visibility::Visible &&
                 Automation::AutomationProperties::GetAccessibilityView(
                     close) == AccessibilityView::Content;
        },
        "Close Split View required pointer movement after ticket publication");
    auto& inactive = sidebar.controls_[1];
    sidebar.RefreshSplitHover(inactive.root, false);
    const auto log_inactive = [&](const char* phase) {
      std::printf(
          "split_visual_inactive phase=%s group_alpha=%u segment0_alpha=%u "
          "segment1_alpha=%u separator_height=%.17g separator_visibility=%u\n",
          phase,
          static_cast<unsigned>(
              inactive.root.Background().as<SolidColorBrush>().Color().A),
          static_cast<unsigned>(inactive.pane_tiles[0]
                                    .Background()
                                    .as<SolidColorBrush>()
                                    .Color()
                                    .A),
          static_cast<unsigned>(inactive.pane_tiles[1]
                                    .Background()
                                    .as<SolidColorBrush>()
                                    .Color()
                                    .A),
          inactive.pane_separators[0].ActualHeight(),
          static_cast<unsigned>(inactive.pane_separators[0].Visibility()));
    };
    log_inactive("before_layout");
    PumpUntil(
        [&] {
          return inactive.pane_separators[0].Visibility() ==
                     Visibility::Visible &&
                 inactive.pane_separators[0].ActualHeight() == 15;
        },
        "Inactive Split separator layout did not settle");
    log_inactive("after_layout");
    Check(inactive.root.Background().as<SolidColorBrush>().Color().A == 0 &&
              inactive.pane_tiles[0]
                      .Background()
                      .as<SolidColorBrush>()
                      .Color()
                      .A == 0 &&
              inactive.pane_tiles[1]
                      .Background()
                      .as<SolidColorBrush>()
                      .Color()
                      .A == 0 &&
              inactive.pane_separators[0].ActualHeight() == 15 &&
              inactive.pane_separators[0].Visibility() == Visibility::Visible,
          "Inactive Split retained segment fill or lost its short separator");
    sidebar.RefreshSplitHover(inactive.root, true);
    Check(
        inactive.root.Background().as<SolidColorBrush>().Color().A ==
                Byte(0.10) &&
            inactive.pane_closes[0].Visibility() == Visibility::Collapsed &&
            inactive.pane_closes[1].Visibility() == Visibility::Collapsed &&
            inactive.split_close.IsHitTestVisible() &&
            Automation::AutomationProperties::GetHelpText(
                inactive.split_close) == L"Close all 2 tabs in this Split View",
        "Inactive Split hover did not offer its scoped whole-group close");
    FrameworkElementAutomationPeer::CreatePeerForElement(inactive.split_close)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    Check(group_prepares == 1 && group_commits == 1 && pane_closes == 1,
          "Whole-group close dispatched pane callbacks or committed more than "
          "once");
    const auto menu = inactive.pane_buttons[0].ContextFlyout().as<MenuFlyout>();
    MenuFlyoutItem close_group{nullptr};
    for (const auto& item : menu.Items()) {
      const auto action = item.try_as<MenuFlyoutItem>();
      if (action && action.Text() == L"Close Split View")
        close_group = action;
    }
    Check(close_group != nullptr,
          "Split context menu omitted its whole-group close action");
    menu.ShowAt(inactive.pane_buttons[0]);
    PumpUntil([&] { return menu.IsOpen() && close_group.IsLoaded(); },
              "Split context close did not mount");
    Check(close_group.IsEnabled() &&
              close_group.Visibility() == Visibility::Visible &&
              Automation::AutomationProperties::GetHelpText(close_group) ==
                  L"Close all 2 tabs in this Split View",
          "Eligible Split context close was unavailable or omitted its scope");
    FrameworkElementAutomationPeer::CreatePeerForElement(close_group)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    menu.Hide();
    PumpUntil([&] { return !menu.IsOpen() && group_commits == 2; },
              "Split context close did not commit after its menu closed");
    Check(group_prepares == 2 && pane_closes == 1,
          "Split context close bypassed preparation or closed one pane");
    group_available = false;
    menu.ShowAt(inactive.pane_buttons[0]);
    PumpUntil([&] { return menu.IsOpen(); },
              "Split context menu did not reopen");
    Check(!close_group.IsEnabled() &&
              close_group.Visibility() == Visibility::Collapsed,
          "Refused Split context close remained available");
    menu.Hide();
    PumpUntil([&] { return !menu.IsOpen(); },
              "Refused Split context menu did not close");
    Check(group_prepares == 2 && group_commits == 2 && pane_closes == 1,
          "Refused Split context close prepared or committed an action");
    sidebar.Update(rows, targets, dispatch);
    Check(sidebar.controls_[1].pane_visuals[0].label == first_label &&
              sidebar.controls_[1].pane_visuals[0].label.Children().GetAt(0) ==
                  first_icon,
          "Split refresh recreated the cached label/icon");
    // Keep an explicit group command distinct from an inactive Split's ×.
    group_available = true;
    unsigned selected_closes = 0;
    sidebar.BindBatch([&](const SpacesManagerRequest& request) {
      if (request.action == SpacesManagerAction::kCheckSelection)
        return true;
      Check(request.action == SpacesManagerAction::kCloseSelection &&
                request.ticket == 57 && request.request &&
                std::wstring_view(request.text, request.text_count) ==
                    L"pane-b,other",
            "Selected Split × changed the selection");
      ++selected_closes;
      return true;
    });
    sidebar.BindSelection(
        nullptr, [](void*, const char*, const char*, const char* clicked,
                    const char*, const char* selected, int32_t modifiers,
                    void* sink, void (*visit)(void*, const char*)) {
          if (modifiers == 1 && std::string_view(clicked) == "pane-b")
            visit(sink, "pane-b,other");
          else
            visit(sink, selected);
          return true;
        });
    SpacesManagerRow entries[2]{};
    entries[0].display = rows[1];
    entries[1].display = rows[2];
    SpacesManagerColumn column{};
    column.id = "space";
    column.profile_id = "profile";
    column.ticket = 57;
    column.selected = true;
    column.capabilities =
        SpacesManagerCapability(SpacesManagerAction::kMoveSelection);
    column.rows = entries;
    column.row_count = 2;
    sidebar.UpdateBatch({&column, 1}, {});
    sidebar.ResolveBatch("pane-b", 1);
    const auto& selected_split = sidebar.controls_[1];
    const auto selected_menu =
        selected_split.pane_buttons[1].ContextFlyout().as<MenuFlyout>();
    bool has_group = false;
    for (const auto& item : selected_menu.Items()) {
      const auto action = item.try_as<MenuFlyoutItem>();
      has_group |= action && action.Text() == L"Close Split View";
    }
    Check(has_group &&
              Automation::AutomationProperties::GetName(
                  selected_split.split_close) == L"Close 2 Selected Tabs" &&
              selected_split.pane_tiles[1]
                      .Background()
                      .as<SolidColorBrush>()
                      .Color()
                      .A == Byte(0.12),
          "Selection obscured whole-group controls or lost its visual scope");
    sidebar.InvokeSplitGroupClose(selected_split.split_close);
    PumpUntil([&] { return selected_closes == 1; },
              "The selected split × did not dispatch");
    sidebar.UpdateBatch({&column, 1},
                        {sidebar.batch_pending_, false, false, L"Cancelled"});
    Check(sidebar.InBatch("pane-b") && sidebar.InBatch("other") &&
              group_prepares == 2 && group_commits == 2 && pane_closes == 1,
          "Declining bulk close lost the selection or closed another pane");
    selected_menu.ShowAt(selected_split.pane_buttons[1]);
    MenuFlyoutItem close_selection{nullptr};
    PumpUntil(
        [&] {
          for (const auto& item : selected_menu.Items()) {
            const auto action = item.try_as<MenuFlyoutItem>();
            if (action && action.Text() == L"Close 2 Selected Tabs")
              close_selection = action;
          }
          return selected_menu.IsOpen() && close_selection &&
                 close_selection.IsLoaded();
        },
        "The selected menu omitted its bulk close command");
    FrameworkElementAutomationPeer::CreatePeerForElement(close_selection)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    selected_menu.Hide();
    PumpUntil([&] { return !selected_menu.IsOpen() && selected_closes == 2; },
              "Bulk menu close did not dispatch after dismissal");
    sidebar.UpdateBatch({&column, 1},
                        {sidebar.batch_pending_, false, true, L""});
    Check(!sidebar.InBatch("other") && !sidebar.InBatch("pane-b"),
          "Committed bulk close retained its selection");
    sidebar.BindBatch({});
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT client{};
    Check(GetClientRect(hwnd, &client), "Split HUD owner has no client");
    const UINT dpi = GetDpiForWindow(hwnd);
    const LONG top = MulDiv(70, dpi, 96);
    const LONG middle = client.right / 2;
    const PinnedSplitPaneDisplay display[] = {
        {"pane-a", {0, top, middle, client.bottom}, true},
        {"pane-b", {middle, top, client.right, client.bottom}, false}};
    SplitBoard board(style);
    board.Bind(actions);
    mounted.Children().Append(board.Root());
    Check(board.UpdateControls(mounted.XamlRoot(), hwnd, display) &&
              board.Hover("pane-a"),
          "Split HUD could not target its exact live pane");
    PumpUntil([&] { return board.strip_.ActualHeight() == 25; },
              "Split HUD did not mount its real controls");
    PumpUntil(
        [&] {
          return board.grip_.ActualWidth() == 23 &&
                 board.grip_.ActualHeight() == 21 &&
                 board.detach_.ActualWidth() == 21 &&
                 board.detach_.ActualHeight() == 21 &&
                 board.close_.ActualWidth() == 21 &&
                 board.close_.ActualHeight() == 21;
        },
        "Split HUD inner buttons did not finish layout");
    const std::array buttons{board.grip_, board.detach_, board.close_};
    const double offsets[] = {2, 27, 50};
    const wchar_t* symbols[] = {L"line.3.horizontal", L"rectangle.on.rectangle",
                                L"xmark"};
    for (size_t index = 0; index < buttons.size(); ++index) {
      const auto position =
          buttons[index].TransformToVisual(board.strip_).TransformPoint({0, 0});
      const auto icon = buttons[index].Content().try_as<FontIcon>();
      Check(position.X == offsets[index] && position.Y == 2 && icon &&
                icon.FontSize() == 10 &&
                icon.Glyph() == icons::FontGlyph(symbols[index], true),
            "Split HUD inner button bounds or bold10-DIP icon differ");
    }
    const auto& pane = board.panes_[0];
    const double left = pane.x + (pane.width - 73) / 2;
    const double upper = pane.y + 6.5;
    Check(board.popup_.VerticalOffset() + board.strip_.ActualHeight() / 2 ==
                  pane.y + 19 &&
              board.ControlsContain(left + 1, upper) &&
              board.ControlsContain(left + 72, upper + 24.5) &&
              !board.ControlsContain(left + 1, upper - 0.5) &&
              !board.ControlsContain(left + 1, upper + 25),
          "Split HUD placement and retained pointer rectangle disagree");
    board.Hide();
    owner.value.Content(application_host);
    PumpUntil([&] { return !mounted.IsLoaded(); });
    std::puts(
        "sidebar_component=split_visual_geometry_hover_actions_and_hud_"
        "checked");
  }

  static void SplitDropControls(OwnedWindow& owner,
                                const Grid& application_host) {
    Check(!GetCapture(), "Split component fixture requires idle owned input");
    SidebarStyle style;
    unsigned canceled = 0, delegated_cancel = 0;
    uint64_t canceled_serial = 0;
    SplitBoard board(style);
    // Query and release capture on a loaded XAML element.
    Grid mounted;
    mounted.Children().Append(board.strip_);
    owner.value.Content(mounted);
    PumpUntil([&] { return board.grip_.IsLoaded() && board.grip_.XamlRoot(); },
              "Split grip did not mount");
    board.BindDrop({{}, {}, [&](uint64_t serial) {
                      ++canceled;
                      canceled_serial = serial;
                    }});
    constexpr uint64_t gesture = (uint64_t{1} << 63) | 7;
    Check(!board.GestureActive() && !board.Dragging() &&
              !board.OwnsDropCapture(gesture, nullptr, true),
          "Zero capture manufactured Split release provenance");
    board.grip_drag_ = SplitBoard::GripDrag{gesture, 7, {}, "pane-a"};
    Check(board.GestureActive() && !board.Dragging() && board.Hover("pane-b") &&
              board.grip_drag_->id == "pane-a",
          "An armed grip was retired or retargeted before its threshold");
    board.grip_drag_->started = true;
    Check(board.Dragging() && !board.OwnsDropCapture(gesture, nullptr, false),
          "A held grip was admitted without its exact pointer capture");
    // A controlled component state exercises teardown only; no routed input or
    // native commit authority is manufactured by this synthetic release.
    board.grip_drag_->released = true;
    Check(board.OwnsDropCapture(gesture, nullptr, true) &&
              !board.OwnsDropCapture(gesture + 1, nullptr, true) &&
              !board.OwnsDropCapture(gesture, nullptr, false),
          "Split release accepted a stale gesture or wrong phase");
    board.Hide();
    board.Hide();
    Check(!board.GestureActive() && canceled == 1 && canceled_serial == gesture,
          "Split Hide did not cancel its exact gesture once");
    board.grip_drag_ = SplitBoard::GripDrag{gesture + 1, 8, {}, "pane-b"};
    board.grip_drag_->started = true;
    board.BindDrop({});
    Check(!board.GestureActive() && canceled == 2 &&
              canceled_serial == gesture + 1,
          "A Split rebind retained the old gesture or cancellation callback");
    SplitGripActions grip;
    grip.cancel = [&] { ++delegated_cancel; };
    board.BindGrip(std::move(grip));
    board.grip_drag_ = SplitBoard::GripDrag{gesture + 2, 9, {}, "pane-a"};
    board.grip_drag_->started = board.grip_drag_->delegated = true;
    board.FinishGrip(gesture + 1);
    Check(board.GestureActive(),
          "A stale shared-drag completion retired the current grip");
    board.FinishGrip(gesture + 2);
    Check(!board.GestureActive() && delegated_cancel == 0,
          "Successful shared-drag completion reentered cancellation");
    board.grip_drag_ = SplitBoard::GripDrag{gesture + 3, 10, {}, "pane-b"};
    board.grip_drag_->started = board.grip_drag_->delegated = true;
    board.Hide();
    board.Hide();
    Check(delegated_cancel == 1 && !board.GestureActive(),
          "Delegated grip cancellation did not tear down the shared session "
          "exactly once");
    Check(Automation::AutomationProperties::GetName(board.grip_) ==
                  L"Split layout and pane actions" &&
              board.grip_.IsTabStop(),
          "Grip drag removed the existing accessible keyboard/menu action");
    owner.value.Content(application_host);
    PumpUntil([&] { return !board.grip_.IsLoaded(); },
              "Split grip did not detach");
    std::puts("sidebar_component=split_drop_capture_lifecycle_checked");
  }

  static void SidebarSplitJoinControls(OwnedWindow& owner,
                                       const Grid& application_host) {
    Check(!GetCapture(), "Sidebar join component requires idle owned input");
    SidebarStyle style;
    SidebarJoinMotionFixture sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        {}, true, nullptr);
    sidebar.BindOrdinaryTabReorder(
        {}, [] { return true; },
        [] { return Windows::UI::Color{255, 235, 235, 235}; });
    SplitPaneDisplay pair[] = {{"group-root:0", L"Retained A", false},
                               {"group-root:1", L"Retained B", false}};
    SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space", L"Home", L"", true, false, false},
        {SidebarRowKind::kRegular, "source", L"Moving page", L"", false, false,
         false, "profile"},
        {SidebarRowKind::kRegular, "loose", L"Loose target", L"", false, false,
         false, "profile"},
        {SidebarRowKind::kSplit, "group-root", L"Split View", L"", false, false,
         false, "", "group", pair, 2},
        {SidebarRowKind::kRegular, "other", L"Unchanged sibling", L"", false,
         false, false, "profile"}};
    const PinnedSidebarTarget targets[] = {
        {"space", 1},         {"source", 11},       {"loose", 12},
        {"group-root:0", 13}, {"group-root:1", 14}, {"other", 15}};
    auto dispatch = [](auto, auto) {};
    sidebar.Update(rows, targets, dispatch);
    Grid mounted;
    mounted.Children().Append(sidebar.Root());
    owner.value.Content(mounted);
    PumpUntil([&] { return sidebar.controls_[3].root.ActualHeight() == 37; },
              "Sidebar join targets did not mount");
    Check(sidebar.last_[3].id == "group-root" && sidebar.last_[3].ticket == 0 &&
              sidebar.last_[3].panes[0].id == "group-root:0" &&
              sidebar.last_[3].panes[0].ticket == 13 &&
              sidebar.last_[3].panes[1].id == "group-root:1" &&
              sidebar.last_[3].panes[1].ticket == 14,
          "Join fixture did not preserve production root0/pane-ticket shape");
    const auto source = sidebar.controls_[1].button;
    const auto source_root = sidebar.controls_[1].root;
    const auto target_root = sidebar.controls_[3].root;
    const auto other_root = sidebar.controls_[4].root;
    const auto other_button = sidebar.controls_[4].button;
    const bool source_tab_stop = source.IsTabStop();
    const auto source_ax =
        Automation::AutomationProperties::GetAccessibilityView(source);
    unsigned prepared = 0, committed = 0, canceled = 0;
    bool admitted = true, released = false;
    int32_t last_position = 0;
    SplitDropActions actions;
    actions.source = [](const auto& id,
                        uint64_t serial) -> std::optional<SplitDragSource> {
      Check(id == "source" && serial == 71,
            "Sidebar join preflight lost its captured source");
      return SplitDragSource{id, "profile", 11};
    };
    actions.sidebar = [&](const auto& id, uint64_t serial, int32_t position,
                          const auto& anchor, uint64_t ticket, bool up) {
      Check(id == "source" && serial == 71 &&
                ((anchor == "group-root" && ticket == 0) ||
                 (anchor == "loose" && ticket == 12)),
            "Sidebar join prepare replaced its source/target ticket");
      ++prepared;
      last_position = position;
      released = up;
      return admitted ? uint64_t{100 + prepared} : uint64_t{0};
    };
    actions.cancel = [&](uint64_t serial) {
      Check(serial == 71, "Sidebar join canceled another captured gesture");
      ++canceled;
    };
    actions.commit = [&](uint64_t, uint64_t) {
      ++committed;
      SplitPaneDisplay joined[] = {{"group-root:0", L"Retained A", false},
                                   {"group-root:1", L"Moving page", true},
                                   {"group-root:2", L"Retained B", false}};
      SidebarRowDisplay published[] = {
          rows[0],
          rows[2],
          {SidebarRowKind::kSplit, "group-root", L"Split View", L"", false,
           false, false, "", "group", joined, 3},
          rows[4]};
      const PinnedSidebarTarget published_targets[] = {
          {"space", 1},         {"loose", 12},        {"group-root:0", 23},
          {"group-root:1", 24}, {"group-root:2", 25}, {"other", 15}};
      sidebar.Update(published, published_targets, dispatch);
      return true;
    };
    sidebar.BindSplitDrop(std::move(actions));
    const auto arm = [&] {
      sidebar.drag_.emplace();
      auto& drag = *sidebar.drag_;
      drag.id = "source";
      drag.serial = 71;
      drag.generation = 1;
      drag.started = drag.threshold_crossed = true;
      drag.source_kind = SidebarRowKind::kRegular;
      drag.source_ticket = 11;
      drag.source_control = make_weak(source);
      drag.bounds = sidebar.RowBounds(source_root);
      sidebar.LiftRow(1);
      sidebar.drag_overlay_.Visibility(Visibility::Visible);
      Check(sidebar.preview_.Opacity() == 1 &&
                sidebar.controls_[1].root == source_root &&
                sidebar.controls_[1].button == source &&
                std::abs(source_root.Opacity() - 0.35) < 1e-6,
            "Fresh join drag did not restore its ghost paint/original muted "
            "source");
      Check(sidebar.ProjectDragRows(), "Sidebar join geometry is unavailable");
    };
    const auto candidate = [&](size_t index, double fraction) {
      const auto frame = sidebar.drag_->targets[index];
      sidebar.drag_->location = {
          static_cast<float>(frame.X + frame.Width * fraction),
          frame.Y + frame.Height / 2};
      return sidebar.PrepareDrop(sidebar.ResolveDrop(sidebar.drag_->location));
    };
    // Controlled component state proves rendering/dispatch, not native capture.
    arm();
    const auto original = sidebar.drag_->targets[3];
    auto drop = candidate(3, 0.45);
    sidebar.PresentDragCue(drop);
    PumpUntil([&] { return sidebar.split_join_.ActualHeight() == 37; },
              "Prospective Sidebar split did not mount");
    Check(
        drop && drop->split_join == 1 && last_position == 8 && !released &&
            sidebar.preview_.Opacity() == 0 && committed == 0 &&
            std::abs(source_root.Opacity() - 0.35) < 1e-6 &&
            sidebar.split_join_preview_->faces.size() == 3 &&
            target_root.ActualHeight() == 37 && target_root.Opacity() == 0 &&
            sidebar.split_join_.Background().as<SolidColorBrush>().Color().A ==
                0 &&
            sidebar.controls_[3].root == target_root &&
            sidebar.drag_->targets[3].Y == original.Y &&
            sidebar.drag_->targets[3].Height == original.Height,
        "Sidebar join changed membership, reserved geometry or source ghost");
    const auto& incoming = sidebar.split_join_preview_->faces.back();
    const auto outline = incoming.root.Children()
                             .GetAt(1)
                             .as<Microsoft::UI::Xaml::Shapes::Rectangle>();
    Check(incoming.root.Height() == 29 &&
              incoming.root.CornerRadius().TopLeft == 7 &&
              incoming.root.Background().as<SolidColorBrush>().Color().A ==
                  Byte(0.18) &&
              outline.StrokeThickness() == 1 &&
              outline.StrokeDashArray().Size() == 2 &&
              outline.StrokeDashArray().GetAt(0) == 4 &&
              outline.StrokeDashArray().GetAt(1) == 3 &&
              incoming.label.icon.root.Width() == 14,
          "Incoming join slot lost its retained icon/accent/dashed treatment");
    const auto strip = sidebar.split_join_preview_->strip;
    const auto icon = sidebar.split_join_preview_->faces[0].label.icon.root;
    const auto label = sidebar.split_join_preview_->faces[0].label.label;
    Inert(sidebar.split_join_);
    Inert(sidebar.split_join_preview_->strip);
    drop = candidate(3, 0.46);
    sidebar.PresentDragCue(drop);
    Check(sidebar.split_join_preview_->strip == strip &&
              sidebar.preview_.Opacity() == 0 &&
              sidebar.split_join_preview_->faces[0].label.icon.root == icon &&
              sidebar.split_join_preview_->faces[0].label.label == label &&
              !sidebar.split_join_preview_->faces[0].motion,
          "Repeated admitted tickets rebuilt or reanimated the same slot");
    pair[0].title = L"Renamed retained A";
    sidebar.Update(rows, targets, dispatch);
    sidebar.SetFavicons({});
    Check(sidebar.controls_[3].root == target_root &&
              target_root.Opacity() == 0 &&
              sidebar.split_join_preview_->strip == strip &&
              sidebar.split_join_preview_->faces[0].label.icon.root == icon &&
              sidebar.split_join_preview_->faces[0].label.title.Text() ==
                  L"Renamed retained A" &&
              !sidebar.split_join_preview_->faces[0].motion,
          "Harmless title/favicon refresh released or rebuilt the join hold");
    drop = candidate(3, 0.95);
    sidebar.PresentDragCue(drop);
    Check(
        drop && drop->split_join == 2 && last_position == 9 &&
            sidebar.preview_.Opacity() == 0 &&
            sidebar.split_join_preview_->strip == strip &&
            sidebar.last_[3].panes.size() == 2,
        "Split insertion followed its preview count instead of original panes");
    const auto original_motion_preference = sidebar_join_motion_override;
    {
      struct RestoreMotionPreference {
        std::optional<bool> saved = sidebar_join_motion_override;
        ~RestoreMotionPreference() { sidebar_join_motion_override = saved; }
      } restore_motion;
      const auto endpoint = [&](const std::array<size_t, 3>& columns) {
        const auto& preview = *sidebar.split_join_preview_;
        const double width = (drop->bounds.Width - 16.0) / 3.0;
        Check(
            preview.faces.size() == columns.size() &&
                sidebar.preview_.Opacity() == 0 &&
                sidebar.split_join_.IsLoaded() &&
                sidebar.split_join_.ActualHeight() == 37,
            "Disabled-motion join preview is not the mounted three-face strip");
        for (size_t i = 0; i < columns.size(); ++i) {
          const auto& face = preview.faces[i];
          Check(std::abs(face.offset.X() - (4 + columns[i] * (width + 4))) <
                        1e-6 &&
                    std::abs(face.root.Width() - width) < 1e-6 &&
                    Canvas::GetTop(face.root) == 4 &&
                    (!face.motion || face.motion.GetCurrentState() ==
                                         Microsoft::UI::Xaml::Media::Animation::
                                             ClockState::Stopped),
                "Disabled-motion join retained an active clock or stale "
                "endpoint");
        }
      };
      sidebar_join_motion_override = false;
      Check(!SidebarJoinAnimationsEnabled(),
            "Join fixture did not apply the disabled-motion preference");
      drop = candidate(3, 0.05);
      sidebar.PresentDragCue(drop);
      endpoint({1, 2, 0});
      const auto stopped_clock = sidebar.split_join_preview_->faces[0].motion;
      drop = candidate(3, 0.1);
      sidebar.PresentDragCue(drop);
      endpoint({1, 2, 0});
      Check(sidebar.split_join_preview_->strip == strip &&
                sidebar.split_join_preview_->faces[0].motion == stopped_clock &&
                sidebar.split_join_preview_->faces[0].label.icon.root == icon,
            "Disabled-motion same-slot refresh replaced its retained visuals "
            "or clock");
      sidebar_join_motion_override = true;
      drop = candidate(3, 0.95);
      sidebar.PresentDragCue(drop);
      const auto active_clock = sidebar.split_join_preview_->faces[0].motion;
      Check(active_clock &&
                active_clock.GetCurrentState() ==
                    Microsoft::UI::Xaml::Media::Animation::ClockState::Active,
            "Join fixture did not start the existing animated-slot clock");
      sidebar_join_motion_override = false;
      sidebar.PresentDragCue(drop);
      endpoint({0, 1, 2});
      Check(
          sidebar.split_join_preview_->faces[0].motion == active_clock &&
              active_clock.GetCurrentState() ==
                  Microsoft::UI::Xaml::Media::Animation::ClockState::Stopped,
          "Disabling motion in the same slot did not stop its existing clock");
      std::puts(
          "sidebar_component=join_disabled_motion_endpoints_and_clock_stop_"
          "checked");
    }
    Check(sidebar_join_motion_override == original_motion_preference,
          "Join fixture did not restore its test-only motion preference");
    Grid replacement;
    replacement.Opacity(0.4);
    sidebar.controls_[3].root = replacement;
    sidebar.RefreshSplitJoinLabels();
    Check(!sidebar.split_join_preview_ && target_root.Opacity() == 1 &&
              sidebar.preview_.Opacity() == 1 &&
              std::abs(replacement.Opacity() - 0.4) < 1e-6,
          "Join cleanup overwrote a replacement target's opacity");
    sidebar.controls_[3].root = target_root;
    drop = candidate(2, 0.1);
    sidebar.PresentDragCue(drop);
    Check(drop && drop->split_join == 0 && sidebar.preview_.Opacity() == 0 &&
              sidebar.split_join_preview_->faces.size() == 2 &&
              target_root.Opacity() == 1 &&
              sidebar.controls_[2].root.Opacity() == 0 &&
              sidebar.controls_[3].root == target_root &&
              sidebar.controls_[4].root == other_root,
          "Standalone left join disturbed another retained row");
    admitted = false;
    drop = candidate(3, 0.45);
    sidebar.PresentDragCue(drop);
    Check(!drop && !sidebar.split_join_preview_ &&
              sidebar.preview_.Opacity() == 1 &&
              sidebar.split_join_.Visibility() == Visibility::Collapsed &&
              committed == 0 && target_root.Opacity() == 1 &&
              sidebar.controls_[2].root.Opacity() == 1,
          "A refused join retained a cue or dispatched a write");
    sidebar.CancelDrag();
    Check(canceled == 1, "Join cancellation lost its captured gesture");
    sidebar.EndDrag(false);
    Check(
        !sidebar.drag_ && !sidebar.split_join_preview_ &&
            sidebar.preview_.Opacity() == 1 &&
            sidebar.controls_[1].root == source_root &&
            sidebar.controls_[1].button == source &&
            source_root.Opacity() == 1 &&
            source.IsTabStop() == source_tab_stop &&
            Automation::AutomationProperties::GetAccessibilityView(source) ==
                source_ax,
        "Join cancellation did not restore source opacity/input/accessibility");
    admitted = true;
    arm();
    drop = candidate(3, 0.45);
    sidebar.PresentDragCue(drop);
    sidebar.drag_->released = true;
    sidebar.FinishDragAt(sidebar.drag_->location, true);
    PumpUntil([&] { return committed == 1 && !sidebar.drag_; },
              "Released Sidebar join did not publish once");
    const auto other = std::ranges::find(sidebar.last_, "other",
                                         &SidebarJoinMotionFixture::Row::id);
    Check(released && !sidebar.split_join_preview_ &&
              sidebar.preview_.Opacity() == 1 && source_root.Opacity() == 1 &&
              sidebar.split_join_.Visibility() == Visibility::Collapsed &&
              sidebar.preview_.Visibility() == Visibility::Collapsed &&
              !sidebar.committed_preview_ && other != sidebar.last_.end() &&
              sidebar.controls_[other - sidebar.last_.begin()].root ==
                  other_root &&
              sidebar.controls_[other - sidebar.last_.begin()].button ==
                  other_button,
          "Join publication left a ghost or replaced an unrelated control");
    owner.value.Content(application_host);
    PumpUntil([&] { return !mounted.IsLoaded(); });
    std::puts(
        "sidebar_component=ordered_sidebar_join_preview_lifecycle_checked");
  }

  static void SplitResizeControlsFixture(OwnedWindow& owner,
                                         const Grid& application_host,
                                         bool pointer = false) {
    Check(!GetCapture(), "Resize component requires idle owned input");
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    Grid mounted;
    mounted.Background(Brush({255, 235, 235, 235}));
    owner.value.Content(mounted);
    PumpUntil([&] { return mounted.IsLoaded(); },
              "Resize fixture did not mount");
    SidebarStyle style;
    struct Observed {
      bool available = true, accept = true;
      unsigned adjustments = 0, cancels = 0;
      SplitResizeControls* controls = nullptr;
      uint64_t serial = 0;
      unsigned starts = 0, moves = 0, commits = 0;
      SplitResizeAdjustment action{};
      double value = 0;
      std::function<void(double)> publish;
    } observed;
    // Destruction can cancel a pending contact on assertion failure.
    SplitResizeControls controls(style);
    SplitResizeCallbacks callbacks{};
    callbacks.context = &observed;
    observed.controls = &controls;
    callbacks.begin = [](void* context, HWND, uint64_t, SplitResizeKind,
                         uint64_t serial, POINT, HWND capture) {
      auto& state = *static_cast<Observed*>(context);
      if (!state.controls->Captured(serial, capture, false))
        return uint64_t{0};
      ++state.starts;
      state.serial = serial;
      return uint64_t{90};
    };
    callbacks.move = [](void* context, HWND, uint64_t ticket, uint64_t serial,
                        POINT, HWND capture) {
      auto& state = *static_cast<Observed*>(context);
      if (ticket != 90 || state.serial != serial ||
          !state.controls->Captured(serial, capture, false))
        return SplitResizeResult{false, false};
      ++state.moves;
      return SplitResizeResult{true, false};
    };
    callbacks.end = [](void* context, HWND, uint64_t ticket, uint64_t serial,
                       POINT, HWND capture) {
      auto& state = *static_cast<Observed*>(context);
      if (ticket != 90 || !state.controls->Captured(serial, capture, true) ||
          state.serial != serial)
        return false;
      ++state.commits;
      return true;
    };
    callbacks.cancel = [](void* context, HWND, uint64_t, uint64_t) {
      ++static_cast<Observed*>(context)->cancels;
    };
    callbacks.adjust = [](void* context, HWND, uint64_t, SplitResizeKind,
                          SplitResizeAdjustment action, double value) {
      auto& state = *static_cast<Observed*>(context);
      ++state.adjustments;
      state.action = action;
      state.value = value;
      if (state.accept && action == SplitResizeAdjustment::kSetValue)
        state.publish(value);
      return state.accept;
    };
    controls.Bind(hwnd, callbacks, [&] { return observed.available; });
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    const LONG gap = static_cast<LONG>(std::lround(6 * scale));
    SplitResizeDisplay display{SplitResizeKind::kPrimary,
                               {100, 30, 100 + gap, 230},
                               true,
                               .5,
                               .25,
                               .75};
    auto publish = [&] {
      return controls.Update(mounted.XamlRoot(), 1, std::span(&display, 1));
    };
    observed.publish = [&](double value) {
      display.value = value;
      Check(publish(), "Resize value publication refused");
    };
    Check(publish() && controls.handles_.size() == 1,
          "Resize gap publication failed");
    const auto handle = controls.handles_.front();
    const auto slider = handle->input;
    PumpUntil([&] { return slider.IsLoaded() && slider.ActualHeight() > 0; },
              "Resize gap did not load");
    slider.ApplyTemplate();
    const auto outer =
        Media::VisualTreeHelper::GetChild(slider, 0).as<Border>();
    const auto grip = outer.Child().as<Border>();
    PumpUntil([&] { return grip.ActualHeight() > 0; },
              "Resize grip did not lay out");
    Check(std::abs(slider.ActualWidth() - gap / scale) < 1e-4 &&
              std::abs(slider.ActualHeight() - 200 / scale) < 1e-4 &&
              grip.ActualWidth() == 2 && grip.ActualHeight() <= 28 &&
              slider.Background().as<SolidColorBrush>().Color().A == 0 &&
              slider.IsHitTestVisible() && slider.IsTabStop() &&
              !slider.AllowFocusOnInteraction() &&
              !slider.UseSystemFocusVisuals() &&
              !slider.IsThumbToolTipEnabled() && controls.OwnsPopup(slider),
          "Resize lost its full-gap hit surface, quiet grip or nonactivating "
          "appearance");
    auto peer =
        Automation::Peers::FrameworkElementAutomationPeer::CreatePeerForElement(
            slider);
    auto range =
        peer.GetPattern(Automation::Peers::PatternInterface::RangeValue)
            .as<Automation::Provider::IRangeValueProvider>();
    Check(range.Minimum() == 25 && range.Maximum() == 75 &&
              range.Value() == 50 && !range.IsReadOnly() &&
              peer.GetName() == L"Resize pages horizontally",
          "Resize lost its genuine named adjustable range");
    range.SetValue(60);
    Check(observed.adjustments == 1 &&
              observed.action == SplitResizeAdjustment::kSetValue &&
              std::abs(observed.value - .6) < 1e-6 && range.Value() == 60 &&
              controls.handles_.front() == handle && handle->input == slider,
          "Resize AT adjustment lost authorization or rebuilt its control");
    const auto before_shrink = observed.adjustments;
    display.value = .2;
    display.minimum = 160.0 / 494;
    Check(publish() && controls.handles_.front() == handle &&
              range.Value() == 20 && range.Minimum() == 20 &&
              observed.adjustments == before_shrink,
          "Window shrink coerced saved sizing, saved a value or removed its "
          "recovery grip");
    range.SetValue(60);
    Check(observed.adjustments == before_shrink + 1 && range.Value() == 60 &&
              controls.handles_.front() == handle,
          "Explicit resize recovery failed or replaced its control");
    observed.accept = false;
    range.SetValue(65);
    Check(observed.adjustments == 3 && range.Value() == 60,
          "Resize refusal retained an unauthorized value");
    controls.Adjust(handle, SplitResizeAdjustment::kIncrement, 0);
    Check(observed.adjustments == 4 &&
              observed.action == SplitResizeAdjustment::kIncrement,
          "Resize arrow adjustment bypassed the shared directional request");
    observed.available = false;
    controls.Refresh();
    controls.Adjust(handle, SplitResizeAdjustment::kDecrement, 0);
    Check(!handle->popup.IsOpen() && !slider.IsEnabled() &&
              !slider.IsTabStop() &&
              Automation::AutomationProperties::GetAccessibilityView(slider) ==
                  Automation::Peers::AccessibilityView::Raw &&
              observed.adjustments == 4,
          "Blocked resize remained visible, adjustable or accessible");
    observed.available = true;
    Check(publish() && controls.handles_.front() == handle,
          "Resize did not retain its authorized gap after suppression");
    if (pointer) {
      // The isolated input driver waits for this window before dragging the
      // named slider. Never manufacture a Pointer or bypass capture checks.
      PumpUntil([&] { return slider.IsLoaded() && slider.ActualWidth() > 0; },
                "Resize input did not remount");
      owner.value.Title(L"Aven resize contact ready");
      PumpUntil([&] { return observed.commits || observed.cancels; },
                "Resize requires a captured drag on the mounted slider");
      Check(observed.starts == 1 && observed.moves && observed.commits == 1 &&
                !observed.cancels && !controls.Active() && !GetCapture(),
            "Resize contact did not commit exactly once and release capture");
      std::puts("sidebar_component=resize_contact_checked");
    }
    controls.serial_ = 40;
    controls.gesture_ =
        SplitResizeControls::Gesture{handle, 40, 90, 7};
    controls.gesture_->released = controls.gesture_->committing = true;
    const auto commits = observed.commits;
    observed.serial = 40;
    Check(!controls.Captured(40, nullptr, true) &&
              !callbacks.end(&observed, hwnd, 90, 40, POINT{}, nullptr) &&
              observed.commits == commits && !controls.Invalidate(39),
          "A synthetic release without pointer provenance was authorized");
    auto grouped = display;
    grouped.kind = SplitResizeKind::kTop;
    Check(
        controls.Update(mounted.XamlRoot(), 2, std::span(&grouped, 1)) &&
            controls.Active() && controls.gesture_->serial == 40 &&
            controls.gesture_->released && controls.gesture_->committing,
        "Reentrant commit publication retired the pending gesture");
    Check(controls.Invalidate(40) && observed.cancels == 1 &&
              !controls.Active() && controls.handles_.empty(),
          "Resize cancellation failed exact cleanup");
    Check(publish() && !controls.Invalidate(40) && !controls.handles_.empty(),
          "Late resize cancellation cleared a newer idle publication");
    auto invalid = display;
    invalid.frame.right += gap;
    Check(!controls.Update(mounted.XamlRoot(), 3, std::span(&invalid, 1)) &&
              controls.handles_.empty(),
          "Resize accepted a popup covering adjacent page pixels");
    for (const auto theme : {ElementTheme::Light, ElementTheme::Dark}) {
      mounted.RequestedTheme(theme);
      Check(publish() && controls.handles_.size() == 1,
            "Resize theme publication failed");
      Check(controls.handles_.front()->input.Foreground() == style.primary(),
            "Resize indicator lost the house neutral theme brush");
    }
    controls.Bind(nullptr, {}, {});
    Check(controls.handles_.empty() && !controls.Active(),
          "Resize unbind retained controls");
    owner.value.Content(application_host);
    std::puts(
        "sidebar_component=split_resize_gap_range_refusal_and_lifecycle_"
        "checked");
  }

  static void TabWindowDragControls(OwnedWindow& owner,
                                    const Grid& application_host) {
    Check(!GetCapture(), "Tab-window component requires idle owned input");
    struct RestoreMotion {
      std::optional<bool> saved = sidebar_join_motion_override;
      ~RestoreMotion() { sidebar_join_motion_override = saved; }
    } restore;
    sidebar_join_motion_override = true;
    struct Observed {
      TabWindowDragMode mode = TabWindowDragMode::kOutside;
      unsigned canceled = 0;
    } observed;
    SidebarStyle style;
    SidebarJoinMotionFixture sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        {}, true, nullptr);
    sidebar.BindOrdinaryTabReorder(
        {}, [] { return true; },
        [] { return Windows::UI::Color{255, 235, 235, 235}; });
    const char* tab = "11111111-1111-4111-8111-111111111111";
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space", L"Home", L"", true, false, false},
        {SidebarRowKind::kRegular, tab, L"Disposable page", L"", true, false,
         false, "profile"},
        {SidebarRowKind::kEssential, "essential", L"Essential", L"", false,
         false, false, "profile"}};
    const PinnedSidebarTarget targets[] = {
        {"space", 1}, {tab, 11}, {"essential", 12}};
    sidebar.Update(rows, targets, [](auto, auto) {});
    Grid mounted;
    mounted.Children().Append(sidebar.Root());
    owner.value.Content(mounted);
    PumpUntil([&] { return sidebar.controls_[1].root.ActualHeight() == 37; });
    const auto source = sidebar.controls_[1].button;
    const auto source_root = sidebar.controls_[1].root;
    const auto source_ax =
        Automation::AutomationProperties::GetAccessibilityView(source);
    TabWindowDragCallbacks callbacks{};
    callbacks.context = &observed;
    callbacks.preview = [](void* context, HWND, const char*, uint64_t ticket,
                           uint64_t serial, POINT, HWND, bool,
                           TabWindowDragDecision* output) {
      Check(ticket == 11 && serial, "Window preview lost its source authority");
      *output = {91, static_cast<Observed*>(context)->mode};
      return true;
    };
    callbacks.commit = [](void*, HWND, uint64_t, uint64_t) { return false; };
    callbacks.cancel = [](void* context, HWND, uint64_t) {
      ++static_cast<Observed*>(context)->canceled;
    };
    sidebar.BindTabWindowDrag(nullptr, callbacks,
                              [](const UIElement&, Windows::Foundation::Point) {
                                return std::optional(POINT{400, 200});
                              });
    const auto arm = [&](uint64_t serial) {
      sidebar.drag_.emplace();
      auto& drag = *sidebar.drag_;
      drag.id = tab;
      drag.serial = serial;
      drag.generation = 1;
      drag.source_kind = SidebarRowKind::kRegular;
      drag.source_ticket = 11;
      drag.source_control = make_weak(source);
      drag.bounds = sidebar.RowBounds(source_root);
      drag.threshold_crossed = true;
      sidebar.StartDragRow(1);
      Check(sidebar.ProjectDragRows(), "Window preview source did not project");
    };
    const auto check_entry_clock = [&] {
      using namespace Microsoft::UI::Xaml::Media::Animation;
      const auto clock = sidebar.ghost_size_motion_;
      Check(clock && clock.Children().Size() == 2,
            "Direct first-outside move skipped its entry clock");
      const auto width = clock.Children().GetAt(0).as<DoubleAnimation>();
      const auto height = clock.Children().GetAt(1).as<DoubleAnimation>();
      Check(width.From() && height.From() &&
                width.From().Value() ==
                    std::max(220.0, double(sidebar.drag_->bounds.Width)) &&
                height.From().Value() == 37,
            "Outside entry used stale/unlaid-out preview size instead of this "
            "row");
    };
    // Controlled callbacks test mounted presentation, not real pointer capture.
    arm(81);
    Check(sidebar.PreviewWindowDrag(false), "Outside preview was not handled");
    check_entry_clock();
    const auto visual = sidebar.window_preview_->root;
    // Layout can round the animated height to 224 before the clock ends.
    PumpUntil(
        [&] {
          return visual.IsLoaded() && visual.ActualHeight() == 224 &&
                 sidebar.preview_.Width() == 320 &&
                 sidebar.preview_.Height() == 224;
        },
        "Outside preview did not reach its final size");
    Check(sidebar.preview_.Width() == 320 && sidebar.preview_.Height() == 224 &&
              sidebar.ghost_size_motion_ && sidebar.TabWindowDragOutside() &&
              sidebar.window_preview_->title.Text() == L"Disposable page" &&
              sidebar.window_preview_->fallback.Visibility() ==
                  Visibility::Visible &&
              std::abs(source_root.Opacity() - 0.35) < 1e-6 &&
              sidebar.controls_[1].button == source,
          "Outside preview lost its inert fallback, size or retained source");
    Inert(visual);
    const auto clock = sidebar.ghost_size_motion_;
    Check(sidebar.PreviewWindowDrag(false) &&
              sidebar.window_preview_->root == visual &&
              sidebar.ghost_size_motion_ == clock,
          "Repeated outside motion rebuilt or restarted the page preview");
    Check(!sidebar.SetTabWindowSnapshot(80, nullptr) &&
              !sidebar.SetTabWindowSnapshot(81, nullptr),
          "Snapshot admitted a stale serial or synthetic uncaptured gesture");
    observed.mode = TabWindowDragMode::kInside;
    Check(!sidebar.PreviewWindowDrag(false), "Return remained outside");
    sidebar.RefreshDragFace(sidebar.last_[1], std::nullopt);
    Check(sidebar.preview_.Height() == 37 &&
              sidebar.preview_.Width() ==
                  std::max(220.0, double(sidebar.drag_->bounds.Width)) &&
              !sidebar.TabWindowDragOutside() &&
              sidebar.controls_[1].root == source_root,
          "Return did not restore the original row size and control");
    observed.mode = TabWindowDragMode::kRefused;
    Check(sidebar.PreviewWindowDrag(false) &&
              !sidebar.InvalidateTabWindowDrag(80) &&
              sidebar.InvalidateTabWindowDrag(81) && !sidebar.drag_ &&
              !sidebar.window_preview_ &&
              sidebar.drag_overlay_.Visibility() == Visibility::Collapsed &&
              source_root.Opacity() == 1 &&
              Automation::AutomationProperties::GetAccessibilityView(source) ==
                  source_ax,
          "Exact invalidation failed to restore source paint/AX or clear "
          "preview");
    const double prior_width = source_root.ActualWidth();
    mounted.Width(std::max(240.0, mounted.ActualWidth() - 32));
    PumpUntil(
        [&] { return std::abs(source_root.ActualWidth() - prior_width) > 1; });
    sidebar_join_motion_override = false;
    sidebar.preview_.Width(913);
    sidebar.preview_.Height(119);
    arm(82);
    Check(!sidebar.InvalidateTabWindowDrag(81) && sidebar.drag_->serial == 82,
          "Old invalidation canceled a newer drag");
    Check(
        sidebar.PreviewWindowDrag(false) && !sidebar.ghost_size_motion_ &&
            sidebar.preview_.Width() == 320 && sidebar.preview_.Height() == 224,
        "Repeated direct outside entry ignored reduced motion or stale sizing");
    sidebar.EndDrag(false);
    sidebar_join_motion_override = true;
    arm(83);
    Check(sidebar.PreviewWindowDrag(false),
          "Repeated animated exit was refused");
    check_entry_clock();
    const auto repeated_clock = sidebar.ghost_size_motion_;
    Check(sidebar.PreviewWindowDrag(false) &&
              sidebar.ghost_size_motion_ == repeated_clock,
          "Repeated outside point restarted the new gesture's entry clock");
    sidebar.EndDrag(false);
    std::string before;
    uint64_t ticket = 0;
    Windows::Foundation::Rect cue;
    const auto frame = sidebar.DragListBounds(source_root);
    Check(sidebar.PickTabWindowDrop({frame.X, frame.Y}, before, ticket, cue) &&
              before == tab && ticket == 11 && cue.Height == 2,
          "Foreign row drop lost its real UUID/ticket insertion cue");
    Check(sidebar.PickTabWindowDrop({0, std::numeric_limits<float>::max()},
                                    before, ticket, cue) &&
              before.empty() && !ticket && cue.Y >= 0 &&
              cue.Y + cue.Height <= sidebar.viewport_.ActualHeight(),
          "Foreign append did not retain a visible ordinary-tab cue");
    const SidebarRowDisplay only_pins[] = {
        rows[0],
        rows[2],
        {SidebarRowKind::kPin, "pin", L"Saved pin", L"", false, false, true,
         "profile"},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false}};
    const PinnedSidebarTarget only_pin_targets[] = {
        {"space", 1}, {"essential", 12}, {"pin", 14}};
    sidebar.Update(only_pins, only_pin_targets, [](auto, auto) {});
    PumpUntil(
        [&] { return sidebar.controls_[3].drop_target.ActualHeight() == 36; });
    const auto new_tab_frame =
        sidebar.DragListBounds(sidebar.controls_[3].drop_target);
    Check(
        sidebar.PickTabWindowDrop({12, 12}, before, ticket, cue) &&
            before.empty() && !ticket &&
            std::abs(cue.Y -
                     std::clamp(
                         new_tab_frame.Y + new_tab_frame.Height, 0.0f,
                         std::max(0.0f, float(sidebar.viewport_.ActualHeight() -
                                              2)))) < 1e-6,
        "All-pinned destination painted its append cue above New Tab");
    sidebar.SetTabsOnly(true);
    sidebar.Update(only_pins, only_pin_targets, [](auto, auto) {});
    PumpUntil([&] { return sidebar.rows_.ActualHeight() == 0; });
    const auto empty_tabs_frame = sidebar.DragListBounds(sidebar.rows_);
    Check(
        sidebar.last_.empty() &&
            sidebar.PickTabWindowDrop({12, 12}, before, ticket, cue) &&
            before.empty() && !ticket &&
            std::abs(cue.Y -
                     std::clamp(
                         empty_tabs_frame.Y + empty_tabs_frame.Height, 0.0f,
                         std::max(0.0f, float(sidebar.viewport_.ActualHeight() -
                                              2)))) < 1e-6,
        "Empty tabs-only destination lost its actual ordinary-row boundary");
    sidebar.SetTabsOnly(true);
    sidebar.Update(rows, targets, [](auto, auto) {});
    Check(sidebar.last_.size() == 1 && sidebar.last_[0].id == tab &&
              sidebar.heading_row_.Visibility() == Visibility::Collapsed &&
              sidebar.essentials_group_.Visibility() == Visibility::Collapsed &&
              sidebar.Footer().Visibility() == Visibility::Collapsed,
          "Detached publication restored organizational rows or footer");
    const char* group_tab = "22222222-2222-4222-8222-222222222222";
    SplitPaneDisplay panes[] = {
        {"22222222-2222-4222-8222-222222222222:0", L"First pane", true},
        {"22222222-2222-4222-8222-222222222222:1", L"Second pane", false}};
    const SidebarRowDisplay grouped[] = {
        rows[0],
        rows[1],
        rows[2],
        {SidebarRowKind::kSplit, group_tab, L"Split View", L"", false, false,
         false, "", "group", panes, 2}};
    const PinnedSidebarTarget grouped_targets[] = {
        {"space", 1},
        {tab, 11},
        {"essential", 12},
        {"22222222-2222-4222-8222-222222222222:0", 21},
        {"22222222-2222-4222-8222-222222222222:1", 22}};
    sidebar.Update(grouped, grouped_targets, [](auto, auto) {});
    Check(sidebar.last_.size() == 2 &&
              sidebar.last_[1].kind == SidebarRowKind::kSplit &&
              sidebar.controls_[1].pane_buttons.size() == 2,
          "Tabs-only refresh hid an otherwise ordinary local Split");
    PumpUntil([&] { return sidebar.controls_[1].root.ActualHeight() == 37; });
    const auto group_frame = sidebar.DragListBounds(sidebar.controls_[1].root);
    Check(sidebar.PickTabWindowDrop({group_frame.X, group_frame.Y}, before,
                                    ticket, cue) &&
              before == group_tab && !ticket,
          "Foreign plain insertion lost its production Split anchor/root0");
    owner.value.Content(application_host);
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT client{};
    Check(GetClientRect(hwnd, &client),
          "Detached component client unavailable");
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    UiCallbacks ui{};
    ui.action = [](void*, Action, size_t) {};
    ui.layout = [](void*, int, int, int, int, bool) {};
    ui.download_action = [](void*, DownloadAction, uint64_t) {};
    AvenView view(ui, hwnd, false, true, false);
    view.ConfigureDetachedWindow(false, true);
    view.UpdatePinnedSidebar(rows, targets, nullptr,
                             [](void*, PinnedSidebarAction, uint64_t) {});
    owner.value.Content(view.Root());
    view.Resize(client.right / scale, client.bottom / scale, 0);
    PumpUntil([&] { return view.downloads_.Control().IsLoaded(); });
    Check(
        view.footer_.Visibility() == Visibility::Visible &&
            view.downloads_.Control().Visibility() == Visibility::Visible &&
            view.footer_new_tab_.Visibility() == Visibility::Visible &&
            view.space_picker_.Strip().Visibility() == Visibility::Collapsed &&
            view.title_bar_.spaces.empty() && view.spaces_.last_.size() == 1,
        "Tabs-only shell lost Downloads/New Tab or restored Space controls");
    view.UpdatePinnedSidebar(grouped, grouped_targets, nullptr,
                             [](void*, PinnedSidebarAction, uint64_t) {});
    view.UpdateSpacePicker(rows, std::size(rows), nullptr,
                           [](void*, const char*) {});
    Check(view.spaces_.last_.size() == 2 && view.title_bar_.tabs.size() == 3 &&
              view.title_bar_.spaces.empty() &&
              view.space_picker_.Strip().Visibility() == Visibility::Collapsed,
          "Repeated detached publication hid Split tabs or restored Spaces");
    view.ConfigureRegularWindow(false, false);
    TabWindowDropTarget target;
    POINT body{LONG(client.right / 2), LONG(client.bottom / 2)};
    Check(ClientToScreen(hwnd, &body) &&
              view.PickTabWindowDrop(body, &target) && !target.before_tab[0] &&
              !target.row_ticket,
          "Hidden-sidebar body did not admit append");
    POINT caption{target.screen_cue.left, target.screen_cue.top};
    Check(ScreenToClient(hwnd, &caption) &&
              caption.y < view.title_height_ * scale,
          "Hidden-sidebar cue is occluded by native-page airspace");
    const RECT foreign_cue{12, 12, 100, 14};
    view.PresentForeignTabCue(&foreign_cue);
    Inert(view.foreign_tab_cue_);
    view.Resize(client.right / scale, client.bottom / scale, 0);
    Check(view.foreign_tab_cue_.Visibility() == Visibility::Collapsed,
          "Geometry invalidation retained a stale foreign cue");
    owner.value.Content(application_host);
    std::puts(
        "sidebar_component=tab_window_preview_restore_invalidation_and_shell_"
        "checked");
  }

  static void TabWindowMenuControls(OwnedWindow& owner,
                                    const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    struct Native {
      HWND owner = nullptr;
      uint64_t next = 100, active = 0, last_cancel = 0;
      unsigned queries = 0, actions = 0, canceled = 0;
      bool available = true, accepted = false, refuse = false;
    } native;
    native.owner = hwnd;
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        {}, true, nullptr);
    const char* id = "11111111-1111-4111-8111-111111111111";
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space", L"Home", L"", true, false, false},
        {SidebarRowKind::kRegular, id, L"Disposable page", L"", true, false,
         false, "profile"},
        {SidebarRowKind::kPin, "pin", L"Saved pin", L"", false, false, true,
         "profile"},
        {SidebarRowKind::kEssential, "essential", L"Essential", L"", false,
         false, false, "profile"}};
    const PinnedSidebarTarget targets[] = {
        {"space", 1}, {id, 11}, {"pin", 12}, {"essential", 13}};
    sidebar.BindPinnedDuplicateTab(
        [](const auto&, uint64_t, auto) { return true; });
    sidebar.Update(rows, targets, [](auto, auto) {}, hwnd);
    TabWindowDragCallbacks callbacks{};
    callbacks.context = &native;
    callbacks.query_detach = [](void* context, HWND owner, const char* tab,
                                uint64_t row) {
      auto& n = *static_cast<Native*>(context);
      Check(
          owner == n.owner &&
              std::string_view(tab) == "11111111-1111-4111-8111-111111111111" &&
              row == 11,
          "Menu query lost its exact ordinary row/owner");
      ++n.queries;
      n.accepted = false;
      return n.active = n.available ? ++n.next : 0;
    };
    callbacks.detach = [](void* context, HWND owner, const char*, uint64_t row,
                          uint64_t ticket) {
      auto& n = *static_cast<Native*>(context);
      Check(owner == n.owner && row == 11 && ticket == n.active,
            "Menu invocation replaced its queried row/ticket");
      ++n.actions;
      return n.accepted = !n.refuse;
    };
    callbacks.cancel_detach = [](void* context, HWND, uint64_t ticket) {
      auto& n = *static_cast<Native*>(context);
      n.last_cancel = ticket;
      ++n.canceled;
      if (n.active == ticket && !n.accepted)
        n.active = 0;
    };
    sidebar.BindTabWindowDrag(hwnd, callbacks, {});
    Grid mounted;
    mounted.Children().Append(sidebar.Root());
    owner.value.Content(mounted);
    PumpUntil([&] { return sidebar.controls_[1].button.IsLoaded(); });
    const auto button = sidebar.controls_[1].button;
    const auto menu = button.ContextFlyout().as<MenuFlyout>();
    const auto find_item = [](const MenuFlyout& flyout, const wchar_t* text) {
      for (const auto& entry : flyout.Items()) {
        if (const auto item = entry.try_as<MenuFlyoutItem>();
            item && item.Text() == text)
          return item;
      }
      return MenuFlyoutItem{nullptr};
    };
    const auto item = find_item(menu, L"Show in New Window");
    const auto duplicate = find_item(menu, L"Duplicate");
    Check(item && duplicate &&
              !find_item(
                  sidebar.controls_[2].button.ContextFlyout().as<MenuFlyout>(),
                  L"Show in New Window") &&
              !find_item(
                  sidebar.controls_[3].button.ContextFlyout().as<MenuFlyout>(),
                  L"Show in New Window"),
          "Explicit detached action lost Duplicate or leaked into pinned rows");
    sidebar.drag_.emplace();
    Check(!sidebar.TabWindowMenuIdle(),
          "Menu factory admits an unstarted gesture");
    sidebar.drag_.reset();
    // A flyout can report !IsOpen before its presenter finishes closing.
    bool opened = false, closed = false;
    auto on_open =
        menu.Opened(auto_revoke, [&](auto&&, auto&&) { opened = true; });
    auto on_close =
        menu.Closed(auto_revoke, [&](auto&&, auto&&) { closed = true; });
    const auto open = [&] {
      opened = closed = false;
      menu.ShowAt(button);
      PumpUntil([&] { return opened && menu.IsOpen() && item.IsLoaded(); },
                "Tab window menu did not finish opening");
    };
    const auto invoke = [&] {
      const auto peer =
          FrameworkElementAutomationPeer::CreatePeerForElement(item);
      Check(peer != nullptr, "Detached action has no mounted automation peer");
      peer.GetPattern(PatternInterface::Invoke).as<IInvokeProvider>().Invoke();
    };
    open();
    Check(item.IsEnabled() && native.queries == 1 && native.active,
          "Ordinary detached action did not query when the real popup opened");
    invoke();
    PumpUntil([&] { return closed && !menu.IsOpen() && native.actions == 1; });
    Check(sidebar.controls_[1].button == button &&
              find_item(menu, L"Duplicate") == duplicate,
          "Detached invocation replaced the source or other menu actions");
    const auto canceled = native.canceled;
    open();
    const auto canceled_ticket = native.active;
    menu.Hide();
    PumpUntil([&] {
      return closed && !menu.IsOpen() && native.canceled == canceled + 1;
    });
    Check(native.last_cancel == canceled_ticket && native.actions == 1,
          "Menu dismissal did not cancel only its queried lease");
    open();
    const auto stale_ticket = native.active;
    sidebar.last_[1].ticket = 22;
    invoke();
    PumpUntil([&] {
      return closed && !menu.IsOpen() && native.last_cancel == stale_ticket;
    });
    Check(native.actions == 1, "Stale real menu invoked a changed row");
    sidebar.last_[1].ticket = 11;
    native.available = false;
    open();
    Check(!item.IsEnabled(),
          "Native unavailable lease left the action enabled");
    menu.Hide();
    PumpUntil([&] { return closed && !menu.IsOpen(); });
    native.available = true;
    native.refuse = true;
    open();
    const auto refused = native.active;
    invoke();
    PumpUntil([&] {
      return closed && !menu.IsOpen() && native.last_cancel == refused;
    });
    Check(native.actions == 2 && !native.active,
          "Refused detached invocation retained its queried lease");
    open();
    const auto rebound = native.active;
    sidebar.BindTabWindowDrag(hwnd, {}, {});
    menu.Hide();
    PumpUntil([&] { return closed && !menu.IsOpen(); });
    const auto replacement = button.ContextFlyout().as<MenuFlyout>();
    Check(native.last_cancel == rebound &&
              !find_item(replacement, L"Show in New Window") &&
              find_item(replacement, L"Duplicate"),
          "Callback retirement left a stale detached action or lost Duplicate");
    owner.value.Content(application_host);
    std::puts(
        "sidebar_component=tab_window_menu_lease_action_cancel_stale_and_"
        "rebind_checked");
  }

  static void DragPlacement(OwnedWindow& owner, const Grid& application_host) {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    sidebar.BindOrdinaryTabReorder(
        {}, [] { return true; },
        [] { return Windows::UI::Color{255, 235, 235, 235}; });
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kEssential, "essential-a", L"Essential", L"A", false,
         false, false, "profile-a"},
        {SidebarRowKind::kPin, "pin-a", L"Pin", L"P", false, false, true,
         "profile-a"},
        {SidebarRowKind::kFolder, "folder-a", L"Folder", L"", false, false,
         false},
        {SidebarRowKind::kFolderTab, "folder-tab", L"Folder tab", L"", false,
         false, true, "profile-a"},
        {SidebarRowKind::kRegular, "ordinary-a", L"Ordinary", L"", true, false,
         false, "profile-a"},
        {SidebarRowKind::kEssential, "essential-b", L"Second Essential", L"B",
         false, false, false, "profile-a"},
    };
    const PinnedSidebarTarget targets[] = {
        {"space-a", 1},    {"essential-a", 2}, {"pin-a", 3},
        {"folder-a", 4},   {"folder-tab", 5},  {"ordinary-a", 6},
        {"essential-b", 7}};
    sidebar.Update(rows, targets, [](auto, auto) {});
    for (size_t i : {size_t{1}, size_t{2}, size_t{4}, size_t{5}})
      Check(sidebar.Draggable(sidebar.last_[i]),
            "A qualified same-Space tab kind cannot drag");
    Check(!sidebar.Draggable(sidebar.last_[3]),
          "A folder header was admitted as a moving tab");
    auto unavailable = sidebar.last_[1];
    unavailable.profile_id.clear();
    Check(!sidebar.Draggable(unavailable),
          "Missing current profile admits a drag");
    unavailable = sidebar.last_[1];
    unavailable.ticket = 0;
    Check(!sidebar.Draggable(unavailable), "Retired row admits a drag");
    unavailable = sidebar.last_[5];
    unavailable.split_id = "split-a";
    Check(!sidebar.Draggable(unavailable),
          "Split row admits a standalone drag");
    const auto tile = sidebar.DragVisual(sidebar.last_[1], true).root;
    const auto card = sidebar.DragVisual(sidebar.last_[1], false).root;
    const auto tile_content = tile.Children().GetAt(1).as<Grid>();
    const auto card_content = card.Children().GetAt(1).as<Grid>();
    Check(tile.Children().Size() == 2 && tile_content.Children().Size() == 3 &&
              tile_content.ColumnDefinitions().Size() == 3 &&
              card_content.Children().Size() == 3 &&
              Grid::GetColumnSpan(
                  tile_content.Children().GetAt(0).as<Viewbox>()) == 3 &&
              tile_content.Children().GetAt(2).as<TextBlock>().Opacity() == 0 &&
              card_content.Children().GetAt(2).as<TextBlock>().Text() ==
                  L"Essential" &&
              card_content.Children().GetAt(2).as<TextBlock>().FontSize() == 13,
          "Drag mode lost its centered icon or row title, or added a close "
          "control");
    sidebar.preview_.Width(220);
    sidebar.preview_.Height(37);
    sidebar.MorphGhost(100, 52, false);
    Check(sidebar.preview_.Width() == 100 && sidebar.preview_.Height() == 52 &&
              !sidebar.ghost_size_motion_,
          "Immediate tile morph retained an animation");
    sidebar.MorphGhost(220, 37, false);
    Inert(tile);
    Inert(card);
    unsigned prepared = 0, committed = 0;
    bool allow = true;
    sidebar.BindPinnedSidebarPlacement(
        {},
        [&](const std::string& source, uint64_t source_ticket,
            PinnedTabPlacement placement, const std::string& anchor) {
          ++prepared;
          Check(source == "ordinary-a" && source_ticket == 6 &&
                    anchor == "essential-a" &&
                    (placement == PinnedTabPlacement::kBefore ||
                     placement == PinnedTabPlacement::kAfter),
                "Hover preflight lost its exact source/anchor/side");
          return allow ? uint64_t{90} + prepared : 0;
        },
        [&](uint64_t) {
          ++committed;
          return true;
        },
        [] { return true; });
    Grid tile_host;
    tile_host.Width(240);
    tile_host.Height(600);
    tile_host.Children().Append(sidebar.Root());
    owner.value.Content(tile_host);
    PumpUntil(
        [&] {
          return sidebar.Root().IsLoaded() &&
                 sidebar.essentials_.ActualWidth() > 8 &&
                 sidebar.essentials_.ActualHeight() >= 52;
        },
        "Essential placement requires a measured grid");
    sidebar.drag_ =
        SidebarSpaces::Drag{"ordinary-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 8};
    SidebarSpaces::DropIntent drop{"essential-a",
                                   "profile-a",
                                   {0, 0, 100, 52},
                                   false,
                                   true,
                                   false,
                                   0,
                                   PinnedTabPlacement::kBefore,
                                   2};
    Check(sidebar.EssentialPreviewIDs(drop) ==
              std::vector<std::string>{"essential-a", "essential-b",
                                       "ordinary-a"},
          "A new Essential did not append after the existing tiles");
    auto after = drop;
    after.after = true;
    after.operation = PinnedTabPlacement::kAfter;
    Check(sidebar.EssentialPreviewIDs(after) ==
              std::vector<std::string>{"essential-a", "essential-b",
                                       "ordinary-a"},
          "An incoming Essential used a hovered tile edge instead of append");
    sidebar.drag_->id = "essential-a";
    auto existing = drop;
    existing.anchor = "essential-b";
    Check(sidebar.EssentialPreviewIDs(existing) ==
              std::vector<std::string>{"essential-a", "essential-b"},
          "Existing Essential before-slot order changed");
    existing.operation = PinnedTabPlacement::kAfter;
    Check(sidebar.EssentialPreviewIDs(existing) ==
              std::vector<std::string>{"essential-b", "essential-a"},
          "An existing Essential cannot reorder to the final slot");
    Check(sidebar.EssentialPreviewIDs(std::nullopt) ==
              std::vector<std::string>{"essential-b"},
          "Lifted Essential still occupies its original grid slot");
    sidebar.Root().UpdateLayout();
    const auto grid = sidebar.RowBounds(sidebar.essentials_);
    sidebar.drag_->areas.push_back({PinnedTabPlacement::kEssentials, grid});
    sidebar.drag_->placements.push_back(
        {PinnedTabPlacement::kEssentials, {}, 95});
    const float boundary = grid.X + (grid.Width + 8) / 2;
    const auto left_slot = sidebar.ResolveDrop({boundary - 0.5f, grid.Y + 26});
    const auto right_slot = sidebar.ResolveDrop({boundary, grid.Y + 26});
    Check(left_slot && left_slot->tile && left_slot->anchor == "essential-b" &&
              left_slot->operation == PinnedTabPlacement::kBefore &&
              right_slot && right_slot->tile &&
              right_slot->anchor == "essential-b" && right_slot->after &&
              right_slot->anchor_ticket == 7 && right_slot->ticket == 0 &&
              right_slot->operation == PinnedTabPlacement::kAfter,
          "Existing Essential floor-slot boundary lost anchored before/after "
          "order");
    Check(sidebar.EssentialPreviewIDs(right_slot) ==
                  std::vector<std::string>{"essential-b", "essential-a"} &&
              sidebar.DragCueChangesPlacement(*right_slot),
          "Left-to-right Essential preview lost its actual reorder intent");
    sidebar.drag_->id = "essential-b";
    const auto reverse_slot =
        sidebar.ResolveDrop({boundary - 0.5f, grid.Y + 26});
    const auto unchanged_tail = sidebar.ResolveDrop({boundary, grid.Y + 26});
    Check(reverse_slot && reverse_slot->anchor == "essential-a" &&
              !reverse_slot->after && reverse_slot->anchor_ticket == 2 &&
              reverse_slot->ticket == 0 &&
              reverse_slot->operation == PinnedTabPlacement::kBefore &&
              sidebar.EssentialPreviewIDs(reverse_slot) ==
                  std::vector<std::string>{"essential-b", "essential-a"} &&
              sidebar.DragCueChangesPlacement(*reverse_slot),
          "Right-to-left Essential preview lost its anchored reorder");
    Check(unchanged_tail && unchanged_tail->anchor == "essential-a" &&
              unchanged_tail->operation == PinnedTabPlacement::kAfter &&
              sidebar.EssentialPreviewIDs(unchanged_tail) ==
                  std::vector<std::string>{"essential-a", "essential-b"} &&
              !sidebar.DragCueChangesPlacement(*unchanged_tail),
          "The already-last Essential gained a no-op tail cue");
    owner.value.Content(application_host);
    PumpUntil([&] { return !sidebar.Root().IsLoaded(); },
              "Essential placement grid did not unload");
    tile_host.Children().Clear();
    sidebar.drag_->areas.clear();
    sidebar.drag_->placements.clear();
    sidebar.drag_->id = "essential-b";
    SidebarSpaces::DropIntent cue;
    cue.operation = PinnedTabPlacement::kEssentials;
    Check(!sidebar.DragCueChangesPlacement(cue),
          "The last Essential still shows an equivalent append cue");
    sidebar.drag_->id = "essential-a";
    cue.anchor = "essential-b";
    cue.operation = PinnedTabPlacement::kBefore;
    Check(!sidebar.DragCueChangesPlacement(cue),
          "An unchanged adjacent Essential edge still shows a cue");
    cue.operation = PinnedTabPlacement::kAfter;
    Check(sidebar.DragCueChangesPlacement(cue),
          "A real Essential reorder lost its destination cue");
    sidebar.drag_->id = "folder-tab";
    cue.operation = PinnedTabPlacement::kFolderFirst;
    cue.anchor = "folder-a";
    Check(!sidebar.DragCueChangesPlacement(cue),
          "An unchanged first folder child still shows a cue");
    sidebar.drag_->batch_epoch = 1;
    Check(sidebar.DragCueChangesPlacement(cue),
          "The grabbed member suppressed a mixed batch cue");
    sidebar.drag_->batch_epoch = 0;
    sidebar.drag_->id = "pin-a";
    cue.operation = PinnedTabPlacement::kBeforeFolder;
    Check(!sidebar.DragCueChangesPlacement(cue),
          "A pin already beside its folder gained a cue");
    cue.operation = PinnedTabPlacement::kPins;
    Check(sidebar.DragCueChangesPlacement(cue),
          "Appending after the last folder was mistaken for a no-op");
    cue.operation = PinnedTabPlacement::kTabs;
    Check(sidebar.DragCueChangesPlacement(cue),
          "A real Pin-to-Tabs transfer was mistaken for a no-op");
    sidebar.drag_->id = "ordinary-a";
    Check(!sidebar.DragCueChangesPlacement(cue),
          "The only ordinary tab still shows an equivalent append cue");
    auto ready = sidebar.PrepareDrop(drop);
    Check(ready && ready->ticket == 91 && prepared == 1 && committed == 0,
          "Read-only hover did not prepare exactly once or mutated the model");
    drop.bounds.X = 4;
    Check(sidebar.PrepareDrop(drop).has_value() && prepared == 1,
          "Pointer pixels caused repeated Workspace preflight");
    drop.operation = PinnedTabPlacement::kAfter;
    drop.after = true;
    Check(sidebar.PrepareDrop(drop).has_value() && prepared == 2,
          "Changing logical insertion side did not refresh preflight");
    allow = false;
    drop.anchor_ticket = 7;
    Check(
        !sidebar.PrepareDrop(drop) && prepared == 3 && committed == 0,
        "Refused/stale target remained a valid cue or committed during hover");
    sidebar.drag_->started = true;
    sidebar.controls_[5].root.Opacity(0);
    Grid shifted;
    shifted.Width(123);
    sidebar.ShiftDragElement(shifted, 0, -40, 80);
    auto& width = sidebar.drag_->shifted.back();
    Check(width.width == 123 && width.measured_width == 123 &&
              width.width_target == 80,
          "Source-slot lift lost the original or requested width");
    const auto first_motion = width.width_motion;
    sidebar.ShiftDragElement(shifted, 0, -40, 80);
    Check(width.width_motion == first_motion,
          "An unchanged width target restarted its size animation");
    sidebar.ShiftDragElement(shifted, 0, -40, 90);
    Check(width.width_target == 90 &&
              (!first_motion || width.width_motion != first_motion),
          "A changed width target retained the old size animation");
    sidebar.CancelDrag();
    sidebar.StopReturningMotion();
    Check(shifted.Width() == 123 && shifted.Translation().y == 0 &&
              sidebar.controls_[5].root.Opacity() == 1 && committed == 0,
          "Cancellation did not restore original rows or changed persistent "
          "state");
    sidebar.EndDrag();

    // Exercise the actual queued cancellation; fixture state is not native
    // input.
    const auto queue = sidebar.viewport_.DispatcherQueue();
    const auto drain_cancellation = [&] {
      const auto done = std::make_shared<bool>(false);
      Check(queue.TryEnqueue([done] { *done = true; }),
            "The drag cancellation queue barrier was refused");
      PumpUntil([&] { return *done; });
    };
    sidebar.drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 20};
    sidebar.QueueUnreleasedDragCancellation();
    Check(sidebar.drag_ && !sidebar.drag_->canceled &&
              !sidebar.drag_->released && committed == 0,
          "A queued up-state cancellation fabricated release or ran early");
    // State after the matching real release; no event, point or drop is
    // supplied.
    sidebar.drag_->released = true;
    drain_cancellation();
    Check(sidebar.drag_ && sidebar.drag_->serial == 20 &&
              sidebar.drag_->released && !sidebar.drag_->canceled &&
              committed == 0,
          "An old cancellation retired the matching released gesture");
    sidebar.EndDrag(false);
    drain_cancellation();

    sidebar.drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 21};
    sidebar.drag_->started = true;
    sidebar.drag_->source_opacity = sidebar.controls_[2].root.Opacity();
    sidebar.drag_->essential_group_height = sidebar.essentials_group_.Height();
    sidebar.controls_[2].root.Opacity(sidebar.drag_->source_opacity * 0.35);
    sidebar.preview_.Visibility(Visibility::Visible);
    const auto previous_hide = sidebar.hide_drag_overlay_;
    const auto reentry = std::make_shared<std::pair<unsigned, bool>>(0, true);
    sidebar.hide_drag_overlay_ = [&sidebar, reentry] {
      ++reentry->first;
      reentry->second &= sidebar.drag_ && sidebar.drag_->finishing;
      sidebar.QueueUnreleasedDragCancellation();
    };
    sidebar.QueueUnreleasedDragCancellation();
    try {
      drain_cancellation();
    } catch (...) {
      sidebar.hide_drag_overlay_ = previous_hide;
      throw;
    }
    sidebar.hide_drag_overlay_ = previous_hide;
    Check(reentry->first > 0 && reentry->second,
          "Decorative teardown reentered a cancellation without finishing "
          "ownership");
    Check(!sidebar.drag_ && sidebar.controls_[2].root.Opacity() == 1 &&
              sidebar.preview_.Visibility() == Visibility::Collapsed &&
              committed == 0,
          "An unreleased gesture did not cancel and restore its source");

    sidebar.drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 22};
    sidebar.QueueUnreleasedDragCancellation();
    sidebar.drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 23};
    drain_cancellation();
    Check(sidebar.drag_ && sidebar.drag_->serial == 23 &&
              !sidebar.drag_->canceled && !sidebar.drag_->released &&
              committed == 0,
          "A stale cancellation retired a replacement gesture");
    sidebar.EndDrag(false);

    auto retired = std::make_unique<SidebarSpaces>(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    retired->drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 24};
    const auto retired_lifetime = std::weak_ptr<int>(retired->lifetime_);
    retired->QueueUnreleasedDragCancellation();
    retired.reset();
    drain_cancellation();
    Check(retired_lifetime.expired() && committed == 0,
          "Queued cancellation outlived its owner or committed a placement");

    auto retiring = std::make_unique<SidebarSpaces>(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    retiring->drag_ =
        SidebarSpaces::Drag{"pin-a", 1, {10, 10}, {0, 0, 200, 37}, 71, 25};
    retiring->drag_->started = true;
    const auto retiring_lifetime = std::weak_ptr<int>(retiring->lifetime_);
    // Expire this temporary owner during teardown, keeping its storage valid.
    retiring->hide_drag_overlay_ = [self = retiring.get()] {
      self->lifetime_.reset();
    };
    retiring->QueueUnreleasedDragCancellation();
    drain_cancellation();
    Check(retiring_lifetime.expired() && retiring->drag_ &&
              retiring->drag_->canceled && retiring->drag_->finishing &&
              committed == 0,
          "Cancellation continued its final teardown after owner retirement");
    retiring.reset();
    drain_cancellation();

    // Construction/state checks only: real animated DP sampling needs layout.
    Grid automatic;
    SidebarSpaces::DragShift automatic_width{automatic, NAN, 120};
    SidebarSpaces::SpringWidth(automatic_width, 80, 80, false);
    Check(automatic.Width() == 80 && !automatic_width.width_motion,
          "Immediate width retained an animation or lost its endpoint");
    SidebarSpaces::SpringWidth(automatic_width, automatic_width.width,
                               automatic_width.measured_width, false);
    Check(std::isnan(automatic.Width()) && !automatic_width.width_motion,
          "Restoring automatic width converted stretch into a fixed width");
    using namespace Microsoft::UI::Xaml::Media::Animation;
    Storyboard samples;
    SidebarSpaces::AppendSizeSpring(samples, automatic, L"Width", 123, 0);
    const auto curve =
        samples.Children().GetAt(0).as<DoubleAnimationUsingKeyFrames>();
    Check(curve.KeyFrames().Size() == 31 &&
              curve.KeyFrames().GetAt(0).Value() == 123 &&
              curve.KeyFrames().GetAt(30).Value() == 0,
          "Shared size spring lost its bounded start/end samples");
    for (const auto& frame : curve.KeyFrames())
      Check(std::isfinite(frame.Value()) && frame.Value() >= 0,
            "Size spring produced an invalid dimension near zero");

    const SidebarRowDisplay folder_only[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kFolder, "folder-a", L"Folder", L"", false, false,
         false},
        {SidebarRowKind::kFolderTab, "folder-tab", L"Folder tab", L"", false,
         false, true, "profile-a"},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
        {SidebarRowKind::kRegular, "ordinary-a", L"Ordinary", L"", true, false,
         false, "profile-a"},
    };
    HWND download_owner = nullptr;
    check_hresult(
        owner.value.as<::IWindowNative>()->get_WindowHandle(&download_owner));
    unsigned transfer_actions = 0;
    DownloadViews peek(style, download_owner,
                       [&](auto, auto) { ++transfer_actions; });
    Grid geometry_host;
    geometry_host.Width(240);
    geometry_host.Height(600);
    const auto restore_host = [&] {
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !geometry_host.IsLoaded() &&
                   !sidebar.Root().IsLoaded();
          },
          "Mounted drag placement fixture did not unload");
    };
    try {
      geometry_host.Children().Append(sidebar.Root());
      owner.value.Content(geometry_host);
      sidebar.Update(folder_only, targets, [](auto, auto) {});
      PumpUntil(
          [&] {
            return geometry_host.IsLoaded() && sidebar.Root().IsLoaded() &&
                   sidebar.Root().XamlRoot() && sidebar.rows_.ActualWidth() > 0;
          },
          "Mounted drag placement fixture did not complete layout");
      const SidebarRowDisplay empty_pins[] = {folder_only[0], folder_only[3],
                                              folder_only[4], folder_only[5]};
      sidebar.Update(empty_pins, targets, [](auto, auto) {});
      sidebar.Root().UpdateLayout();
      const auto empty_essentials =
          sidebar.RowBounds(sidebar.essentials_group_);
      const auto empty_heading = sidebar.RowBounds(sidebar.heading_row_);
      Check(empty_essentials.Height == 52 &&
                sidebar.RowBounds(sidebar.empty_essentials_).Height == 52,
            "Empty Essentials does not reserve one normal tile height");
      const auto divider = sidebar.controls_[1].root;
      const auto new_tab = sidebar.controls_[2].drop_target;
      using Controls::Primitives::LayoutInformation;
      const auto divider_slot = LayoutInformation::GetLayoutSlot(divider);
      const auto new_tab_slot = LayoutInformation::GetLayoutSlot(new_tab);
      const auto reserved_height = sidebar.pins_end_.ActualHeight();
      const SidebarRowDisplay first_pin[] = {folder_only[0], rows[2],
                                             folder_only[3], folder_only[4],
                                             folder_only[5]};
      sidebar.Update(first_pin, targets, [](auto, auto) {});
      sidebar.Root().UpdateLayout();
      Check(sidebar.controls_[2].root == divider &&
                sidebar.controls_[3].drop_target == new_tab &&
                sidebar.controls_[1].root.ActualHeight() > 0 &&
                reserved_height >= sidebar.controls_[1].root.ActualHeight() &&
                LayoutInformation::GetLayoutSlot(divider).Y == divider_slot.Y &&
                LayoutInformation::GetLayoutSlot(new_tab).Y == new_tab_slot.Y,
            "The first Pin changed the reserved divider or New Tab position");
      sidebar.Update(folder_only, targets, [](auto, auto) {});
      sidebar.Root().UpdateLayout();
      uint32_t slot_index = 0, folder_index = 0;
      Check(sidebar.pins_end_slot_ && sidebar.pins_end_slot_.Height() == 0 &&
                sidebar.pins_end_ && sidebar.pins_end_.Height() == 12 &&
                Automation::AutomationProperties::GetName(sidebar.pins_end_) ==
                    L"End of Pins" &&
                sidebar.rows_.Children().IndexOf(sidebar.pins_end_slot_,
                                                 slot_index) &&
                sidebar.rows_.Children().IndexOf(sidebar.controls_[1].button,
                                                 folder_index) &&
                slot_index > folder_index + 1 &&
                sidebar.last_.size() == std::size(folder_only),
            "Root-Pins append region must follow the whole folder block");
      // Give the real ScrollViewer an extent without resizing its outer owner.
      sidebar.list_content_.MinHeight(800);
      sidebar.Root().UpdateLayout();
      const auto check_row_motion = [&](bool normal) {
        using Microsoft::UI::Xaml::Media::Animation::RepositionThemeTransition;
        for (const auto& panel :
             {sidebar.rows_.as<Panel>(), sidebar.essentials_.as<Panel>()}) {
          const auto transitions = panel.ChildrenTransitions();
          if (normal && SidebarAnimationsEnabled()) {
            Check(transitions.Size() == 1 &&
                      transitions.GetAt(0).try_as<RepositionThemeTransition>(),
                  "Normal row/grid reposition did not resume");
          } else {
            Check(transitions.Size() == 0,
                  "Implicit reposition competed with owned drag/return motion");
          }
        }
        Check(sidebar.content_.ChildrenTransitions().Size() == 0,
              "Drag motion added a transition to the fixed content hierarchy");
      };
      sidebar.ApplyRowMotion();
      check_row_motion(true);
      const auto ordinary = sidebar.RowBounds(sidebar.controls_[5].root);
      sidebar.drag_ = SidebarSpaces::Drag{
          "ordinary-a", 1, {ordinary.X, ordinary.Y}, ordinary, 71, 9};
      sidebar.drag_->source_control = make_weak(sidebar.controls_[5].button);
      sidebar.drag_->source_kind = sidebar.last_[5].kind;
      sidebar.drag_->source_ticket = sidebar.last_[5].ticket;
      sidebar.drag_->placements.push_back({PinnedTabPlacement::kPins, {}, 90});
      sidebar.ApplyRowMotion();
      check_row_motion(true);
      sidebar.StartDragRow(5);
      Check(SameVisualValue(sidebar.controls_[5].root.Opacity(), 0.35) &&
                sidebar.drag_->shifted.empty() &&
                sidebar.RowBounds(sidebar.controls_[5].root) == ordinary,
            "The muted source lost its reserved slot or moved other rows");
      const auto retained_source = sidebar.controls_[5].root;
      const auto drag_serial = sidebar.drag_->serial;
      std::vector<SidebarRowDisplay> publication(
          folder_only, folder_only + std::size(folder_only));
      for (const auto title :
           {L"Ordinary updated", L"Ordinary updated again"}) {
        publication[5].title = title;
        sidebar.Update(publication, targets, [](auto, auto) {});
        Check(sidebar.drag_ && sidebar.drag_->serial == drag_serial &&
                  sidebar.controls_[5].root == retained_source &&
                  sidebar.last_[5].title == title &&
                  SameVisualValue(retained_source.Opacity(), 0.35),
              "An in-drag publication replaced or compounded the muted source");
      }
      check_row_motion(false);
      sidebar.ApplyRowMotion();
      check_row_motion(false);
      sidebar.Root().UpdateLayout();
      const auto end = sidebar.RowBounds(sidebar.pins_end_);
      std::printf(
          "AVEN_SIDEBAR_PINS_END x=%.17g y=%.17g width=%.17g height=%.17g "
          "end_width=%.17g end_height=%.17g end_actual_width=%.17g "
          "end_actual_height=%.17g slot_width=%.17g slot_height=%.17g "
          "slot_actual_width=%.17g slot_actual_height=%.17g loaded=%u "
          "rooted=%u\n",
          end.X, end.Y, end.Width, end.Height, sidebar.pins_end_.Width(),
          sidebar.pins_end_.Height(), sidebar.pins_end_.ActualWidth(),
          sidebar.pins_end_.ActualHeight(), sidebar.pins_end_slot_.Width(),
          sidebar.pins_end_slot_.Height(), sidebar.pins_end_slot_.ActualWidth(),
          sidebar.pins_end_slot_.ActualHeight(),
          static_cast<unsigned>(sidebar.Root().IsLoaded()),
          static_cast<unsigned>(!!sidebar.Root().XamlRoot()));
      Check(end.Width > 0 && end.Height == 12,
            "The actual root-Pins append element has no measured bounds");
      const auto point = Windows::Foundation::Point{end.X + end.Width / 2,
                                                    end.Y + end.Height / 2};
      // The last visible child extends the root edge over the end marker.
      // Verify the anchored placement and the bare marker independently.
      const auto anchored = sidebar.ResolveDrop(point);
      const auto child_frame = sidebar.drag_->targets[2];
      Check(anchored &&
                anchored->operation == PinnedTabPlacement::kAfterFolder &&
                anchored->anchor == "folder-a" && anchored->after &&
                anchored->anchor_ticket == sidebar.last_[1].ticket &&
                anchored->priority == 2 && !anchored->area &&
                anchored->bounds.Height == 2 &&
                anchored->bounds.Y == child_frame.Y + child_frame.Height + 1.5f,
            "A visible last child lost the root edge after its parent folder");
      sidebar.drag_->targets[2] = {};
      const auto root_pin = sidebar.ResolveDrop(point);
      sidebar.drag_->targets[2] = child_frame;
      Check(root_pin && !root_pin->area && root_pin->anchor.empty() &&
                root_pin->priority == 1 &&
                root_pin->operation == PinnedTabPlacement::kPins &&
                root_pin->ticket == 90 && root_pin->bounds.Height == 2 &&
                root_pin->bounds.Y == end.Y + end.Height / 2 - 1,
            "The actual post-folder root-Pins end region lost its semantic "
            "insertion target");
      const auto folder = sidebar.RowBounds(sidebar.controls_[1].button);
      const auto folder_drop = sidebar.ResolveDrop(
          {folder.X + folder.Width / 2, folder.Y + folder.Height / 2});
      const auto child = sidebar.RowBounds(sidebar.controls_[2].root);
      const auto child_drop = sidebar.ResolveDrop(
          {child.X + child.Width / 2, child.Y + child.Height / 2});
      Check(folder_drop && folder_drop->anchor == "folder-a" &&
                folder_drop->operation == PinnedTabPlacement::kFolderFirst &&
                child_drop && child_drop->anchor == "folder-tab",
            "Root-Pins end destination replaced a folder or child target");

      // Direct released-state projection does not present a native ghost.
      const bool was_released = sidebar.drag_->released;
      sidebar.drag_->released = true;
      bool geometry_changed = false;
      Check(sidebar.ProjectDragRows(&geometry_changed) && geometry_changed,
            "The lifted drag has no current geometry projection");
      const auto baseline_folder = sidebar.drag_->targets[1];
      const auto fixed_essentials = sidebar.drag_->areas[0].bounds;
      const auto visual_folder = sidebar.RowBounds(sidebar.controls_[1].button);
      sidebar.list_viewport_.Translation({0, 19, 0});
      sidebar.Root().UpdateLayout();
      Check(sidebar.RowBounds(sidebar.controls_[1].button).Y ==
                    visual_folder.Y + 19 &&
                sidebar.ProjectDragRows(&geometry_changed) &&
                !geometry_changed &&
                sidebar.drag_->targets[1].Y == baseline_folder.Y,
            "Own list reflow Translation entered logical drop slots");
      sidebar.list_viewport_.Translation({0, 0, 0});
      sidebar.space_offset_.X(7);
      Check(sidebar.ProjectDragRows(&geometry_changed) && geometry_changed &&
                sidebar.drag_->targets[1].X == baseline_folder.X + 7 &&
                sidebar.drag_->areas[0].bounds.X == fixed_essentials.X + 7,
            "Logical projection discarded legitimate containing-Space motion");
      sidebar.space_offset_.X(0);
      Check(sidebar.scroll_.ScrollableHeight() > 11 &&
                sidebar.scroll_.ChangeView(nullptr, 11.0, nullptr, true),
            "The real list has no usable scroll extent");
      PumpUntil([&] { return sidebar.scroll_.VerticalOffset() == 11; });
      sidebar.Root().UpdateLayout();
      const bool scroll_projected = sidebar.ProjectDragRows();
      try {
        Check(scroll_projected &&
                  sidebar.drag_->targets[1].Y == baseline_folder.Y - 11 &&
                  sidebar.drag_->areas[0].bounds.Y == fixed_essentials.Y &&
                  sidebar.drag_->areas[0].bounds.Height ==
                      fixed_essentials.Height,
              "Real scrolling moved fixed Essentials or retained stale row "
              "slots");
      } catch (...) {
        const auto* drag = sidebar.drag_ ? &*sidebar.drag_ : nullptr;
        const bool folder = drag && drag->targets.size() > 1;
        const bool area = drag && !drag->areas.empty();
        std::printf(
            "AVEN_SIDEBAR_SCROLL_OPERANDS projected=%u drag=%u targets=%zu "
            "areas=%zu folder_y=%.17g expected_folder_y=%.17g "
            "essentials_y=%.17g expected_essentials_y=%.17g "
            "essentials_height=%.17g expected_essentials_height=%.17g\n",
            static_cast<unsigned>(scroll_projected),
            static_cast<unsigned>(!!drag), drag ? drag->targets.size() : 0,
            drag ? drag->areas.size() : 0, folder ? drag->targets[1].Y : NAN,
            baseline_folder.Y - 11, area ? drag->areas[0].bounds.Y : NAN,
            fixed_essentials.Y, area ? drag->areas[0].bounds.Height : NAN,
            fixed_essentials.Height);
        std::fflush(stdout);
        throw;
      }
      const auto projected_folder = sidebar.drag_->targets[1];
      Check(sidebar.ProjectDragRows(&geometry_changed) && !geometry_changed &&
                sidebar.drag_->targets[1].Y == projected_folder.Y &&
                sidebar.drag_->generation == 71 && sidebar.drag_->serial == 9 &&
                sidebar.drag_->placements[0].ticket == 90,
            "Unchanged geometry drifted or replaced captured drag authority");
      Check(sidebar.scroll_.ChangeView(nullptr, 0.0, nullptr, true),
            "The real list refused its original scroll offset");
      PumpUntil([&] { return sidebar.scroll_.VerticalOffset() == 0; });
      sidebar.Root().UpdateLayout();
      Check(sidebar.ProjectDragRows() &&
                sidebar.drag_->targets[1].Y == baseline_folder.Y,
            "Returning scroll geometry accumulated a projection offset");
      sidebar.drag_->released = was_released;

      const auto original_height = sidebar.drag_->essential_group_height;
      const auto prepared_before_preview = prepared;
      std::optional<SidebarSpaces::DropIntent> tile_intent =
          SidebarSpaces::DropIntent{{},
                                    {},
                                    fixed_essentials,
                                    false,
                                    true,
                                    true,
                                    91,
                                    PinnedTabPlacement::kEssentials};
      sidebar.PreviewEssentials(tile_intent);
      Check(sidebar.DragActive() && tile_intent &&
                tile_intent->bounds.Height == 52 &&
                sidebar.essentials_group_.ActualHeight() ==
                    empty_essentials.Height &&
                sidebar.drag_->targets[1].Y == baseline_folder.Y &&
                prepared == prepared_before_preview && committed == 0,
            "The first Essential preview changed the reserved footprint, "
            "list target or placement authority");
      const auto heading_element = sidebar.heading_row_.as<FrameworkElement>();
      const auto heading_shift =
          std::ranges::find(sidebar.drag_->shifted, heading_element,
                            &SidebarSpaces::DragShift::element);
      Check(heading_shift == sidebar.drag_->shifted.end() &&
                std::ranges::find(sidebar.drag_->shifted,
                                  sidebar.list_viewport_.as<FrameworkElement>(),
                                  &SidebarSpaces::DragShift::element) ==
                    sidebar.drag_->shifted.end() &&
                sidebar.RowBounds(sidebar.heading_row_) == empty_heading,
            "The first Essential preview moved the heading or list");
      sidebar.PreviewEssentials(tile_intent);
      Check(sidebar.DragActive(),
            "An unchanged logical preview canceled the drag");
      const auto same_heading =
          std::ranges::find(sidebar.drag_->shifted, heading_element,
                            &SidebarSpaces::DragShift::element);
      Check(same_heading == sidebar.drag_->shifted.end() &&
                sidebar.essentials_group_.ActualHeight() ==
                    empty_essentials.Height &&
                sidebar.RowBounds(sidebar.heading_row_) == empty_heading,
            "An unchanged first-tile preview introduced heading reflow");
      sidebar.drag_->threshold_crossed = true;
      sidebar.drag_->geometry_refreshing = true;
      sidebar.ProcessDragInput({{10, 20}, false});
      sidebar.ProcessDragInput({{30, 40}, false});
      Check(sidebar.drag_->pending_input &&
                !sidebar.drag_->pending_input->release &&
                sidebar.drag_->pending_input->point.X == 30 &&
                sidebar.drag_->pending_input->point.Y == 40 &&
                !sidebar.drag_->input_queued &&
                sidebar.TabClickBlocked("ordinary-a"),
            "Busy layout did not retain only the latest real-point request");
      sidebar.drag_->released = true;
      sidebar.ProcessDragInput({{50, 60}, true, true});
      sidebar.ProcessDragInput({{70, 80}, false});
      sidebar.RememberDragInput({{90, 100}, true, false});
      Check(sidebar.drag_->pending_input &&
                sidebar.drag_->pending_input->release &&
                sidebar.drag_->pending_input->alt &&
                sidebar.drag_->pending_input->point.X == 50 &&
                sidebar.drag_->pending_input->point.Y == 60 &&
                sidebar.drag_->generation == 71 && sidebar.drag_->serial == 9 &&
                committed == 0,
            "A later move/release replaced the first release or mutated Core");
      sidebar.EndDrag();
      Check(sidebar.returning_.empty(),
            "Canceling the first-tile preview introduced return motion");
      sidebar.ApplyRowMotion();
      check_row_motion(sidebar.returning_.empty());
      sidebar.StopReturningMotion();
      sidebar.ApplyRowMotion();
      check_row_motion(true);
      Check(std::isnan(original_height)
                ? std::isnan(sidebar.essentials_group_.Height())
                : sidebar.essentials_group_.Height() == original_height,
            "Drag teardown did not restore the raw Essentials height");
      const auto self_bounds = sidebar.RowBounds(sidebar.controls_[5].root);
      sidebar.drag_ = SidebarSpaces::Drag{
          "ordinary-a", 1, {self_bounds.X, self_bounds.Y}, self_bounds, 71, 10};
      sidebar.drag_->source_control = make_weak(sidebar.controls_[5].button);
      sidebar.drag_->source_kind = sidebar.last_[5].kind;
      sidebar.drag_->source_ticket = sidebar.last_[5].ticket;
      sidebar.drag_->released = true;
      sidebar.StartDragRow(5);
      const auto self_point =
          Windows::Foundation::Point{self_bounds.X + self_bounds.Width / 2,
                                     self_bounds.Y + self_bounds.Height / 2};
      Check(sidebar.OverDragSourceSlot(self_point),
            "The visible original source slot is not a self-drop dead zone");
      const auto prepared_before_self = prepared;
      sidebar.FinishDragAt(self_point, false);
      Check(!sidebar.drag_ && prepared == prepared_before_self &&
                committed == 0 && sidebar.controls_[5].root.Opacity() == 1,
            "Releasing on the retained source prepared or committed a move");
      // Keep the real divider and New Tab mounted between projections.
      const SidebarRowDisplay with_tiles[] = {
          rows[0], rows[1],        rows[6],        rows[2], rows[3],
          rows[4], folder_only[3], folder_only[4], rows[5]};
      sidebar.Update(with_tiles, targets, [](auto, auto) {});
      PumpUntil([&] {
        return sidebar.controls_[1].root.IsLoaded() &&
               sidebar.controls_[2].root.ActualWidth() > 0;
      });
      const auto source_tile = sidebar.RowBounds(sidebar.controls_[1].root);
      const auto peer_tile = sidebar.RowBounds(sidebar.controls_[2].root);
      const auto grid_height = sidebar.essentials_group_.ActualHeight();
      sidebar.drag_ =
          SidebarSpaces::Drag{"essential-a", 1,  {source_tile.X, source_tile.Y},
                              source_tile,   71, 11};
      sidebar.drag_->source_control = make_weak(sidebar.controls_[1].button);
      sidebar.drag_->source_kind = sidebar.last_[1].kind;
      sidebar.drag_->source_ticket = sidebar.last_[1].ticket;
      sidebar.drag_->released = true;
      sidebar.StartDragRow(1);
      std::optional<SidebarSpaces::DropIntent> tile_destination = drop;
      tile_destination->anchor = "essential-b";
      tile_destination->operation = PinnedTabPlacement::kAfter;
      sidebar.PreviewEssentials(tile_destination);
      Check(SameVisualValue(sidebar.controls_[1].root.Opacity(), 0.35) &&
                sidebar.RowBounds(sidebar.controls_[1].root) == source_tile &&
                sidebar.RowBounds(sidebar.controls_[2].root) == peer_tile &&
                sidebar.essentials_group_.ActualHeight() == grid_height &&
                sidebar.drag_->shifted.empty(),
            "The Essential source reservation moved its cell or peer");
      sidebar.RefreshDragFace(sidebar.last_[1], tile_destination);
      Check(sidebar.drag_->preview_tile == true &&
                sidebar.ghost_face_->root.Opacity() == 1,
            "The muted Essential source changed its opaque floating tile");
      sidebar.FinishDragAt({source_tile.X + source_tile.Width / 2,
                            source_tile.Y + source_tile.Height / 2},
                           false);
      Check(!sidebar.drag_ && prepared == prepared_before_self &&
                committed == 0 && sidebar.controls_[1].root.Opacity() == 1,
            "Essential self release changed placement or failed restoration");
      std::array<std::string, 12> tile_ids;
      for (size_t i = 0; i < tile_ids.size(); ++i)
        tile_ids[i] = "reflow-" + std::to_string(i);
      for (size_t count :
           {size_t{1}, size_t{4}, size_t{8}, size_t{11}, size_t{12}}) {
        std::vector<SidebarRowDisplay> reflow_rows{folder_only[0]};
        std::vector<PinnedSidebarTarget> reflow_targets{{"space-a", 1},
                                                        {"ordinary-a", 6}};
        for (size_t i = 0; i < count; ++i) {
          reflow_rows.push_back({SidebarRowKind::kEssential,
                                 tile_ids[i].c_str(), L"Essential", L"A", false,
                                 false, false, "profile-a"});
          reflow_targets.push_back({tile_ids[i].c_str(), 100 + i});
        }
        reflow_rows.insert(reflow_rows.end(),
                           {folder_only[3], folder_only[4], folder_only[5]});
        sidebar.Update(reflow_rows, reflow_targets, [](auto, auto) {});
        sidebar.Root().UpdateLayout();
        std::vector<Windows::Foundation::Rect> original_tiles;
        for (size_t i = 1; i <= count; ++i)
          original_tiles.push_back(
              sidebar.RowBounds(sidebar.controls_[i].root));
        if (count == 1) {
          Check(sidebar.RowBounds(sidebar.essentials_group_).Height ==
                        empty_essentials.Height &&
                    original_tiles.front().Height == empty_essentials.Height &&
                    sidebar.RowBounds(sidebar.heading_row_) == empty_heading,
                "The first mounted Essential changed the empty footprint or "
                "heading position");
        }
        if (count == 12) {
          const auto grid = sidebar.RowBounds(sidebar.essentials_);
          Check(sidebar.essentials_.ColumnDefinitions().Size() == 4 &&
                    sidebar.essentials_.RowDefinitions().Size() == 3 &&
                    original_tiles.back().Y + original_tiles.back().Height <=
                        grid.Y + grid.Height &&
                    grid.Y + grid.Height <= sidebar.viewport_.ActualHeight(),
                "Twelve Essentials do not fit the three-row four-column grid");
        }
        const size_t source = count == 12 ? 1 : count + 3;
        const auto source_bounds =
            sidebar.RowBounds(sidebar.controls_[source].root);
        sidebar.drag_ = SidebarSpaces::Drag{sidebar.last_[source].id,
                                            1,
                                            {source_bounds.X, source_bounds.Y},
                                            source_bounds,
                                            71,
                                            100 + count};
        sidebar.drag_->source_control =
            make_weak(sidebar.controls_[source].button);
        sidebar.drag_->source_kind = sidebar.last_[source].kind;
        sidebar.drag_->source_ticket = sidebar.last_[source].ticket;
        sidebar.drag_->released = true;
        sidebar.StartDragRow(source);
        std::optional<SidebarSpaces::DropIntent> destination =
            SidebarSpaces::DropIntent{
                {},   {},   {}, false,
                true, true, 95, PinnedTabPlacement::kEssentials};
        sidebar.PreviewEssentials(destination);
        for (size_t index = 0; count < 12 && index < count; ++index) {
          const auto& shifts = sidebar.drag_->shifted;
          const auto shifted =
              std::ranges::find(shifts, sidebar.controls_[index + 1].root,
                                &SidebarSpaces::DragShift::element);
          Check(
              shifted != shifts.end() &&
                  shifted->delay == std::min(140, static_cast<int>(index) * 20),
              "An Essential follower lost its capped stagger");
        }
        const size_t total = count == 12 ? 12 : count + 1;
        const size_t columns = std::min(total, size_t{4});
        const float height =
            static_cast<float>((total - 1) / columns * 60 + 52);
        PumpUntil(
            [&] {
              sidebar.Root().UpdateLayout();
              if (!sidebar.DragActive())
                return false;
              const auto grid = sidebar.RowBounds(sidebar.essentials_);
              const float width = (grid.Width - 8 * (columns - 1)) / columns;
              for (size_t i = 0; i < count; ++i) {
                const auto actual =
                    sidebar.RowBounds(sidebar.controls_[i + 1].root);
                if (std::abs(actual.X - (grid.X + i % columns * (width + 8))) >
                        0.1 ||
                    std::abs(actual.Y - (grid.Y + i / columns * 60)) > 0.1 ||
                    std::abs(actual.Width - width) > 0.1 || actual.Height != 52)
                  return false;
              }
              return sidebar.essentials_group_.ActualHeight() == height;
            },
            "Existing Essentials did not reach their actual preview columns");
        const auto grid = sidebar.RowBounds(sidebar.essentials_);
        const auto slot = total - 1;
        Check(destination &&
                  std::abs(destination->bounds.X -
                           (grid.X +
                            slot % columns *
                                ((grid.Width - 8 * (columns - 1)) / columns +
                                 8))) < 0.1 &&
                  destination->bounds.Y == grid.Y + slot / columns * 60,
              "The next Essential did not reserve the expected column/row");
        if (count == 4 || count == 8) {
          const auto check_shift = [&](float expected) {
            for (const auto& element :
                 {heading_element,
                  sidebar.list_viewport_.as<FrameworkElement>()}) {
              const auto& shifts = sidebar.drag_->shifted;
              const auto shift = std::ranges::find(
                  shifts, element, &SidebarSpaces::DragShift::element);
              Check(shift != shifts.end() && shift->layout_shift_y == expected,
                    "The heading and list lost their shared grid offset");
            }
          };
          check_shift(60);
          std::optional<SidebarSpaces::DropIntent> outside;
          sidebar.PreviewEssentials(outside);
          check_shift(0);
          sidebar.PreviewEssentials(destination);
          check_shift(60);
          if (count == 8)
            sidebar.CancelDrag();
        }
        sidebar.EndDrag(count != 4 && count != 12);
        if (count == 11)
          sidebar.StopReturningMotion();
        PumpUntil(
            [&] {
              sidebar.Root().UpdateLayout();
              for (size_t i = 0; i < count; ++i) {
                const auto root = sidebar.controls_[i + 1].root;
                const auto actual = sidebar.RowBounds(root);
                const auto& original = original_tiles[i];
                if (!std::isnan(root.Width()) ||
                    root.HorizontalAlignment() !=
                        HorizontalAlignment::Stretch ||
                    std::abs(actual.X - original.X) > 0.1 ||
                    std::abs(actual.Y - original.Y) > 0.1 ||
                    std::abs(actual.Width - original.Width) > 0.1)
                  return false;
              }
              return true;
            },
            "Essential cancellation did not restore automatic width/alignment");
        sidebar.StopReturningMotion();
      }
      Grid peek_host, peek_footer;
      peek_host.RowDefinitions().Append(RowDefinition());
      RowDefinition footer_row;
      footer_row.Height({0, GridUnitType::Auto});
      peek_host.RowDefinitions().Append(footer_row);
      TextBox original_focus;
      peek_host.Children().Append(original_focus);
      peek_footer.Height(36);
      peek_footer.Children().Append(peek.Control());
      Grid::SetRow(peek_footer, 1);
      peek_host.Children().Append(peek_footer);
      geometry_host.Children().Append(peek_host);
      peek.MountHover(peek_host, peek_footer);
      peek.BindLibrary([] { return true; }, [] {});
      peek.SetLibraryAvailable(true);
      const DownloadDisplay transfer{
          17, L"fixture.bin", L"Downloading", 0.5, true, true, false, true};
      peek.Update(std::span(&transfer, 1), 13, -1);
      RecentDownloads activity;
      activity.all_paused = true;
      peek.Recent(activity);
      Check(
          !peek.progress_ring_.IsIndeterminate() &&
              peek.controls_[0].status.Text() ==
                  L"Downloading · 13 transfers" &&
              peek.indicator_icon_.Glyph() == icons::FontGlyph(L"pause.fill") &&
              Automation::AutomationProperties::GetName(peek.Control()) ==
                  L"Downloads, 13 in progress" &&
              Automation::AutomationProperties::GetItemStatus(peek.Control()) ==
                  L"All paused, Progress unknown",
          "Unknown all-paused activity must remain legible without spinning");
      activity.all_paused = false;
      peek.Recent(activity);
      peek.Update(std::span(&transfer, 1), 1, 0.5);
      Check(Automation::AutomationProperties::GetItemStatus(peek.Control()) ==
                L"50 percent",
            "Downloads lost its accessible progress status");
      Check(!ToolTipService::GetToolTip(peek.Control()) &&
                Automation::AutomationProperties::GetName(peek.Control()) ==
                    L"Downloads, 1 in progress",
            "Downloads footer lost its accessible name or retained a tooltip");
      PumpUntil([&] {
        return peek_host.IsLoaded() && peek_footer.ActualHeight() == 36;
      });
      original_focus.Focus(FocusState::Programmatic);
      const auto original_footer =
          Controls::Primitives::LayoutInformation::GetLayoutSlot(peek_footer);
      const auto pause = peek.controls_[0].pause;
      const auto pause_view =
          Automation::AutomationProperties::GetAccessibilityView(pause);
      const bool pause_tab_stop = pause.IsTabStop();
      const bool close_tab_stop = peek.close_.IsTabStop();
      const bool library_tab_stop = peek.library_.IsTabStop();
      const Windows::UI::Color popup{255, 35, 39, 46};
      const Windows::UI::Color base{255, 6, 11, 17};
      peek.ApplyTheme(popup, base);
      Check(
          peek.panel_.Background().as<SolidColorBrush>().Color() == popup &&
              std::ranges::all_of(peek.hover_gradient_.GradientStops(),
                                  [&](const auto& stop) {
                                    const auto color = stop.Color();
                                    return color.R == base.R &&
                                           color.G == base.G &&
                                           color.B == base.B;
                                  }) &&
              peek.hover_gradient_.GradientStops().GetAt(0).Color().A == 0 &&
              peek.hover_gradient_.GradientStops().GetAt(1).Color().A ==
                  Byte(0.88) &&
              peek.hover_gradient_.GradientStops().GetAt(2).Color().A ==
                  Byte(0.96),
          "Downloads hover did not separate its browser base from popup fill");
      peek.ShowHover();
      if (SidebarAnimationsEnabled()) {
        Check(peek.hover_motion_.Children().Size() == 2,
              "Downloads hover lost opacity or vertical motion");
        for (const auto& timeline : peek.hover_motion_.Children())
          CheckSpline(timeline, 180, {0, 0}, {0.58f, 1});
        peek.hover_motion_.Pause();
        peek.hover_motion_.SeekAlignedToLastTick(std::chrono::milliseconds(90));
        Check(peek.hover_root_.Opacity() > 0 &&
                  peek.hover_root_.Opacity() < 1 &&
                  peek.hover_offset_.Y() > 0 && peek.hover_offset_.Y() < 10,
              "Downloads hover did not retain an interpolated pose");
        peek.Close();
        const auto generation = peek.hover_motion_generation_;
        const double opacity = peek.hover_root_.Opacity();
        const double offset = peek.hover_offset_.Y();
        Check(!peek.IsOpen() && !peek.hover_root_.IsHitTestVisible(),
              "Interrupted Downloads exit retained action authority");
        peek.ShowHover();
        using namespace Microsoft::UI::Xaml::Media::Animation;
        const auto clocks = peek.hover_motion_.Children();
        Check(peek.IsOpen() && peek.hover_motion_generation_ != generation &&
                  clocks.GetAt(0)
                          .as<DoubleAnimationUsingKeyFrames>()
                          .KeyFrames()
                          .GetAt(0)
                          .Value() == opacity &&
                  clocks.GetAt(1)
                          .as<DoubleAnimationUsingKeyFrames>()
                          .KeyFrames()
                          .GetAt(0)
                          .Value() == offset,
              "Reopened Downloads reused a stale exit or discarded its pose");
      } else {
        Check(!peek.hover_motion_ && peek.hover_root_.Opacity() == 1 &&
                  peek.hover_offset_.Y() == 0,
              "Reduced-motion Downloads hover retained decorative motion");
      }
      PumpUntil(
          [&] {
            return peek.IsOpen() && peek.hover_root_.Opacity() == 1 &&
                   peek.hover_offset_.Y() == 0 &&
                   peek.hover_backdrop_.ActualHeight() > 0;
          },
          "Mounted Downloads hover did not finish opening inline");
      Check(peek.header_.Visibility() == Visibility::Collapsed &&
                peek.library_.Visibility() == Visibility::Collapsed &&
                peek.rows_.Children().Size() == 1 &&
                peek.rows_.Margin() == Thickness{8, 0, 8, 0},
            "Downloads hover retained Flyout chrome or replaced recent rows");
      peek.Invoke(DownloadAction::kPause, transfer.transfer_id);
      const auto backdrop_bottom =
          peek.hover_backdrop_.TransformToVisual(peek_host).TransformPoint(
              {0, static_cast<float>(peek.hover_backdrop_.ActualHeight())});
      Check(peek.hover_backdrop_.Margin().Bottom == 0 &&
                std::abs(backdrop_bottom.Y - peek_host.ActualHeight()) < 0.01,
            "Downloads hover gradient does not reach the window bottom");
      Check(!peek.flyout_.IsOpen() && !peek.page_shield_.visible() &&
                peek.hover_content_.Child() == peek.content_ &&
                peek.controls_[0].pause == pause && transfer_actions == 1 &&
                peek.hover_content_.Margin().Bottom == 36 &&
                Controls::Primitives::LayoutInformation::GetLayoutSlot(
                    peek_footer)
                        .Y == original_footer.Y &&
                Input::FocusManager::GetFocusedElement(peek_host.XamlRoot()) ==
                    original_focus,
            "Inline Downloads lost rows, footer clearance or original focus");
      Check(!peek.DismissFocusedHover() && peek.IsOpen(),
            "Hover stole Escape from the original text field");
      peek.Close();
      const auto masked = [](const UIElement& element) {
        const auto control = element.try_as<Control>();
        return Automation::AutomationProperties::GetAccessibilityView(
                   element) == Automation::Peers::AccessibilityView::Raw &&
               (!control || (control.IsEnabled() && !control.IsTabStop()));
      };
      const bool original_masked = !peek.hover_retiring_ || masked(pause);
      peek.BindLibrary([] { return true; }, [] {});
      Check(!peek.hover_content_.Child() ||
                (peek.header_.Visibility() == Visibility::Collapsed &&
                 peek.library_.Visibility() == Visibility::Collapsed),
            "A capability refresh restored Flyout chrome during hover exit");
      TextBox retiring_field;
      const auto field_view =
          Automation::AutomationProperties::GetAccessibilityView(
              retiring_field);
      const bool field_tab_stop = retiring_field.IsTabStop();
      peek.content_.Children().Append(retiring_field);
      auto refreshed = transfer;
      refreshed.transfer_id = 18;
      peek.Update(std::span(&refreshed, 1), 1, 0.5);
      const auto refreshed_pause = peek.controls_[0].pause;
      const bool refreshed_masked =
          !peek.hover_retiring_ ||
          (masked(refreshed_pause) && masked(retiring_field));
      peek.Invoke(DownloadAction::kPause, transfer.transfer_id);
      PumpUntil(
          [&] {
            return peek.hover_root_.Visibility() == Visibility::Collapsed;
          },
          "Mounted Downloads hover did not retire");
      peek.SetLibraryAvailable(false);
      Check(!peek.IsOpen() && !peek.hover_root_.IsHitTestVisible() &&
                !peek.page_shield_.visible() &&
                peek.panel_.Child() == peek.content_ && original_masked &&
                refreshed_masked &&
                peek.header_.Visibility() == Visibility::Visible &&
                peek.library_.Visibility() == Visibility::Collapsed &&
                peek.close_.IsTabStop() == close_tab_stop &&
                peek.library_.IsTabStop() == library_tab_stop &&
                peek.rows_.Margin() == Thickness{8, 0, 8, 8} &&
                peek.controls_[0].pause == refreshed_pause &&
                Automation::AutomationProperties::GetAccessibilityView(pause) ==
                    pause_view &&
                pause.IsTabStop() == pause_tab_stop &&
                Automation::AutomationProperties::GetAccessibilityView(
                    refreshed_pause) == pause_view &&
                refreshed_pause.IsTabStop() == pause_tab_stop &&
                Automation::AutomationProperties::GetAccessibilityView(
                    retiring_field) == field_view &&
                retiring_field.IsTabStop() == field_tab_stop &&
                peek.hover_accessibility_.empty() && transfer_actions == 1 &&
                !peek.LibraryAvailable() &&
                Input::FocusManager::GetFocusedElement(peek_host.XamlRoot()) ==
                    original_focus,
            "Retired Downloads retained input or lost restored child state");
      peek_host.Margin({0, 0, 0, 8});
      peek_host.UpdateLayout();
      const auto private_footer_before =
          peek_footer.TransformToVisual(geometry_host).TransformPoint({0, 0});
      peek_host.Margin({});
      peek_footer.Margin({0, 0, 0, 8});
      peek_host.UpdateLayout();
      peek.SetLibraryAvailable(true);
      peek.Update({}, 0, -1);
      peek.ApplyTheme({255, 26, 30, 38}, Color(appearance::kPrivateBackground));
      peek.ShowHover();
      PumpUntil(
          [&] {
            return peek.IsOpen() && peek.hover_root_.Opacity() == 1 &&
                   peek.hover_offset_.Y() == 0 &&
                   peek.hover_backdrop_.ActualHeight() > 0;
          },
          "Private-margin Downloads hover did not open");
      Check(
          peek.header_.Visibility() == Visibility::Collapsed &&
              peek.library_.Visibility() == Visibility::Collapsed &&
              peek.rows_.Children().Size() == 1 &&
              peek.rows_.Children().GetAt(0) == peek.empty_ &&
              peek.empty_.Text() == L"No recent downloads" &&
              peek.empty_.Margin() == Thickness{18, 18, 18, 18} &&
              peek.empty_.HorizontalAlignment() ==
                  HorizontalAlignment::Center &&
              peek.empty_.Foreground() == style.secondary(),
          "Empty Downloads hover retained extra text or lost its quiet style");
      const auto private_footer_after =
          peek_footer.TransformToVisual(geometry_host).TransformPoint({0, 0});
      const auto private_backdrop_bottom =
          peek.hover_backdrop_.TransformToVisual(geometry_host)
              .TransformPoint(
                  {0, static_cast<float>(peek.hover_backdrop_.ActualHeight())});
      Check(peek.hover_content_.Margin().Bottom == 44 &&
                std::abs(private_footer_before.Y - private_footer_after.Y) <
                    0.01 &&
                std::abs(private_backdrop_bottom.Y -
                         geometry_host.ActualHeight()) < 0.01,
            "Private Downloads moved the footer or left a bottom-edge gap");
      const DownloadDisplay completed{
          21, L"recent.txt", L"Completed", 1, false, false, false, false};
      peek.Update(std::span(&completed, 1), 0, -1);
      const RecentDownload recent{21, 1000, "example.test", true, false};
      RecentDownloads snapshot;
      snapshot.rows = &recent;
      snapshot.count = 1;
      peek.Recent(snapshot);
      const auto recent_button = peek.controls_[0].open;
      RecentDownloads reply;
      reply.event = RecentDownloads::Event::kTicket;
      reply.token = 21;
      reply.ticket = peek.Recent(reply);
      Check(reply.ticket && !recent_button.IsEnabled() &&
                Automation::AutomationProperties::GetName(recent_button) ==
                    L"recent.txt" &&
                std::wstring_view(peek.controls_[0].status.Text())
                    .ends_with(L"example.test"),
            "Unchecked completion offered Open or lost the source");
      reply.event = RecentDownloads::Event::kInspect;
      reply.identity = "file-identity";
      peek.Recent(reply);
      Check(recent_button.IsEnabled() &&
                Automation::AutomationProperties::GetName(recent_button) ==
                    L"Open recent.txt",
            "Eligible completion did not expose Open");
      peek_host.UpdateLayout();
      PumpUntil(
          [&] {
            return recent_button.IsLoaded() && recent_button.ActualWidth() > 0;
          },
          "Recent download did not mount");
      Check(recent_button.Focus(FocusState::Keyboard),
            "Recent download did not accept keyboard focus");
      Check(peek.DismissFocusedHover() && !peek.IsOpen(),
            "Downloads Escape did not dismiss the focused hover");
      PumpUntil(
          [&] {
            return Input::FocusManager::GetFocusedElement(
                       peek_host.XamlRoot()) == peek.Control();
          },
          "Downloads Escape did not return focus to its footer button");
      Check(!peek.DismissFocusedHover(), "Closed hover consumed Escape twice");
      peek.ShowHover();
      reply.event = RecentDownloads::Event::kTicket;
      reply.identity = nullptr;
      reply.ticket = peek.Recent(reply);
      reply.event = RecentDownloads::Event::kInspect;
      reply.identity = "file-identity";
      peek.Recent(reply);
      Check(recent_button.IsEnabled(),
            "Reopened Downloads failed to restore verified Open");
      reply.event = RecentDownloads::Event::kTicket;
      reply.identity = "replacement";
      Check(!peek.Recent(reply),
            "A different file identity passed the Open check");
      reply.event = RecentDownloads::Event::kMissing;
      peek.Recent(reply);
      Check(!recent_button.IsEnabled() && !recent_button.IsTabStop() &&
                Automation::AutomationProperties::GetName(recent_button) ==
                    L"recent.txt" &&
                Automation::AutomationProperties::GetItemStatus(
                    recent_button) == L"File missing",
            "Missing file retained its Open action");
      peek.Close();
      peek.ShowHover();
      reply.event = RecentDownloads::Event::kInspect;
      reply.identity = "file-identity";
      peek.Recent(reply);
      Check(!recent_button.IsEnabled(),
            "A retired observation enabled Open on a new presentation");
      peek.Close();
      PumpUntil(
          [&] {
            return peek.hover_root_.Visibility() == Visibility::Collapsed;
          },
          "Private-margin Downloads hover did not retire");
      peek.SetLibraryAvailable(false);
    } catch (...) {
      try {
        restore_host();
      } catch (...) {
        // Preserve the original assertion if failure cleanup also fails.
        std::fprintf(stderr, "AVEN_SIDEBAR_GEOMETRY_RESTORE_FAILED\n");
        std::fflush(stderr);
      }
      throw;
    }
    restore_host();
  }

  static void FolderIcons() {
    SidebarStyle style;
    style.Apply({255, 235, 235, 235}, false);
    unsigned actions = 0;
    SidebarSpaces sidebar(
        style, [&](auto, auto, auto) { ++actions; }, [] {}, [] { return true; },
        [](bool) {}, [](const Button&) {}, true, nullptr);
    SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kFolder, "folder-a", L"Folder", L"📁", false, true,
         false},
    };
    const PinnedSidebarTarget targets[] = {{"space-a", 1}, {"folder-a", 2}};
    const auto publish = [&] {
      sidebar.Update(rows, targets, [&](auto, auto) { ++actions; });
    };
    publish();
    const auto button = sidebar.controls_[1].button;
    const auto label = button.Content();
    const auto visual = sidebar.controls_[1].folder_icon;
    const auto fill = visual->fill;
    const auto stroke = visual->front.Stroke();
    const auto resources = button.Resources();
    const auto count = resources.Size();
    const bool tab_stop = button.IsTabStop();
    const auto accessibility =
        Automation::AutomationProperties::GetAccessibilityView(button);
    const auto retained = [&] {
      return sidebar.controls_[1].button == button &&
             button.Content() == label &&
             sidebar.controls_[1].folder_icon == visual &&
             visual->front.Fill() == fill && visual->front.Stroke() == stroke &&
             button.Resources() == resources && resources.Size() == count &&
             button.IsTabStop() == tab_stop &&
             Automation::AutomationProperties::GetAccessibilityView(button) ==
                 accessibility;
    };
    const auto close_value = [](float a, float b) {
      return std::abs(a - b) < 0.001f;
    };
    Check(visual->root.Width() == 22 && visual->root.Height() == 24 &&
              visual->back.Data()
                      .as<PathGeometry>()
                      .Figures()
                      .GetAt(0)
                      .Segments()
                      .Size() == 9 &&
              visual->front.StrokeThickness() == 1.5 &&
              visual->front.StrokeLineJoin() == PenLineJoin::Round &&
              visual->figure.IsClosed() &&
              visual->figure.Segments().Size() == 8 &&
              visual->badge.Children().Size() == 0 &&
              close_value(visual->figure.StartPoint().X, 3.82f) &&
              close_value(visual->figure.StartPoint().Y, 7.2f) &&
              visual->back_stroke.Opacity() == 1 &&
              close_value(visual->mark_projection.Matrix().OffsetY -
                              visual->front_projection.Matrix().OffsetY,
                          2.5f),
          "Closed folder lost the authored front/outline endpoint");
    Inert(visual->root);
    Check(
        Automation::AutomationProperties::GetItemStatus(button) == L"Collapsed",
        "A closed folder must expose its disclosure status");
    rows[1].collapsed = false;
    publish();
    sidebar.SettleFolderIcons();
    Check(Automation::AutomationProperties::GetItemStatus(button) ==
              L"Expanded, 0 pins",
          "An open empty folder must expose its child count");
    Check(retained() && visual->expanded && !visual->motion,
          "Expanded folder did not retain its settled control");
    Check(close_value(visual->figure.StartPoint().X, 7.0f) &&
              close_value(visual->figure.StartPoint().Y, 10.32f) &&
              close_value(visual->top_right.Point2().X, 23.54f) &&
              close_value(visual->top_right.Point2().Y, 11.82f) &&
              visual->back_stroke.Opacity() == 0.75 &&
              visual->back_projection.Matrix().M21 > 0 &&
              visual->mark_projection.Matrix().M21 < 0 &&
              SameVisualValue(visual->front_projection.Matrix().M11, 0.94) &&
              actions == 0,
          "Expanded folder lost its immediate endpoint");
    const std::pair<const wchar_t*, const wchar_t*> symbols[] = {
        {L"💻", L"chevron.left.forwardslash.chevron.right"},
        {L"👨‍💻", L"chevron.left.forwardslash.chevron.right"},
        {L"🔖", L"bookmark.fill"},
        {L"🛠️", L"wrench.and.screwdriver.fill"},
        {L"🔧", L"wrench.and.screwdriver.fill"},
        {L"⚡", L"bolt.fill"},
        {L"⚡️", L"bolt.fill"},
        {L"🎬", L"film"},
        {L"🎵", L"music.note"},
        {L"⭐", L"star.fill"},
        {L"🌟", L"star.fill"},
    };
    for (const auto& [symbol, key] : symbols) {
      rows[1].icon = symbol;
      publish();
      Check(retained() && visual->badge.Children().Size() == 1,
            "Folder badge missing");
      const auto badge = visual->badge.Children().GetAt(0).as<FontIcon>();
      Check(badge.Glyph() == icons::FontGlyph(key, true) &&
                badge.FontSize() == 12,
            "Folder badge lost its shared bold icon");
      Inert(visual->root);
    }
    rows[1].icon = L"🧭";
    rows[1].title = L"Renamed folder";
    publish();
    Check(retained() &&
              sidebar.controls_[1].folder_title.Text() == L"Renamed folder" &&
              visual->badge.Children().GetAt(0).as<TextBlock>().Text() == L"🧭",
          "Custom emoji/name refresh replaced the folder/header");
    const auto mark = visual->badge.Children().GetAt(0);
    style.Apply({255, 255, 255, 255}, true);
    sidebar.ApplyTheme({255, 0, 0, 0});
    Check(retained() && visual->badge.Children().GetAt(0) == mark &&
              visual->fill.Color() == Windows::UI::Color{255, 0, 0, 0} &&
              visual->front.Stroke().as<SolidColorBrush>().Color() ==
                  style.primary().Color() &&
              actions == 0,
          "Folder theme refresh replaced resources or retained stale colors");
    visual->Paint(0.4);
    const auto start = visual->figure.StartPoint();
    const auto projection = visual->mark_projection.Matrix();
    const double source_opacity = visual->back_stroke.Opacity();
    sidebar.SnapshotSpace();
    const auto snapshot = sidebar.outgoing_space_.Child().as<StackPanel>();
    const auto copied_rows = snapshot.Children()
                                 .GetAt(2)
                                 .as<Border>()
                                 .Child()
                                 .as<StackPanel>()
                                 .Children()
                                 .GetAt(0)
                                 .as<StackPanel>();
    // This Space has exactly one folder and no divider. The end slot
    // belongs before a divider, never ahead of the first pin.
    Check(copied_rows.Children().Size() == 1,
          "Folder snapshot did not preserve the single pinned row");
    const auto copy = copied_rows.Children().GetAt(0).as<Button>();
    const auto icon = copy.Content().as<Grid>().Children().GetAt(0).as<Grid>();
    const auto front =
        icon.Children().GetAt(1).as<Microsoft::UI::Xaml::Shapes::Path>();
    const auto back =
        icon.Children().GetAt(0).as<Microsoft::UI::Xaml::Shapes::Path>();
    visual->Paint(0.8);
    Check(copy != button && icon != visual->root && front.Fill() != fill &&
              front.Data().as<PathGeometry>().Figures().GetAt(0).StartPoint() ==
                  start &&
              back.Stroke().Opacity() == source_opacity &&
              icon.Children()
                      .GetAt(2)
                      .RenderTransform()
                      .as<MatrixTransform>()
                      .Matrix() == projection &&
              actions == 0,
          "Outgoing folder did not freeze the current visual independently");
    Inert(snapshot);
    sidebar.CancelMotion();
    Check(retained() && !visual->motion &&
              close_value(visual->figure.StartPoint().X, 7.0f) && actions == 0,
          "Folder motion cancellation did not settle without a command");
  }

  static void DragFaces(OwnedWindow& owner, const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    sidebar.BindOrdinaryTabReorder(
        {}, [] { return true; },
        [] { return Windows::UI::Color{255, 235, 235, 235}; });
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kRegular, "tab-a", L"Tab", L"", true, false, false,
         "profile-a"},
    };
    const PinnedSidebarTarget targets[] = {{"space-a", 1}, {"tab-a", 2}};
    sidebar.Update(rows, targets, [](auto, auto) {});
    sidebar.Root().Measure({240, 600});
    sidebar.Root().Arrange({0, 0, 240, 600});
    sidebar.Root().UpdateLayout();
    sidebar.drag_ =
        SidebarSpaces::Drag{"tab-a", 1, {10, 10}, {0, 0, 220, 37}, 71, 8};
    sidebar.RefreshDragFace(sidebar.last_[1], std::nullopt);
    sidebar.drag_->started = true;
    const auto first = sidebar.ghost_face_->root;
    const auto icon = sidebar.ghost_face_->icon;
    const auto icon_pixels = icon.Child();
    std::puts("sidebar_component=drag_faces_initial_check_before");
    Check(first && first.Opacity() == 1 && !first.OpacityTransition() &&
              sidebar.drag_->preview_tile == false &&
              sidebar.preview_.Child() == first && icon.Width() == 16 &&
              icon.Height() == 16 &&
              sidebar.ghost_face_->icon_offset.X() == 0 &&
              !sidebar.ghost_size_motion_,
          "Initial drag face fades in instead of appearing fully opaque");
    std::puts("sidebar_component=drag_faces_initial_check_after");
    SidebarSpaces::DropIntent drop;
    drop.tile = true;
    std::puts("sidebar_component=drag_faces_tile_refresh_before");
    sidebar.RefreshDragFace(sidebar.last_[1], drop);
    std::puts("sidebar_component=drag_faces_tile_refresh_after");
    Check(sidebar.ghost_face_->root == first &&
              sidebar.preview_.Child() == first &&
              sidebar.ghost_face_->icon == icon &&
              icon.Child() == icon_pixels &&
              sidebar.ghost_face_->icon_target_size == 24 &&
              Grid::GetColumnSpan(icon) == 3 &&
              sidebar.ghost_face_->title.Opacity() == 0 &&
              sidebar.drag_->preview_tile == true && !first.OpacityTransition(),
          "Row-to-tile morph replaced the card/icon or crossfaded two faces");
    const double tile_x = std::max(0.0, (sidebar.ghost_target_width_ - 44) / 2);
    Check(sidebar.ghost_face_->icon_target_x == tile_x &&
              icon.HorizontalAlignment() == HorizontalAlignment::Left,
          "Tile icon endpoint is not centered in its known card geometry");
    const double interrupted_x = sidebar.ghost_face_->icon_offset.X();
    const double interrupted_width = icon.Width();
    sidebar.RefreshDragFace(sidebar.last_[1], std::nullopt);
    if (sidebar.ghost_size_motion_) {
      const auto timelines = sidebar.ghost_size_motion_.Children();
      Check(timelines.Size() == 5 &&
                Storyboard::GetTargetProperty(timelines.GetAt(2)) == L"Width" &&
                Storyboard::GetTargetProperty(timelines.GetAt(4)) == L"X",
            "One card/icon spring clock lost its size or translation tracks");
      const auto width_track =
          timelines.GetAt(2).as<DoubleAnimationUsingKeyFrames>().KeyFrames();
      const auto x_track =
          timelines.GetAt(4).as<DoubleAnimationUsingKeyFrames>().KeyFrames();
      Check(
          width_track.Size() == 31 && x_track.Size() == 31 &&
              width_track.GetAt(0).as<LinearDoubleKeyFrame>().Value() ==
                  interrupted_width &&
              x_track.GetAt(0).as<LinearDoubleKeyFrame>().Value() ==
                  interrupted_x &&
              width_track.GetAt(30).as<LinearDoubleKeyFrame>().Value() == 16 &&
              x_track.GetAt(30).as<LinearDoubleKeyFrame>().Value() == 0,
          "Interrupted icon morph restarted from an endpoint instead of its "
          "effective values");
    }
    sidebar.MorphGhost(220, 37, false);
    Check(!sidebar.ghost_size_motion_ && icon.Width() == 16 &&
              icon.Height() == 16 &&
              sidebar.ghost_face_->icon_offset.X() == 0 &&
              !sidebar.ghost_face_->title.OpacityTransition(),
          "Immediate/reduced-motion icon morph retained a clock or stale "
          "endpoint");
    Check(sidebar.ghost_face_->root == first &&
              sidebar.ghost_face_->icon == icon &&
              icon.Child() == icon_pixels &&
              sidebar.ghost_face_->icon_target_size == 16 &&
              Grid::GetColumnSpan(icon) == 3 &&
              sidebar.ghost_face_->title.Opacity() == 1,
          "Tile-to-row morph replaced its icon or lost the label endpoint");
    Inert(first);
    sidebar.CancelDrag();
    sidebar.EndDrag(false);
    Check(!sidebar.drag_ && !sidebar.ghost_face_ && !sidebar.preview_.Child() &&
              sidebar.preview_.Visibility() == Visibility::Collapsed,
          "Refused/canceled drag retained its inert face");
    const auto cue_canvas = sidebar.drag_overlay_;
    const auto cue_clip = cue_canvas.Clip();
    const auto cue_z = Canvas::GetZIndex(cue_canvas);
    uint32_t cue_index = 0;
    Check(sidebar.viewport_.Children().IndexOf(cue_canvas, cue_index),
          "The original cue canvas is not in its primary viewport");
    drop.tile = false;
    drop.bounds = {5, 20, 200, 2};
    sidebar.PresentDragCue(drop);
    Check(sidebar.insertion_.Visibility() == Visibility::Visible &&
              sidebar.insertion_.Background() == style.accent() &&
              sidebar.insertion_.Height() == 2 &&
              sidebar.essential_slot_.Visibility() == Visibility::Collapsed,
          "The line cue lost its retained accent geometry");
    drop.area = true;
    drop.bounds.Height = 37;
    sidebar.PresentDragCue(drop);
    Check(sidebar.insertion_.Height() == 37 &&
              sidebar.insertion_.Background() == style.drop_fill(),
          "The area cue did not retain its current geometry and brush");
    drop.tile = true;
    sidebar.PresentDragCue(drop);
    Check(sidebar.insertion_.Visibility() == Visibility::Collapsed &&
              sidebar.essential_slot_.Visibility() == Visibility::Visible,
          "The tile cue did not replace the line/area state");
    sidebar.PresentDragCue(std::nullopt);
    Check(sidebar.insertion_.Visibility() == Visibility::Collapsed &&
              sidebar.essential_slot_.Visibility() == Visibility::Collapsed,
          "An invalid drop kept a visible cue");
    drop.tile = false;
    drop.area = false;
    drop.bounds.Height = 2;
    sidebar.PresentDragCue(drop);
    const auto primary_children = sidebar.viewport_.Children().Size();
    sidebar.drag_overlay_index_ = cue_index;
    sidebar.RestoreDragOverlay();
    Check(sidebar.viewport_.Children().Size() == primary_children &&
              sidebar.viewport_.Children().GetAt(cue_index) == cue_canvas &&
              !sidebar.drag_overlay_index_,
          "Restoring an already-owned unmounted cue canvas duplicated it");
    sidebar.drag_overlay_index_ = cue_index;
    sidebar.viewport_.Children().RemoveAt(cue_index);
    uint32_t preview_index = 0;
    if (cue_canvas.Children().IndexOf(sidebar.preview_, preview_index))
      cue_canvas.Children().RemoveAt(preview_index);
    Canvas native_plane;
    native_plane.Children().Append(sidebar.preview_);
    native_plane.Children().Append(cue_canvas);
    cue_canvas.Visibility(Visibility::Visible);
    cue_canvas.Width(240);
    cue_canvas.Height(600);
    Canvas::SetLeft(cue_canvas, -12);
    Canvas::SetTop(cue_canvas, -24);
    native_plane.Width(240);
    native_plane.Height(600);
    sidebar.hide_drag_overlay_ = [native_plane] {
      native_plane.Children().Clear();
    };
    const auto restore_cue_host = [&] {
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !native_plane.IsLoaded() &&
                   !cue_canvas.IsLoaded();
          },
          "Mounted cue ownership fixture did not unload");
    };
    try {
      owner.value.Content(native_plane);
      try {
        PumpUntil(
            [&] {
              return native_plane.IsLoaded() && native_plane.XamlRoot() &&
                     cue_canvas.IsLoaded() && cue_canvas.XamlRoot();
            },
            "Mounted cue ownership fixture did not load");
      } catch (...) {
        try {
          std::printf(
              "sidebar_component=cue_load_plane content=%d loaded=%d root=%d "
              "width=%g height=%g actual_width=%g actual_height=%g "
              "visibility=%d\n",
              owner.value.Content() == native_plane, native_plane.IsLoaded(),
              static_cast<bool>(native_plane.XamlRoot()), native_plane.Width(),
              native_plane.Height(), native_plane.ActualWidth(),
              native_plane.ActualHeight(),
              static_cast<int>(native_plane.Visibility()));
          uint32_t index = 0;
          const bool contains =
              native_plane.Children().IndexOf(cue_canvas, index);
          std::printf(
              "sidebar_component=cue_load_canvas loaded=%d root=%d parent=%d "
              "logical_parent=%d child=%d index=%u visibility=%d width=%g "
              "height=%g actual_width=%g actual_height=%g\n",
              cue_canvas.IsLoaded(), static_cast<bool>(cue_canvas.XamlRoot()),
              VisualTreeHelper::GetParent(cue_canvas) == native_plane,
              cue_canvas.Parent() == native_plane, contains, index,
              static_cast<int>(cue_canvas.Visibility()), cue_canvas.Width(),
              cue_canvas.Height(), cue_canvas.ActualWidth(),
              cue_canvas.ActualHeight());
          const auto clip = cue_canvas.Clip().try_as<RectangleGeometry>();
          const auto rect = clip ? clip.Rect() : Windows::Foundation::Rect{};
          std::printf(
              "sidebar_component=cue_load_clip present=%d x=%g y=%g width=%g "
              "height=%g preview_visibility=%d\n",
              static_cast<bool>(clip), rect.X, rect.Y, rect.Width, rect.Height,
              static_cast<int>(sidebar.preview_.Visibility()));
        } catch (const hresult_error& error) {
          std::printf(
              "sidebar_component=cue_load_probe_hresult value=0x%08lx\n",
              error.code().value);
        } catch (...) {
          std::puts("sidebar_component=cue_load_probe_error unknown=1");
        }
        std::fflush(stdout);
        throw;
      }
      sidebar.RestoreDragOverlay();
      Check(VisualTreeHelper::GetParent(cue_canvas) == native_plane,
            "Cue restoration stole a still-parented visual");
      sidebar.HideGhost();
      Check(native_plane.Children().Size() == 0 &&
                sidebar.viewport_.Children().GetAt(cue_index) == cue_canvas &&
                cue_canvas.Clip() == cue_clip &&
                Canvas::GetZIndex(cue_canvas) == cue_z &&
                std::isnan(cue_canvas.Width()) &&
                cue_canvas.ReadLocalValue(Canvas::LeftProperty()) ==
                    DependencyProperty::UnsetValue() &&
                sidebar.insertion_.Visibility() == Visibility::Visible &&
                sidebar.preview_.Visibility() == Visibility::Collapsed &&
                !cue_canvas.IsHitTestVisible() &&
                Automation::AutomationProperties::GetAccessibilityView(
                    cue_canvas) == Automation::Peers::AccessibilityView::Raw,
            "Card-only close lost cue identity/order/clip or retained host "
            "input");
      sidebar.HideGhost();
      Check(sidebar.viewport_.Children().Size() == primary_children &&
                sidebar.viewport_.Children().GetAt(cue_index) == cue_canvas &&
                !sidebar.drag_overlay_index_,
            "Repeated ghost teardown duplicated or reordered the cue canvas");
      restore_cue_host();
    } catch (...) {
      try {
        restore_cue_host();
      } catch (...) {
        std::fprintf(stderr, "AVEN_SIDEBAR_CUE_RESTORE_FAILED\n");
        std::fflush(stderr);
      }
      throw;
    }
    const SidebarRowDisplay ordinary[] = {
        rows[0],
        rows[1],
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
    };
    sidebar.Update(ordinary, targets, [](auto, auto) {});
    const auto divider = sidebar.controls_[2].root;
    const auto line = divider.Children().GetAt(0);
    const auto new_tab = sidebar.controls_[3].drop_target;
    sidebar.drag_ =
        SidebarSpaces::Drag{"tab-a", 1, {10, 10}, {0, 0, 220, 37}, 72, 9};
    sidebar.drag_->started = true;
    sidebar.drag_->finishing = true;
    sidebar.drag_->committing = true;
    sidebar.RefreshDragFace(sidebar.last_[1], std::nullopt);
    const SidebarRowDisplay placed[] = {
        rows[0],
        {SidebarRowKind::kPin, "tab-a", L"Tab", L"", true, false, true,
         "profile-a"},
        ordinary[2],
        ordinary[3],
    };
    const PinnedSidebarTarget placed_targets[] = {{"space-a", 1},
                                                  {"tab-a", 12}};
    sidebar.Update(placed, placed_targets, [](auto, auto) {});
    Check(!sidebar.drag_ && !sidebar.ghost_face_ && !sidebar.preview_.Child() &&
              sidebar.controls_[2].root == divider &&
              divider.Children().GetAt(0) == line &&
              sidebar.controls_[3].drop_target == new_tab &&
              sidebar.rows_.ChildrenTransitions().Size() == 0 &&
              sidebar.essentials_.ChildrenTransitions().Size() == 0 &&
              sidebar.content_.ChildrenTransitions().Size() == 0,
          "Placement settle recreated unrelated controls or restored entrance "
          "fades");
    HWND fixture_owner = nullptr;
    check_hresult(
        owner.value.as<::IWindowNative>()->get_WindowHandle(&fixture_owner));
    const auto hide_calls = std::make_shared<unsigned>(0);
    const auto fail_native_hide = std::make_shared<bool>(true);
    sidebar.hide_drag_overlay_ = [native_plane, hide_calls, fail_native_hide] {
      ++*hide_calls;
      native_plane.Children().Clear();
      if (std::exchange(*fail_native_hide, false))
        throw hresult_error(E_ABORT);
    };
    const auto start_preview = [&](bool tile = true) {
      if (sidebar.essentials_group_.Content() != sidebar.essentials_)
        sidebar.essentials_group_.Content(sidebar.essentials_);
      sidebar.Update(ordinary, targets, [](auto, auto) {}, fixture_owner);
      PumpUntil(
          [&] {
            return sidebar.essentials_.IsLoaded() &&
                   sidebar.essentials_.ActualWidth() > 0 &&
                   sidebar.essentials_.ActualHeight() > 0;
          },
          "The Essential preview source grid did not reach measured readiness");
      sidebar.drag_ = SidebarSpaces::Drag{
          "tab-a", 1, {10, 10}, {0, 0, 220, 37}, 73, ++sidebar.pointer_serial_};
      sidebar.drag_->source_control = make_weak(sidebar.controls_[1].button);
      sidebar.drag_->source_kind = SidebarRowKind::kRegular;
      sidebar.drag_->source_ticket = 2;
      sidebar.drag_->started = true;
      sidebar.drag_->released = true;
      if (!tile) {
        const auto source_root = sidebar.controls_[1].root;
        sidebar.drag_->source_opacity = source_root.Opacity();
        source_root.Opacity(0.35);
        sidebar.MaskDragSource(source_root);
      }
      drop.tile = tile;
      sidebar.RefreshDragFace(sidebar.last_[1], drop);
      sidebar.preview_.Visibility(Visibility::Visible);
      if (cue_canvas.Children().IndexOf(sidebar.preview_, preview_index))
        cue_canvas.Children().RemoveAt(preview_index);
      native_plane.Children().Append(sidebar.preview_);
      return sidebar.preview_.Child();
    };
    const SidebarRowDisplay essential[] = {
        ordinary[0],
        {SidebarRowKind::kEssential, "tab-a", L"Tab", L"", true, false, false,
         "profile-a"},
        ordinary[2],
        ordinary[3]};
    const PinnedSidebarTarget essential_targets[] = {{"space-a", 1},
                                                     {"tab-a", 13}};
    Grid handoff_host;
    handoff_host.Width(240);
    handoff_host.Height(600);
    handoff_host.Children().Append(sidebar.Root());
    handoff_host.Children().Append(native_plane);
    uint32_t rows_index = 0;
    const auto restore_rows = [&] {
      uint32_t index = 0;
      if (!sidebar.list_content_.Children().IndexOf(sidebar.rows_, index))
        sidebar.list_content_.Children().InsertAt(
            std::min(rows_index, sidebar.list_content_.Children().Size()),
            sidebar.rows_);
    };
    try {
      owner.value.Content(handoff_host);
      PumpUntil([&] {
        return sidebar.Root().IsLoaded() && native_plane.IsLoaded() &&
               sidebar.Root().ActualWidth() == 240 &&
               sidebar.Root().ActualHeight() == 600;
      });
      const auto held_face = start_preview();
      try {
        PumpUntil(
            [&] {
              return sidebar.preview_.IsLoaded() &&
                     sidebar.preview_.ActualWidth() > 0 &&
                     sidebar.preview_.ActualHeight() > 0;
            },
            "The first Essential handoff preview did not load with positive "
            "bounds");
      } catch (...) {
        try {
          uint32_t failed_preview_index = 0;
          const bool contained = native_plane.Children().IndexOf(
              sidebar.preview_, failed_preview_index);
          std::printf(
              "AVEN_SIDEBAR_FIRST_PREVIEW essentials_loaded=%d "
              "essentials_actual_width=%.17g preview_loaded=%d "
              "preview_width=%.17g preview_actual_width=%.17g "
              "preview_height=%.17g preview_actual_height=%.17g "
              "preview_visibility=%d native_child=%d native_index=%u "
              "native_parent=%d\n",
              sidebar.essentials_.IsLoaded(), sidebar.essentials_.ActualWidth(),
              sidebar.preview_.IsLoaded(), sidebar.preview_.Width(),
              sidebar.preview_.ActualWidth(), sidebar.preview_.Height(),
              sidebar.preview_.ActualHeight(),
              static_cast<int>(sidebar.preview_.Visibility()), contained,
              failed_preview_index,
              VisualTreeHelper::GetParent(sidebar.preview_) == native_plane);
        } catch (const hresult_error& error) {
          std::printf("AVEN_SIDEBAR_FIRST_PREVIEW_HRESULT value=0x%08lx\n",
                      static_cast<unsigned long>(error.code().value));
        } catch (...) {
          std::puts("AVEN_SIDEBAR_FIRST_PREVIEW_ERROR unknown=1");
        }
        std::fflush(stdout);
        throw;
      }
      sidebar.essentials_group_.Content(nullptr);
      PumpUntil([&] { return !sidebar.essentials_.IsLoaded(); });
      const auto fail_after_bound = std::make_shared<bool>(true);
      const auto observed_bound = std::make_shared<bool>(false);
      sidebar.BindPinnedSpaceEditor(
          [&sidebar, fail_after_bound, observed_bound](const auto&) {
            if (*fail_after_bound && sidebar.committed_preview_ &&
                sidebar.committed_preview_->bound) {
              *observed_bound = true;
              throw hresult_error(E_ABORT);
            }
            return false;
          });
      sidebar.drag_->finishing = true;
      sidebar.drag_->committing = true;
      Check(sidebar.preview_.Child() == held_face,
            "The interruption fixture replaced its prepared preview");
      bool interrupted = false;
      try {
        sidebar.Update(
            essential, essential_targets, [](auto, auto) {}, fixture_owner);
      } catch (const hresult_error& error) {
        if (error.code() != E_ABORT)
          throw;
        interrupted = true;
      }
      Check(interrupted && *observed_bound && !sidebar.committed_preview_ &&
                *hide_calls == 1 && !sidebar.preview_.Child() &&
                !sidebar.ghost_face_,
            "An interrupted bound publication or hide error retained its "
            "inert preview");
      *fail_after_bound = false;
      const auto next_face = start_preview();
      PumpUntil(
          [&] {
            return sidebar.preview_.IsLoaded() &&
                   sidebar.preview_.ActualWidth() > 0 &&
                   sidebar.preview_.ActualHeight() > 0;
          },
          "The second Essential handoff preview did not load with positive "
          "bounds");
      sidebar.essentials_group_.Content(nullptr);
      PumpUntil([&] { return !sidebar.essentials_.IsLoaded(); });
      sidebar.drag_->finishing = true;
      sidebar.drag_->committing = true;
      sidebar.Update(
          essential, essential_targets, [](auto, auto) {}, fixture_owner);
      const auto essential_root = sidebar.controls_[1].root;
      Check(!sidebar.drag_ && sidebar.committed_preview_ && *hide_calls == 1 &&
                sidebar.preview_.Child() == next_face &&
                VisualTreeHelper::GetParent(sidebar.preview_) == native_plane &&
                !essential_root.IsLoaded() &&
                cue_canvas.Visibility() == Visibility::Collapsed,
            "Committed Essential cleanup lost its retained inert preview");
      const auto assigned_root = sidebar.committed_preview_->root;
      sidebar.committed_preview_->bound = false;
      sidebar.committed_preview_->root = {};
      sidebar.CompleteCommittedPreview();
      Check(sidebar.committed_preview_ && *hide_calls == 1,
            "An unbound publication retired its preview before assignment");
      sidebar.committed_preview_->root = assigned_root;
      sidebar.committed_preview_->bound = true;
      sidebar.CompleteCommittedPreview();
      Check(sidebar.committed_preview_ && *hide_calls == 1,
            "An unmounted Essential completed its presentation handoff");
      sidebar.essentials_group_.Content(sidebar.essentials_);
      PumpUntil([&] { return !sidebar.committed_preview_; });
      Check(*hide_calls == 2 && sidebar.Root().IsLoaded() &&
                sidebar.Root().ActualWidth() == 240 &&
                sidebar.Root().ActualHeight() == 600 &&
                essential_root.IsLoaded() &&
                essential_root.XamlRoot() == sidebar.Root().XamlRoot() &&
                essential_root.ActualWidth() > 0 &&
                essential_root.ActualHeight() > 0 &&
                !sidebar.preview_.Child() && !sidebar.ghost_face_ &&
                sidebar.preview_.Visibility() == Visibility::Collapsed,
            "Mounted Essential layout did not retire the exact preview once");
      sidebar.committed_preview_ = SidebarSpaces::CommittedPreview{
          "tab-a",
          "space-a",
          13,
          sidebar.pointer_serial_,
          fixture_owner,
          make_weak(essential_root.as<FrameworkElement>())};
      sidebar.CancelDrag();
      Check(!sidebar.committed_preview_ && *hide_calls == 3,
            "Cancel retained a presentation-only handoff without a gesture");
      const auto start_pin_handoff = [&] {
        restore_rows();
        const auto face = start_preview(false);
        PumpUntil([&] {
          return sidebar.rows_.IsLoaded() && sidebar.preview_.IsLoaded() &&
                 sidebar.preview_.ActualWidth() > 0 &&
                 sidebar.preview_.ActualHeight() > 0;
        });
        const auto source_root = sidebar.controls_[1].root;
        const double source_opacity = sidebar.drag_->source_opacity;
        Check(source_opacity == 1 &&
                  SameVisualValue(source_root.Opacity(), 0.35) &&
                  sidebar.drag_->preview_tile == false &&
                  sidebar.list_content_.Children().IndexOf(sidebar.rows_,
                                                           rows_index),
              "The Pin handoff fixture did not retain its muted row source");
        sidebar.list_content_.Children().RemoveAt(rows_index);
        PumpUntil([&] { return !sidebar.rows_.IsLoaded(); });
        sidebar.drag_->finishing = true;
        sidebar.drag_->committing = true;
        sidebar.Update(
            placed, placed_targets, [](auto, auto) {}, fixture_owner);
        uint32_t pin_index = 0;
        Check(
            !sidebar.drag_ && sidebar.committed_preview_ &&
                sidebar.committed_preview_->bound &&
                sidebar.committed_preview_->kind == SidebarRowKind::kPin &&
                sidebar.committed_preview_->container.get() == sidebar.rows_ &&
                sidebar.committed_preview_->root.get() == source_root &&
                sidebar.controls_[1].root == source_root &&
                sidebar.last_[1].kind == SidebarRowKind::kPin &&
                sidebar.last_[1].ticket == 12 &&
                sidebar.rows_.Children().IndexOf(source_root, pin_index) &&
                source_root.Opacity() == source_opacity &&
                !source_root.IsLoaded() && sidebar.preview_.Child() == face &&
                VisualTreeHelper::GetParent(sidebar.preview_) == native_plane,
            "Committed Pin lost its exact reused row/container or preview");
        Inert(sidebar.preview_);
        sidebar.CompleteCommittedPreview();
        Check(sidebar.committed_preview_ && sidebar.preview_.Child() == face,
              "An unmounted Pin completed its presentation handoff");
        return std::pair{face, source_root};
      };
      const auto [pin_face, pin_root] = start_pin_handoff();
      Check(*hide_calls == 3 && sidebar.preview_.Child() == pin_face,
            "Pin publication closed its preview before layout");
      restore_rows();
      PumpUntil([&] { return !sidebar.committed_preview_; });
      uint32_t pin_index = 0;
      Check(*hide_calls == 4 && sidebar.controls_[1].root == pin_root &&
                sidebar.rows_.Children().IndexOf(pin_root, pin_index) &&
                pin_root.IsLoaded() && pin_root.Opacity() == 1 &&
                !sidebar.preview_.Child() && !sidebar.ghost_face_,
            "Mounted Pin layout did not retire its preview exactly once");
      const auto canceled_pin = start_pin_handoff();
      sidebar.CancelDrag();
      Check(!sidebar.committed_preview_ && *hide_calls == 5 &&
                !sidebar.preview_.Child() && !sidebar.ghost_face_ &&
                sidebar.controls_[1].root == canceled_pin.second,
            "Cancel retained an inert Pin handoff or replaced its row");
      const auto stale_pin = start_pin_handoff();
      const PinnedSidebarTarget changed_pin_targets[] = {{"space-a", 1},
                                                         {"tab-a", 14}};
      sidebar.Update(
          placed, changed_pin_targets, [](auto, auto) {}, fixture_owner);
      Check(!sidebar.committed_preview_ && *hide_calls == 6 &&
                !sidebar.preview_.Child() && !sidebar.ghost_face_ &&
                sidebar.controls_[1].root == stale_pin.second &&
                sidebar.last_[1].kind == SidebarRowKind::kPin &&
                sidebar.last_[1].ticket == 14,
            "Changed published Pin ticket retained a stale handoff");
      restore_rows();
      owner.value.Content(application_host);
      PumpUntil([&] { return !sidebar.Root().IsLoaded(); });
    } catch (...) {
      try {
        sidebar.HideGhost();
        restore_rows();
        sidebar.essentials_group_.Content(sidebar.essentials_);
        owner.value.Content(application_host);
        PumpUntil([&] {
          return application_host.IsLoaded() && !handoff_host.IsLoaded() &&
                 !native_plane.IsLoaded() && !sidebar.Root().IsLoaded();
        });
      } catch (...) {
        std::fputs("sidebar_component=essential_handoff_restore_failed\n",
                   stderr);
      }
      throw;
    }
  }

  static void EssentialFlyout(const Grid& host) {
    SidebarStyle style;
    style.Apply({255, 235, 235, 235}, false);
    Grid cell;
    Button anchor;
    anchor.Content(box_value(L"Mail"));
    cell.Children().Append(anchor);
    cell.VerticalAlignment(VerticalAlignment::Center);
    host.Children().Append(cell);
    auto preview = std::make_shared<integrations::Preview>(
        style, Windows::UI::Color{255, 35, 39, 46});
    auto data = integrations::Object::Parse(
        LR"({"title":"Mail","heading":"Unread mail","count":0,"message":"No items available.","checked":1700000000})");
    int selections = 0;
    hstring opened;
    preview->Attach(
        anchor, cell, L"test",
        [data, &opened](const integrations::Object& request) {
          if (integrations::Text(request, L"op") == L"open")
            opened = integrations::Text(request, L"url");
          return data;
        },
        [&](const Button& button) {
          if (button == anchor)
            ++selections;
        });
    data.Remove(L"count");
    preview->Badge(L"Mail");
    Check(ToolTipService::GetToolTip(anchor) != nullptr,
          "Disabled preview lost the tile tooltip");
    data.SetNamedValue(L"count", integrations::Value::CreateNumberValue(0));
    for (bool right : {false, true}) {
      if (right) {
        data.SetNamedValue(
            L"items",
            Windows::Data::Json::JsonArray::Parse(
                LR"([{"name":"Design review","subtitle":"Project team","url":"https://example.test/"}])"));
        integrations::Put(data, L"message", L"");
      }
      cell.HorizontalAlignment(right ? HorizontalAlignment::Right
                                     : HorizontalAlignment::Left);
      host.UpdateLayout();
      PumpUntil([&] { return anchor.IsLoaded() && anchor.ActualWidth() > 0; });
      preview->Enter();
      PumpUntil([&] { return preview->body_.IsLoaded(); });
      Check(!ToolTipService::GetToolTip(anchor),
            "Re-enabled preview retained the competing tile tooltip");
      Check(!preview->flyout_.IsConstrainedToRootBounds() &&
                preview->flyout_.Placement() ==
                    (right ? Primitives::FlyoutPlacementMode::Left
                           : Primitives::FlyoutPlacementMode::Right),
            "Essential preview is clipped or opens toward the sidebar edge");
      const auto children = preview->body_.Children();
      Check(children.Size() == 5 && !preview->age_.Text().empty(),
            "Essential preview lost header, dividers, body or footer");
      const auto scroll = children.GetAt(2).as<ScrollViewer>();
      const auto first = scroll.Content().as<StackPanel>().Children().GetAt(0);
      Check(right ? first.try_as<Button>() != nullptr
                  : first.try_as<TextBlock>() != nullptr,
            "Preview failed to switch between empty and populated views");
      Check(preview->Render(false) && children.GetAt(2) == scroll,
            "Clock tick replaced the preview scroll position");
      using namespace Microsoft::UI::Xaml::Automation::Peers;
      using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
      auto open = children.GetAt(4).as<Grid>().Children().GetAt(0);
      FrameworkElementAutomationPeer::CreatePeerForElement(right ? first : open)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
      PumpUntil([&] { return !children.Size(); });
      Check(selections == 1 &&
                (right ? opened == L"https://example.test/" : opened.empty()),
            "Opening the Essential and opening an item must stay distinct");
    }
    host.Children().RemoveAtEnd();
  }

  static void FolderSnapshots() {
    constexpr const char* folder = "11111111-1111-1111-1111-111111111111";
    constexpr const char* space = "22222222-2222-2222-2222-222222222222";
    constexpr const char* profile = "33333333-3333-3333-3333-333333333333";
    constexpr const char* member = "44444444-4444-4444-4444-444444444444";
    PinnedFolderRow header{PinnedFolderRowKind::kFolder,
                           folder,
                           space,
                           profile,
                           L"Research",
                           L"",
                           L"",
                           0,
                           0,
                           0,
                           0,
                           nullptr,
                           0,
                           nullptr,
                           0,
                           L""};
    const uint8_t live[] = {1, 2};
    PinnedFolderRow row{PinnedFolderRowKind::kMember,
                        member,
                        folder,
                        profile,
                        L"Aven",
                        L"https://example.test/",
                        L"",
                        kPinnedFolderPinned | kPinnedFolderSelectAvailable,
                        0,
                        0,
                        0,
                        live,
                        sizeof(live),
                        nullptr,
                        0,
                        L""};
    FolderPreview::Snapshot snapshot;
    snapshot.Append(header);
    snapshot.Append(row);
    Check(snapshot.Valid(folder) &&
              snapshot.rows[1].live == std::vector<uint8_t>({1, 2}) &&
              !snapshot.rows[1].cache_available,
          "Folder copy rejects independently available live favicon bytes");
    auto cosmetic = snapshot;
    cosmetic.rows[1].title = L"Renamed";
    cosmetic.rows[1].icon = L"⭐";
    cosmetic.rows[1].visited = 1700000000;
    cosmetic.rows[1].flags &= ~kPinnedFolderSelectAvailable;
    cosmetic.rows[1].return_url = L"https://home.test/";
    Check(FolderPreview::SameScope(snapshot, cosmetic),
          "Cosmetic folder refresh invalidates unchanged semantic scope");
    cosmetic.rows[1].flags ^= kPinnedFolderSelected;
    Check(!FolderPreview::SameScope(snapshot, cosmetic),
          "Semantic member selection changed through cosmetic refresh");
    cosmetic.rows[1].flags ^= kPinnedFolderSelected;
    cosmetic.rows[1].url += L"changed";
    Check(!FolderPreview::SameScope(snapshot, cosmetic),
          "Changed raw URL is admitted as a cosmetic folder refresh");
    const auto refuses = [&](PinnedFolderRow invalid) {
      FolderPreview::Snapshot candidate;
      candidate.Append(header);
      candidate.Append(invalid);
      Check(!candidate.Valid(folder),
            "Invalid borrowed folder row was admitted");
    };
    auto managed = header;
    managed.flags |= kPinnedFolderManaged;
    FolderPreview::Snapshot managed_snapshot;
    managed_snapshot.Append(managed);
    managed_snapshot.Append(row);
    Check(managed_snapshot.Valid(folder) &&
              !FolderPreview::SameScope(snapshot, managed_snapshot),
          "Changing folder ownership must retire the old header session");
    auto invalid = row;
    invalid.flags |= kPinnedFolderManaged;
    refuses(invalid);
    invalid = row;
    invalid.flags &= ~kPinnedFolderPinned;
    refuses(invalid);
    invalid = row;
    invalid.has_visited = 1;
    invalid.visited_seconds = 1e20;
    refuses(invalid);
    invalid = row;
    invalid.visited_seconds = 1;
    refuses(invalid);
    invalid = row;
    invalid.saved_image = live;
    invalid.saved_image_size = sizeof(live);
    refuses(invalid);
    invalid = row;
    invalid.live_image_size = kPinnedFolderImageByteLimit + 1;
    refuses(invalid);
    invalid = row;
    invalid.container_id = space;
    refuses(invalid);
    snapshot.Append(row);
    Check(!snapshot.Valid(folder), "Duplicate folder members are admitted");

    SidebarStyle style;
    FolderPreview preview(
        style, [](auto) { return std::optional<FolderPreview::Source>{}; },
        [](auto) {}, [] {});
    const auto search = preview.input_;
    search.Text(L"Ave");
    search.Select(1, 2);
    const auto initial_search = preview.input_;
    const auto buttons = preview.rows_.Children();
    Check(preview.popup_.Child() == preview.panel_ &&
              !preview.popup_.IsLightDismissEnabled() &&
              !preview.popup_.ShouldConstrainToRootBounds() &&
              preview.panel_.Width() == 240 &&
              preview.panel_.CornerRadius().TopLeft == 16 &&
              preview.list_.Content() == preview.rows_,
          "Folder preview lost its bounded nonmodal presentation");
    preview.data_ = std::make_shared<FolderPreview::Snapshot>(cosmetic);
    preview.binding_ = std::make_shared<int>(0);
    preview.session_ = 11;
    preview.folder_ = folder;
    preview.phase_ = FolderPreview::Phase::kPreview;
    preview.serial_ = 1;
    const PinnedFolderRow display[] = {header, row};
    Check(!preview.Refresh(10, 12, display) && preview.session_ == 11 &&
              !preview.Refresh(11, 11, display),
          "Wrong or reused cosmetic session was accepted");
    auto empty = std::make_shared<FolderPreview::Snapshot>();
    empty->Append(header);
    preview.data_ = empty;
    const PinnedFolderRow header_only[] = {header};
    Check(preview.Refresh(11, 12, header_only) && preview.session_ == 12 &&
              preview.input_ == initial_search &&
              preview.input_.Text() == L"Ave" &&
              preview.input_.SelectionStart() == 1 &&
              preview.input_.SelectionLength() == 2,
          "Cosmetic empty-folder refresh lost the real search "
          "object/query/caret");
    row.live_image = nullptr;
    row.live_image_size = 0;
    auto second = row;
    second.id = "55555555-5555-5555-5555-555555555555";
    second.title = L"Avenue Two";
    second.url = L"https://second.test/";
    header.flags |= kPinnedFolderCollapsed;
    auto nonempty = std::make_shared<FolderPreview::Snapshot>();
    nonempty->Append(header);
    nonempty->Append(row);
    nonempty->Append(second);
    preview.data_ = nonempty;
    preview.visual_generation_ = 1;
    preview.UpdateRows();
    const auto first_button = preview.visuals_.at(member).button;
    const auto second_button = preview.visuals_.at(second.id).button;
    Check(preview.matches_.size() == 2 &&
              preview.FilteredFocusTarget(
                  first_button,
                  std::vector<UIElement>{first_button, second_button}) ==
                  first_button,
          "A retained filtered member loses its focus target");
    const FolderPreview::Drop candidate_drop{member, second.id, 17, true,
                                             false};
    Check(!preview.CheckDrop(candidate_drop, false),
          "Missing preview placement binding accepted a drop");
    preview.prepare_drop_ = [](void*, HWND, uint64_t token, const char*,
                               const char*, uint64_t ticket, bool incoming,
                               bool after, bool prepare) -> uint64_t {
      return (token == 12 || token == 13) && ticket == 17 && incoming &&
             !after && !prepare;
    };
    Check(preview.CheckDrop(candidate_drop, false),
          "Current visible insertion edge rejected");
    nonempty->rows.front().flags |= kPinnedFolderManaged;
    Check(!preview.CheckDrop(candidate_drop, false),
          "Managed preview accepted a manual drop");
    nonempty->rows.front().flags &= ~kPinnedFolderManaged;
    preview.shown_drop_ = candidate_drop;
    const auto old_offset = preview.list_.VerticalOffset();
    auto hidden = row;
    hidden.title = L"Other";
    hidden.return_url = L"https://home.test/";
    hidden.flags &= ~kPinnedFolderSelectAvailable;
    const PinnedFolderRow filtered[] = {header, hidden, second};
    Check(preview.Refresh(12, 13, filtered) && !preview.shown_drop_ &&
              !preview.CheckDrop(candidate_drop, false) &&
              preview.matches_.size() == 1 &&
              preview.matches_[0] == second.id &&
              preview.rows_.Children().Size() == 1 &&
              preview.rows_.Children().GetAt(0) == second_button &&
              preview.visuals_.at(member).button == first_button &&
              preview.FilteredFocusTarget(
                  first_button, std::vector<UIElement>{second_button}) ==
                  initial_search &&
              preview.FilteredFocusTarget(
                  second_button, std::vector<UIElement>{second_button}) ==
                  second_button &&
              preview.pending_scroll_ == old_offset &&
              preview.input_ == initial_search &&
              preview.input_.Text() == L"Ave" &&
              preview.input_.SelectionStart() == 1 &&
              preview.input_.SelectionLength() == 2,
          "Nonempty cosmetic filter shrink loses query/caret/member identity "
          "or focus projection");
    second.flags &= ~kPinnedFolderSelectAvailable;
    const PinnedFolderRow disabled[] = {header, hidden, second};
    Check(preview.Refresh(13, 14, disabled) && !second_button.IsEnabled() &&
              preview.FilteredFocusTarget(
                  second_button, std::vector<UIElement>{second_button}) ==
                  initial_search &&
              FolderPreview::ClampScrollOffset(180, 80) == 80 &&
              FolderPreview::ClampScrollOffset(-4, 80) == 0 &&
              FolderPreview::ClampScrollOffset(30, 80) == 30 &&
              FolderPreview::ClampScrollOffset(
                  30, std::numeric_limits<double>::infinity()) == 0,
          "Unavailable filtered member or shrunken scroll range has no safe "
          "fallback");
    preview.session_ = 11;
    preview.phase_ = FolderPreview::Phase::kRename;
    Check(!preview.Refresh(11, 12, display) &&
              preview.input_ == initial_search &&
              preview.input_.Text() == L"Ave" &&
              preview.input_.SelectionStart() == 1 &&
              preview.input_.SelectionLength() == 2 &&
              preview.rows_.Children() == buttons,
          "Editor-refused folder refresh replaced search/draft controls");
    preview.session_ = 0;
    preview.intent_ = 31;
    Check(!preview.Retire(30) && preview.intent_ == 31 && preview.Retire(31) &&
              !preview.active(),
          "Exact folder intent retirement failed or retired a foreign token");
    struct Calls {
      unsigned commit = 0, cancel = 0;
    } calls;
    preview.binding_ = std::make_shared<int>(0);
    preview.api_.context = &calls;
    preview.api_.commit_select = [](void* context, HWND, uint64_t) {
      ++static_cast<Calls*>(context)->commit;
      return true;
    };
    preview.api_.cancel = [](void* context, HWND, uint64_t, bool) {
      ++static_cast<Calls*>(context)->cancel;
    };
    preview.phase_ = FolderPreview::Phase::kPreview;
    preview.intent_ = 41;
    preview.closing_ = true;
    preview.FinishClose();
    Check(
        calls.commit == 0 && calls.cancel == 1 && !preview.active(),
        "An already-closed Popup synthesized Closed and committed a selection");
  }

  static void FolderComposition(const Grid& host) {
    SidebarStyle style;
    FolderPreview editor(
        style, [](auto) { return std::optional<FolderPreview::Source>{}; },
        [](auto) {}, [] {});
    editor.binding_ = std::make_shared<int>(0);
    const auto begin = [&] {
      editor.phase_ = FolderPreview::Phase::kIcon;
      editor.dialog_ = ContentDialog();
      editor.icon_picker_ =
          IconPicker::Create(L"⭐", L"Use Default", L"folder");
      editor.icon_input_ = editor.icon_picker_->emoji;
      editor.dialog_.Content(editor.icon_picker_->view);
      editor.WatchComposition(editor.icon_input_, FolderPreview::Phase::kIcon);
      editor.WatchIconDraft();
      editor.RefreshIconSave();
    };
    begin();
    const auto old_field = make_weak(editor.icon_input_);
    const auto old_dialog = make_weak(editor.dialog_);
    const auto old_binding = editor.Binding();
    const auto old_serial = editor.serial_;
    editor.CompositionChanged(old_field, old_binding, old_serial,
                              FolderPreview::Phase::kIcon, true);
    Check(editor.composing_ && !editor.dialog_.IsPrimaryButtonEnabled(),
          "Composition start leaves icon Save enabled");
    editor.CompositionChanged(old_field, old_binding, old_serial,
                              FolderPreview::Phase::kIcon, false);
    Check(!editor.composing_ && editor.dialog_.IsPrimaryButtonEnabled(),
          "Composition end leaves valid icon Save disabled");
    editor.Reset();
    Check(!old_dialog.get() && !old_field.get(),
          "Canceled icon field retains its parent dialog graph");
    begin();
    const auto current = make_weak(editor.icon_input_);
    editor.CompositionChanged(current, editor.Binding(), editor.serial_,
                              FolderPreview::Phase::kIcon, true);
    editor.CompositionChanged(old_field, old_binding, old_serial,
                              FolderPreview::Phase::kIcon, false);
    Check(editor.composing_ && !editor.dialog_.IsPrimaryButtonEnabled(),
          "Retired field completion changes successor composition or Save");
    const auto second_dialog = make_weak(editor.dialog_);
    editor.Reset();
    Check(!second_dialog.get() && !current.get(),
          "Repeated icon cancellation retains the previous dialog graph");

    // WinUI mounts the dialog and its dimmer in separate popups. The
    // current editor may own both, but never an unrelated popup.
    begin();
    editor.session_ = 7;
    editor.root_ = host.XamlRoot();
    editor.dialog_.XamlRoot(editor.root_);
    winui::AvenPrompt::Decorate(editor.dialog_, PromptKind::kNormal, true);
    editor.dialog_.PrimaryButtonText(L"Save");
    editor.dialog_.CloseButtonText(L"Cancel");
    bool opened = false, closed = false;
    editor.WatchIconDialog(editor.dialog_);
    auto on_open = editor.dialog_.Opened(
        auto_revoke, [&](auto&&, auto&&) { opened = true; });
    auto on_close = editor.dialog_.Closed(
        auto_revoke, [&](auto&&, auto&&) { closed = true; });
    auto showing = editor.dialog_.ShowAsync();
    PumpUntil(
        [&] {
          return opened && editor.dialog_.IsLoaded() &&
                 editor.icon_picker_->view.IsLoaded();
        },
        "Mounted icon dialog did not open");
    const auto backdrop = editor.icon_backdrop_.get();
    Check(backdrop && editor.OwnsPopup(backdrop) &&
              editor.OwnsPopup(editor.dialog_),
          "The current icon dialog blocked its own Save action");
    Microsoft::UI::Xaml::Shapes::Rectangle other;
    other.Name(L"SmokeLayerBackground");
    Controls::Primitives::Popup competing;
    competing.XamlRoot(editor.root_);
    competing.Child(other);
    competing.IsOpen(true);
    PumpUntil([&] { return other.IsLoaded(); },
              "Competing popup failed to mount");
    Check(!editor.OwnsPopup(other),
          "An unrelated rectangle was admitted by the folder editor");
    editor.BindIconBackdrop();
    Check(!editor.OwnsPopup(other) && !editor.OwnsPopup(backdrop),
          "Ambiguous dimmers granted popup ownership");
    competing.IsOpen(false);
    PumpUntil([&] { return !other.IsLoaded(); },
              "Competing popup failed to close");
    editor.dialog_.Hide();
    PumpUntil([&] { return closed; }, "Mounted icon dialog did not close");
    editor.Reset();
    Check(!editor.OwnsPopup(backdrop) && !editor.icon_backdrop_.get(),
          "A retired folder editor kept popup ownership");
  }

  static void SpacePickerState() {
    SidebarStyle style;
    SpacePicker picker(style);
    struct Target {
      int calls = 0;
      std::string id;
    } target, replacement;
    const auto select = +[](void* context, const char* id) {
      auto& value = *static_cast<Target*>(context);
      ++value.calls;
      value.id = id;
    };
    const char* a = "10000000-0000-4000-8000-000000000001";
    const char* b = "10000000-0000-4000-8000-000000000002";
    SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, a, L"First", L"house.fill", true, false,
         false},
        {SidebarRowKind::kSpace, b, L"Second", L"globe", false, false, false}};
    picker.Update(rows, &target, select, true);
    const auto first = picker.controls_[0].button;
    const auto first_icon = picker.controls_[0].icon;
    const auto second = picker.controls_[1].button;
    const auto second_icon = picker.controls_[1].icon;
    const auto selected_icon = picker.selected_icon_;
    const auto title = picker.text_;
    const auto menu = picker.menu_;
    const auto binding = std::weak_ptr<int>(picker.menu_lifetime_);
    picker.RefreshChoices();
    const auto item = picker.controls_[0].item;
    picker.Update(rows, &target, select, true);
    Check(!binding.expired() && picker.menu_ == menu &&
              picker.controls_[0].button == first &&
              picker.controls_[0].icon == first_icon &&
              picker.controls_[1].button == second &&
              picker.controls_[1].icon == second_icon &&
              picker.controls_[0].item == item &&
              picker.selected_icon_ == selected_icon && picker.text_ == title &&
              !picker.menu_dirty_,
          "An unchanged Space publish replaced controls, icons or menu "
          "authority");
    const auto admission = std::weak_ptr<int>(picker.admission_);
    const auto reject = [&](std::span<const SidebarRowDisplay> invalid) {
      bool refused = false;
      try {
        picker.Update(invalid, &replacement, select, false,
                      [] { return false; });
      } catch (const hresult_invalid_argument&) {
        refused = true;
      }
      Check(refused && !binding.expired() && !admission.expired() &&
                picker.context_ == &target && picker.menu_ == menu &&
                picker.controls_.size() == 2 &&
                picker.controls_[0].button == first &&
                picker.controls_[0].title == L"First" &&
                picker.controls_[1].button == second &&
                picker.controls_[1].title == L"Second" &&
                picker.space_list_.Children().Size() == 2 &&
                picker.space_list_.Children().GetAt(0) == first &&
                picker.space_list_.Children().GetAt(1) == second &&
                picker.strip_.Visibility() == Visibility::Visible &&
                picker.selected_icon_ == selected_icon &&
                picker.text_.Text() == L"First" && !picker.can_select_ &&
                !picker.menu_dirty_,
            "An invalid Space batch mutated views, model or admission");
    };
    SidebarRowDisplay invalid[] = {rows[0], rows[1]};
    invalid[0].title = L"Must not publish";
    invalid[1].id = a;
    reject(invalid);
    invalid[1] = rows[1];
    invalid[1].id = nullptr;
    reject(invalid);
    invalid[1].id = "";
    reject(invalid);
    invalid[1] = rows[1];
    invalid[1].selected = true;
    reject(invalid);
    rows[0].title = L"Renamed";
    rows[0].icon = L"briefcase.fill";
    rows[0].selected = false;
    rows[1].selected = true;
    picker.Update(rows, &target, select, true);
    Check(picker.controls_[0].button == first &&
              picker.controls_[0].icon == first_icon &&
              picker.controls_[1].button == second &&
              picker.controls_[1].icon == second_icon &&
              first_icon.as<FontIcon>().Glyph() ==
                  icons::FontGlyph(kSpaceIcons[2].symbol) &&
              picker.menu_ == menu && picker.controls_[0].item == item &&
              picker.menu_dirty_,
          "A name/symbol/selection update replaced surviving Space controls");
    picker.RefreshChoices();
    Check(picker.controls_[0].item == item && item.Text() == L"Renamed",
          "Fresh menu opening did not refresh retained current choices");
    const SidebarRowDisplay reverse[] = {rows[1], rows[0]};
    picker.Update(reverse, &target, select, true);
    Check(picker.controls_[0].button == second &&
              picker.controls_[1].button == first,
          "A Space reorder replaced stable ID controls");
    picker.Update(std::span(rows + 1, 1), &target, select, true);
    picker.Choose(a, first, binding);
    Check(target.calls == 0, "A removed Space control invoked Native");
    picker.Update(rows, &target, select, true);
    picker.Choose(a, first, binding);
    Check(target.calls == 0 && picker.controls_[0].button != first,
          "A removed/readded UUID authorized its retired control");
    const auto current = picker.controls_[0].button;
    picker.Update(rows, &target, select, true, [] { return false; });
    picker.Choose(a, current, binding);
    Check(target.calls == 0, "A current callback retained the previous guard");
    picker.Update(rows, &target, select, true, [&] {
      picker.Update(rows, &target, select, true);
      return true;
    });
    picker.Choose(a, current, binding);
    Check(target.calls == 0,
          "Reentrant guard refresh authorized an old result");
    picker.Choose(a, current, binding);
    Check(target.calls == 1 && target.id == a,
          "The current surviving source could not select");
    const auto retired = picker.ChooseHandler(a);
    picker.Update(rows, &replacement, select, true);
    retired(current, nullptr);
    picker.Choose(a, current, binding);
    Check(binding.expired() && target.calls == 1 && replacement.calls == 0 &&
              picker.menu_ != menu,
          "A retired context retained menu/control authority");
    const auto fresh = picker.controls_[0].button;
    const auto fresh_binding = std::weak_ptr<int>(picker.menu_lifetime_);
    // Explicit revocation must work even if its unused rows are malformed.
    const auto revoked = picker.ChooseHandler(a);
    picker.Update(invalid, nullptr, nullptr, false);
    revoked(fresh, nullptr);
    picker.Choose(a, fresh, fresh_binding);
    Check(fresh_binding.expired() && replacement.calls == 0,
          "Revoked Space binding dispatched a retained control");
  }

  static void QuickViewMotion(OwnedWindow& owner) {
    SidebarStyle style;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT source{};
    Check(GetClientRect(hwnd, &source) && source.right > 200 &&
              source.bottom > 200,
          "Quick View motion owner has no usable native client");
    source.top += 40;
    QuickView preview(style, hwnd);
    preview.ApplyTheme({255, 245, 245, 245}, ElementTheme::Light);
    preview.BindPromotion(nullptr, +[](void*) {});
    const POINT origin{source.left + 12, source.top + 16};
    const HWND shell =
        preview.Open(nullptr, +[](void*) {}, source, true, true, &origin);
    Check(shell, "Quick View motion shell did not open");
    const HWND site =
        Microsoft::UI::GetWindowFromWindowId(preview.bridge_.WindowId());
    Check(site && GetParent(site) == shell &&
              !GetClassLongPtrW(shell, GCLP_HBRBACKGROUND),
          "Quick View motion retained an opaque native backing");
    PumpUntil([&] { return static_cast<bool>(preview.scene_.XamlRoot()); },
              "Quick View motion did not attach its XAML root");
    std::printf(
        "quick_view_motion_rasterization hwnd_dpi=%u xaml_scale=%.17g\n",
        GetDpiForWindow(shell), preview.scene_.XamlRoot().RasterizationScale());
    RECT viewport{}, initial{}, client{};
    Check(preview.Viewport(shell, viewport) && GetWindowRect(shell, &initial) &&
              GetClientRect(shell, &client),
          "Quick View motion did not retain final native bounds");
    const auto foreground = GetForegroundWindow();
    const auto focus = GetFocus();
    const auto frame = [&](double progress, bool spatial, bool revealed,
                           bool interactive) {
      Check(preview.Frame({progress, spatial, revealed, interactive}),
            "Quick View refused a current motion frame");
      RECT current{}, bounds{};
      Check(preview.Viewport(shell, current) &&
                EqualRect(&current, &viewport) &&
                GetClientRect(shell, &bounds) && EqualRect(&bounds, &client),
            "Quick View motion resized the native document viewport");
      Check(GetForegroundWindow() == foreground && GetFocus() == focus,
            "Quick View motion frame stole activation or focus");
      const auto style = GetWindowLongPtrW(shell, GWL_EXSTYLE);
      // Compare at XAML's native float precision, retaining exact endpoints.
      Check((style & WS_EX_NOREDIRECTIONBITMAP) && !(style & WS_EX_LAYERED) &&
                static_cast<float>(preview.scene_.Opacity()) ==
                    static_cast<float>(progress),
            "Quick View opacity escaped its transformed XAML scene");
      const auto region = CreateRectRgn(0, 0, 0, 0);
      const auto shape = region ? GetWindowRgn(site, region) : ERROR;
      const bool page_in_site =
          region && PtInRegion(region, (viewport.left + viewport.right) / 2,
                               (viewport.top + viewport.bottom) / 2);
      if (region)
        DeleteObject(region);
      Check(shape != ERROR && page_in_site == !interactive &&
                (IsWindowEnabled(site) != FALSE) == interactive &&
                (interactive ||
                 (preview.scrim_.visible() &&
                  SendMessageW(shell, WM_NCHITTEST, 0, 0) == HTTRANSPARENT)),
            "Quick View motion blocked its scrim or retained page hit testing");
    };
    frame(0, true, false, false);
    POINT outside{source.right - 2, source.bottom - 2};
    Check(ClientToScreen(hwnd, &outside),
          "Quick View outside point could not reach its owner");
    const HWND outside_hit = WindowFromPoint(outside);
    wchar_t outside_class[64]{};
    Check(outside_hit && GetWindow(outside_hit, GW_OWNER) == hwnd &&
              GetClassNameW(outside_hit, outside_class,
                            static_cast<int>(std::size(outside_class))) &&
              std::wstring_view(outside_class) == L"AvenCommandScrim",
          "Inert Quick View did not leave outside presses on its owned scrim");
    const auto entry_surface = preview.surface_.Visibility();
    // Match the observed native XAML float round-trip, without a tolerance.
    constexpr double kEntryScale = static_cast<double>(0.08f);
    const double entry_scale = preview.scale_.ScaleX();
    const bool entry_hit = preview.scene_.IsHitTestVisible();
    const bool entry_enabled = preview.close_.IsEnabled();
    const auto entry_access =
        Automation::AutomationProperties::GetAccessibilityView(preview.close_);
    if (entry_surface != Visibility::Visible || entry_scale != kEntryScale ||
        entry_hit || entry_enabled ||
        entry_access != Automation::Peers::AccessibilityView::Raw) {
      std::printf(
          "quick_view_entry_operands surface=%u visible=%d scale_x=%.17g "
          "scale_expected=%.17g scale_equal=%d scene_hit=%d scene_inert=%d "
          "close_enabled=%d close_inert=%d close_ax=%u ax_raw=%d\n",
          static_cast<unsigned>(entry_surface),
          static_cast<int>(entry_surface == Visibility::Visible), entry_scale,
          kEntryScale, static_cast<int>(entry_scale == kEntryScale),
          static_cast<int>(entry_hit), static_cast<int>(!entry_hit),
          static_cast<int>(entry_enabled), static_cast<int>(!entry_enabled),
          static_cast<unsigned>(entry_access),
          static_cast<int>(entry_access ==
                           Automation::Peers::AccessibilityView::Raw));
    }
    Check(preview.surface_.Visibility() == Visibility::Visible &&
              preview.scale_.ScaleX() == kEntryScale &&
              !preview.scene_.IsHitTestVisible() &&
              !preview.close_.IsEnabled() &&
              Automation::AutomationProperties::GetAccessibilityView(
                  preview.close_) == Automation::Peers::AccessibilityView::Raw,
          "Quick View entry exposed content or controls before completion");
    frame(0.35, true, false, false);
    RECT entering{};
    Check(GetWindowRect(shell, &entering) && entering.left > initial.left &&
              entering.top > initial.top,
          "Quick View did not enter from its retained source origin");
    // Retarget the real presentation without rebuilding its island or viewport.
    frame(0.15, true, false, false);
    frame(0.7, true, false, false);
    preview.UpdatePromotion(true, L"");
    frame(1, true, true, true);
    RECT presented{};
    Check(GetWindowRect(shell, &presented) && preview.scale_.ScaleX() == 1 &&
              preview.surface_.Visibility() == Visibility::Collapsed &&
              preview.close_.IsEnabled() && preview.maximize_.IsEnabled(),
          "Quick View completion did not reveal its available actions");
    frame(0.45, true, true, false);
    Check(preview.surface_.Visibility() == Visibility::Collapsed &&
              !preview.close_.IsEnabled(),
          "Quick View exit replaced its retained page with entry content");
    frame(0, false, false, false);
    RECT reduced{};
    Check(GetWindowRect(shell, &reduced) && EqualRect(&reduced, &presented) &&
              preview.scale_.ScaleX() == 1,
          "Reduced-motion Quick View retained translation or scaling");
    frame(1, false, true, true);
    Check(!preview.Frame(
              {std::numeric_limits<double>::quiet_NaN(), true, true, true}),
          "Quick View accepted a nonfinite motion frame");
    Check(!preview.Frame({0.4, true, true, true}),
          "Quick View enabled interaction before its presentation settled");
    const bool settle_result = preview.SettleMotion();
    const auto settle_error = GetLastError();
    const auto settle_style = GetWindowLongPtrW(shell, GWL_EXSTYLE);
    const auto settle_transform = preview.scene_.RenderTransform();
    const bool settle_identity = !settle_transform || [&] {
      const auto zero = settle_transform.TransformPoint({0, 0});
      const auto x = settle_transform.TransformPoint({1, 0});
      const auto y = settle_transform.TransformPoint({0, 1});
      return zero.X == 0 && zero.Y == 0 && x.X == 1 && x.Y == 0 && y.X == 0 &&
             y.Y == 1;
    }();
    const auto settle_surface = preview.surface_.Visibility();
    const bool settle_close = preview.close_.IsEnabled();
    const bool settle_maximize = preview.maximize_.IsEnabled();
    const auto settle_region = CreateRectRgn(0, 0, 0, 0);
    const auto settle_shape =
        settle_region ? GetWindowRgn(site, settle_region) : ERROR;
    const bool settle_page_hit =
        settle_region &&
        PtInRegion(settle_region, (viewport.left + viewport.right) / 2,
                   (viewport.top + viewport.bottom) / 2);
    if (settle_region)
      DeleteObject(settle_region);
    if (!settle_result || preview.motion_ || (settle_style & WS_EX_LAYERED) ||
        !(settle_style & WS_EX_NOREDIRECTIONBITMAP) || !settle_identity ||
        settle_surface != Visibility::Collapsed || !settle_close ||
        !settle_maximize || settle_shape == ERROR || settle_page_hit) {
      std::printf(
          "quick_view_settle_operands result=%d error=%lu motion=%d "
          "motion_off=%d layered=%d transform_present=%d transform_absent=%d "
          "transform_identity=%d surface=%u collapsed=%d close_enabled=%d "
          "maximize_enabled=%d transparent_host=%d site_shape=%d page_hit=%d\n",
          static_cast<int>(settle_result),
          static_cast<unsigned long>(settle_error),
          static_cast<int>(preview.motion_), static_cast<int>(!preview.motion_),
          static_cast<int>(!!(settle_style & WS_EX_LAYERED)),
          static_cast<int>(!!settle_transform),
          static_cast<int>(!settle_transform),
          static_cast<int>(settle_identity),
          static_cast<unsigned>(settle_surface),
          static_cast<int>(settle_surface == Visibility::Collapsed),
          static_cast<int>(settle_close), static_cast<int>(settle_maximize),
          static_cast<int>(!!(settle_style & WS_EX_NOREDIRECTIONBITMAP)),
          static_cast<int>(settle_shape), static_cast<int>(settle_page_hit));
      if (settle_transform) {
        const auto name =
            winrt::to_string(winrt::get_class_name(settle_transform));
        const auto zero = settle_transform.TransformPoint({0, 0});
        const auto x = settle_transform.TransformPoint({1, 0});
        const auto y = settle_transform.TransformPoint({0, 1});
        std::printf(
            "quick_view_settle_transform class=%s origin=(%.17g,%.17g) "
            "x=(%.17g,%.17g) y=(%.17g,%.17g)\n",
            name.c_str(), zero.X, zero.Y, x.X, x.Y, y.X, y.Y);
      }
    }
    Check(settle_result && !preview.motion_ &&
              !(settle_style & WS_EX_LAYERED) &&
              (settle_style & WS_EX_NOREDIRECTIONBITMAP) &&
              !GetClassLongPtrW(shell, GCLP_HBRBACKGROUND) && settle_identity &&
              preview.scene_.Opacity() == 1 && IsWindowEnabled(site) &&
              settle_shape != ERROR && !settle_page_hit &&
              Automation::AutomationProperties::GetAccessibilityView(
                  preview.close_) ==
                  Automation::Peers::AccessibilityView::Content &&
              preview.surface_.Visibility() == Visibility::Collapsed &&
              preview.close_.IsEnabled() && preview.maximize_.IsEnabled(),
          "Failed motion did not recover the existing immediate presentation");
    RECT settled{};
    Check(preview.Viewport(shell, settled) && EqualRect(&settled, &viewport) &&
              !preview.Frame({1, true, true, true}) &&
              GetForegroundWindow() == foreground && GetFocus() == focus,
          "Motion recovery replaced the page bounds or stole focus");
    preview.ClosePinned();
    Check(!IsWindow(shell) && !preview.scrim_.visible() &&
              !preview.Frame({1, true, true, true}),
          "Retired Quick View retained motion authority or its input shield");
    Check(preview.Open(
              nullptr, +[](void*) {}, source, true) &&
              preview.close_.IsEnabled() &&
              Automation::AutomationProperties::GetAccessibilityView(
                  preview.close_) ==
                  Automation::Peers::AccessibilityView::Content,
          "Quick View close poisoned the legacy immediate presentation");
    preview.ClosePinned();
  }

  static void SpaceOverflow(OwnedWindow& owner, const Grid& application_host) {
    using Automation::AutomationProperties;
    SidebarStyle style;
    style.Apply({255, 24, 24, 24}, false);
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    unsigned actions = 0;
    SpacePicker picker(style, hwnd);
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    std::vector<std::string> ids;
    std::vector<std::wstring> titles;
    for (size_t i = 0; i < 75; ++i) {
      ids.push_back("overflow-" + std::to_string(i));
      titles.push_back(L"Item " + std::to_wstring(i));
    }
    std::vector<SidebarRowDisplay> spaces;
    for (size_t i = 0; i < 15; ++i)
      spaces.push_back({SidebarRowKind::kSpace, ids[i].c_str(),
                        titles[i].c_str(), L"globe", i == 14, false, false});
    const auto publish_spaces = [&] {
      picker.Update(
          spaces, &actions,
          +[](void* state, const char*) { ++*static_cast<unsigned*>(state); },
          true);
    };
    publish_spaces();
    std::vector<SidebarRowDisplay> rows{
        spaces.back(),
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false}};
    std::vector<PinnedSidebarTarget> targets{{spaces.back().id, 1}};
    for (size_t i = 15; i < ids.size(); ++i) {
      rows.push_back({SidebarRowKind::kRegular, ids[i].c_str(),
                      titles[i].c_str(), L"", i == 74, false, false,
                      "profile"});
      targets.push_back({ids[i].c_str(), i + 2});
    }
    const auto publish_rows = [&] {
      sidebar.Update(rows, targets, [&](auto, auto) { ++actions; }, hwnd);
    };
    publish_rows();
    StackPanel host;
    sidebar.Root().Width(300);
    sidebar.Root().Height(300);
    host.Children().Append(sidebar.Root());
    const auto strip = picker.Strip();
    strip.Width(176);
    strip.Height(36);
    host.Children().Append(strip);
    owner.value.Content(host);
    try {
      PumpUntil(
          [&] {
            return strip.ScrollableWidth() > 0 &&
                   std::abs(strip.HorizontalOffset() -
                            strip.ScrollableWidth()) <= 1 &&
                   sidebar.reveal_direction_ == 1;
          },
          "Overflowing Spaces or the selected tab did not settle");
      Check(std::ranges::count_if(picker.controls_,
                                  [](const auto& item) {
                                    return AutomationProperties::GetItemStatus(
                                               item.button) == L"Selected";
                                  }) == 1,
            "Footer announced multiple selections");
      strip.ChangeView(0.0, nullptr, nullptr, true);
      const auto edge = picker.controls_[4].button;
      PumpUntil(
          [&] { return strip.HorizontalOffset() == 0 && edge.Opacity() < 1; },
          "The trailing Space did not fade");
      spaces[1].title = L"Renamed";
      publish_spaces();
      Check(!picker.reveal_pending_ && strip.HorizontalOffset() == 0,
            "A title refresh recentered the manually scrolled footer");
      Check(edge.Focus(FocusState::Keyboard), "Edge Space refused focus");
      PumpUntil([&] { return edge.Opacity() == 1; },
                "Stationary focused Space remained faded");
      Check(picker.controls_[2].button.Focus(FocusState::Keyboard),
            "Adjacent Space refused focus");
      PumpUntil([&] { return edge.Opacity() < 1; },
                "Leaving a stationary Space did not restore its fade");
      for (bool left : {true, false}) {
        sidebar.SetLeft(left);
        for (int direction : {1, -1}) {
          rows[3].selected = direction < 0;
          rows.back().selected = direction > 0;
          publish_rows();
          PumpUntil(
              [&] {
                return sidebar.reveal_direction_ == direction &&
                       sidebar.reveal_.Visibility() == Visibility::Visible;
              },
              "Missing offscreen selected tab cue");
          const size_t index = direction > 0 ? rows.size() - 1 : 3;
          Check(AutomationProperties::GetFullDescription(sidebar.reveal_) ==
                    hstring((direction > 0 ? L"Scroll down to "
                                           : L"Scroll up to ") +
                            std::wstring(rows[index].title)),
                "Selected tab cue lost its direction or destination");
          Check(sidebar.reveal_.Focus(FocusState::Keyboard),
                "Selected tab cue refused keyboard focus");
          sidebar.RevealSelectedTab();
          PumpUntil(
              [&] {
                return sidebar.reveal_.Visibility() == Visibility::Collapsed &&
                       Input::FocusManager::GetFocusedElement(
                           host.XamlRoot()) == sidebar.controls_[index].button;
              },
              "Reveal did not focus the same visible selected tab");
          Check(!actions, "Reveal dispatched a Space or tab command");
        }
      }
      owner.value.Content(application_host);
      PumpUntil([&] { return !host.IsLoaded(); });
    } catch (...) {
      owner.value.Content(application_host);
      throw;
    }
  }

  static void FooterSpaceSettings(OwnedWindow& owner,
                                  const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    SidebarStyle style;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SpacePicker picker(style, hwnd);
    SpacesManager manager(style);
    struct Target {
      unsigned selections = 0, actions = 0;
      std::string selected, action_space;
      uint64_t ticket = 0;
    } target;
    const auto select = +[](void* context, const char* id) {
      auto& target = *static_cast<Target*>(context);
      ++target.selections;
      target.selected = id;
    };
    const auto action =
        +[](void* context, const SpacesManagerRequest& request) {
          auto& target = *static_cast<Target*>(context);
          ++target.actions;
          target.action_space = request.source_space;
          target.ticket = request.ticket;
          return true;
        };
    manager.Bind(hwnd, &target, action, nullptr);
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "first", L"First", L"house.fill", true, false,
         false},
        {SidebarRowKind::kSpace, "second", L"Second", L"globe", false, false,
         false}};
    SpacesManagerProfile profile{"profile", L"Profile", L""};
    SpacesManagerColumn columns[2]{};
    for (size_t index = 0; index < std::size(columns); ++index) {
      auto& column = columns[index];
      column.id = rows[index].id;
      column.name = rows[index].title;
      column.symbol = rows[index].icon;
      column.profile_id = "profile";
      column.profile_name = L"Profile";
      column.profiles = &profile;
      column.profile_count = 1;
      column.selected = rows[index].selected;
      column.ticket = 101 + index;
      column.can_move_left = index > 0;
      column.capabilities =
          SpacesManagerCapability(SpacesManagerAction::kMoveSpaceLeft) |
          SpacesManagerCapability(SpacesManagerAction::kDeleteSpace);
    }
    const auto publish = [&] {
      Check(manager.Update(columns, {}, {}, {}, L""),
            "Footer settings manager refused its synthetic columns");
    };
    publish();
    weak_ref<MenuFlyout> released_menu;
    weak_ref<Button> released_anchor;
    {
      Button anchor;
      const auto disposable =
          manager.SettingsMenu("second", anchor, [] { return true; });
      released_menu = make_weak(disposable);
      released_anchor = make_weak(anchor);
    }
    const auto observe_release = [](const char* phase, const auto& menu,
                                    const auto& anchor) {
      std::printf(
          "footer_space_menu_release phase=%s menu_alive=%u "
          "anchor_alive=%u\n",
          phase, static_cast<unsigned>(!!menu.get()),
          static_cast<unsigned>(!!anchor.get()));
    };
    observe_release("before_dispatch", released_menu, released_anchor);
    try {
      PumpUntil(
          [&] { return !released_menu.get() && !released_anchor.get(); },
          "Unopened Space menu or anchor remained after dispatcher drain");
    } catch (...) {
      const auto failure = std::current_exception();
      observe_release("after_dispatch_failed", released_menu, released_anchor);
      weak_ref<MenuFlyout> baseline_menu;
      weak_ref<Button> baseline_anchor;
      {
        MenuFlyout menu;
        Button anchor;
        baseline_menu = make_weak(menu);
        baseline_anchor = make_weak(anchor);
      }
      observe_release("baseline_before_dispatch", baseline_menu,
                      baseline_anchor);
      try {
        PumpUntil(
            [&] { return !baseline_menu.get() && !baseline_anchor.get(); },
            "Empty native menu or anchor remained after dispatcher drain");
      } catch (...) {
        observe_release("baseline_after_dispatch_failed", baseline_menu,
                        baseline_anchor);
        std::rethrow_exception(failure);
      }
      observe_release("baseline_after_dispatch", baseline_menu,
                      baseline_anchor);
      std::rethrow_exception(failure);
    }
    observe_release("after_dispatch", released_menu, released_anchor);
    std::function<bool()> menu_current;
    std::string menu_space;
    const auto factory = [&](const Button& anchor, const std::string& id,
                             std::function<bool()> current) {
      menu_space = id;
      menu_current = current;
      return manager.SettingsMenu(id, anchor, std::move(current));
    };
    picker.BindSpaceSettings(factory);
    picker.Update(rows, &target, select, true);
    Grid host;
    host.Children().Append(picker.Strip());
    owner.value.Content(host);
    try {
      PumpUntil([&] { return picker.controls_[1].button.IsLoaded(); },
                "Footer settings buttons did not mount");
      const auto first = picker.controls_[0].button;
      const auto second = picker.controls_[1].button;
      const auto invoke = [&](const MenuFlyout& menu, const wchar_t* title) {
        const auto items = menu.Items();
        const auto found = std::ranges::find_if(items, [&](auto&& item) {
          const auto action = item.template try_as<MenuFlyoutItem>();
          return action && action.Text() == title;
        });
        Check(found != items.end(), "Footer Space action is absent");
        const auto item = (*found).as<MenuFlyoutItem>();
        PumpUntil([&] { return menu.IsOpen() && item.IsLoaded(); },
                  "Footer Space action did not mount");
        Check(item.Focus(FocusState::Keyboard),
              "Footer Space action refused native keyboard focus");
        FrameworkElementAutomationPeer::CreatePeerForElement(item)
            .GetPattern(PatternInterface::Invoke)
            .as<IInvokeProvider>()
            .Invoke();
        PumpUntil([&] { return !menu.IsOpen(); },
                  "Footer Space action did not close its native menu");
      };
      RECT client{};
      Check(GetClientRect(hwnd, &client) && client.right > 80 &&
                client.bottom > 160,
            "Footer shield fixture has no usable owned client area");
      const RECT page_bounds{8, client.bottom / 4, client.right / 4,
                             client.bottom / 2};
      POINT page_point{(page_bounds.left + page_bounds.right) / 2,
                       (page_bounds.top + page_bounds.bottom) / 2};
      Check(ClientToScreen(hwnd, &page_point),
            "Footer shield fixture point could not reach screen coordinates");
      const HWND page_hit = WindowFromPoint(page_point);
      DWORD process = 0;
      GetWindowThreadProcessId(page_hit, &process);
      Check(page_hit && process == GetCurrentProcessId(),
            "Footer shield fixture point is not in the owned window");
      picker.SetPageBounds(page_bounds, true);
      Check(picker.OpenSpaceSettings("second", second),
            "Footer menu with page shield could not open");
      const auto shield_menu = picker.settings_menu_;
      const HWND shield = WindowFromPoint(page_point);
      wchar_t shield_class[96]{};
      Check(shield != page_hit && GetWindow(shield, GW_OWNER) == hwnd &&
                GetClassNameW(shield, shield_class, std::size(shield_class)) &&
                std::wstring_view(shield_class) == L"AvenCommandScrim" &&
                picker.page_shield_.visible(),
            "Footer menu did not shield its owned page input");
      // Exercise the owned shield; the browser fixture owns physical input.
      SendMessageW(shield, WM_LBUTTONDOWN, MK_LBUTTON, MAKELPARAM(1, 1));
      Check(GetCapture() == shield,
            "Footer outside press did not retain capture through release");
      SendMessageW(shield, WM_LBUTTONUP, 0, MAKELPARAM(1, 1));
      PumpUntil(
          [&] {
            return !shield_menu.IsOpen() && !picker.page_shield_.visible() &&
                   GetCapture() != shield &&
                   WindowFromPoint(page_point) == page_hit;
          },
          "Footer outside click did not close and restore page input");
      Check(target.actions == 0 && target.selections == 0,
            "Consumed footer outside click invoked a Space action");
      picker.SetPageBounds({}, true);
      Check(!picker.OpenSpaceSettings("second", second) &&
                !picker.settings_menu_ && !picker.page_shield_.visible(),
            "Footer menu opened without its required page shield");
      picker.SetPageBounds({}, false);
      Check(
          picker.OpenSpaceSettings("second", second) &&
              menu_space == "second" && target.selections == 0,
          "Keyboard footer context opening selected or targeted another Space");
      const auto menu = picker.settings_menu_;
      PumpUntil([&] { return menu.IsOpen(); },
                "Keyboard footer context menu did not open");
      picker.Update(rows, &target, select, true);
      ++columns[0].ticket;
      ++columns[1].ticket;
      publish();
      Check(menu_current() && picker.settings_menu_ == menu && menu.IsOpen() &&
                picker.controls_[0].button == first &&
                picker.controls_[1].button == second,
            "An unrelated publication retired the footer menu or buttons");
      invoke(menu, L"Move Space Left");
      Check(!target.actions && !target.selections,
            "A retained footer menu dispatched with a replacement ticket");
      Check(picker.OpenSpaceSettings("second", second),
            "Fresh menu could not address the inactive Space");
      invoke(picker.settings_menu_, L"Move Space Left");
      PumpUntil([&] { return target.actions == 1; },
                "Inactive footer move did not dispatch after dismissal");
      Check(target.actions == 1 && target.action_space == "second" &&
                target.ticket == columns[1].ticket && target.selections == 0 &&
                menu_current(),
            "Inactive footer action lost its target or Closed admission");
      ButtonAutomationPeer(second)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
      Check(target.selections == 1 && target.selected == "second" &&
                target.actions == 1,
            "Footer context wiring changed ordinary left-click selection");

      Check(picker.OpenSpaceSettings("second", second,
                                     Windows::Foundation::Point{4, 4}),
            "Pointer footer context opening failed");
      const auto removed_current = menu_current;
      picker.Update(std::span(rows, 1), &target, select, true);
      Check(!removed_current() && !picker.settings_menu_,
            "Removed footer target retained menu authority");
      picker.Update(rows, &target, select, true);
      PumpUntil([&] { return picker.controls_[1].button.IsLoaded(); },
                "Readded footer target did not mount");
      Check(picker.controls_[1].button != second &&
                !picker.OpenSpaceSettings("second", second),
            "Readded Space revived a retired footer button");
      const auto current_button = picker.controls_[1].button;
      Check(picker.OpenSpaceSettings("second", current_button),
            "Readded footer target could not open its menu");
      const auto rebound_menu = picker.settings_menu_;
      const auto rebound_current = menu_current;
      const auto rebound_action = rebound_menu.Items()
                                      .GetAt(rebound_menu.Items().Size() - 1)
                                      .as<MenuFlyoutItem>();
      PumpUntil(
          [&] { return rebound_menu.IsOpen() && rebound_action.IsLoaded(); },
          "Retained footer menu did not finish its first presentation");
      const auto rebound_closed = std::make_shared<bool>(false);
      auto rebound_observer = rebound_menu.Closed(
          auto_revoke,
          [rebound_closed](auto&&, auto&&) { *rebound_closed = true; });
      picker.BindSpaceSettings(factory);
      Check(!rebound_current() && !picker.settings_menu_,
            "Footer factory rebind retained old menu authority");
      PumpUntil([&] { return *rebound_closed && !rebound_menu.IsOpen(); },
                "Retained footer menu did not finish closing after rebind");
      rebound_observer.revoke();
      rebound_menu.ShowAt(current_button);
      invoke(rebound_menu, L"Delete Space");
      Check(target.actions == 1,
            "Retained footer menu dispatched after factory rebind");

      Check(picker.OpenSpaceSettings("second", current_button),
            "Rebound footer menu failed");
      const auto stale_menu = picker.settings_menu_;
      manager.Bind(hwnd, &target, action, nullptr);
      publish();
      invoke(stale_menu, L"Delete Space");
      Check(target.actions == 1,
            "Retained menu dispatched into a rebound manager with reused IDs");
      Check(picker.OpenSpaceSettings("second", current_button),
            "Rebound manager target could not open its menu");
      const auto readded_menu = picker.settings_menu_;
      Check(manager.Update(std::span(columns, 1), {}, {}, {}, L""),
            "Manager target removal failed");
      publish();
      invoke(readded_menu, L"Delete Space");
      Check(target.actions == 1,
            "Readded manager column revived a retained footer menu");
      Check(picker.OpenSpaceSettings("second", current_button),
            "Fresh manager footer menu failed");
      const auto stale_capability = picker.settings_menu_;
      columns[1].capabilities = 0;
      publish();
      invoke(stale_capability, L"Delete Space");
      Check(target.actions == 1,
            "Retained footer menu accepted a withdrawn target capability");
      columns[1].capabilities =
          SpacesManagerCapability(SpacesManagerAction::kDeleteSpace);
      publish();

      Check(picker.OpenSpaceSettings("second", current_button),
            "Ordinary footer target could not open its menu");
      const auto stale_protection = picker.settings_menu_;
      columns[1].protected_space = columns[1].locked = true;
      columns[1].capabilities =
          SpacesManagerCapability(SpacesManagerAction::kUnlockSpace);
      publish();
      invoke(stale_protection, L"Delete Space");
      Check(target.actions == 1,
            "Retained footer menu accepted changed Space protection");
      Check(picker.OpenSpaceSettings("second", current_button),
            "Locked footer target could not open its existing menu");
      bool unlock = false, extra_action = false, disabled_profile = false;
      int disabled_shortcuts = 0;
      for (const auto& item : picker.settings_menu_.Items()) {
        if (const auto action = item.try_as<MenuFlyoutItem>()) {
          if (action.Text() == L"Unlock Private Space…")
            unlock = action.IsEnabled();
          if ((action.Text() == L"Move Space Left" ||
               action.Text() == L"Move Space Right" ||
               action.Text() == L"Delete Space") &&
              action.IsEnabled())
            extra_action = true;
          if ((action.Text() == L"Rename Space…" ||
               action.Text() == L"Change Space Icon…" ||
               action.Text() == L"Edit Theme Color…") &&
              !action.IsEnabled())
            ++disabled_shortcuts;
        } else if (const auto submenu = item.try_as<MenuFlyoutSubItem>();
                   submenu && submenu.Text() == L"Set Profile") {
          disabled_profile = !submenu.IsEnabled();
        }
      }
      Check(unlock && !extra_action && disabled_profile &&
                disabled_shortcuts == 3,
            "Footer menu changed locked/protected manager capabilities");
      columns[1].protected_space = columns[1].locked = false;
      columns[1].capabilities =
          SpacesManagerCapability(SpacesManagerAction::kDeleteSpace);
      publish();

      const auto editor_notifications = std::make_shared<std::vector<bool>>();
      bool editor_popup_closed = false;
      picker.CloseSpaceSettings();
      PumpUntil(
          [&] {
            return std::ranges::all_of(
                VisualTreeHelper::GetOpenPopupsForXamlRoot(host.XamlRoot()),
                [](const auto& popup) {
                  return static_cast<bool>(
                      popup.Child().template try_as<ToolTip>());
                });
          },
          "Footer menu did not close before editor layout check");
      const Windows::UI::Color dark_surface{255, 35, 39, 46};
      manager.ApplyTheme(dark_surface, ElementTheme::Dark);
      manager.Bind(
          hwnd, &target, action,
          [](void*, uint64_t, const SpaceStyleDisplay&) { return true; },
          [&manager, editor_notifications, &editor_popup_closed, &host] {
            const bool open = manager.editor_ && manager.editor_->presented();
            editor_notifications->push_back(open);
            if (!open)
              editor_popup_closed = std::ranges::all_of(
                  VisualTreeHelper::GetOpenPopupsForXamlRoot(host.XamlRoot()),
                  [](const auto& popup) {
                    return static_cast<bool>(
                        popup.Child().template try_as<ToolTip>());
                  });
          });
      const auto editor_panel =
          manager.editor_->Root().Children().GetAt(1).as<Border>();
      const auto check_editor_surface = [&](Windows::UI::Color surface,
                                            ElementTheme theme) {
        const auto background =
            editor_panel.Background().try_as<SolidColorBrush>();
        const bool contrast =
            Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
        Check(background && background.Color() == surface &&
                  editor_panel.RequestedTheme() ==
                      (contrast ? ElementTheme::Default : theme),
              "Space editor lost its opaque window surface or theme");
      };
      check_editor_surface(dark_surface, ElementTheme::Dark);
      columns[1].capabilities |=
          SpacesManagerCapability(SpacesManagerAction::kEditSpace);
      publish();
      manager.Layout(host.ActualWidth(), host.ActualHeight());
      manager.EditSpace("second", current_button);
      Check(manager.SidebarEditorPresented() &&
                *editor_notifications == std::vector<bool>({true}),
            "Footer editor did not notify its sidebar on open");
      const Windows::UI::Color light_surface{255, 248, 249, 252};
      manager.ApplyTheme(light_surface, ElementTheme::Light);
      check_editor_surface(light_surface, ElementTheme::Light);
      Check(manager.DismissModal(), "Footer target editor did not dismiss");
      Check(*editor_notifications == std::vector<bool>({true, false}) &&
                editor_popup_closed && !manager.SidebarEditorPresented() &&
                !manager.editor_->presented(),
            "Manager editor did not refresh layout after its popup closed");
      manager.EditSpace("second", current_button);
      Check(manager.Update(std::span(columns, 1), {}, {}, {}, L"") &&
                !manager.editor_->presented() &&
                !manager.editor_->SavedSpaceMatches("second") &&
                !manager.SidebarEditorPresented(),
            "Removed Space retained its editor or pending draft");
      publish();
      manager.EditSpace("second", current_button);
      manager.DismissForms();
      Check(*editor_notifications ==
                    std::vector<bool>({true, false, true, false, true}) &&
                !manager.SidebarEditorPresented() &&
                !manager.editor_->presented(),
            "Manager editor teardown notified a partially retiring owner");

      Check(picker.OpenSpaceSettings("second", current_button),
            "Current footer target could not reopen its menu");
      const auto hidden_current = menu_current;
      picker.Update(rows, &target, select, false);
      Check(!hidden_current() && !picker.settings_menu_ &&
                !picker.OpenSpaceSettings("second", current_button),
            "Hidden footer retained a menu or accepted context opening");
      picker.Update(rows, &target, select, true);
      Check(picker.OpenSpaceSettings("second", current_button),
            "Restored footer target could not open its menu");
      const auto unloaded_current = menu_current;
      const auto unloading_menu = picker.settings_menu_;
      owner.value.Content(application_host);
      PumpUntil([&] { return !picker.Strip().IsLoaded(); },
                "Footer settings fixture did not unload");
      Check(!unloaded_current() &&
                !picker.OpenSpaceSettings("second", current_button),
            "Unloaded footer retained source authority or accepted opening");
      PumpUntil(
          [&] { return !picker.settings_menu_ && !unloading_menu.IsOpen(); },
          "Unloaded footer did not retire and close its context menu");
    } catch (...) {
      picker.BindSpaceSettings({});
      owner.value.Content(application_host);
      throw;
    }
  }

  static void Continuity(OwnedWindow& owner, const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    {
      const std::vector<uint32_t> swap = {0, 2, 1, 3};
      const auto c_focused = detail::SidebarOrderedSubsequence(swap, 4, 1);
      Check(c_focused == std::vector<bool>({true, true, false, true}),
            "LIS tie detached focused C instead of moving B down");
      Check(detail::SidebarOrderedSubsequence(swap, 4, 2) ==
                std::vector<bool>({true, false, true, true}),
            "LIS tie detached focused B instead of moving C");
      // The focused old child was removed (or focus is outside the panel): no
      // surviving anchor is passed, so the original unconstrained policy
      // applies.
      Check(detail::SidebarOrderedSubsequence(swap, 4, 4) ==
                std::vector<bool>({true, false, true, true}),
            "Removed/outside focus changed ordinary reconciliation");
      const std::vector<uint32_t> rotate = {1, 2, 0};
      Check(detail::SidebarOrderedSubsequence(rotate, 3, 3) ==
                std::vector<bool>({true, true, false}),
            "Unfocused rotation detached both unchanged following rows");
      Check(detail::SidebarOrderedSubsequence(rotate, 3, 2) ==
                std::vector<bool>({false, false, true}),
            "Moving the focused row detached it instead of the other rows");
      Check(detail::SidebarOrderedSubsequence({0, 4, 2, 1, 3}, 4, 2) ==
                std::vector<bool>({true, false, true, false, true}),
            "A new row displaced the surviving focus anchor");

      const std::vector<uint32_t> unmounted_focus = {0, 4, 2, 1, 3};
      Check(detail::SidebarOrderedSubsequence(unmounted_focus, 4, 1) ==
                detail::SidebarOrderedSubsequence(unmounted_focus, 4, 5),
            "An absent-position focus candidate constrained reconciliation");

      std::puts("sidebar_component=continuity_adjacent_before");
      StackPanel swap_order;
      Button a, b, c, d;
      swap_order.Children().Append(a);
      swap_order.Children().Append(b);
      swap_order.Children().Append(c);
      swap_order.Children().Append(d);
      ReconcileSidebarChildren(swap_order, {a, c, b, d});
      Check(swap_order.Children().Size() == 4 &&
                swap_order.Children().GetAt(0) == a &&
                swap_order.Children().GetAt(1) == c &&
                swap_order.Children().GetAt(2) == b &&
                swap_order.Children().GetAt(3) == d,
            "Adjacent reorder changed the resulting child order");
      ReconcileSidebarChildren(swap_order, {a, b, c, d});
      Check(swap_order.Children().GetAt(0) == a &&
                swap_order.Children().GetAt(1) == b &&
                swap_order.Children().GetAt(2) == c &&
                swap_order.Children().GetAt(3) == d,
            "Adjacent reverse reorder changed the resulting child order");
    }
    std::puts("sidebar_component=continuity_rotate_before");
    StackPanel order, foreign;
    Button a, b, c, d;
    Grid ownership_host;
    const auto restore_host = [&] {
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !ownership_host.IsLoaded() &&
                   !order.IsLoaded() && !foreign.IsLoaded();
          },
          "Mounted reconciliation fixture did not unload");
    };
    try {
      order.Children().Append(a);
      order.Children().Append(b);
      order.Children().Append(c);
      ownership_host.Children().Append(order);
      ownership_host.Children().Append(foreign);
      owner.value.Content(ownership_host);
      PumpUntil(
          [&] {
            return ownership_host.IsLoaded() && ownership_host.XamlRoot() &&
                   order.IsLoaded() && foreign.IsLoaded();
          },
          "Mounted reconciliation fixture did not load");
      std::puts("sidebar_component=continuity_rotate_to_end_before");
      ReconcileSidebarChildren(order, {b, c, a});
      std::puts("sidebar_component=continuity_rotate_to_end_after");
      Check(order.Children().GetAt(0) == b && order.Children().GetAt(1) == c &&
                order.Children().GetAt(2) == a,
            "Moving the first row to the end produced the wrong order");
      std::puts("sidebar_component=continuity_rotate_to_front_before");
      ReconcileSidebarChildren(order, {a, b, c});
      std::puts("sidebar_component=continuity_rotate_to_front_after");
      Check(order.Children().GetAt(0) == a && order.Children().GetAt(1) == b &&
                order.Children().GetAt(2) == c,
            "Moving the last row to the front produced the wrong order");
      foreign.Children().Append(d);
      PumpUntil([&] { return d.IsLoaded() && d.XamlRoot(); },
                "Mounted foreign child did not load");
      std::puts("sidebar_component=continuity_foreign_operands_before");
      const auto visual_parent = VisualTreeHelper::GetParent(d);
      const auto logical_parent = d.Parent();
      uint32_t foreign_index = 0;
      const bool foreign_child = foreign.Children().IndexOf(d, foreign_index);
      std::printf(
          "AVEN_SIDEBAR_FOREIGN_OPERANDS visual_parent_null=%d "
          "visual_parent_foreign=%d logical_parent_null=%d "
          "logical_parent_foreign=%d foreign_child=%d foreign_child_index=%u "
          "order_count=%u foreign_count=%u\n",
          !visual_parent, visual_parent == foreign, !logical_parent,
          logical_parent == foreign, foreign_child, foreign_index,
          order.Children().Size(), foreign.Children().Size());
      Check(visual_parent == foreign || logical_parent == foreign,
            "Mounted foreign child did not expose its existing parent");
      bool refused = false;
      std::puts("sidebar_component=continuity_foreign_before");
      try {
        ReconcileSidebarChildren(order, {a, d});
      } catch (const hresult_invalid_argument&) {
        refused = true;
      }
      std::puts("sidebar_component=continuity_foreign_after");
      Check(refused && order.Children().Size() == 3 &&
                order.Children().GetAt(1) == b &&
                foreign.Children().GetAt(0) == d,
            "A foreign-parent batch changed the existing tree before refusal");
      refused = false;
      std::puts("sidebar_component=continuity_duplicate_before");
      try {
        ReconcileSidebarChildren(order, {a, a});
      } catch (const hresult_invalid_argument&) {
        refused = true;
      }
      std::puts("sidebar_component=continuity_duplicate_after");
      Check(refused && order.Children().Size() == 3,
            "A duplicate batch changed the existing tree before refusal");
      std::puts("sidebar_component=continuity_logical_parent_before");
      ContentControl foreign_content;
      Button logical_child;
      foreign_content.Content(logical_child);
      ownership_host.Children().Append(foreign_content);
      PumpUntil(
          [&] {
            return foreign_content.IsLoaded() && logical_child.IsLoaded() &&
                   logical_child.XamlRoot();
          },
          "Mounted logical child did not load");
      Check(logical_child.Parent() == foreign_content,
            "Mounted logical child did not expose its existing content owner");
      refused = false;
      try {
        ReconcileSidebarChildren(order, {a, logical_child});
      } catch (const hresult_invalid_argument&) {
        refused = true;
      }
      Check(refused && order.Children().Size() == 3 &&
                order.Children().GetAt(0) == a &&
                foreign_content.Content() == logical_child,
            "A foreign logical-parent batch changed the existing tree before "
            "refusal");
      refused = false;
      try {
        ReconcileSidebarChildren(order, {a, nullptr});
      } catch (const hresult_invalid_argument&) {
        refused = true;
      }
      Check(refused && order.Children().Size() == 3 &&
                order.Children().GetAt(1) == b,
            "A null child batch changed the existing tree before refusal");
      ReconcileSidebarChildren(order, {b, c});
      ReconcileSidebarChildren(order, {b, c, a});
      Check(order.Children().Size() == 3 && order.Children().GetAt(2) == a,
            "Append/removal lost surviving child identity");
    } catch (...) {
      try {
        restore_host();
      } catch (...) {
        // Preserve the original assertion if failure cleanup also fails.
        std::fprintf(stderr, "AVEN_SIDEBAR_RECONCILE_RESTORE_FAILED\n");
        std::fflush(stderr);
      }
      throw;
    }
    restore_host();

    std::puts("sidebar_component=continuity_sidebar_before");
    SidebarStyle style;
    unsigned commands = 0;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    std::vector<SidebarRowDisplay> rows = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kEssential, "tile-a", L"Essential", L"", false, false,
         false},
        {SidebarRowKind::kPin, "pin-a", L"Pinned", L"", false, false, true},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
        {SidebarRowKind::kRegular, "tab-a", L"A", L"", true, false, false},
        {SidebarRowKind::kRegular, "tab-b", L"B", L"", false, false, false},
    };
    const auto close_id = PinnedSidebarPinCloseID("pin-a", false);
    std::vector<PinnedSidebarTarget> targets = {
        {"space-a", 1}, {"tile-a", 2}, {"pin-a", 3},
        {"tab-a", 4},   {"tab-b", 5},  {close_id.c_str(), 20}};
    unsigned publication = 0;
    const auto publish = [&] {
      std::printf("sidebar_component=continuity_publish_before number=%u\n",
                  ++publication);
      sidebar.Update(rows, targets, [&](auto, auto) { ++commands; });
      std::printf("sidebar_component=continuity_publish_after number=%u\n",
                  publication);
    };
    publish();
    const auto find = [&](const char* id) -> SidebarSpaces::RowControls& {
      const auto row =
          std::ranges::find(sidebar.last_, id, &SidebarSpaces::Row::id);
      Check(row != sidebar.last_.end(), "Continuity fixture row disappeared");
      return sidebar.controls_[row - sidebar.last_.begin()];
    };
    const auto heading = sidebar.space_heading_visual_;
    const auto content = sidebar.content_;
    const auto grid = sidebar.essentials_;
    const auto column = grid.ColumnDefinitions().GetAt(0);
    const auto grid_row = grid.RowDefinitions().GetAt(0);
    const auto pin = find("pin-a").button;
    const auto pin_label = pin.Content();
    const auto pin_icon = pin_label.as<Grid>().Children().GetAt(0);
    const auto tile = find("tile-a").button;
    const auto tile_icon = tile.Content();
    const auto regular = find("tab-b").button;
    const auto regular_label = regular.Content();
    const auto regular_icon = regular_label.as<Grid>().Children().GetAt(0);
    const auto tab_a = find("tab-a").button;
    const auto close = find("pin-a").close;
    const auto end = sidebar.pins_end_;
    const auto slot = sidebar.pins_end_slot_;
    const auto unchanged = [&] {
      Check(sidebar.space_heading_visual_ == heading &&
                sidebar.content_ == content && sidebar.essentials_ == grid &&
                !sidebar.space_motion_ && !sidebar.outgoing_space_.Child() &&
                content.Opacity() == 1 && sidebar.pins_end_ == end &&
                sidebar.pins_end_slot_ == slot &&
                grid.ColumnDefinitions().GetAt(0) == column &&
                grid.RowDefinitions().GetAt(0) == grid_row &&
                find("pin-a").button == pin && pin.Content() == pin_label &&
                pin_label.as<Grid>().Children().GetAt(0) == pin_icon &&
                find("tile-a").button == tile && tile.Content() == tile_icon &&
                find("tab-b").button == regular &&
                regular.Content() == regular_label &&
                regular_label.as<Grid>().Children().GetAt(0) == regular_icon &&
                commands == 0,
            "Same-Space state replaced or faded an unaffected visual");
      Check(content.ChildrenTransitions().Size() == 0,
            "The fixed sidebar hierarchy has entry/reposition transitions");
      for (const auto& panel : {sidebar.rows_.as<Panel>(), grid.as<Panel>()})
        for (const auto& transition : panel.ChildrenTransitions())
          Check(!transition.try_as<AddDeleteThemeTransition>(),
                "Same-Space reconciliation installed entry fades");
    };
    for (auto& row : rows)
      row.can_add_to_split = true;
    targets[3].ticket = 14;
    publish();
    unchanged();
    Check(find("tab-a").button == tab_a && find("pin-a").close == close &&
              close.Visibility() == Visibility::Visible,
          "Availability/ticket refresh replaced a row or its retained close "
          "control");
    targets.back().ticket = 0;
    publish();
    unchanged();
    Check(find("pin-a").close == close &&
              close.Visibility() == Visibility::Collapsed && !close.IsEnabled(),
          "Unavailable close was recreated or stayed interactive");
    const auto remove_id = PinnedSidebarPinCloseID("pin-a", true);
    targets.back().id = remove_id.c_str();
    targets.back().ticket = 21;
    publish();
    unchanged();
    Check(find("pin-a").close == close &&
              close.Visibility() == Visibility::Visible &&
              close.Content().as<FontIcon>().Glyph() == L"\uE738",
          "Changed close action did not refresh the same control's glyph");
    std::puts("sidebar_component=continuity_rename_before");
    sidebar.inline_rename_.emplace();
    sidebar.inline_rename_->id = "pin-a";
    auto& pin_control = find("pin-a");
    const auto pin_row =
        std::ranges::find(sidebar.last_, "pin-a", &SidebarSpaces::Row::id);
    sidebar.Refresh(*pin_row, pin_control);
    Check(pin_control.close == close &&
              close.Visibility() == Visibility::Collapsed &&
              !close.IsEnabled() &&
              pin_control.root.ColumnDefinitions().GetAt(1).Width().Value == 0,
          "A refresh exposed the close control during inline rename");
    sidebar.inline_rename_.reset();
    sidebar.Refresh(*pin_row, pin_control);
    Check(pin_control.close == close &&
              close.Visibility() == Visibility::Visible && close.IsEnabled(),
          "Ending rename did not restore the current close capability");

    std::puts("sidebar_component=continuity_late_sidebar_before");
    SidebarSpaces late_sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    const std::vector<SidebarRowDisplay> late_rows = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kPin, "late-pin", L"Late", L"", false, false, true},
    };
    std::vector<PinnedSidebarTarget> late_targets = {{"space-a", 1},
                                                     {"late-pin", 2}};
    const auto late_publish = [&] {
      late_sidebar.Update(late_rows, late_targets, [](auto, auto) {});
    };
    late_publish();
    auto& late_control = late_sidebar.controls_[1];
    const auto late_button = late_control.button;
    Check(!late_control.close, "A missing capability created a close control");
    late_control.hovered = true;
    const auto late_close_id = PinnedSidebarPinCloseID("late-pin", false);
    late_targets.push_back({late_close_id.c_str(), 3});
    late_publish();
    const auto late_close = late_sidebar.controls_[1].close;
    Check(late_sidebar.controls_[1].button == late_button && late_close &&
              late_close.Visibility() == Visibility::Visible &&
              late_close.IsEnabled() && late_close.Opacity() == 1,
          "A close control added to an already-hovered row stayed invisible");

    rows[5].selected = false;
    rows[6].selected = true;
    publish();
    unchanged();
    Check(find("tab-a").button == tab_a &&
              Automation::AutomationProperties::GetItemStatus(regular) ==
                  L"Selected",
          "Selecting another tab replaced a row or lost its selected state");
    rows[5].selected = true;
    rows[6].selected = false;
    publish();
    unchanged();
    Check(find("tab-a").button == tab_a &&
              Automation::AutomationProperties::GetItemStatus(tab_a) ==
                  L"Selected",
          "Returning selection replaced its existing row");
    rows[5].title = L"A new title";
    publish();
    unchanged();
    Check(find("tab-a").button == tab_a &&
              find("tab-a").tab.title.Text() == L"A new title",
          "Title refresh did not edit the existing text control");
    auto moved = rows[5];
    rows.erase(rows.begin() + 5);
    moved.kind = SidebarRowKind::kPin;
    moved.pinned = true;
    rows.insert(rows.begin() + 3, moved);
    publish();
    unchanged();
    rows.erase(rows.begin() + 3);
    moved.kind = SidebarRowKind::kEssential;
    rows.insert(rows.begin() + 2, moved);
    publish();
    unchanged();
    Check(grid.ColumnDefinitions().Size() == 2 &&
              grid.RowDefinitions().Size() == 1,
          "Essentials shape did not grow locally around its retained "
          "definitions");
  }

  static void FaviconContinuity(const Fixtures& fixtures) {
    SidebarIcons icons;
    SidebarIcons::Visual view;
    const SidebarFaviconDisplay first{
        "tab-a", 0, 1, L"", fixtures.png.data(), fixtures.png.size(),
        nullptr, 0};
    Check(icons.Replace(std::span(&first, 1), [](const auto&) { return true; }),
          "Continuity favicon fixture was refused");
    auto old = icons.state_->entries.at({"tab-a", 0, 1});
    PumpUntil([&] { return old->bitmap != nullptr; });
    const auto root = icons.Refresh(view, "tab-a", 0, 1, L"", 16, nullptr);
    const auto image = root.Children().GetAt(1).as<Image>();
    Check(icons.Refresh(view, "tab-a", 0, 1, L"", 16, nullptr) == root &&
              root.Children().GetAt(1) == image,
          "Identical favicon refresh replaced its displayed image");
    auto next = first;
    next.ticket = 2;
    const auto old_generation = old->generation;
    Check(
        icons.Refresh(view, "tab-a", 0, 2, L"", 16, nullptr) == root &&
            root.Children().GetAt(1) == image &&
            image.Source() == old->bitmap &&
            old->generation == old_generation &&
            !SidebarIcons::Current(icons.state_, {"tab-a", 0, 2}, old),
        "Rows-before-favicons replaced pixels or retagged old async authority");
    Check(icons.Replace(std::span(&next, 1),
                        [](const auto& row) { return row.ticket == 2; }),
          "A current rekeyed favicon was refused");
    const auto fresh = icons.state_->entries.at({"tab-a", 0, 2});
    Check(icons.Refresh(view, "tab-a", 0, 2, L"", 16, nullptr) == root &&
              root.Children().GetAt(1) == image &&
              image.Source() == old->bitmap && fresh != old &&
              !SidebarIcons::Current(icons.state_, {"tab-a", 0, 1}, old),
          "A new admitted ticket lost identical pixels or revived old decode "
          "authority");
    auto empty = next;
    empty.live = nullptr;
    empty.live_size = 0;
    Check(icons.Replace(std::span(&empty, 1),
                        [](const auto& row) { return row.ticket == 2; }) &&
              icons.Refresh(view, "tab-a", 0, 2, L"", 16, nullptr) == root &&
              root.Children().Size() == 1 &&
              root.Children().GetAt(0).as<FontIcon>().Visibility() ==
                  Visibility::Visible,
          "An explicitly empty current favicon batch kept stale decoration");
    next.live = fixtures.tiff.data();
    next.live_size = fixtures.tiff.size();
    Check(icons.Replace(std::span(&next, 1),
                        [](const auto& row) { return row.ticket == 2; }),
          "Changed current favicon bytes were refused");
    const auto changed = icons.state_->entries.at({"tab-a", 0, 2});
    Check(icons.Refresh(view, "tab-a", 0, 2, L"", 16, nullptr) == root &&
              root.Children().GetAt(1) != image &&
              !SidebarIcons::Current(icons.state_, {"tab-a", 0, 2}, fresh),
          "Changed bytes retained an obsolete source or old async publication "
          "authority");
    PumpUntil([&] { return changed->bitmap != nullptr; });
    Check(root.Children().GetAt(1).as<Image>().Source() == changed->bitmap &&
              !icons.Replace(std::span(&first, 1),
                             [](const auto& row) { return row.ticket == 2; }) &&
              icons.state_->entries.at({"tab-a", 0, 2}) == changed,
          "Current decode did not reach its retained view or a stale ticket "
          "was admitted");
  }

  static void ReturnFaviconContinuity(const Fixtures& fixtures) {
    SidebarStyle style;
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false, false},
        {SidebarRowKind::kPin, "tab-a", L"Away", L"", false, false, true},
    };
    const auto away_id = PinnedSidebarPinAwayID("tab-a");
    PinnedSidebarTarget targets[] = {
        {"space-a", 1}, {"tab-a", 2}, {away_id.c_str(), 2}};
    sidebar.Update(rows, targets, [](auto, auto) {});
    auto payload = SidebarFaviconDisplay{
        "tab-a", 0, 2, L"", fixtures.png.data(), fixtures.png.size(),
        nullptr, 0};
    Check(sidebar.SetFavicons(std::span(&payload, 1)),
          "Current leading favicon batch was refused");
    auto entry = sidebar.icons_.state_->entries.at({"tab-a", 0, 2});
    PumpUntil([&] { return entry->bitmap != nullptr; });
    const auto button = sidebar.controls_[1].pin_return;
    const auto icon = button.Content().as<Grid>();
    const auto image = icon.Children().GetAt(1).as<Image>();
    targets[1].ticket = targets[2].ticket = 3;
    sidebar.Update(rows, targets, [](auto, auto) {});
    Check(sidebar.controls_[1].pin_return == button &&
              button.Content() == icon && icon.Children().GetAt(1) == image &&
              image.Source() == entry->bitmap,
          "Leading favicon flashed during rows-before-image publication");
    payload.ticket = 3;
    Check(sidebar.SetFavicons(std::span(&payload, 1)) &&
              sidebar.controls_[1].pin_return == button &&
              button.Content() == icon && icon.Children().GetAt(1) == image &&
              !SidebarIcons::Current(sidebar.icons_.state_, {"tab-a", 0, 2},
                                     entry),
          "Equivalent current leading image replaced its control or revived "
          "old authority");
    payload.live = fixtures.tiff.data();
    payload.live_size = fixtures.tiff.size();
    Check(sidebar.SetFavicons(std::span(&payload, 1)),
          "Changed current leading image batch was refused");
    entry = sidebar.icons_.state_->entries.at({"tab-a", 0, 3});
    PumpUntil([&] { return entry->bitmap != nullptr; });
    Check(
        sidebar.controls_[1].pin_return == button && button.Content() == icon &&
            icon.Children().GetAt(1).as<Image>().Source() == entry->bitmap &&
            icon.Children().GetAt(1) != image,
        "Changed leading image did not update within its current button/icon");
  }

  static void MountedContinuity(OwnedWindow& owner,
                                const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    SidebarStyle style;
    style.Apply({255, 24, 24, 24}, false);
    struct Events {
      unsigned loaded = 0, unloaded = 0, editor_loaded = 0, editor_unloaded = 0;
      std::exception_ptr callback_failure;
    };
    const auto events = std::make_shared<Events>();
    ScrollViewer scroll;
    scroll.Height(180);
    scroll.VerticalScrollMode(ScrollMode::Enabled);
    StackPanel order, nested;
    Grid a, b, c, d;
    for (const auto& row : {a, b, c, d})
      row.Height(60);
    TextBox editor;
    editor.Text(L"retained mounted draft");
    nested.Children().Append(editor);
    c.Children().Append(nested);
    c.Loaded([events](auto&&, auto&&) { ++events->loaded; });
    c.Unloaded([events](auto&&, auto&&) { ++events->unloaded; });
    editor.Loaded([events](auto&&, auto&&) { ++events->editor_loaded; });
    editor.Unloaded([events](auto&&, auto&&) { ++events->editor_unloaded; });
    Border extent;
    extent.Height(800);
    for (const auto& row : {a, b, c, d})
      order.Children().Append(row);
    order.Children().Append(extent);
    scroll.Content(order);
    struct Selection {
      unsigned count = 0, clicks = 0;
      std::string id;
    };
    const auto selection = std::make_shared<Selection>();
    SpacePicker picker(style);
    const char* first = "10000000-0000-4000-8000-000000000001";
    const char* second = "10000000-0000-4000-8000-000000000002";
    const SidebarRowDisplay spaces[] = {
        {SidebarRowKind::kSpace, first, L"First", L"house.fill", true, false,
         false},
        {SidebarRowKind::kSpace, second, L"Second", L"globe", false, false,
         false}};
    const auto choose = +[](void* context, const char* id) {
      auto& current = *static_cast<Selection*>(context);
      ++current.count;
      current.id = id;
    };
    picker.Update(spaces, selection.get(), choose, true);
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    sidebar.BindClearAvailability([] { return true; });
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, first, L"First", L"", true, false, false},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
        {SidebarRowKind::kRegular, second, L"Document", L"", true, false,
         false}};
    const auto clear_key = PinnedSidebarClearID(first);
    const PinnedSidebarTarget targets[] = {
        {first, 1}, {second, 2}, {clear_key.c_str(), 3}};
    unsigned clears = 0;
    sidebar.Update(rows, targets, [&](auto, auto) { ++clears; });
    owner.value.Title(L"Aven sidebar mounted component checks");
    Grid host;
    host.Background(Brush({255, 235, 235, 235}));
    host.Width(360);
    host.Height(480);
    host.Children().Append(scroll);
    owner.value.Content(host);
    PumpUntil([&] {
      return host.IsLoaded() && host.XamlRoot() && editor.IsLoaded() &&
             events->loaded && events->editor_loaded &&
             scroll.ScrollableHeight() > 40;
    });
    std::puts("sidebar_component=mounted_focus_begin");
    Check(editor.Focus(FocusState::Programmatic),
          "The mounted nested editor refused native focus");
    PumpUntil([&] {
      return Input::FocusManager::GetFocusedElement(host.XamlRoot()) == editor;
    });
    editor.SelectionStart(1);
    editor.SelectionLength(3);
    Check(scroll.ChangeView(nullptr, 40.0, nullptr, true),
          "The mounted ScrollViewer refused a real offset");
    PumpUntil([&] { return scroll.VerticalOffset() == 40; });
    const auto before = *events;
    ReconcileSidebarChildren(order, {a, c, b, d, extent});
    const auto drained = std::make_shared<bool>(false);
    Check(host.DispatcherQueue().TryEnqueue([drained] { *drained = true; }),
          "The mounted fixture dispatcher refused its completion turn");
    PumpUntil([&] {
      return *drained &&
             Controls::Primitives::LayoutInformation::GetLayoutSlot(c).Y == 60;
    });
    Check(Input::FocusManager::GetFocusedElement(host.XamlRoot()) == editor &&
              editor.Text() == L"retained mounted draft" &&
              editor.SelectionStart() == 1 && editor.SelectionLength() == 3 &&
              scroll.VerticalOffset() == 40 &&
              events->loaded == before.loaded &&
              events->unloaded == before.unloaded &&
              events->editor_loaded == before.editor_loaded &&
              events->editor_unloaded == before.editor_unloaded,
          "Focused reconciliation detached a nested editor or changed its "
          "focus, draft, selection or scroll offset");
    std::puts("sidebar_component=mounted_picker_begin");
    const auto menu_closed = std::make_shared<unsigned>(0);
    try {
      host.Children().Clear();
      StackPanel footer;
      footer.Children().Append(picker.Control());
      footer.Children().Append(picker.Strip());
      host.Children().Append(footer);
      PumpUntil([&] { return picker.Control().IsLoaded(); },
                "Mounted Space picker control did not load");
      const auto menu = picker.menu_;
      auto closed_observer = menu.Closed(
          auto_revoke, [menu_closed](auto&&, auto&&) { ++*menu_closed; });
      std::puts("sidebar_component=mounted_picker_show_before");
      menu.ShowAt(picker.Control());
      std::puts("sidebar_component=mounted_picker_show_after");
      PumpUntil(
          [&] {
            return menu.IsOpen() && picker.controls_.size() == 2 &&
                   picker.controls_[1].item &&
                   picker.controls_[1].item.IsLoaded();
          },
          "Mounted Space picker menu or second item did not load");
      const auto item = picker.controls_[1].item;
      const auto button = picker.controls_[1].button;
      item.Click([selection](auto&&, auto&&) { ++selection->clicks; });
      picker.Update(spaces, selection.get(), choose, true);
      Check(picker.menu_ == menu && menu.IsOpen() &&
                menu.Target() == picker.Control() &&
                picker.controls_[1].item == item && item.IsLoaded() &&
                picker.controls_[1].button == button,
            "A harmless mounted publication replaced or closed the Space menu");
      const auto peer =
          FrameworkElementAutomationPeer::CreatePeerForElement(item);
      Check(peer && FrameworkElementAutomationPeer::FromElement(item) == peer,
            "The actual mounted menu item has no native automation peer");
      const auto invoke =
          peer.GetPattern(PatternInterface::Invoke).try_as<IInvokeProvider>();
      Check(invoke != nullptr,
            "The native menu peer exposes no Invoke pattern");
      std::puts("sidebar_component=mounted_picker_invoke_before");
      invoke.Invoke();
      std::puts("sidebar_component=mounted_picker_invoke_after");
      PumpUntil(
          [&] {
            return selection->count == 1 && !menu.IsOpen() && *menu_closed > 0;
          },
          "Mounted Space picker Invoke did not select and finish closing");
      Check(*menu_closed == 1,
            "The exact Space menu did not close once after its one Invoke");
      Check(selection->clicks == 1 && selection->id == second,
            "Native menu automation did not deliver exactly one current Click");
      std::puts("sidebar_component=mounted_picker_reopen_before");
      menu.ShowAt(picker.Control());
      std::puts("sidebar_component=mounted_picker_reopen_after");
      PumpUntil([&] { return menu.IsOpen(); },
                "Mounted Space picker menu did not reopen");
      menu.Hide();
      PumpUntil([&] { return !menu.IsOpen() && *menu_closed > 1; },
                "Mounted Space picker menu did not finish canceling");
      Check(*menu_closed == 2,
            "The exact Space menu did not close once for its one cancel");
      closed_observer.revoke();
      Check(selection->count == 1 && selection->clicks == 1,
            "Canceling the native Space menu invoked a selection");
    } catch (...) {
      try {
        const auto count = picker.controls_.size();
        const auto item =
            count > 1 ? picker.controls_[1].item : MenuFlyoutItem{nullptr};
        const auto menu = picker.menu_;
        std::printf(
            "AVEN_SIDEBAR_PICKER_FAILURE selections=%u clicks=%u menu=%u "
            "open=%u loaded=%u controls=%llu item=%u item_loaded=%u "
            "closed=%u\n",
            selection->count, selection->clicks, static_cast<unsigned>(!!menu),
            static_cast<unsigned>(menu && menu.IsOpen()),
            static_cast<unsigned>(picker.Control().IsLoaded()),
            static_cast<unsigned long long>(count),
            static_cast<unsigned>(!!item),
            static_cast<unsigned>(item && item.IsLoaded()), *menu_closed);
      } catch (const hresult_error&) {
      }
      throw;
    }
    std::puts("sidebar_component=mounted_clear_begin");
    host.Children().Clear();
    host.Children().Append(sidebar.Root());
    PumpUntil([&] {
      return sidebar.Root().IsLoaded() && sidebar.clear_.IsLoaded() &&
             sidebar.clear_.XamlRoot() && sidebar.clear_line_.ActualWidth() > 0;
    });
    {
      std::puts("sidebar_component=mounted_space_settings_begin");
      const auto edits = std::make_shared<unsigned>(0);
      sidebar.edit_space_ = [edits](const Button&) { ++*edits; };
      sidebar.BindPinnedSpaceEditor([](const std::string&) { return true; });
      const auto menu =
          sidebar.pinned_heading_.ContextFlyout().as<MenuFlyout>();
      const auto item = menu.Items().GetAt(0).as<MenuFlyoutItem>();
      const auto closed = std::make_shared<unsigned>(0);
      const auto test_lifetime = std::make_shared<int>(0);
      const auto queue = host.DispatcherQueue();
      const auto check_callbacks = [events] {
        if (events->callback_failure)
          std::rethrow_exception(events->callback_failure);
      };
      auto observe_closed = menu.Closed(
          auto_revoke,
          [closed, queue, events, lifetime = std::weak_ptr<int>(test_lifetime),
           menu = make_weak(menu),
           anchor = make_weak(sidebar.pinned_heading_)](auto&&, auto&&) {
            if (lifetime.expired())
              return;
            try {
              if (++*closed == 1) {
                Check(queue.TryEnqueue(
                          Microsoft::UI::Dispatching::DispatcherQueuePriority::
                              High,
                          [menu, anchor, lifetime, events] {
                            if (lifetime.expired())
                              return;
                            try {
                              const auto flyout = menu.get();
                              const auto button = anchor.get();
                              Check(
                                  flyout && button,
                                  "The exact settings menu or anchor retired");
                              flyout.ShowAt(button);
                            } catch (...) {
                              if (!events->callback_failure)
                                events->callback_failure =
                                    std::current_exception();
                            }
                          }),
                      "The settings-menu reopening could not be queued");
              }
            } catch (...) {
              if (!events->callback_failure)
                events->callback_failure = std::current_exception();
            }
          });
      const auto drain = [&] {
        const auto done = std::make_shared<bool>(false);
        Check(queue.TryEnqueue([done] { *done = true; }),
              "The settings-menu queue barrier was refused");
        PumpUntil(
            [&] {
              check_callbacks();
              return *done;
            },
            "The settings-menu queue did not drain");
      };
      menu.ShowAt(sidebar.pinned_heading_);
      PumpUntil(
          [&] {
            check_callbacks();
            return menu.IsOpen() && item.IsLoaded();
          },
          "The mounted settings fallback did not open");
      const auto peer =
          FrameworkElementAutomationPeer::CreatePeerForElement(item);
      Check(peer != nullptr,
            "The mounted settings item has no native automation peer");
      const auto invoke =
          peer.GetPattern(PatternInterface::Invoke).try_as<IInvokeProvider>();
      Check(invoke != nullptr,
            "The native settings peer has no Invoke pattern");
      invoke.Invoke();
      PumpUntil(
          [&] {
            check_callbacks();
            return *closed == 1 && menu.IsOpen() && item.IsLoaded();
          },
          "The settings fallback did not finish its first close/reopen");
      drain();
      Check(*edits == 0,
            "A previous Opening's queued Edit ran after the menu reopened");
      menu.Hide();
      PumpUntil(
          [&] {
            check_callbacks();
            return *closed == 2 && !menu.IsOpen();
          },
          "The reopened settings fallback did not finish canceling");
      try {
        invoke.Invoke();
      } catch (const hresult_error& error) {
        const HRESULT result = error.code().value;
        if (result != UIA_E_ELEMENTNOTAVAILABLE &&
            result != UIA_E_ELEMENTNOTENABLED)
          throw;
        std::printf(
            "sidebar_component=hidden_settings_invoke_refused hresult=0x%08x\n",
            static_cast<unsigned>(result));
      }
      drain();
      Check(*edits == 0 && *closed == 2 && !menu.IsOpen(),
            "A hidden retained settings item invoked Edit or reopened");
      menu.ShowAt(sidebar.pinned_heading_);
      PumpUntil(
          [&] {
            check_callbacks();
            return menu.IsOpen() && item.IsLoaded();
          },
          "The current settings fallback did not reopen");
      const auto current_peer =
          FrameworkElementAutomationPeer::CreatePeerForElement(item);
      Check(current_peer != nullptr,
            "The reopened settings item has no native automation peer");
      const auto current_invoke =
          current_peer.GetPattern(PatternInterface::Invoke)
              .try_as<IInvokeProvider>();
      Check(current_invoke != nullptr,
            "The reopened settings peer has no Invoke pattern");
      current_invoke.Invoke();
      PumpUntil(
          [&] {
            check_callbacks();
            return *closed == 3 && !menu.IsOpen() && *edits == 1;
          },
          "The current settings fallback did not select exactly once");
      drain();
      Check(*edits == 1,
            "The current settings Opening dispatched more than one Edit");
      std::puts("sidebar_component=mounted_space_settings_complete");
    }
    sidebar.SetControlsHovered(true);
    Check(sidebar.clear_.IsHitTestVisible() && sidebar.clear_.Opacity() == 1 &&
              static_cast<bool>(sidebar.clear_.OpacityTransition()) ==
                  SidebarAnimationsEnabled(),
          "Loaded hover did not retain the native Clear reveal path");
    const double inset =
        std::clamp(1 - (sidebar.clear_.DesiredSize().Width + 8) /
                           sidebar.clear_line_.ActualWidth(),
                   0.0, 1.0);
    PumpUntil([&] {
      return std::abs(sidebar.clear_line_scale_.ScaleX() - inset) < 0.0001;
    });
    sidebar.SetControlsHovered(false);
    Check(sidebar.clear_.Focus(FocusState::Keyboard),
          "The real hidden Clear control refused keyboard-classified focus");
    PumpUntil([&] {
      return Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                 sidebar.clear_ &&
             sidebar.clear_.Opacity() == 1;
    });
    sidebar.RefreshClear(false);
    Check(sidebar.clear_.IsEnabled() && sidebar.clear_.IsHitTestVisible() &&
              sidebar.clear_.IsTabStop() &&
              !sidebar.clear_.OpacityTransition() && !sidebar.clear_motion_,
          "Immediate Clear settle lost availability or retained native motion");
    host.Children().Clear();
    PumpUntil([&] {
      return !sidebar.Root().IsLoaded() && !sidebar.clear_.IsLoaded();
    });
    sidebar.SetControlsHovered(true);
    Check(sidebar.clear_.Opacity() == 1 &&
              !sidebar.clear_.OpacityTransition() && !sidebar.clear_motion_,
          "An unloaded Clear refresh restarted native animation");
    host.Children().Append(sidebar.Root());
    PumpUntil([&] { return sidebar.clear_.IsLoaded(); });
    sidebar.SetControlsHovered(false);
    sidebar.SetControlsHovered(true);
    Check(
        sidebar.clear_.Opacity() == 1 &&
            static_cast<bool>(sidebar.clear_.OpacityTransition()) ==
                SidebarAnimationsEnabled() &&
            clears == 0,
        "Clear re-entry lost reveal behavior or dispatched without invocation");
    owner.value.Content(application_host);
    PumpUntil([&] {
      return application_host.IsLoaded() && !host.IsLoaded() &&
             !sidebar.Root().IsLoaded() && !picker.Control().IsLoaded();
    });
    std::puts("sidebar_component=mounted_checks_complete");
  }

  static void CheckSpline(
      const Microsoft::UI::Xaml::Media::Animation::Timeline& timeline,
      int milliseconds,
      Windows::Foundation::Point first,
      Windows::Foundation::Point second) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const auto frames =
        timeline.as<DoubleAnimationUsingKeyFrames>().KeyFrames();
    Check(frames.Size() == 2,
          "Motion lost its explicit interruption endpoints");
    const auto end = frames.GetAt(1).as<SplineDoubleKeyFrame>();
    Check(end.KeyTime().TimeSpan == std::chrono::milliseconds(milliseconds) &&
              end.KeySpline().ControlPoint1() == first &&
              end.KeySpline().ControlPoint2() == second,
          "Motion differs from Aven's macOS timing curve");
  }

  static void SharedChromeSurface(OwnedWindow& owner,
                                  const Grid& application_host) {
    BrowserBackground background;
    Grid root, sidebar;
    BrowserTitleBar title(background.style());
    background.Attach(root);
    const auto base = root.Children().GetAt(0).as<Border>();
    const auto bottom = root.Children().GetAt(1).as<Border>();
    root.Children().Append(sidebar);
    root.Children().Append(title.Root());
    owner.value.Content(root);
    PumpUntil([&] { return root.IsLoaded(); });
    const bool high_contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    for (const auto requested_appearance :
         {SpaceAppearance::kLight, SpaceAppearance::kDark}) {
      for (const int gradient_count : {0, 3}) {
        SpaceStyleDisplay style{};
        style.tint = L"#5577AA";
        style.appearance = requested_appearance;
        style.effective_opacity = 0.45;
        style.effective_grain = 0.6;
        style.gradient_count = gradient_count;
        style.hue = 0.2;
        style.second_hue = 0.6;
        style.third_hue = 0.8;
        style.saturation = 0.4;
        background.SetSpaceStyle(style);
        background.Apply(root, sidebar, false);
        if (!high_contrast) {
          PumpUntil([&] {
            return root.ActualTheme() ==
                   (requested_appearance == SpaceAppearance::kDark
                        ? ElementTheme::Dark
                        : ElementTheme::Light);
          });
          background.Apply(root, sidebar, false);
        }
        for (const double width : {560.0, 1024.0}) {
          root.Width(width);
          root.Height(600);
          root.UpdateLayout();
          Check(root.Children().Size() == 4 &&
                    root.Children().GetAt(0) == base &&
                    root.Children().GetAt(1) == bottom &&
                    !root.Background() && !base.IsHitTestVisible() &&
                    Automation::AutomationProperties::GetAccessibilityView(
                        base) == Automation::Peers::AccessibilityView::Raw &&
                    bottom.Parent() == root && !bottom.IsHitTestVisible() &&
                    Automation::AutomationProperties::GetAccessibilityView(
                        bottom) == Automation::Peers::AccessibilityView::Raw,
                "Chrome added a second wash or an interactive backdrop");
          Check(sidebar.Background() == background.style().clear() &&
                    title.Root().Background() == sidebar.Background() &&
                    root.Background() != sidebar.Background(),
                "Sidebar/title no longer reveal the common root backdrop");
          const auto stops =
              base.Background().as<LinearGradientBrush>().GradientStops();
          Check(stops.Size() == 2 && stops.GetAt(0).Color().A == 255 &&
                    stops.GetAt(1).Color().A == 255,
                "Non-material chrome lost its opaque fallback");
          Check((stops.GetAt(0).Color() == stops.GetAt(1).Color()) ==
                    (high_contrast || !gradient_count),
                "Retained diagonal did not switch between solid and gradient");
          const auto texture = base.Child().as<Controls::Image>();
          Check(!texture.IsHitTestVisible() &&
                    (texture.Visibility() == Visibility::Visible) ==
                        (!high_contrast &&
                         Windows::UI::ViewManagement::UISettings()
                             .AdvancedEffectsEnabled()),
                "Grain intercepted input or ignored accessibility settings");
          Check(bottom.Visibility() == (!high_contrast && gradient_count == 3
                                            ? Visibility::Visible
                                            : Visibility::Collapsed),
                "Space bottom fade no longer follows the root gradient");
        }
      }
    }
    const auto detached = background.Detach(root);
    Check(root.Children().Size() == 2 && detached.Children().Size() == 2 &&
              detached.Children().GetAt(0) == base &&
              detached.Children().GetAt(1) == bottom &&
              !detached.IsHitTestVisible() && !root.Background(),
          "Native page backdrop lost paint identity or retained an input layer");
    Check(detached.RequestedTheme() == root.RequestedTheme(),
          "Detached backdrop lost its initial Space appearance");
    SpaceStyleDisplay detached_style{};
    detached_style.appearance = SpaceAppearance::kLight;
    background.SetSpaceStyle(detached_style);
    background.Apply(root, sidebar, false);
    Check(detached.RequestedTheme() == root.RequestedTheme(),
          "Detached backdrop stopped following Space appearance changes");
    owner.value.Content(application_host);
    PumpUntil([&] { return !root.IsLoaded(); });
  }

  static void CheckSiteAppearance(SiteTransparencySettings& styles,
                                  const Grid& host) {
    using namespace Automation::Peers;
    const auto peer = [](const Control& control, const wchar_t* name) {
      const auto item =
          FrameworkElementAutomationPeer::CreatePeerForElement(control);
      Check(item && item.GetName() == name && control.IsTabStop() &&
                control.IsEnabled() && control.IsLoaded() &&
                control.Visibility() == Visibility::Visible &&
                control.HighContrastAdjustment() !=
                    ElementHighContrastAdjustment::None,
            "Site editor lost accessible naming, keyboard or contrast support");
      return item;
    };
    PumpUntil(
        [&] {
          return styles.css_.IsLoaded() && styles.hidden_.IsLoaded() &&
                 styles.preview_.IsLoaded();
        },
        "Site Appearance controls did not mount");
    Check(styles.hidden_.Children().Size() == 2,
          "Site Appearance omitted the hidden element");
    const auto restore = styles.hidden_.Children().GetAt(1).as<Button>();
    const auto contrast =
        Windows::UI::ViewManagement::AccessibilitySettings().HighContrast();
    const auto css = styles.css_;
    const auto dialog = styles.dialog_;
    Check(css.Focus(FocusState::Keyboard), "CSS input refused keyboard focus");
    css.Select(1, 4);
    for (auto theme : {ElementTheme::Light, ElementTheme::Dark}) {
      host.RequestedTheme(theme);
      PumpUntil(
          [&] {
            return host.ActualTheme() == theme &&
                   dialog.ActualTheme() == theme &&
                   css.ActualTheme() == theme && restore.ActualTheme() == theme;
          },
          "Site editor did not follow the active Settings theme");
      Check(styles.dialog_ == dialog && styles.css_ == css &&
                css.Text() == L"main { color: blue; }" &&
                css.SelectionStart() == 1 && css.SelectionLength() == 4 &&
                Input::FocusManager::GetFocusedElement(css.XamlRoot()) == css,
            "Site theme change replaced the draft or moved its selection");
      peer(styles.host_, L"Website host for this style");
      peer(styles.enabled_, L"Use transparency for this site");
      peer(styles.custom_, L"Use custom CSS");
      peer(css, L"Custom CSS, up to 100 kilobytes");
      peer(styles.preview_, L"Preview");
      peer(restore, L"Restore 1 · aside");
      Check(!dialog.PrimaryButtonStyle() && !dialog.CloseButtonStyle() &&
                !dialog.SecondaryButtonStyle(),
            "Site editor replaced the system action styles");
    }
    styles.host_.Text(L"invalid");
    PumpUntil([&] { return !dialog.IsPrimaryButtonEnabled(); },
              "Invalid host left Save available");
    const auto error = FrameworkElementAutomationPeer::CreatePeerForElement(
        styles.editor_error_);
    Check(error && !styles.editor_error_.Text().empty() &&
              error.GetName() == styles.editor_error_.Text() &&
              error.GetLiveSetting() == AutomationLiveSetting::Polite &&
              !styles.preview_.IsEnabled(),
          "Invalid host was not exposed as a polite validation error");
    styles.host_.Text(L"example.test");
    PumpUntil(
        [&] {
          return dialog.IsPrimaryButtonEnabled() &&
                 styles.preview_.IsEnabled() &&
                 styles.editor_error_.Text().empty();
        },
        "A corrected host retained stale validation state");
    peer(restore, L"Restore 1 · aside")
        .GetPattern(PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    PumpUntil(
        [&] {
          return !styles.hidden_.Children().Size() &&
                 Input::FocusManager::GetFocusedElement(css.XamlRoot()) ==
                     styles.custom_;
        },
        "Restore did not remove the draft rule and return keyboard focus");
    std::printf("site_appearance=themes_and_peers_passed high_contrast=%d\n",
                int(contrast));
  }

  static void SearchProviderControls(OwnedWindow& owner,
                                     const Grid& application_host) {
    struct State {
      bool readable = true, managed = true, suggestions = true;
      unsigned writes = 0;
      std::string profile = "first";
    } state;
    NativeSearchSettingsCallbacks callbacks{};
    callbacks.read = [](void* context, const char*, void* sink,
                        NativeSearchSettingsSnapshot visit) {
      const auto& state = *static_cast<State*>(context);
      if (!state.readable)
        return false;
      const WebsiteProfileOption profiles[] = {{"first", L"First"},
                                               {"second", L"Second"}};
      const NativeSearchEngineDisplay engines[] = {{L"one", L"One", true},
                                                   {L"two", L"Two", true}};
      const auto& engine = engines[state.profile == "first" ? 0 : 1];
      const NativeSearchSettingsDisplay snapshot{
          1,
          NativeSearchAvailability::kReady,
          state.managed,
          state.managed,
          true,
          true,
          true,
          false,
          state.suggestions,
          engine.keyword,
          engine.name,
          L"",
          NativeSearchMirrorStatus::kSynced,
          L""};
      visit(sink, profiles, 2, state.profile.c_str(), snapshot, engines, 2);
      return true;
    };
    callbacks.set_engine = [](void* context, const char*, uint64_t,
                              const wchar_t*, void* sink,
                              void (*error)(void*, const wchar_t*)) {
      ++static_cast<State*>(context)->writes;
      error(sink, L"Fixture engine refused");
      return false;
    };
    callbacks.set_suggestions = [](void* context, const char*, uint64_t,
                                   bool value, void*,
                                   void (*)(void*, const wchar_t*)) {
      auto& state = *static_cast<State*>(context);
      ++state.writes;
      state.suggestions = value;
      return true;
    };
    auto lifetime = std::make_shared<int>(0);
    ProfileSearchSettings search(
        &state, callbacks, lifetime,
        [&](const std::string& id) { return id == state.profile; },
        [&] { search.Refresh(state.profile); });
    owner.value.Content(search.root());
    PumpUntil([&] { return search.root().IsLoaded(); });
    Check(search.Refresh("first") && !search.engine_.IsEnabled() &&
              !search.suggestions_.IsEnabled() && search.suggestions_.IsOn() &&
              !search.status_.Text().empty(),
          "Managed values were editable or missing their status");
    search.engine_.SelectedIndex(1);
    search.suggestions_.IsOn(false);
    Check(!state.writes && search.engine_.SelectedIndex() == 0 &&
              search.suggestions_.IsOn(),
          "Managed changes escaped policy or left false values");
    state.managed = false;
    Check(search.Refresh("first") && search.engine_.IsEnabled(),
          "Removing policy did not restore editing");
    search.engine_.SelectedIndex(1);
    Check(state.writes == 1 && search.engine_.SelectedIndex() == 0 &&
              search.error_.Text() == L"Fixture engine refused",
          "Refused selection replaced the effective default");
    search.suggestions_.IsOn(false);
    Check(
        state.writes == 2 && !state.suggestions && search.error_.Text().empty(),
        "Suggestion consent did not read back");
    Check(!search.Refresh("second") && !search.engine_.IsEnabled() &&
              !search.engine_.Items().Size() && search.status_.Text().empty(),
          "Mismatched owner exposed the previous profile's engine");
    state.profile = "second";
    Check(search.Refresh("second") && search.engine_.SelectedIndex() == 1,
          "The scoped profile did not recover after a stale read");
    state.readable = false;
    Check(!search.Refresh("second") && !search.engine_.Items().Size() &&
              !search.suggestions_.IsEnabled(),
          "An unavailable snapshot retained search choices");
    lifetime.reset();
    Check(!search.Refresh("second") && state.writes == 2,
          "Retired owner accepted a search update");
    owner.value.Content(application_host);
    PumpUntil([&] { return !search.root().IsLoaded(); });
  }

  static void SiteTransparencyControls(OwnedWindow& owner,
                                       const Grid& application_host,
                                       bool unified = false) {
    struct State {
      bool readable = true, allowed = true, transparent = false,
           automatic = false, updating = false, refuse = false, exact = false;
      unsigned writes = 0, updates = 0, saves = 0, closes = 0;
      bool appearance = false;
      bool stale = false, script_enabled = false, preview = false;
      bool pending_revocation = false, preview_allowed = false;
      unsigned runs = 0, script_writes = 0;
      std::wstring script;
      double hue = 0, strength = 0;
      double checked = 0;
      const char* update_error = "";
      std::string saved_css;
      struct Draft {
        State* state;
        std::string host, css;
        bool enabled = true, hidden = true;
        int choice = 1;
      };
    } state;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SiteStyleSettingsCallbacks callbacks{};
    static_cast<SiteStyleSettingsCallbacksV2&>(callbacks) = {
        +[](void* context, HWND, const char* query, void* sink,
            AvenCoreSiteStyleStateVisitor state_visit,
            AvenCoreSiteStyleRowVisitor row) {
          const auto& state = *static_cast<State*>(context);
          if (!state.readable)
            return false;
          state_visit(sink, state.transparent, state.automatic, state.updating,
                      state.checked, 1, state.update_error);
          if (!query || !*query ||
              std::string("example.test").find(query) != std::string::npos)
            row(sink, "example.test", state.exact, true);
          return true;
        },
        +[](void* context, HWND, bool automatic, bool value, void* sink,
            void (*error)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          if (state.refuse) {
            error(sink, L"Fixture preference refused");
            return false;
          }
          (automatic ? state.automatic : state.transparent) = value;
          return true;
        },
        +[](void* context, HWND) {
          auto& state = *static_cast<State*>(context);
          ++state.updates;
          state.update_error = "";
          state.updating = true;
          return true;
        },
        +[](void*, HWND) { return true; },
        +[](void* context, HWND, const char* host, bool current) -> void* {
          auto* state = static_cast<State*>(context);
          return new State::Draft{state, current ? "example.test" : host,
                                  state->saved_css};
        },
        +[](void*, HWND, void* value, void* sink,
            AvenCoreSiteStyleDraftVisitor visit) {
          auto& draft = *static_cast<State::Draft*>(value);
          visit(sink, draft.host.c_str(), draft.enabled, draft.css.c_str(),
                draft.state->exact && draft.host == "example.test",
                draft.host.find('.') != std::string::npos &&
                    draft.css.size() <= 100000);
          return true;
        },
        +[](void*, HWND, void* value, const char* host, bool enabled,
            const char* css, void* sink, AvenCoreSiteStyleDraftVisitor visit) {
          auto& draft = *static_cast<State::Draft*>(value);
          if (std::string_view(host).size() > 16384)
            return false;
          draft.host = host;
          draft.enabled = enabled;
          draft.css = css;
          visit(sink, host, enabled, css,
                draft.state->exact && draft.host == "example.test",
                draft.host.find('.') != std::string::npos &&
                    draft.css.size() <= 100000);
          return true;
        },
        +[](void*, HWND, void* value, bool reset, void* sink,
            void (*error)(void*, const wchar_t*)) {
          auto& draft = *static_cast<State::Draft*>(value);
          if (draft.state->refuse) {
            error(sink, L"Fixture save refused");
            return false;
          }
          ++draft.state->saves;
          draft.state->saved_css = reset ? "" : draft.css;
          draft.css = draft.state->saved_css;
          draft.state->exact = !reset;
          return true;
        },
        +[](void* value) {
          auto* draft = static_cast<State::Draft*>(value);
          draft->state->preview = false;
          ++draft->state->closes;
          delete draft;
        },
    };
    callbacks.appearance = [](void* value, int choice, void* sink,
                              AvenCoreHiddenVisitor visit) {
      auto& draft = *static_cast<State::Draft*>(value);
      if (!draft.state->appearance)
        return -2;
      if (choice >= 0)
        draft.choice = choice;
      if (visit && draft.hidden)
        visit(sink, "body>aside:nth-child(1):nth-last-child(1)", "aside");
      return draft.choice;
    };
    callbacks.restore = [](void* value, const char* selector) {
      auto& draft = *static_cast<State::Draft*>(value);
      return std::string_view(selector) ==
                 "body>aside:nth-child(1):nth-last-child(1)" &&
             std::exchange(draft.hidden, false);
    };
    callbacks.preview = [](void*, bool) { return true; };
    if (unified) {
      state.appearance = true;
      callbacks.editor = [](void* opaque, void* sink,
                            void (*visit)(void*, const SiteEditorDisplay&)) {
        const auto& item = *static_cast<State::Draft*>(opaque)->state;
        if (!item.allowed)
          return false;
        visit(sink,
              {L"https://example.test:8443", L"Work · fixture-profile",
               item.script.c_str(), !item.script.empty(), item.script_enabled,
               item.stale ? L"Document changed." : L"", !item.stale, item.hue,
               item.strength, item.preview_allowed && !item.stale,
               item.pending_revocation});
        return true;
      };
      callbacks.set_tint = [](void* opaque, double hue, double strength) {
        auto& item = *static_cast<State::Draft*>(opaque)->state;
        item.hue = hue;
        item.strength = strength;
        return true;
      };
      callbacks.preview = [](void* opaque, bool start) {
        auto& item = *static_cast<State::Draft*>(opaque)->state;
        item.preview = start && item.preview_allowed && !item.stale;
        return !start || item.preview;
      };
      callbacks.preview_active = [](void* opaque) {
        auto& item = *static_cast<State::Draft*>(opaque)->state;
        return item.preview && !item.stale;
      };
      callbacks.script = [](void* opaque, SiteScriptAction action,
                            const wchar_t* source, bool confirm, void* sink,
                            void (*error)(void*, const wchar_t*)) {
        using Action = SiteScriptAction;
        using Result = SiteScriptResult;
        auto& item = *static_cast<State::Draft*>(opaque)->state;
        if (item.stale || item.refuse) {
          error(sink, L"Fixture script write refused");
          return Result::kRefused;
        }
        if (!confirm && (action == Action::kEnable || action == Action::kRun) &&
            (!item.script_enabled || item.script != source))
          return Result::kNeedsConfirmation;
        if (action == Action::kRun) {
          ++item.runs;
        } else {
          ++item.script_writes;
          item.pending_revocation = false;
          item.script_enabled = action == Action::kEnable;
          if (action != Action::kDisable)
            item.script = action == Action::kDelete ? L"" : source;
        }
        return Result::kAccepted;
      };
    }
    auto lifetime = std::make_shared<int>(0);
    bool nested = false;
    SiteTransparencySettings styles(
        &state, hwnd, callbacks, lifetime, [&] { return state.allowed; },
        [&](bool value) { nested = value; });
    Grid host;
    StackPanel controls;
    controls.Children().Append(styles.summary());
    controls.Children().Append(styles.root());
    host.Children().Append(controls);
    owner.value.Content(host);
    PumpUntil([&] { return styles.summary().IsLoaded(); });
    Check(styles.Refresh() && styles.rows_.size() == 1 &&
              !styles.transparent_.IsOn(),
          "Style controls did not read real effective callback values");
    if (unified) {
      using namespace Automation::Peers;
      using Action = SiteScriptAction;
      using Page = SiteTransparencySettings::Page;
      const auto invoke = [](const Button& button) {
        Check(button.IsEnabled() && button.Focus(FocusState::Keyboard),
              "Site editor button did not accept keyboard focus");
        ButtonAutomationPeer(button)
            .GetPattern(PatternInterface::Invoke)
            .as<Automation::Provider::IInvokeProvider>()
            .Invoke();
      };
      invoke(styles.launcher_);
      PumpUntil([&] { return nested && styles.current_.IsLoaded(); });
      invoke(styles.current_);
      PumpUntil([&] { return styles.dialog_ && styles.dialog_.IsLoaded(); });
      Check(styles.script_ && styles.tint_ && styles.page_ == Page::kColors &&
                styles.hidden_.Children().Size() == 2,
            "Settings did not open Colors and existing cleanup controls");
      auto& tint = *styles.tint_;
      auto& script = *styles.script_;
      Check(Automation::AutomationProperties::GetName(tint.hue_) ==
                    L"Page tint hue" &&
                Automation::AutomationProperties::GetName(tint.strength_) ==
                    L"Page tint strength",
            "Page tint sliders have no accessible names");
      // The draft became eligible since the last script snapshot.
      Check(!script.can_preview(), "Fixture expected an ineligible snapshot");
      tint.strength_.Value(10);
      Check(!state.preview && !styles.editor_error_.Text().empty(),
            "Tint bypassed a refused preview");
      state.preview_allowed = true;
      tint.Drag({148, 74});
      Check(
          state.preview && state.strength == 1 &&
              std::abs(state.hue - .25) < .001 &&
              Canvas::GetLeft(tint.primary_) > Canvas::GetLeft(tint.opposite_),
          "Wheel did not map hue, opposite handle and outward strength");
      tint.strength_.Value(48);
      Check(std::abs(state.strength - .48) < .001,
            "Strength slider did not preview");
      invoke(tint.reset_);
      PumpUntil([&] { return state.strength == 0; });
      Check(styles.hidden_.Children().Size() == 2 && styles.enabled_.IsOn(),
            "Reset tint changed other appearance choices");
      const auto open = [&](Page page) {
        invoke(styles.tabs_[static_cast<size_t>(page)]);
        PumpUntil([&] { return styles.page_ == page; });
      };
      open(Page::kCSS);
      styles.css_.Text(L"main { color: blue; }");
      PumpUntil([&] { return !state.preview; });
      invoke(styles.preview_);
      PumpUntil([&] { return state.preview; });
      open(Page::kScript);
      Check(styles.dialog_.PrimaryButtonText().empty() &&
                std::wstring_view(script.scope_.Text())
                        .find(L"https://example.test:8443") !=
                    std::wstring_view::npos &&
                std::wstring_view(script.scope_.Text())
                        .find(L"fixture-profile") != std::wstring_view::npos,
            "Script scope was missing or had an appearance save action");
      Check(script.code_.Focus(FocusState::Keyboard), "JS field lost focus");
      script.code_.Text(L"// local draft");
      PumpUntil([&] { return script.run_.IsEnabled(); });
      for (auto theme : {ElementTheme::Dark, ElementTheme::Light}) {
        host.RequestedTheme(theme);
        PumpUntil([&] { return styles.dialog_.ActualTheme() == theme; });
        Check(script.code_.Text() == L"// local draft" &&
                  script.code_.FocusState() != FocusState::Unfocused,
              "Theme change replaced the JS draft or moved focus");
      }
      for (size_t i = 0; i < styles.tabs_.size(); ++i) {
        const auto button = styles.tabs_[i];
        const auto text = unbox_value<hstring>(button.Content());
        const bool selected = static_cast<Page>(i) == Page::kScript;
        Check(std::wstring_view(text).starts_with(L"\u2713 ") == selected &&
                  (Automation::AutomationProperties::GetItemStatus(button) ==
                   L"Selected") == selected,
              "Site tab selection disappeared when the field took focus");
      }
      styles.editor_.Width(260);
      PumpUntil([&] {
        return script.manage_row_.Orientation() == Orientation::Vertical;
      });
      Check(script.run_row_.Orientation() == Orientation::Vertical &&
                script.decisions_.Orientation() == Orientation::Vertical,
            "Narrow script actions did not stack");
      invoke(script.run_);
      PumpUntil([&] { return script.pending_ == Action::kRun; });
      Check(!state.runs && !state.script_writes && script.code_.IsReadOnly(),
            "Run dispatched without approval");
      invoke(script.back_);
      PumpUntil([&] { return !script.pending_; });
      Check(!state.runs && !state.script_writes,
            "Cancellation ran or saved a script");
      styles.editor_.ClearValue(FrameworkElement::WidthProperty());
      invoke(script.run_);
      PumpUntil([&] { return script.pending_ == Action::kRun; });
      // Do not pump or change HWND admission during this background round trip.
      Check(state.preview, "CSS preview ended before Settings deactivation");
      styles.WindowActivationChanged(false);
      Check(!state.preview && !styles.previewing_ && !script.pending_ &&
                script.code_.Text().empty() && script.confirmed_.empty() &&
                script.warning_.Text().empty() &&
                script.scope_.Text() == L"Local JavaScript" &&
                script.body_.Visibility() == Visibility::Collapsed &&
                !script.Read(),
            "Deactivation left the preview, source or permission active");
      styles.WindowActivationChanged(true);
      script.Act(Action::kRun, true);
      Check(!state.preview && !state.runs && !state.script_writes &&
                !script.pending_ && script.code_.Text() == L"// local draft" &&
                !script.code_.IsReadOnly() && script.dirty(),
            "Quick reactivation restored a confirmation or lost the draft");
      state.allowed = false;
      Check(!script.Read() &&
                script.body_.Visibility() == Visibility::Collapsed &&
                script.scope_.Text() == L"Local JavaScript" &&
                script.code_.Text().empty(),
            "Inactive Settings exposed the bound site or its script");
      state.allowed = true;
      Check(script.Read() && script.code_.Text() == L"// local draft" &&
                script.dirty(),
            "Re-admission lost the script draft");
      invoke(script.run_);
      PumpUntil([&] { return script.pending_ == Action::kRun; });
      invoke(script.confirm_);
      PumpUntil([&] { return state.runs == 1; });
      Check(!state.script_enabled && !state.script_writes && script.dirty(),
            "Run changed persistent approval");
      open(Page::kCSS);
      Check(styles.css_.Text() == L"main { color: blue; }" && !state.saves,
            "Switching tabs changed CSS");
      Check(
          !styles.Save(false) && state.saves == 1 && styles.dialog_ &&
              script.code_.Text() == L"// local draft" && state.preview &&
              styles.page_ == Page::kScript,
          "Appearance save discarded the JS draft or failed to resume preview");
      open(Page::kColors);
      styles.ConfirmReset();
      Check(styles.reset_confirm_ && !styles.Save(true) &&
                styles.page_ == Page::kScript && styles.css_.Text().empty() &&
                state.saved_css.empty() && state.saves == 2 &&
                script.code_.Text() == L"// local draft" && state.preview,
            "Appearance reset discarded the JS draft or left stale CSS");
      state.refuse = true;
      invoke(script.save_);
      PumpUntil([&] {
        return script.feedback_.Text() == L"Fixture script write refused";
      });
      Check(!state.script_writes && script.dirty(), "Refusal erased the draft");
      state.refuse = false;
      invoke(script.save_);
      PumpUntil([&] { return state.script_writes == 1; });
      Check(!state.script_enabled && !script.dirty(), "Saving enabled a draft");
      invoke(script.enable_);
      PumpUntil([&] { return script.pending_ == Action::kEnable; });
      invoke(script.confirm_);
      PumpUntil([&] { return state.script_enabled; });
      script.code_.Text(L"// edited");
      PumpUntil([&] { return script.enable_.IsEnabled(); });
      invoke(script.run_);
      PumpUntil([&] { return script.pending_ == Action::kRun; });
      Check(state.runs == 1, "Changed code inherited approval");
      invoke(script.back_);
      PumpUntil([&] { return !script.pending_; });
      state.pending_revocation = true;
      state.script_enabled = false;
      Check(script.Read() && script.disable_.IsEnabled() &&
                std::wstring_view(script.status_.Text())
                        .find(L"this session only") != std::wstring_view::npos,
            "A failed revocation looked durable or removed the retry action");
      invoke(script.disable_);
      PumpUntil([&] { return !state.pending_revocation; });
      Check(script.code_.Text() == L"// edited" &&
                state.script == L"// local draft",
            "Disable saved unsaved edits");
      invoke(script.remove_);
      PumpUntil([&] { return script.pending_ == Action::kDelete; });
      invoke(script.confirm_);
      PumpUntil([&] { return state.script.empty(); });
      Check(script.code_.Text().empty() && state.script_writes == 4,
            "Delete retained the script");
      styles.Dismiss();
      PumpUntil([&] { return !styles.dialog_; });
      Check(!state.preview && state.closes == 1,
            "Dismissal retained the preview");
      Check(styles.EditCurrent(), "Page Actions entry failed");
      PumpUntil([&] { return styles.dialog_ && styles.dialog_.IsLoaded(); });
      open(Page::kScript);
      auto& reopened = *styles.script_;
      reopened.code_.Text(L"// another draft");
      PumpUntil([&] { return reopened.run_.IsEnabled(); });
      invoke(reopened.run_);
      PumpUntil([&] { return reopened.pending_ == Action::kRun; });
      state.stale = true;
      reopened.Act(Action::kRun, true);
      Check(state.runs == 1 && !reopened.pending_ &&
                reopened.code_.Text().empty() &&
                reopened.warning_.Text().empty() &&
                reopened.scope_.Text() == L"Local JavaScript" &&
                reopened.body_.Visibility() == Visibility::Collapsed,
            "Stale document could still dispatch or reveal the script");
      styles.Dismiss();
      PumpUntil([&] { return !styles.dialog_; });
      owner.value.Content(application_host);
      PumpUntil([&] { return !styles.root().IsLoaded(); });
      return;
    }
    const auto first_style_item = styles.sites_.Items().GetAt(0);
    styles.Refresh();
    Check(styles.sites_.Items().GetAt(0) == first_style_item,
          "A status refresh recreated the unchanged site list");
    styles.transparent_.IsOn(true);
    Check(state.transparent && state.writes == 1,
          "Transparency switch did not persist/read back");
    state.refuse = true;
    styles.transparent_.IsOn(false);
    Check(state.transparent && styles.transparent_.IsOn() &&
              styles.error_.Text() == L"Fixture preference refused",
          "A refused preference write left a false effective UI value");
    state.refuse = false;
    styles.Show(true);
    Check(nested && styles.root().Visibility() == Visibility::Visible,
          "Nested transparency pane did not preserve General navigation");
    PumpUntil([&] { return styles.update_.IsLoaded(); });
    const auto update = [&] {
      using namespace Microsoft::UI::Xaml::Automation::Peers;
      using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
      FrameworkElementAutomationPeer::CreatePeerForElement(styles.update_)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
      PumpUntil([&] { return state.updating && !styles.update_.IsEnabled(); });
    };
    styles.sites_.SelectedIndex(0);
    update();
    Check(!state.automatic && state.updates == 1 &&
              styles.status_.Text() == L"Updating website styles\u2026",
          "Manual update changed consent or missed its progress status");
    state.updating = false;
    state.update_error = "Fixture offline";
    Check(styles.Refresh() && styles.update_.IsEnabled() &&
              styles.error_.Text() == L"Fixture offline" &&
              styles.sites_.SelectedIndex() == 0 &&
              styles.sites_.Items().GetAt(0) == first_style_item,
          "Failure lost the selection or left Update Now unavailable");
    update();
    state.updating = false;
    state.checked = 1700000000;
    Check(styles.Refresh() && state.updates == 2 && !state.automatic &&
              styles.error_.Text().empty() &&
              std::wstring_view(styles.status_.Text())
                  .starts_with(L"Last checked: "),
          "Retry failed to publish a successful manual check");
    styles.automatic_.IsOn(true);
    Check(state.automatic, "Daily style checks did not opt in");
    styles.automatic_.IsOn(false);
    Check(!state.automatic, "Daily style checks did not opt out");
    styles.search_.Text(L"missing.test");
    PumpUntil([&] { return styles.rows_.empty(); });
    Check(styles.search_.MaxLength() > 0 &&
              styles.search_.MaxLength() * 3 <= 16384 &&
              styles.empty_.Visibility() == Visibility::Visible,
          "Host search did not support a recoverable empty result");
    styles.search_.Text(L"");
    PumpUntil([&] { return styles.rows_.size() == 1; },
              "Clearing search did not restore sites");
    styles.OpenEditor("example.test", false);
    PumpUntil([&] { return styles.dialog_ && styles.dialog_.IsLoaded(); });
    styles.css_.Text(L"main { color: blue; }");
    Check(styles.Validate() && state.saves == 0,
          "Draft editing saved before consent");
    Check(styles.custom_.Visibility() == Visibility::Collapsed &&
              styles.preview_.Visibility() == Visibility::Collapsed,
          "Legacy editor exposed unavailable appearance controls");
    styles.Dismiss();
    PumpUntil([&] { return !styles.dialog_; });
    Check(state.saves == 0 && state.saved_css.empty() && state.closes == 1,
          "Cancel did not discard/release the style draft");
    state.appearance = true;
    styles.OpenEditor("example.test", false);
    PumpUntil([&] { return styles.dialog_ && styles.dialog_.IsLoaded(); });
    styles.css_.Text(L"main { color: blue; }");
    CheckSiteAppearance(styles, host);
    state.refuse = true;
    Check(!styles.Save(false) && state.saved_css.empty() && styles.dialog_,
          "Refused Save changed durable fixture state or lost the draft");
    state.refuse = false;
    Check(styles.Save(false) && state.saves == 1 && !state.saved_css.empty(),
          "Explicit Save did not commit the style draft");
    styles.dialog_.Hide();
    PumpUntil([&] { return !styles.dialog_; });
    styles.OpenEditor("example.test", false);
    PumpUntil([&] { return styles.dialog_ && styles.dialog_.IsLoaded(); });
    styles.host_.Text(L"child.example.test");
    styles.ConfirmReset();
    Check(!styles.reset_confirm_, "Inherited style offered a parent reset");
    styles.host_.Text(L"example.test");
    styles.host_.Text(hstring(std::wstring(7000, L'\u4e2d')));
    styles.ConfirmReset();
    Check(!styles.reset_confirm_, "Rejected host edit reused a stale reset");
    styles.host_.Text(L"example.test");
    styles.ConfirmReset();
    Check(styles.reset_confirm_ &&
              styles.dialog_.DefaultButton() == ContentDialogButton::Close &&
              state.saves == 1,
          "Reset confirmation did not default to Keep Editing");
    const auto theme = host.ActualTheme() == ElementTheme::Light
                           ? ElementTheme::Dark
                           : ElementTheme::Light;
    host.RequestedTheme(theme);
    PumpUntil([&] { return styles.dialog_.ActualTheme() == theme; },
              "Reset confirmation stayed on the old Settings theme");
    Check(styles.reset_confirm_ &&
              styles.dialog_.DefaultButton() == ContentDialogButton::Close,
          "Theme change dismissed or weakened reset confirmation");
    styles.ReturnToEditor();
    Check(!styles.reset_confirm_ && state.saves == 1,
          "Reset cancel changed saved CSS");
    styles.ConfirmReset();
    Check(styles.Save(true) && state.saved_css.empty() && !state.exact,
          "Confirmed Reset did not remove the exact saved fixture rule");
    styles.dialog_.Hide();
    PumpUntil([&] { return !styles.dialog_; });
    styles.BackToGeneral();
    PumpUntil(
        [&] { return styles.launcher_.FocusState() != FocusState::Unfocused; },
        "Back did not restore focus to the site settings launcher");
    Check(!nested && styles.root().Visibility() == Visibility::Collapsed,
          "Back left the nested site settings pane visible");
    state.update_error = "Fixture offline";
    styles.Refresh();
    state.readable = false;
    Check(!styles.Refresh() && !styles.transparent_.IsEnabled() &&
              styles.rows_.empty() && styles.error_.Text().empty(),
          "Refused owner snapshot retained active style controls/catalog rows");
    lifetime.reset();
    Check(!styles.Refresh(), "Retired Settings retained style read authority");
    owner.value.Content(application_host);
    PumpUntil([&] { return !styles.summary().IsLoaded(); });
  }

  static void ProfilesSettingsControls(OwnedWindow& owner,
                                       const Grid& application_host) {
    struct ProfileRow {
      std::string id;
      std::wstring name, icon;
      int64_t spaces;
    };
    struct State {
      std::vector<ProfileRow> rows{{"personal", L"Personal", L"", 1},
                                   {"work", L"Work", L"leaf.fill", 2}};
      bool allowed = true, readable = true, accessible = true, refuse = false,
           duplicate = false;
      int32_t hours = 12;
      std::string document = "https://docs.new", last_profile, saved_icon;
      uint64_t revision = 1;
      uint32_t available = 31, controlled = 1, values = 1;
      unsigned writes = 0, saves = 0, disposed = 0, opened = 0;
      int32_t last_page = -1;
    } state;
    struct Draft {
      State* state;
      std::string profile, name, icon;
      int32_t kind;
      uint64_t revision;
    };
    const ProfilesSettingsCallbacks callbacks{
        +[](void* context, HWND, ProfileSettingsArea, const char* requested,
            void* sink, ProfilesSettingsSnapshot visit) {
          auto& state = *static_cast<State*>(context);
          const std::string id = requested ? requested : "personal";
          if (!state.readable ||
              std::ranges::find(state.rows, id, &ProfileRow::id) ==
                  state.rows.end())
            return false;
          std::vector<SettingsProfileDisplay> rows;
          for (const auto& row : state.rows)
            rows.push_back({row.id.c_str(), row.name.c_str(), row.icon.c_str(),
                            row.spaces, state.accessible});
          const ProfileSettingsDisplay display{
              state.hours,
              state.document.c_str(),
              2,
              state.accessible,
              state.rows.size() > 1,
              state.accessible,
              false,
              state.accessible ? ProfileSettingsAvailability::kReady
                               : ProfileSettingsAvailability::kLocked,
              nullptr,
              state.accessible ? nullptr : L"Private Work"};
          const AutofillSettingsDisplay native{state.revision, state.available,
                                               state.controlled, state.values};
          visit(sink, rows.data(), rows.size(), id.c_str(), display, native);
          if (state.duplicate)
            visit(sink, rows.data(), rows.size(), id.c_str(), display, native);
          return true;
        },
        +[](void* context, HWND, const char* profile, int32_t expected,
            int32_t value, void* sink, void (*error)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          state.last_profile = profile;
          if (state.refuse || expected != state.hours) {
            error(sink, L"Fixture save refused");
            return false;
          }
          state.hours = value;
          return true;
        },
        +[](void* context, HWND, const char* profile, const char* expected,
            const char* value, void* sink,
            void (*error)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          state.last_profile = profile;
          if (state.refuse || state.document != expected) {
            error(sink, L"Fixture save refused");
            return false;
          }
          state.document = value;
          return true;
        },
        +[](void* context, HWND, const char* profile, uint64_t expected,
            AutofillPreference key, bool value, void* sink,
            void (*error)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          state.last_profile = profile;
          const auto bit = 1u << static_cast<uint32_t>(key);
          if (state.refuse || expected != state.revision ||
              !(state.available & bit) || (state.controlled & bit)) {
            error(sink, L"Fixture save refused");
            return false;
          }
          state.values = value ? state.values | bit : state.values & ~bit;
          ++state.revision;
          return true;
        },
        +[](void* context, HWND, ProfileSettingsArea, const char* profile,
            int32_t page, void*, void (*)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.opened;
          state.last_profile = profile;
          state.last_page = page;
          return true;
        },
        +[](void* context, HWND, ProfileSettingsArea, const char* profile) {
          auto& state = *static_cast<State*>(context);
          ++state.opened;
          state.last_profile = profile;
          return true;
        },
        +[](void* context, HWND, const char* profile, int32_t kind) -> void* {
          auto& state = *static_cast<State*>(context);
          return new Draft{&state,      profile, "Original",
                           "leaf.fill", kind,    state.revision};
        },
        +[](void*, HWND, void* value, void* sink,
            AvenCoreProfileEditVisitor visit) {
          const auto& draft = *static_cast<Draft*>(value);
          visit(sink, draft.name.c_str(), draft.icon.c_str(),
                !draft.name.empty());
          return true;
        },
        +[](void*, HWND, void* value, const char* name, const char* icon,
            void* sink, AvenCoreProfileEditVisitor visit) {
          auto& draft = *static_cast<Draft*>(value);
          draft.name = name;
          draft.icon = icon;
          visit(sink, name, icon, !draft.name.empty());
          return true;
        },
        +[](void*, HWND, void* value, void* sink,
            void (*saved)(void*, const char*),
            void (*error)(void*, const wchar_t*)) {
          auto& draft = *static_cast<Draft*>(value);
          auto& state = *draft.state;
          if (state.refuse || draft.revision != state.revision) {
            error(sink, L"Fixture stale draft refused");
            return false;
          }
          ++state.saves;
          ++state.revision;
          state.saved_icon = draft.icon;
          saved(sink, draft.profile.c_str());
          return true;
        },
        +[](void* value) {
          auto* draft = static_cast<Draft*>(value);
          ++draft->state->disposed;
          delete draft;
        }};
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    auto lifetime = std::make_shared<int>(0);
    std::string changed;
    ComboBox profile_picker;
    ProfileSettings profiles(
        &state, hwnd, callbacks, profile_picker, lifetime,
        [&](const std::string&) { return state.allowed; },
        [&](const std::string& id, int32_t) { changed = id; });
    StackPanel root;
    root.Spacing(12);
    root.Children().Append(profiles.header());
    root.Children().Append(profiles.data());
    owner.value.Content(root);
    PumpUntil([&] { return root.IsLoaded(); });
    Check(profiles.Refresh("work") &&
              profiles.count_.Text() == L"Spaces using this profile: 2",
          "Profiles did not preserve the exact profile, defaults and Space "
          "count");
    profiles.candidates_.IsExpanded(true);
    Check(profiles.Refresh("personal") && !profiles.candidates_.IsExpanded() &&
              profiles.Refresh("work") && !state.writes,
          "Playback disclosure followed a profile change or wrote settings");
    profiles.OpenDraft(AVEN_PROFILE_EDIT);
    PumpUntil([&] { return profiles.dialog_ && profiles.dialog_.IsLoaded(); });
    Check(profiles.icon_picker_ &&
              profiles.icon_picker_->emoji.Text().empty() &&
              profiles.icon_picker_->Value() == L"leaf.fill",
          "A named profile icon leaked its catalog key into the emoji field");
    profiles.composing_icon_ = true;
    profiles.Dismiss();
    Check(profiles.dialog_ && !profiles.SaveDraft() && !state.saves,
          "Profile composition allowed a shortcut dismissal or save");
    profiles.composing_icon_ = false;
    profiles.name_.Text(L"");
    Check(
        !profiles.ValidateDraft() && !profiles.dialog_.IsPrimaryButtonEnabled(),
        "Blank profile name enabled Save");
    profiles.name_.Text(L"Owned unsaved draft");
    profiles.icon_picker_->Set(L"briefcase.fill");
    profiles.Refresh("work");
    Check(profiles.dialog_ && profiles.name_.Text() == L"Owned unsaved draft" &&
              profiles.icon_picker_->Value() == L"briefcase.fill",
          "Harmless profile refresh erased its dialog draft");
    state.refuse = true;
    Check(!profiles.SaveDraft() &&
              profiles.dialog_error_.Text() == L"Fixture stale draft refused" &&
              state.saves == 0,
          "Refused profile save closed its dialog or invented success");
    state.refuse = false;
    ++state.revision;
    Check(!profiles.SaveDraft() && state.saves == 0,
          "Stale profile dialog saved after its target changed");
    profiles.Dismiss();
    PumpUntil([&] { return !profiles.dialog_; });
    Check(state.disposed == 1 && state.saves == 0,
          "Cancel did not release the profile draft without saving");
    profiles.OpenDraft(AVEN_PROFILE_EDIT);
    PumpUntil([&] { return profiles.dialog_ && profiles.dialog_.IsLoaded(); });
    Check(profiles.icon_picker_->Value() == L"leaf.fill",
          "Cancelled icon was reused when reopening the editor");
    profiles.name_.Text(L"Saved");
    profiles.icon_picker_->Set(L"briefcase.fill");
    Check(profiles.SaveDraft() && state.saved_icon == "briefcase.fill" &&
              !profiles.SaveDraft(),
          "Exact-profile draft failed to commit one preset icon");
    profiles.dialog_.Hide();
    PumpUntil([&] { return !profiles.dialog_; });
    Check(state.saves == 1 && state.disposed == 2 && changed == "work",
          "Profile save lost its exact changed callback or draft retirement");
    profiles.OpenDraft(AVEN_PROFILE_REMOVE);
    PumpUntil([&] { return profiles.dialog_ && profiles.dialog_.IsLoaded(); });
    Check(profiles.dialog_.DefaultButton() == ContentDialogButton::Close,
          "Profile removal did not default to Cancel");
    profiles.Refresh("personal");
    PumpUntil([&] { return !profiles.dialog_; });
    Check(state.saves == 1 && state.disposed == 3,
          "Profile selection retargeted or saved a stale removal dialog");
    state.accessible = false;
    profiles.Refresh("work");
    Check(!profiles.edit_.IsEnabled(),
          "Locked profile retained editable controls");
    state.accessible = true;
    AutofillSettings autofill(
        &state, hwnd, callbacks, lifetime,
        [&](const std::string&) { return state.allowed; });
    StackPanel autofill_content;
    autofill_content.Children().Append(autofill.header());
    autofill_content.Children().Append(autofill.root());
    owner.value.Content(autofill_content);
    PumpUntil([&] { return autofill.root().IsLoaded(); });
    Check(autofill.Refresh() && autofill.selected() == "personal" &&
              autofill.toggles_[0].IsOn() && !autofill.toggles_[0].IsEnabled(),
          "Autofill did not display its actual managed effective value");
    const auto option = [&] {
      return autofill.picker_.Items().GetAt(1).as<ComboBoxItem>();
    };
    const auto original = option();
    Check(Automation::AutomationProperties::GetHelpText(
              autofill.picker_.Items().GetAt(0).as<ComboBoxItem>()) ==
                  L"Person" &&
              state.rows.front().icon.empty(),
          "Default profile glyph is missing or changed the saved icon");
    Check(
        Automation::AutomationProperties::GetName(original) == L"Work" &&
            Automation::AutomationProperties::GetHelpText(original) == L"Leaf",
        "A preset leaked its catalog key into the accessible profile name");
    ++state.rows[1].spaces;
    Check(autofill.Refresh() && option() == original,
          "A count-only refresh replaced a profile picker item");
    state.rows[1].icon = L"\U0001F33F";
    Check(autofill.Refresh() && option() != original &&
              Automation::AutomationProperties::GetHelpText(option()) ==
                  L"\U0001F33F" &&
              autofill.selected() == "personal",
          "An icon-only refresh lost the selected profile or emoji");
    auto writes = state.writes;
    autofill.Set(AutofillPreference::kSavePasswords, false);
    Check(state.writes == writes,
          "Managed Autofill setting reached its writer");
    autofill.toggles_[1].IsOn(true);
    Check(state.values == 3 && state.last_profile == "personal",
          "Autofill write did not reread actual profile value");
    autofill.toggles_[4].IsOn(true);
    Check(state.values == 19,
          "Password suggestions changed another preference");
    autofill.toggles_[4].IsOn(false);
    Check(state.values == 3,
          "Password suggestions did not persist independently");
    state.refuse = true;
    autofill.toggles_[1].IsOn(false);
    Check(autofill.toggles_[1].IsOn() &&
              autofill.error_.Text() == L"Fixture save refused",
          "Refused Autofill write retained a false UI-only value");
    state.refuse = false;
    autofill.picker_.SelectedIndex(1);
    Check(autofill.selected() == "work",
          "Autofill profile picker did not select exact profile");
    // An extension can manage saving independently of the profile's vault.
    // Losing a preference must not silently enable it or block the manager.
    writes = state.writes;
    const auto available = state.available;
    const auto controlled = state.controlled;
    const auto values = state.values;
    state.available &= ~1u;
    state.controlled &= state.available;
    state.values &= state.available;
    Check(autofill.Refresh() && !autofill.toggles_[0].IsEnabled() &&
              autofill.toggles_[4].IsEnabled() &&
              autofill.managers_[0].IsEnabled() &&
              Automation::AutomationProperties::GetName(
                  autofill.managers_[0]) == L"Manage Saved Passwords",
          "Missing save preference disabled independent password controls");
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    const auto peer = FrameworkElementAutomationPeer::CreatePeerForElement(
        autofill.managers_[0]);
    Check(peer != nullptr, "Autofill manager has no native automation peer");
    peer.GetPattern(PatternInterface::Invoke).as<IInvokeProvider>().Invoke();
    PumpUntil([&] { return state.opened != 0; },
              "Autofill manager did not dispatch the automation action");
    Check(state.opened == 1 && state.last_profile == "work" &&
              state.last_page == AVEN_PROFILE_PAGE_PASSWORDS,
          "Password manager used the wrong profile or destination");
    state.available = available;
    state.controlled = controlled;
    state.values = values;
    state.accessible = false;
    Check(autofill.Refresh() && !autofill.managers_[0].IsEnabled() &&
              autofill.controls_.Visibility() == Visibility::Collapsed,
          "Locked profile retained access to the password manager");
    state.accessible = true;
    Check(autofill.Refresh() && autofill.selected() == "work" &&
              autofill.managers_[0].IsEnabled() && state.opened == 1 &&
              state.writes == writes,
          "Restoring profile access changed preferences or opened a page");
    state.allowed = false;
    writes = state.writes;
    autofill.Set(AutofillPreference::kAddresses, true);
    Check(state.writes == writes,
          "Inactive Autofill pane retained write authority");
    state.allowed = true;
    state.duplicate = true;
    Check(
        !autofill.Refresh() && autofill.picker_.Items().Size() == 0 &&
            autofill.picker_.SelectedIndex() == -1 &&
            !autofill.picker_.IsEnabled(),
        "Malformed snapshot retained cached profile names or enabled controls");
    state.duplicate = false;
    Check(autofill.Refresh("work") && autofill.selected() == "work" &&
              autofill.picker_.SelectedIndex() == 1 && state.writes == writes,
          "The recovered picker lost its profile or dispatched a write");
    const auto removed = state.rows.back();
    state.rows.pop_back();
    Check(autofill.Refresh("personal") && autofill.selected() == "personal" &&
              autofill.picker_.Items().Size() == 1 &&
              autofill.picker_.SelectedIndex() == 0 && state.writes == writes,
          "Shrinking the picker kept the removed profile selected");
    state.rows.push_back(removed);
    state.readable = false;
    Check(
        !profiles.Refresh("work") && profiles.profiles().empty() &&
            !profiles.edit_.IsEnabled(),
        "Refused profile read retained private metadata or editable controls");
    lifetime.reset();
    autofill.Set(AutofillPreference::kAddresses, true);
    Check(state.writes == writes && !autofill.Refresh(),
          "Retired Settings retained profile authority");
    owner.value.Content(application_host);
    PumpUntil([&] { return !autofill.root().IsLoaded(); });
  }

  static void ShortcutHints() {
    using Properties = Automation::AutomationProperties;
    SidebarStyle style;
    BrowserTitleBar bar(style);
    AddressBar address(style);
    std::array<Button, 4> buttons;
    Button copy;
    bar.SetControls(buttons, address);
    bar.AttachCopy(copy);
    bar.SetShortcutLabels({{"openLocation", L"Ctrl+J"},
                           {"reload", L"Ctrl+K"},
                           {"stop", L"Ctrl+."},
                           {"copyURL", L"Ctrl+E"},
                           {"addSplit", L"Ctrl+B"}});
    address.Update(L"https://example.test", false);
    Check(Properties::GetAcceleratorKey(address.Control()) == L"Ctrl+J" &&
              Properties::GetHelpText(address.Control()) == L"Open Location" &&
              Properties::GetAcceleratorKey(copy) == L"Ctrl+E",
          "Address or Copy Link exposed a stale shortcut");
    bar.SetLoading(true);
    Check(Properties::GetAcceleratorKey(buttons.back()) == L"Ctrl+.",
          "Stop Loading exposed Reload's shortcut");
    bar.SetLoading(false);
    Check(Properties::GetAcceleratorKey(buttons.back()) == L"Ctrl+K",
          "Page update dropped the customized Reload shortcut");
    MenuFlyoutItem item;
    bar.SetMenuHint(item, "addSplit");
    Check(item.KeyboardAcceleratorTextOverride() == L"Ctrl+B" &&
              Properties::GetAcceleratorKey(item) == L"Ctrl+B",
          "Split menu and accessibility shortcuts disagree");
    bar.SetShortcutLabels({});
    bar.SetMenuHint(item, "addSplit", L"Ctrl+Shift+=");
    address.Update(L"http://example.test", true);
    Check(Properties::GetAcceleratorKey(address.Control()).empty() &&
              Properties::GetHelpText(address.Control()) ==
                  L"Connection is not secure" &&
              Properties::GetAcceleratorKey(copy).empty() &&
              Properties::GetAcceleratorKey(buttons.back()).empty() &&
              item.KeyboardAcceleratorTextOverride().empty() &&
              Properties::GetAcceleratorKey(item).empty(),
          "Disabled shortcuts retained hints or masked a connection warning");
  }

  static void ShortcutSettingsControls(OwnedWindow& owner,
                                       const Grid& application_host) {
    struct State {
      ShortcutSettings* component = nullptr;
      bool allowed = true, readable = true, refuse = false, filtered = false;
      unsigned writes = 0, starts = 0, cancels = 0;
      int32_t action = -1;
      std::string query;
    } state;
    auto life = std::make_shared<int>(0);
    SettingsShortcutIconCallbacks callbacks{};
    callbacks.read_shortcuts = +[](void* context, HWND, const char* query,
                                   void* sink, ShortcutCatalogSnapshot visit) {
      auto& state = *static_cast<State*>(context);
      state.query = query;
      if (!state.readable)
        return false;
      if (state.filtered) {
        visit(sink, R"({"token":"fixture-token","customized":true,"rows":[]})");
        return true;
      }
      visit(
          sink,
          R"({"token":"fixture-token","customized":true,"rows":[{"id":"reload","title":"Reload","category":"Navigation & Page","customized":true,"available":true,"explanation":"","bindings":[{"display":"Ctrl+K"}]},{"id":"hideOthers","title":"Hide Others","category":"Application","customized":false,"available":false,"explanation":"Available only on macOS.","bindings":[]}]})");
      return true;
    };
    callbacks.set_shortcut =
        +[](void* context, HWND, const char* token, int32_t action, const char*,
            const char*, uint64_t, void* sink,
            void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          if (!state.allowed || state.refuse ||
              std::string_view(token) != "fixture-token") {
            report(sink, L"Fixture conflict: already assigned");
            return false;
          }
          ++state.writes;
          state.action = action;
          return true;
        };
    callbacks.record_shortcut =
        +[](void* context, HWND, const char*, const char* command) {
          auto& state = *static_cast<State*>(context);
          ++state.starts;
          return state.component->RecordState(command, true, L"");
        };
    callbacks.cancel_recording = +[](void* context, HWND) {
      auto& state = *static_cast<State*>(context);
      ++state.cancels;
      state.component->RecordState("reload", false, L"");
    };
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    ShortcutSettings shortcuts(&state, hwnd, callbacks, life,
                               [&state] { return state.allowed; });
    state.component = &shortcuts;
    owner.value.Content(shortcuts.root());
    PumpUntil([&] { return shortcuts.root().IsLoaded(); },
              "Shortcut controls did not load");
    Check(shortcuts.Refresh() && shortcuts.pool_.size() == 2 &&
              !shortcuts.pool_.at("hideOthers").record.IsEnabled(),
          "Shortcut catalog or unavailable-state controls are incorrect");
    const auto button = shortcuts.pool_.at("reload").record;
    Check(shortcuts.Refresh() && shortcuts.pool_.at("reload").record == button,
          "Shortcut refresh recreated its focused row");
    shortcuts.Record("reload");
    Check(state.starts == 1 && shortcuts.recording_ == "reload" &&
              state.writes == 0,
          "Starting recording changed a binding before a key was accepted");
    Check(!shortcuts.RefreshFromPeer() && shortcuts.recording_ == "reload",
          "Peer change replaced an active recording");
    shortcuts.search_.Text(L"Ctrl+K");
    PumpUntil([&] { return state.query == "Ctrl+K"; },
              "Shortcut search did not reach the Core callback");
    Check(state.query == "Ctrl+K" && state.cancels == 1 &&
              shortcuts.recording_.empty(),
          "Shortcut search did not cancel recording and use Core search");
    state.refuse = true;
    shortcuts.Apply("reload", 2);
    Check(state.writes == 0 &&
              shortcuts.pool_.at("reload").detail.Text() ==
                  L"Fixture conflict: already assigned" &&
              Automation::AutomationProperties::GetHelpText(button) ==
                  L"Fixture conflict: already assigned",
          "Refused reset lost the existing binding or its conflict message");
    state.filtered = true;
    shortcuts.Apply("reload", 2);
    Check(shortcuts.error_.Text() == L"Fixture conflict: already assigned" &&
              shortcuts.values_.empty(),
          "A filtered-out row hid its failed save");
    state.filtered = false;
    Check(shortcuts.RefreshFromPeer() && shortcuts.error_.Text().empty(),
          "Idle peer refresh retained stale feedback");
    state.refuse = false;
    shortcuts.Apply("reload", 1);
    Check(state.writes == 1 && state.action == 1 &&
              Automation::AutomationProperties::GetHelpText(button).empty() &&
              shortcuts.pool_.at("reload").record == button,
          "Disable shortcut did not use the shared mutation callback");
    shortcuts.ConfirmReset();
    Check(shortcuts.dialog_open_ && state.writes == 1,
          "Reset All changed shortcuts before confirmation");
    const auto find_dialog =
        [&](auto&& find, const DependencyObject& node) -> ContentDialog {
      if (const auto dialog = node.try_as<ContentDialog>())
        return dialog;
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        if (const auto found =
                find(find, VisualTreeHelper::GetChild(node, index)))
          return found;
      return nullptr;
    };
    ContentDialog confirmation{nullptr};
    PumpUntil(
        [&] {
          for (const auto& popup : VisualTreeHelper::GetOpenPopupsForXamlRoot(
                   shortcuts.root().XamlRoot()))
            if (const auto child = popup.Child())
              if ((confirmation = find_dialog(find_dialog, child)))
                return true;
          return false;
        },
        "Shortcut reset confirmation did not mount");
    Check(confirmation.DefaultButton() == ContentDialogButton::Close,
          "Shortcut reset confirmation did not default to Cancel");
    Check(!shortcuts.RefreshFromPeer(),
          "Peer change replaced an active Reset All confirmation");
    confirmation.Hide();
    PumpUntil([&] { return !shortcuts.dialog_open_; });
    Check(state.writes == 1, "Cancel Reset All changed shortcuts");
    state.allowed = false;
    shortcuts.Record("reload");
    shortcuts.Apply("reload", 2);
    Check(state.starts == 1 && state.writes == 1,
          "Inactive Shortcut controls retained recording/write authority");
    state.allowed = true;
    state.readable = false;
    Check(!shortcuts.Refresh() && !button.IsEnabled(),
          "Refused Shortcut catalog left active bindings");
    life.reset();
    Check(!shortcuts.Refresh(), "Retired Shortcut controls retained reads");
    shortcuts.Apply("reload", 2);
    Check(state.writes == 1, "Retired Shortcut controls retained writes");
    owner.value.Content(application_host);
    PumpUntil([&] { return !shortcuts.root().IsLoaded(); });
  }

  static void ApplicationIconControls(OwnedWindow& owner,
                                      const Grid& application_host,
                                      bool packaged = false) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Media::Imaging::BitmapImage;
    const auto invoke = [](const Button& button) {
      Check(button.Focus(FocusState::Keyboard), "App Icon button lost focus");
      ButtonAutomationPeer(button)
          .GetPattern(PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
    };
    struct State {
      std::string selected = "ivory";
      std::wstring status;
      bool allowed = true, refuse = false, readable = true;
      bool packaged = false;
      std::string missing;
      unsigned saves = 0;
    } state;
    state.packaged = packaged;
    auto life = std::make_shared<int>(0);
    const SettingsShortcutIconCallbacks callbacks{
        +[](void* context, HWND, void* sink, ApplicationIconSnapshot visit) {
          auto& state = *static_cast<State*>(context);
          if (!state.readable)
            return false;
          visit(sink, {state.selected.c_str(), state.status.c_str()});
          return true;
        },
        +[](void* context, HWND, const char* expected, const char* choice,
            void* sink, void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          if (!state.allowed || state.refuse || state.selected != expected) {
            report(sink, L"The icon could not be saved.");
            return false;
          }
          if (state.packaged && (!ApplicationIcons().windows.empty() ||
                                 !ApplyApplicationIcon(choice)))
            return false;
          state.selected = choice;
          ++state.saves;
          return true;
        }};
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    ApplicationIconSettings icons(
        &state, hwnd, callbacks, life, [&state] { return state.allowed; },
        [&](std::string_view name) {
          return name != state.missing &&
                 (!packaged || ValidateApplicationIcon(name));
        });
    Image about{nullptr};
    if (packaged) {
      Check(ApplicationIcons().windows.empty() &&
                ApplicationIcons().selected == "ivory",
            "Icon fixture must have no shell window targets");
      about = ReleaseArtwork();
      icons.root().Children().Append(about);
    }
    const auto verify_about = [&](std::wstring_view filename) {
      if (!packaged)
        return;
      PumpUntil(
          [&] {
            const auto source = about.Source().try_as<BitmapImage>();
            return source && source.PixelWidth() > 0 &&
                   std::wstring_view(source.UriSource().AbsoluteUri())
                       .ends_with(filename);
          },
          "Open About artwork did not follow the saved choice");
      Check(about.Width() == 72 && about.Height() == 72,
            "The About artwork changed its dimensions");
    };
    owner.value.Content(icons.root());
    PumpUntil([&] { return icons.root().IsLoaded(); },
          "Application Icon controls did not load");
    Check(icons.Refresh() && icons.selected_ == "ivory",
          "Application Icon did not read the persisted selection");
    Check(Automation::AutomationProperties::GetItemStatus(icons.buttons_[0]) ==
              L"Selected",
          "Application Icon selection was not accessible");
    if (packaged) {
      for (const auto& button : icons.buttons_) {
        Check(button.IsEnabled() && button.Visibility() == Visibility::Visible,
              "A packaged application icon failed ICO validation");
        auto content =
            button.Content().as<Grid>().Children().GetAt(0).as<StackPanel>();
        auto art = content.Children().GetAt(0).as<Grid>();
        auto image = art.Children().GetAt(0).as<Image>();
        auto bitmap = image.Source().as<BitmapImage>();
        PumpUntil([&] { return bitmap.PixelWidth() > 0; },
                  "A packaged application icon preview did not decode");
        Check(image.Width() == 56 && image.Height() == 56,
              "Application icon preview size changed");
      }
    }
    verify_about(L"ivory.png");
    icons.root().UpdateLayout();
    const auto height = icons.grid_.ActualHeight();
    invoke(icons.buttons_[1]);
    PumpUntil([&] { return icons.preview_ == "cobalt"; });
    icons.root().UpdateLayout();
    Check(state.saves == 0 && icons.selected_ == "ivory" &&
              icons.indicators_[0].Visibility() == Visibility::Collapsed &&
              icons.indicators_[1].Visibility() == Visibility::Visible &&
              icons.buttons_[1].FocusState() != FocusState::Unfocused &&
              icons.grid_.ActualHeight() == height &&
              Automation::AutomationProperties::GetItemStatus(
                  icons.buttons_[1]) == L"Selected",
          "Preview changed the saved icon, focus, layout or accessible "
          "selection");
    verify_about(L"ivory.png");
    Check(icons.Refresh() && icons.preview_ == "ivory" && !state.saves,
          "Reopening App Icon retained an unapplied preview");
    invoke(icons.buttons_[1]);
    PumpUntil([&] { return icons.preview_ == "cobalt"; });
    invoke(icons.apply_);
    PumpUntil([&] { return icons.selected_ == "cobalt"; });
    Check(
        state.saves == 1 && icons.apply_.FocusState() != FocusState::Unfocused,
        "Apply lost focus or saved more than once");
    verify_about(L"cobalt.png");
    state.refuse = true;
    invoke(icons.buttons_[3]);
    PumpUntil([&] { return icons.preview_ == "ember"; });
    invoke(icons.apply_);
    PumpUntil([&] { return !icons.error_text_.empty(); });
    Check(state.saves == 1 && icons.selected_ == "cobalt" &&
              icons.preview_ == "cobalt" &&
              icons.error_.Visibility() == Visibility::Visible,
          "Application Icon optimistically selected a refused choice");
    verify_about(L"cobalt.png");
    state.refuse = false;
    icons.Preview(3);
    state.selected = "midnight";
    if (packaged)
      Check(ApplicationIcons().windows.empty() &&
                ApplyApplicationIcon("midnight"),
            "Concurrent icon change failed");
    icons.Apply();
    Check(state.saves == 1 && icons.preview_ == "midnight" &&
              icons.selected_ == "midnight" && !icons.error_text_.empty(),
          "Stale Apply replaced a newer choice");
    verify_about(L"midnight.png");
    state.missing = "midnight";
    state.status = L"Artwork is unavailable. Reinstall Aven and try again.";
    Check(icons.Refresh() &&
              icons.status_.Visibility() == Visibility::Visible &&
              icons.buttons_[2].Visibility() == Visibility::Collapsed &&
              !icons.apply_.IsEnabled(),
          "Missing artwork retained an actionable choice");
    icons.Preview(2);
    icons.Apply();
    Check(state.saves == 1, "Unavailable icon was saved");
    state.status.clear();
    state.missing.clear();
    Check(icons.Refresh(), "Restored choices did not return");
    invoke(icons.reset_);
    PumpUntil([&] { return icons.preview_ == "ivory"; });
    Check(state.saves == 1 && icons.selected_ == "midnight",
          "Reset wrote the choice before Apply");
    invoke(icons.apply_);
    PumpUntil([&] { return icons.selected_ == "ivory"; });
    Check(state.saves == 2 && icons.error_text_.empty() &&
              icons.indicators_[0].Visibility() == Visibility::Visible,
          "Apply did not restore the default icon");
    icons.Preview(3);
    verify_about(L"ivory.png");
    state.allowed = false;
    icons.Apply();
    Check(state.saves == 2,
          "Inactive Application Icon controls retained write authority");
    state.allowed = true;
    state.readable = false;
    Check(!icons.Refresh() && !icons.buttons_[0].IsEnabled() &&
              !icons.apply_.IsEnabled() && !icons.reset_.IsEnabled() &&
              !icons.status_text_.empty(),
          "Application Icon controls stayed enabled after a refused read");
    state.readable = true;
    Check(icons.Refresh(),
          "Application Icon did not recover after read refusal");
    icons.Preview(3);
    life.reset();
    Check(!icons.Refresh(),
          "Retired Application Icon controls retained read authority");
    icons.Apply();
    Check(state.saves == 2,
          "Retired Application Icon controls retained write authority");
    owner.value.Content(application_host);
    PumpUntil([&] { return !icons.root().IsLoaded(); });
  }

  static void GlanceQuickViewControls(OwnedWindow& owner) {
    struct State {
      unsigned retained = 0, released = 0, retired = 0, closed = 0,
               promoted = 0, prompts = 0;
      bool allowed = false;
    } state;
    PinnedGlanceCallbacks callbacks{
        kPinnedGlanceUiVersion,
        sizeof(PinnedGlanceCallbacks),
        &state,
        +[](void* value) {
          ++static_cast<State*>(value)->retained;
          return true;
        },
        +[](void* value) { ++static_cast<State*>(value)->released; },
        +[](void*, PinnedGlanceKey, PinnedGlanceAction, const char*) {
          return true;
        },
        +[](void*, PinnedGlanceKey, const wchar_t*) { return true; },
        +[](void*, PinnedGlanceKey, RECT, bool) {},
        +[](void*, PinnedGlanceKey, uint64_t, bool) {},
        +[](void* value, PinnedGlanceKey) {
          ++static_cast<State*>(value)->retired;
        }};
    PinnedGlanceDisplay display{};
    display.version = kPinnedGlanceUiVersion;
    display.size = sizeof(display);
    display.profile = L"Fixture";
    display.address = L"https://owned.test/";
    display.committed = display.address;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    auto source = std::make_shared<PinnedGlanceWindow>(
        callbacks, [] { return true; }, [](PinnedGlanceKey) {});
    Check(source->Open(hwnd, 17, &display, false) && source->Publish() &&
              source->Show(false),
          "Auxiliary Quick View source did not open");
    PumpUntil([&] { return !!source->QuickViewRoot(); },
          "Auxiliary Quick View source has no XAML root");
    const auto source_key = source->OpeningKey();
    RECT bounds{};
    Check(source->Viewport(&bounds),
          "Auxiliary Quick View source has no viewport");
    auto preview = std::make_shared<GlanceQuickView>(
        source, &state, source_key, &state,
        GlanceQuickViewCallbacks{
            +[](void* value, GlanceQuickViewKey) {
              ++static_cast<State*>(value)->closed;
            },
            +[](void* value, GlanceQuickViewKey) {
              ++static_cast<State*>(value)->promoted;
            },
            +[](void* value, GlanceQuickViewKey, uint64_t, bool allowed) {
              auto& state = *static_cast<State*>(value);
              ++state.prompts;
              state.allowed = allowed;
            }});
    const POINT origin{bounds.left + 12, bounds.top + 16};
    const auto key = preview->Open(19, bounds, &origin);
    Check(key.source == source_key && key.view.owner == source_key.window &&
              key.view.window && key.view.generation == 19 &&
              preview->Matches(&state, key),
          "Auxiliary Quick View lost the real source key");
    auto stale = key;
    ++stale.view.generation;
    Check(!preview->Matches(&state, stale),
          "Auxiliary Quick View admitted a stale view generation");
    RECT viewport{}, after{};
    Check(preview->Layout(&viewport) &&
              preview->Frame({0, true, false, false}) &&
              preview->Frame({1, true, true, true}) && preview->Settle() &&
              preview->Layout(&after) && EqualRect(&viewport, &after),
          "Auxiliary Quick View resized its final document viewport during "
          "motion");
    Check(preview->Update({L"owned.test", L"", true}) &&
              preview->Prompt(1, false),
          "Auxiliary Quick View could not host its normal close prompt");
    // Hide only after the source's modal popup has mounted. A queued
    // ShowAsync does not mean the dialog is ready for dismissal.
    PumpUntil(
        [&] {
          const auto root = source->QuickViewRoot();
          if (!root)
            return false;
          for (const auto& popup :
               Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root)) {
            const auto child = popup.Child();
            if (!child)
              continue;
            if (auto dialog = child.try_as<ContentDialog>();
                dialog && dialog.IsLoaded() &&
                dialog.CloseButtonText() == L"Stay on Page")
              return true;
          }
          return false;
        },
        "Quick View close prompt did not mount");
    Check(preview->Prompt(0, false), "Quick View refused prompt dismissal");
    PumpUntil([&] { return state.prompts == 1; },
          "Auxiliary Quick View prompt cancellation did not complete");
    Check(!state.allowed && preview->Matches(&state, key) &&
              source->Matches(&state, source_key),
          "Auxiliary Quick View cancel changed its live source or key");
    preview->Close();
    Check(!preview->Matches(&state, key) &&
              source->Matches(&state, source_key) && state.retired == 0,
          "Auxiliary Quick View close retired its independent source");
    Check(source->Retire(), "Quick View refused source retirement");
    PumpUntil([&] { return state.retired == 1 && state.released == 1; },
          "Auxiliary Quick View source did not retire its exact lease");
    Check(!preview->SourceCurrent() && state.retained == 1 &&
              state.closed == 0 && state.promoted == 0,
          "Retired auxiliary controls retained source authority");
  }

  static void LinksSettingsControls(OwnedWindow& owner,
                                    const Grid& application_host) {
    struct State {
      std::array<bool, 4> flags{false, true, true, true};
      int32_t hours = 6;
      bool allowed = true, readable = true, refuse = false, conflict = false,
           duplicate = false, capable = true;
      unsigned writes = 0, opens = 0;
      std::wstring status;
    } state;
    const LinksSettingsCallbacks callbacks{
        +[](void* context, HWND, void* sink, LinksSettingsSnapshot visit) {
          const auto& state = *static_cast<State*>(context);
          if (!state.readable)
            return false;
          const LinksSettingsDisplay value{
              state.flags[0], state.flags[1], state.flags[2],
              state.flags[3], state.hours,    true,
              state.capable,  L"Ctrl+Alt+N",  state.status.c_str()};
          visit(sink, value);
          if (state.duplicate)
            visit(sink, value);
          return true;
        },
        +[](void* context, HWND, int32_t key, bool expected, bool value,
            void* sink, void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          if (state.refuse || key < 0 || key >= 4 ||
              state.flags[key] != expected) {
            report(sink, L"Fixture Links write refused");
            return false;
          }
          if (key == 0 && value && state.conflict) {
            state.flags[0] = false;
            state.status = L"Fixture shortcut conflict";
            report(sink, state.status.c_str());
            return false;
          }
          state.flags[key] = value;
          return true;
        },
        +[](void* context, HWND, int32_t expected, int32_t value, void* sink,
            void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          if (state.refuse || state.hours != expected) {
            report(sink, L"Fixture archive write refused");
            return false;
          }
          state.hours = value;
          return true;
        },
        +[](void* context, HWND, void*, void (*)(void*, const wchar_t*)) {
          ++static_cast<State*>(context)->opens;
          return true;
        },
        +[](void*, HWND, void*, WebsiteProfileSnapshot) { return true; },
        +[](void*, HWND, const wchar_t*, const char*) { return false; },
        +[](void*, HWND, const wchar_t*, const char*, const char*, void*,
            void (*)(void*, const wchar_t*)) { return false; }};
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    auto lifetime = std::make_shared<int>(0);
    LinksSettings links(&state, hwnd, callbacks, lifetime,
                        [&] { return state.allowed; });
    StackPanel root;
    root.Children().Append(links.glance());
    root.Children().Append(links.pinned());
    owner.value.Content(root);
    PumpUntil([&] { return root.IsLoaded(); });
    Check(links.Refresh() && !links.toggles_[0].IsOn() &&
              links.toggles_[1].IsOn() && links.archive_.SelectedIndex() == 2,
          "Links controls did not read the actual preferences/default age");
    state.conflict = true;
    links.toggles_[0].IsOn(true);
    Check(!links.toggles_[0].IsOn() && !state.flags[0] &&
              links.error_.Text() == L"Fixture shortcut conflict",
          "Global shortcut conflict retained a fake enabled value or lost the "
          "error");
    state.conflict = false;
    state.status.clear();
    links.toggles_[0].IsOn(true);
    Check(state.flags[0] && links.toggles_[0].IsOn(),
          "Global Glance preference did not persist/read back");
    state.refuse = true;
    links.toggles_[1].IsOn(false);
    Check(state.flags[1] && links.toggles_[1].IsOn() &&
              links.error_.Text() == L"Fixture Links write refused",
          "Refused modifier-click preference invented a UI-only change");
    state.refuse = false;
    links.toggles_[2].IsOn(false);
    links.toggles_[3].IsOn(false);
    Check(!state.flags[2] && !state.flags[3],
          "External/pinned link preferences did not reach their actual writer");
    links.archive_.SelectedIndex(6);
    Check(state.hours == 720,
          "Glance archive picker did not save its actual selected interval");
    state.refuse = true;
    links.archive_.SelectedIndex(0);
    Check(state.hours == 720 && links.archive_.SelectedIndex() == 6,
          "Refused archive preference was not restored from readback");
    state.refuse = false;
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    const auto peer =
        FrameworkElementAutomationPeer::CreatePeerForElement(links.open_);
    Check(peer != nullptr, "Open Glance has no native automation peer");
    peer.GetPattern(PatternInterface::Invoke).as<IInvokeProvider>().Invoke();
    Check(state.opens == 1, "Open Glance did not call its exact owner");
    state.allowed = false;
    const auto writes = state.writes;
    links.Set(1, false);
    Check(state.writes == writes,
          "Inactive Links pane retained preference authority");
    state.allowed = true;
    state.capable = false;
    state.flags[0] = false;
    links.Refresh();
    Check(!links.toggles_[0].IsEnabled(),
          "Missing supported global binding exposed an enabled global toggle");
    state.duplicate = true;
    Check(!links.Refresh() && !links.open_.IsEnabled() &&
              !links.archive_.IsEnabled(),
          "Duplicate Links snapshot retained working controls");
    lifetime.reset();
    links.Set(2, true);
    Check(state.writes == writes && !links.Refresh(),
          "Retired Settings retained Links write authority");
    owner.value.Content(application_host);
    PumpUntil([&] { return !root.IsLoaded(); });
  }

  static void FirefoxImportControls(OwnedWindow& owner,
                                    const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    using Properties = Automation::AutomationProperties;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    struct Selection {
      bool existing = false;
    };
    int imports = 0;
    BookmarkImportCallbacks callbacks{};
    callbacks.targets = [](void*, HWND, void* sink,
                           AvenBookmarkDestination visit) {
      visit(sink, "space", "profile", "Research", "Work");
      return true;
    };
    callbacks.candidate = [](const char*, int32_t) -> int32_t { return 1; };
    callbacks.add = [](auto...) -> int32_t { return 0; };
    callbacks.release = [](void*) {};
    callbacks.apply_profiles = [](void* context, HWND, void* draft, bool commit,
                                  void* sink, AvenBrowserSpace visit) {
      if (commit) {
        ++*static_cast<int*>(context);
        return true;
      }
      const auto existing = static_cast<Selection*>(draft)->existing;
      visit(sink, "Firefox — Research · Window 1",
            existing ? "Work" : "Firefox — Research · Default", 0, 1, 3, 0,
            existing ? 0 : 1, 0, 1);
      return true;
    };
    auto lifetime = std::make_shared<int>(0);
    for (const auto scope :
         {BrowserImport::Scope::kAll, BrowserImport::Scope::kSetup}) {
      auto picker = std::make_shared<BrowserImport>(hwnd, &imports, callbacks,
                                                    lifetime, scope);
      Check(!picker->firefox_,
            "Foreign callbacks acquired a Core Firefox adapter");
      picker->firefox_ = [](void* draft, const char* space,
                            const char* profile) -> int32_t {
        if (std::string_view(space) != "space" ||
            std::string_view(profile) != "profile")
          return 0;
        static_cast<Selection*>(draft)->existing = true;
        return 1;
      };
      StackPanel section;
      section.Width(460);
      ScrollViewer scroll;
      scroll.Content(section);
      owner.value.Content(scroll);
      picker->Mount(section);
      Check(picker->Begin(), "Could not open Firefox import");
      PumpUntil([&] { return picker->source_.IsLoaded(); });
      picker->source_.SelectedIndex(picker->firefox_index_);
      Check(picker->Choice() == BrowserImport::Source::kFirefox &&
                picker->Folder() && !picker->Existing(),
            "Firefox folder was mapped to bookmarks");
      const auto sources = [] {
        return BrowserSources{
            {{L"Firefox — Research", L"", AVEN_BROWSER_FIREFOX, {}},
             {L"Firefox — Personal", L"", AVEN_BROWSER_FIREFOX, {}}},
            {}};
      };
      picker->ShowSources(sources());
      Check(picker->checks_.size() == 2 && picker->Chosen().empty() &&
                !picker->action_.IsEnabled(),
            "Firefox selected profiles without consent");
      auto first = picker->checks_.front();
      PumpUntil([&] { return first.IsLoaded() && first.ActualWidth() > 0; });
      Check(first.Focus(FocusState::Keyboard) &&
                Properties::GetName(first) == L"Firefox — Research",
            "Firefox selection lacked keyboard focus or an accessible name");
      first.IsChecked(true);
      picker->checks_[1].IsChecked(true);
      Check(picker->Chosen().size() == 2 && picker->action_.IsEnabled() &&
                picker->existing_.Visibility() == Visibility::Collapsed &&
                picker->history_.Visibility() == Visibility::Collapsed,
            "Firefox multi-profile selection lost its isolation");
      picker->checks_[1].IsChecked(false);
      const bool setup = scope == BrowserImport::Scope::kSetup;
      Check(picker->existing_.Visibility() ==
                    (setup ? Visibility::Collapsed : Visibility::Visible) &&
                !picker->ReuseFirefoxProfile(),
            "Firefox reused a profile by default");
      section.UpdateLayout();
      std::puts("QUI-321 picker ready");
      // Inject only the detached scan result. Reader tests own the file
      // fixtures.
      const auto review = [&] {
        picker->firefox_target_ = picker->ReuseFirefoxProfile()
                                      ? picker->targets_.front()
                                      : BrowserImport::Target{};
        picker->StartReading(L"Reading selected profiles");
        picker->draft_ = std::make_shared<Selection>();
        picker->Apply(false);
      };
      review();
      Check(picker->Reviewing("") && picker->profile_counts_.profiles == 1 &&
                picker->profile_counts_.tabs == 3 &&
                picker->profile_counts_.counts.pins == 1 &&
                picker->profile_counts_.counts.skipped == 1 && !imports,
            "Firefox review wrote data or lost its counts");
      picker->disclosure_.IsExpanded(true);
      PumpUntil([&] {
        return picker->details_.IsLoaded() &&
               picker->details_.ActualHeight() > 0;
      });
      section.UpdateLayout();
      std::puts("QUI-321 review ready");
      ButtonAutomationPeer(picker->back_)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
      PumpUntil([&] { return picker->Editing(); });
      Check(!picker->draft_ && picker->Chosen().size() == 1 &&
                picker->Chosen().front().name == L"Firefox — Research" &&
                !imports,
            "Back lost the Firefox selection or imported it");
      if (!setup) {
        picker->existing_.IsChecked(true);
        Check(picker->ReuseFirefoxProfile() && picker->action_.IsEnabled(),
              "Explicit Firefox destination unavailable");
        review();
        Check(picker->profile_counts_.profiles == 0 &&
                  std::wstring_view(picker->message_.Text()).find(L"Work") !=
                      std::wstring_view::npos,
              "Firefox did not name the existing destination");
        Check(picker->Dismiss() && !picker->draft_ && !imports,
              "Cancel retained or applied the Firefox review");
      } else {
        picker->source_.SelectedIndex(picker->firefox_index_ + 1);
        Check(picker->Choice() == BrowserImport::Source::kFirefoxRecovery &&
                  picker->Chosen().empty() && !picker->action_.IsEnabled(),
              "Switching to recovery retained saved-tab consent");
        auto single = sources();
        single.rows.pop_back();
        picker->ShowSources(std::move(single));
        Check(picker->Chosen().empty(), "Recovery preselected a source");
        picker->checks_.front().IsChecked(true);
        review();
        picker->Advance();
        Check(imports == 1 && picker->step_ == BrowserImport::Step::kDone &&
                  !picker->draft_,
              "Setup did not apply the reviewed Firefox tabs exactly once");
        picker->Advance();
        Check(!picker->Open() && imports == 1, "Done repeated Firefox import");
      }
      owner.value.Content(application_host);
      PumpUntil([&] { return !section.IsLoaded(); });
    }
  }

  // No real profile, registry writes or browser import. Core separately tests
  // which pages are reachable and how their choices persist.
  static void ChromiumTabControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    namespace fs = std::filesystem;
    GUID id{};
    check_hresult(CoCreateGuid(&id));
    wchar_t suffix[64]{};
    Check(StringFromGUID2(id, suffix, 64) > 0, "Could not name the fixture");
    const auto root = fs::temp_directory_path() /
                      (std::wstring(L"Aven-saved-tabs-") + suffix);
    Check(fs::create_directory(root), "Could not isolate the test folder");
    struct Cleanup {
      fs::path path;
      ~Cleanup() {
        std::error_code ignored;
        if (!path.empty())
          fs::remove_all(path, ignored);
      }
    } cleanup{root};
    const auto profiles = root / L"User Data";
    const auto regular = profiles / L"Default";
    const auto sessions = regular / L"Sessions";
    const auto broken = profiles / L"Profile 2" / L"Sessions";
    Check(fs::create_directories(sessions) && fs::create_directories(broken),
          "Could not create test directories");
    const auto write = [](const fs::path& path, bool valid) {
      // Synthetic v3 window with one pin and a completion marker.
      const uint8_t prefix[] = {
          83, 78, 83, 83, 3, 0, 0, 0,  9, 0, 9, 1, 0, 0,  0, 0, 0,  0,
          0,  9,  0,  0,  1, 0, 0, 0,  8, 0, 0, 0, 9, 0,  2, 8, 0,  0,
          0,  0,  0,  0,  0, 9, 0, 12, 8, 0, 0, 0, 1, 0,  0, 0, 41, 0,
          6,  36, 0,  0,  0, 8, 0, 0,  0, 0, 0, 0, 0, 18, 0, 0, 0};
      const uint8_t tail[] = {0, 0, 0, 0, 0, 0, 9, 0, 7, 8,
                              0, 0, 0, 0, 0, 0, 0, 1, 0, 255};
      std::ofstream file(path, std::ios::binary);
      file.write(reinterpret_cast<const char*>(prefix), sizeof(prefix));
      file << "https://page.test/";
      file.write(reinterpret_cast<const char*>(tail), valid ? sizeof(tail) : 6);
      file.close();
      Check(file.good(), "Could not write synthetic snapshot");
    };
    write(sessions / L"Session_2", true);
    write(sessions / L"Session_10", true);
    write(sessions / L"Tabs_50", true);
    write(sessions / L"Apps_100", true);
    write(broken / L"Session_40", false);
    write(broken / L"Session_1", true);
    const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    const auto entry = [core]<typename T>(T& callback, const char* name) {
      callback = reinterpret_cast<T>(GetProcAddress(core, name));
      Check(callback != nullptr, "Missing staged Core import export");
    };
    BookmarkImportCallbacks callbacks{};
    entry(callbacks.add, "aven_core_browser_import_add");
    entry(callbacks.release, "aven_core_browser_import_close");
    entry(callbacks.candidate, "aven_core_browser_import_candidate");
    decltype(&aven_core_workspace_open) open_workspace = nullptr;
    decltype(&aven_core_workspace_close) close_workspace = nullptr;
    entry(open_workspace, "aven_core_workspace_open");
    entry(close_workspace, "aven_core_workspace_close");
    const auto path = winrt::to_string((root / L"Workspace.json").wstring());
    std::shared_ptr<void> workspace(
        open_workspace(path.c_str(), nullptr, nullptr), close_workspace);
    Check(workspace != nullptr, "Could not open synthetic workspace");
    struct Context {
      void* workspace;
      decltype(&aven_core_browser_import_apply) apply;
      int commits = 0;
    } state{workspace.get(), nullptr};
    entry(state.apply, "aven_core_browser_import_apply");
    callbacks.targets = [](void*, HWND, void*, AvenBookmarkDestination) {
      return true;
    };
    callbacks.apply_profiles = [](void* context, HWND, void* draft, bool commit,
                                  void* sink, AvenBrowserSpace visit) {
      auto& state = *static_cast<Context*>(context);
      const bool ok =
          state.apply(state.workspace, draft, commit, sink, visit) == 1;
      if (commit && ok)
        ++state.commits;
      return ok;
    };
    auto cancelled = std::make_shared<std::atomic_bool>(false);
    const auto scan = [&](const fs::path& path, bool previous = false) {
      return FindChromiumTabProfiles(path.wstring(), previous, callbacks,
                                     cancelled);
    };
    Check(scan(sessions).rows.empty() && scan(regular).rows.size() == 1,
          "Discovery climbed out of an explicitly chosen folder");
    auto current = scan(profiles);
    const auto previous = scan(regular, true);
    Check(current.rows.size() == 2 && previous.rows.size() == 1 &&
              current.rows[0].path == (sessions / L"Session_10").wstring() &&
              previous.rows[0].path == (sessions / L"Session_2").wstring(),
          "Latest and previous regular snapshots did not stay independent");
    Check(fs::create_directory(regular / L"Sessions_Encrypted"),
          "Missing exclusion fixture");
    BrowserExtras extras;
    Check(
        scan(regular).rows.empty() &&
            !ReadChromiumTabs(extras, previous.rows, true, callbacks, cancelled)
                 .draft,
        "Protected snapshot appeared after discovery");
    Check(fs::remove(regular / L"Sessions_Encrypted"),
          "Could not retire exclusion fixture");
    cancelled->store(true);
    Check(!ReadChromiumTabs(extras, previous.rows, true, callbacks, cancelled)
               .draft,
          "Canceled scan returned a draft");
    cancelled->store(false);
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    auto life = std::make_shared<int>();
    auto picker =
        std::make_shared<BrowserImport>(hwnd, &state, callbacks, life);
    StackPanel section;
    ScrollViewer mounted;
    mounted.MaxWidth(460);
    mounted.Content(section);
    owner.value.Content(mounted);
    picker->Mount(section);
    PumpUntil([&] { return picker->launch_.IsLoaded(); });
    Check(picker->Begin() && picker->snapshot_index_ >= 0,
          "Saved tabs missing from Advanced");
    picker->source_.SelectedIndex(picker->snapshot_index_);
    picker->ShowSources(std::move(current));
    Check(picker->Folder() && !picker->action_.IsEnabled() &&
              picker->history_.Visibility() == Visibility::Collapsed,
          "Multiple profiles require explicit selection without history");
    picker->SelectProfiles(true);
    Check(picker->action_.IsEnabled() &&
              picker->action_.Focus(FocusState::Keyboard),
          "Keyboard review unavailable");
    picker->Advance();
    PumpUntil([&] { return !picker->busy(); });
    Check(picker->Reviewing("") && picker->profile_counts_.profiles == 1 &&
              picker->profile_counts_.counts.pins == 1 &&
              picker->warning_.Visibility() == Visibility::Visible &&
              picker->extras_->warnings.size() == 1,
          "A damaged profile blocked or silently changed the good selection");
    std::puts("QUI-319 saved tabs review ready");
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    PumpUntil([&] { return picker->back_.IsLoaded(); });
    FrameworkElementAutomationPeer::CreatePeerForElement(picker->back_)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    PumpUntil([&] { return picker->Editing(); });
    Check(picker->Chosen().size() == 2 && !state.commits,
          "Back changed the selection or saved it");
    picker->source_.SelectedIndex(picker->snapshot_index_ + 1);
    picker->ShowSources(previous);
    picker->Advance();
    PumpUntil([&] { return !picker->busy(); });
    Check(
        picker->Reviewing("") &&
            std::wstring(picker->message_.Text()).find(L"previous snapshot") !=
                std::wstring::npos &&
            picker->warning_.Visibility() == Visibility::Collapsed,
        "Previous snapshot review retained unrelated warnings");
    std::puts("QUI-319 previous tabs review ready");
    picker->Advance();
    Check(state.commits == 1 && picker->step_ == BrowserImport::Step::kDone,
          "Previous snapshot was not applied exactly once");
    picker->Advance();
    owner.value.Content(application_host);
    PumpUntil([&] { return !mounted.IsLoaded(); });
    workspace.reset();
    std::shared_ptr<void> reopened(
        open_workspace(path.c_str(), nullptr, nullptr), close_workspace);
    Check(reopened != nullptr, "Saved workspace did not reopen");
    reopened.reset();
    Check(fs::remove_all(root) > 0 && !fs::exists(root),
          "Synthetic workspace cleanup failed");
    cleanup.path.clear();
  }

  static void SplitImportControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    struct Scan {
      bool archive = false, selected = true, fail = false;
      int commits = 0;
      void Summary(void* sink, AvenBrowserSpace visit) const {
        if (archive)
          visit(sink, "Arc archive", "Arc archive", 0, 0, 0, 0, 1, 1, 2);
        else
          visit(sink, "Research", "Arc", 0, 2, 1, 1, 1, 0, 1);
      }
    };
    using Source = BrowserImport::Source;
    auto life = std::make_shared<int>(1);
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    BookmarkImportCallbacks callbacks{};
    callbacks.targets = [](void*, HWND, void*, AvenBookmarkDestination) {
      return true;
    };
    callbacks.candidate = [](const char*, int32_t) -> int32_t { return 1; };
    callbacks.add = [](auto...) -> int32_t { return 0; };
    callbacks.release = [](void*) {};
    callbacks.apply_profiles = [](void*, HWND, void* draft, bool commit,
                                  void* sink, AvenBrowserSpace visit) {
      auto& scan = *static_cast<Scan*>(draft);
      if (commit)
        return ++scan.commits == 1;
      scan.Summary(sink, visit);
      return true;
    };
    auto picker =
        std::make_shared<BrowserImport>(hwnd, nullptr, callbacks, life);
    Check(!picker->layout_reader_ && !picker->archive_reader_,
          "Mixed a synthetic draft with installed Core extensions");
    picker->archive_reader_ = [](int32_t, const uint8_t*, int32_t) -> void* {
      return nullptr;
    };
    picker->layout_reader_ = [](void* draft, int32_t* splits, int32_t* separate,
                                int32_t* archived, int32_t* excess) -> int32_t {
      const auto& scan = *static_cast<Scan*>(draft);
      *splits = *separate = !scan.archive && scan.selected;
      *archived = scan.archive ? 500 : 0;
      *excess = scan.archive ? 4 : 0;
      return !scan.fail;
    };
    picker->space_reader_ = [](void* draft, int32_t position, int32_t checked,
                               void* sink, AvenBrowserSpaceChoice row,
                               AvenBrowserSpace summary) -> int32_t {
      auto& scan = *static_cast<Scan*>(draft);
      if (position)
        scan.selected = checked != 0;
      row(sink, 1, scan.selected);
      if (scan.selected)
        scan.Summary(sink, summary);
      return 1;
    };
    StackPanel section;
    ScrollViewer mounted;
    mounted.MaxWidth(460);
    mounted.Content(section);
    owner.value.Content(mounted);
    picker->Mount(section);
    PumpUntil([&] { return picker->launch_.IsLoaded(); });
    Check(picker->Begin(), "Split import did not open");
    picker->source_.SelectedIndex(static_cast<int>(Source::kArc));
    picker->ShowSources(
        {{{L"Sidebar.json", L"Sidebar.json", AVEN_BROWSER_ARC, {}}}, {}});
    auto split = std::make_shared<Scan>();
    picker->saved_export_ = split;
    picker->Advance();
    const auto contains = [&](const wchar_t* text) {
      return std::wstring(picker->message_.Text()).find(text) !=
             std::wstring::npos;
    };
    Check(picker->Reviewing("") && contains(L"1 Split View") &&
              contains(L"separate tabs") && picker->space_checks_.size() == 1,
          "Split summary did not explain incomplete groups");
    PumpUntil([&] { return picker->back_.IsLoaded(); });
    std::puts("QUI-323 split review ready");
    picker->space_checks_.front().IsChecked(false);
    Check(!picker->action_.IsEnabled() && !contains(L"Split View") &&
              !contains(L"separate tabs"),
          "Excluded Space left split counts in review");
    picker->space_checks_.front().IsChecked(true);
    Check(contains(L"1 Split View"), "Reselecting lost split counts");
    picker->Dismiss();
    Check(split->commits == 0 && !picker->saved_export_,
          "Dismiss retained or committed the split draft");
    Check(picker->Begin(), "Archive import did not open");
    picker->source_.SelectedIndex(static_cast<int>(Source::kArcArchive));
    Check(picker->Choice() == Source::kArcArchive &&
              picker->pick_.IsEnabled() && !picker->action_.IsEnabled() &&
              picker->history_.Visibility() == Visibility::Collapsed,
          "Archive review requires one explicit file without history");
    picker->bookmark_ = {L"Links.md", L"Links.md", AVEN_BOOKMARK_MARKDOWN};
    picker->file_.Text(L"Links.md");
    picker->UpdateAction();
    auto archive = std::make_shared<Scan>();
    archive->archive = true;
    picker->saved_export_ = archive;
    archive->fail = true;
    picker->Advance();
    Check(picker->Editing() && !picker->draft_ && picker->action_.IsEnabled(),
          "A refused summary did not return to the chosen file");
    archive->fail = false;
    picker->saved_export_ = archive;
    picker->Advance();
    Check(picker->Reviewing("") &&
              contains(L"New Space and profile — Arc archive") &&
              contains(L"500 archived links") && contains(L"4 more") &&
              contains(L"1 duplicate") && !contains(L"Split View") &&
              !picker->Existing(),
          "Archive review lost limits, counts or profile isolation");
    PumpUntil([&] { return picker->back_.IsLoaded(); });
    std::puts("QUI-323 archive review ready");
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    FrameworkElementAutomationPeer::CreatePeerForElement(picker->back_)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    PumpUntil([&] { return picker->Editing(); });
    Check(picker->saved_export_ == archive && picker->action_.IsEnabled() &&
              picker->action_.Focus(FocusState::Keyboard),
          "Back lost the archive or its keyboard action");
    picker->Advance();
    Check(picker->Reviewing("") && contains(L"500 archived links"),
          "Back changed the reviewed archive");
    picker->Advance();
    Check(archive->commits == 1 && !picker->draft_ &&
              picker->step_ == BrowserImport::Step::kDone &&
              contains(L"500 archived links"),
          "Archive result did not reflect the committed selection");
    picker->Advance();
    Check(!picker->Open(), "Done left the archive review open");
    owner.value.Content(application_host);
    PumpUntil([&] { return !mounted.IsLoaded(); });
  }

  static void GettingStartedControls(OwnedWindow& owner) {
    struct State {
      int closes = 0;
      bool refused = false;
      int previews = 0, imports = 0;
    } state;
    SetupCallbacks callbacks{};
    callbacks.context = &state;
    callbacks.blocking_available = true;
    callbacks.move = [](void* context, SetupAction action, SetupPage expected,
                        bool, bool, const char*, void* sink,
                        AvenOnboardingVisitor visit) {
      if (action == SetupAction::kBegin) {
        visit(sink, "fixture", 1, 0, "DuckDuckGo", "duckduckgo.com");
        visit(sink, "fixture", 1, 0, "Microsoft Bing", "bing.com");
        return SetupPage::kBlocking;
      }
      if (action == SetupAction::kReplay)
        return SetupPage::kSpaces;
      if (action == SetupAction::kSave && expected == SetupPage::kSearch) {
        auto& fixture = *static_cast<State*>(context);
        return std::exchange(fixture.refused, true) ? SetupPage::kReady
                                                    : SetupPage::kError;
      }
      return SetupPage::kClosed;
    };
    callbacks.closed = [](void* context, HWND) {
      ++static_cast<State*>(context)->closes;
    };
    auto& bookmarks = callbacks.bookmarks;
    bookmarks.parse = [](int32_t format, const uint8_t*,
                         int32_t size) -> void* {
      return format == AVEN_BOOKMARK_CHROMIUM && size ? new int(1) : nullptr;
    };
    bookmarks.close = [](void* draft) { delete static_cast<int*>(draft); };
    bookmarks.targets = [](void*, HWND, void* sink,
                           AvenBookmarkDestination visit) {
      visit(sink, "space", "profile", "Home", "Personal");
      return true;
    };
    bookmarks.apply = [](void* context, HWND, void*, const char* space,
                         const char* profile, bool commit, void* sink,
                         AvenBookmarkSummary visit) {
      if (std::string(space) != "space" || std::string(profile) != "profile")
        return false;
      auto& fixture = *static_cast<State*>(context);
      ++(commit ? fixture.imports : fixture.previews);
      visit(sink, 1, 0, 0, 0);
      return true;
    };
    bookmarks.candidate = [](const char*, int32_t) -> int32_t { return 1; };
    bookmarks.add = [](auto...) -> int32_t { return 0; };
    bookmarks.release = [](void*) {};
    bookmarks.apply_profiles = [](auto...) { return false; };
    {
      wchar_t temp[MAX_PATH]{}, unique[MAX_PATH]{};
      const auto length = GetTempPathW(MAX_PATH, temp);
      Check(length && length < MAX_PATH &&
                GetTempFileNameW(temp, L"avn", 0, unique),
            "Could not reserve Dia fixture name");
      const auto root = std::wstring(unique) + L".dia";
      const auto selected = root + L"\\Default";
      const auto second = root + L"\\Profile 2";
      const auto state_file = root + L"\\Local State";
      Check(DeleteFileW(unique) && CreateDirectoryW(root.c_str(), nullptr) &&
                CreateDirectoryW(selected.c_str(), nullptr) &&
                CreateDirectoryW(second.c_str(), nullptr),
            "Could not create Dia fixture");
      std::ofstream(std::filesystem::path(state_file), std::ios::binary)
          << "{}";
      auto source_callbacks = bookmarks;
      source_callbacks.candidate = [](const char* name,
                                      int32_t mode) -> int32_t {
        return mode == 2 || std::string_view(name) == "Default" ||
               std::string_view(name) == "Profile 2";
      };
      const auto cancelled = std::make_shared<std::atomic_bool>(false);
      std::vector<std::string> names;
      const auto copy = [](void* context, const char* const* folders,
                           int32_t count, const uint8_t* state,
                           int32_t size) -> int32_t {
        auto& output = *static_cast<std::vector<std::string>*>(context);
        output.assign(folders, folders + count);
        return count == 1 ? (!state && !size) : (state && size == 2);
      };
      Check(ReadDiaProfiles(&names, selected, source_callbacks, cancelled,
                            copy) &&
                names == std::vector<std::string>{"Default"},
            "Single-profile selection read its parent or sibling");
      Check(ReadDiaProfiles(&names, root, source_callbacks, cancelled, copy) &&
                names == std::vector<std::string>{"Default", "Profile 2"},
            "Dia root did not offer both profiles");
      cancelled->store(true);
      Check(!ReadDiaProfiles(&names, root, source_callbacks, cancelled, copy),
            "A cancelled folder scan emitted profile metadata");
      Check(DeleteFileW(state_file.c_str()) &&
                RemoveDirectoryW(selected.c_str()) &&
                RemoveDirectoryW(second.c_str()) &&
                RemoveDirectoryW(root.c_str()),
            "Could not retire Dia fixture");
    }
    const HWND shown = Onboarding::Show(nullptr, callbacks);
    auto setup = Onboarding::Current();
    Check(shown && setup, "Getting Started could not be presented");
    PumpUntil([&] { return setup->primary_button_.IsLoaded(); },
              "Getting Started primary button did not mount");
    PumpUntil([&] { return GetForegroundWindow() == shown; },
              "Getting Started did not activate");
    PumpUntil(
        [&] {
          return setup->root_.IsLoaded() && GetForegroundWindow() == shown &&
                 Input::FocusManager::GetFocusedElement(
                     setup->root_.XamlRoot()) == setup->primary_button_;
        },
        "Getting Started did not focus the primary button");
    Check(!Onboarding::Show(nullptr, callbacks) &&
              setup == Onboarding::Current() && setup->ads_ &&
              !setup->trackers_,
          "Setup duplicated its owner or lost independent blocker values");
    setup->Render(SetupPage::kBookmarks, false);
    {
      auto picker = setup->import_;
      Check(bookmarks.profiles() && picker && picker->Begin() &&
                picker->source_.Items().Size() == (picker->dia_ ? 4u : 3u),
            "Setup must limit import to bookmarks and supported Dia exports");
      if (picker->dia_) {
        picker->source_.SelectedIndex(3);
        Check(picker->Choice() == BrowserImport::Source::kDia &&
                  !picker->Existing(),
              "Dia must create separate Spaces during setup");
      }
      picker->source_.SelectedIndex(2);
      Check(picker->Choice() == BrowserImport::Source::kInstalled,
            "Setup mapped installed browsers to an unsupported format");
      // Render built the editor in this turn. Wait until a user could
      // activate Review before starting the synthetic local read.
      PumpUntil(
          [&] {
            return picker->action_.IsLoaded() &&
                   picker->action_.ActualWidth() > 0 &&
                   picker->action_.ActualHeight() > 0;
          },
          "Setup Review did not finish layout");
      wchar_t folder[MAX_PATH]{}, file[MAX_PATH]{};
      const auto length = GetTempPathW(MAX_PATH, folder);
      Check(length && length < MAX_PATH &&
                GetTempFileNameW(folder, L"avn", 0, file),
            "Could not allocate a disposable bookmarks file");
      std::ofstream(std::filesystem::path(file), std::ios::binary) << "{}";
      picker->ShowSources(
          {{{L"Edge", file, AVEN_BROWSER_CHROMIUM, {}, true, true},
            {L"No bookmarks", file, AVEN_BROWSER_CHROMIUM, {}, true, false},
            {L"Zen", file, AVEN_BROWSER_ZEN, {}, true, true}},
           L"Another browser could not be listed."});
      Check(picker->rows_.size() == 1 && picker->action_.IsEnabled() &&
                picker->existing_.Visibility() == Visibility::Collapsed &&
                picker->history_.Visibility() == Visibility::Collapsed &&
                picker->review_links_.Visibility() == Visibility::Collapsed &&
                picker->spaces_.Visibility() == Visibility::Visible,
            "Setup must append one supported source to an existing Space");
      picker->Advance();
      PumpUntil([&] { return !picker->busy(); });
      Check(DeleteFileW(file) && picker->Reviewing("space") &&
                state.previews == 1 && !state.imports,
            "Installed browser bookmarks did not reach a read-only preview");
      const auto check_warning = [&] {
        Check(picker->warning_.Visibility() == Visibility::Visible,
              "Setup import warning was hidden");
        const auto summary = picker->warning_.Content().try_as<StackPanel>();
        Check(summary && summary.Children().Size() == 2,
              "Setup import warning lost its heading or detail");
        const auto title = summary.Children().GetAt(0).as<TextBlock>();
        const auto detail = summary.Children().GetAt(1).as<TextBlock>();
        Check(title.Text() == L"Some data is unavailable",
              "Setup import warning heading changed");
        Check(detail.Text() == L"Another browser could not be listed.",
              "Setup import lost the partial scan message");
        Check(title.TextWrapping() == TextWrapping::Wrap &&
                  detail.TextWrapping() == TextWrapping::Wrap,
              "Setup import warning stopped wrapping");
        Check(Automation::AutomationProperties::GetName(picker->warning_) ==
                  L"Some data is unavailable. Another browser could not be "
                  L"listed.",
              "Setup import warning lost its accessible name");
      };
      check_warning();
      Check(picker->warning_.IsTabStop(),
            "Partial preview warning left the tab order");
      Check(
          Automation::AutomationProperties::GetLiveSetting(picker->message_) ==
              Automation::Peers::AutomationLiveSetting::Polite,
          "Partial preview lost its polite live summary");
      PumpUntil(
          [&] {
            return picker->warning_.IsLoaded() &&
                   picker->warning_.ActualWidth() > 0 &&
                   picker->warning_.ActualHeight() > 0;
          },
          "Partial preview warning did not finish layout");
      PumpUntil(
          [&] {
            return Input::FocusManager::GetFocusedElement(
                       setup->root_.XamlRoot()) == picker->warning_;
          },
          "Partial preview did not focus the warning");
      picker->Advance();
      Check(state.imports == 1 && picker->step_ == BrowserImport::Step::kDone &&
                picker->result_heading_.Visibility() == Visibility::Visible,
            "Explicit import lost the reviewed bookmarks or result heading");
      check_warning();
      picker->Dismiss(false);
      Check(picker->warning_.Visibility() == Visibility::Collapsed &&
                !picker->warning_.Content() &&
                Automation::AutomationProperties::GetName(picker->warning_)
                    .empty() &&
                picker->result_heading_.Visibility() == Visibility::Collapsed,
            "Stale warnings remained after closing setup");
    }
    {
      // Manual local-only Chromium profiles must keep the legacy parser,
      // but still reject a stale review even without the optional Core DLL.
      auto picker = setup->import_;
      Check(picker->Begin(), "Could not reopen the setup import");
      picker->source_.SelectedIndex(1);
      wchar_t temp[MAX_PATH]{}, unique[MAX_PATH]{};
      const auto length = GetTempPathW(MAX_PATH, temp);
      Check(length && length < MAX_PATH &&
                GetTempFileNameW(temp, L"avn", 0, unique),
            "Could not allocate a disposable profile name");
      const auto folder = std::wstring(unique) + L".profile";
      Check(DeleteFileW(unique) && CreateDirectoryW(folder.c_str(), nullptr),
            "Could not create a disposable Chromium profile");
      const auto path = folder + L"\\Bookmarks";
      std::ofstream(std::filesystem::path(path), std::ios::binary) << "{}";
      auto sources = FindBrowserProfiles(
          folder, L"Chromium", AVEN_BROWSER_CHROMIUM, true, bookmarks,
          std::make_shared<std::atomic_bool>(false));
      Check(sources.rows.size() == 1 &&
                sources.rows.front().chrome_stores == AVEN_CHROME_LOCAL &&
                sources.rows.front().generic_local,
            "Local file lost review protection");
      // Check both detached Chrome stores and direct Chromium file review.
      for (bool detached : {false, true}) {
        auto rows = sources.rows;
        if (!detached)
          rows.front().chrome_stores = 0;
        auto empty = bookmarks;
        empty.add = [](auto...) -> int32_t { return AVEN_BROWSER_NO_PINS + 2; };
        BrowserExtras extras;
        auto review =
            ReadBrowserProfiles(extras, false, rows, empty,
                                std::make_shared<std::atomic_bool>(false));
        Check(!review.draft && extras.chrome_files.empty() &&
                  extras.skipped_bookmarks == 2 &&
                  review.message.find(
                      L"0 eligible pins, 0 duplicates, 2 unsupported") !=
                      std::wstring::npos &&
                  review.message.find(L"Excluded") == std::wstring::npos,
              "A readable zero-pin profile was treated as a failed import");
      }
      picker->ShowSources(std::move(sources));
      picker->Advance();
      PumpUntil([&] { return !picker->busy(); });
      Check(picker->Reviewing("space") && DeleteFileW(path.c_str()) &&
                RemoveDirectoryW(folder.c_str()),
            "Local file not reviewed or not released");
      picker->Advance();
      PumpUntil([&] { return !picker->busy(); });
      Check(picker->Editing() && !picker->draft_ &&
                picker->action_.IsEnabled() && state.imports == 1,
            "Missing local store committed or lost the retry selection");
      picker->Dismiss(false);
    }
    {
      StackPanel section;
      auto picker = std::make_shared<BrowserImport>(shown, &state, bookmarks,
                                                    setup->life_);
      picker->Mount(section);
      Check(picker->Begin(), "Standalone import failed to open");
      picker->source_.SelectedIndex(7);
      picker->ShowSources({{{L"Alpha", L"a", AVEN_BROWSER_CHROMIUM, {}},
                            {L"Beta", L"b", AVEN_BROWSER_CHROMIUM, {}}},
                           {}});
      Check(picker->profile_actions_.Visibility() == Visibility::Visible &&
                !picker->action_.IsEnabled(),
            "Multi-profile review must require an explicit choice");
      picker->SelectProfiles(true);
      Check(picker->Chosen().size() == 2 && picker->action_.IsEnabled(),
            "Select all did not include both profile rows");
      picker->SelectProfiles(false);
      Check(picker->Chosen().empty() && !picker->action_.IsEnabled(),
            "Clear profiles left an eligible selection");
      picker->Dismiss(false);
    }
    // Exercise the Advanced opt-in without consulting a source browser,
    // launching the store or installing anything.
    {
      auto picker = std::make_shared<BrowserImport>(shown, &state, bookmarks,
                                                    setup->life_);
      picker->listing_reader_.read = [](auto...) -> int32_t { return 0; };
      picker->listing_reader_.choose = [](void*, const int32_t* ids,
                                          int32_t count, void* sink,
                                          AvenBrowserSpace visit) -> int32_t {
        if (count && (count != 1 || *ids != 0))
          return 0;
        visit(sink, "Source", "Source", 0, 1, count, 1, 1, 0, 0);
        return 1;
      };
      setup->import_section_.Children().Clear();
      setup->import_ = picker;
      picker->Mount(setup->import_section_);
      Check(picker->Begin(), "Extension review fixture failed to open");
      picker->source_.SelectedIndex(1);
      picker->ShowSources({{{L"Alpha", L"a", AVEN_BROWSER_CHROMIUM, L"a"},
                            {L"Beta", L"b", AVEN_BROWSER_CHROMIUM, L"b"}},
                           {}});
      picker->checks_.front().IsChecked(true);
      picker->review_links_.IsChecked(true);
      picker->SelectProfiles(true);
      Check(picker->Chosen().size() == 2 &&
                picker->review_links_.Visibility() == Visibility::Visible &&
                !picker->review_links_.IsChecked().Value(),
            "Selecting all profiles inherited extension access");
      picker->review_links_.IsChecked(true);
      picker->SelectProfiles(false);
      Check(picker->Chosen().empty() &&
                !picker->review_links_.IsChecked().Value() &&
                picker->review_links_.Visibility() == Visibility::Collapsed,
            "Clearing profiles retained extension access");
      picker->ShowSources({{{L"Source", L"Bookmarks", AVEN_BROWSER_CHROMIUM,
                             L"Fixture", false, true}},
                           {}});
      Check(picker->review_links_.Visibility() == Visibility::Visible &&
                !picker->review_links_.IsChecked().Value(),
            "Extension review must start off");
      picker->review_links_.IsChecked(true);
      picker->checks_.front().IsChecked(false);
      Check(!picker->review_links_.IsChecked().Value(),
            "A changed selection inherited extension access");
      picker->checks_.front().IsChecked(true);
      picker->review_links_.IsChecked(true);
      picker->draft_ = std::make_shared<int>(0);
      picker->extras_ = std::make_shared<BrowserExtras>();
      picker->extras_->review_listings = true;
      picker->extras_->listings.rows = {
          {L"Source", 0, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "Fixture", 0,
           true},
          {L"Source", 1, "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", "Unavailable", 1,
           false}};
      picker->ShowResult(false, {});
      Check(picker->link_checks_.size() == 2 && !picker->selected_links_ &&
                !picker->link_checks_[1].IsEnabled(),
            "Unchecked and unavailable entries lost their state");
      picker->UpdateListings(picker->operation_, true);
      Check(picker->selected_links_ == 1 && picker->profile_counts_.tabs == 1,
            "Select all included an unavailable listing");
      picker->link_checks_[0].IsChecked(false);
      Check(!picker->selected_links_ && !picker->profile_counts_.tabs,
            "Clearing a listing retained a tab");
      picker->link_checks_[0].IsChecked(true);
      picker->ShowResult(true, {});
      picker->UpdateListings(picker->operation_, true);
      Check(picker->selected_links_ == 1 && picker->links_.IsEnabled() &&
                picker->link_rows_.Children().Size() == 2,
            "Results lost per-extension status or accepted a stale update");
      std::puts("Extension listing opt-in and review passed");
      picker->Dismiss(false);
    }
    // Mount a deterministic two-page Dia review, including in standalone
    // component tests that have no desktop Core DLL loaded.
    {
      struct DiaScan {
        bool pinned = false;
        int32_t owner = 0;
        std::vector<bool> included = std::vector<bool>(7, true);
        void Summary(void* sink,
                     AvenBrowserSpace visit,
                     bool selected = false) const {
          const auto total = selected
                                 ? static_cast<int32_t>(std::count(
                                       included.begin(), included.end(), true))
                                 : 7;
          if (!selected || included[0])
            visit(sink, "Home", owner ? "Dia Work" : "Dia", 0, pinned,
                  11 - pinned, 0, total, 2, 1);
          for (int i = 1; i < 7; ++i)
            if (!selected || included[i])
              visit(sink, "Other", "Separate", 0, 0, 0, 0, total, 2, 1);
        }
      };
      auto scan = std::make_shared<DiaScan>();
      bookmarks.apply_profiles = [](void*, HWND, void* draft, bool commit,
                                    void* sink, AvenBrowserSpace visit) {
        if (commit)
          return false;
        static_cast<DiaScan*>(draft)->Summary(sink, visit);
        return true;
      };
      auto picker = std::make_shared<BrowserImport>(
          shown, &state, bookmarks, setup->life_, BrowserImport::Scope::kSetup);
      Check(!picker->space_reader_ && !picker->dia_ &&
                !picker->dia_reader_.profiles && !picker->dia_reader_.sources,
            "A synthetic draft was bound to the installed Core reader");
      picker->space_reader_ = [](void* draft, int32_t position, int32_t checked,
                                 void* sink, AvenBrowserSpaceChoice row,
                                 AvenBrowserSpace summary) -> int32_t {
        auto& scan = *static_cast<DiaScan*>(draft);
        for (int32_t i = 0; i < 7; ++i) {
          if (position == -1 || position == i + 1)
            scan.included[i] = checked != 0;
          row(sink, i + 1, scan.included[i]);
        }
        scan.Summary(sink, summary, true);
        return 1;
      };
      picker->dia_ = [](void* draft, int32_t offset, int32_t position,
                        int32_t checked, int32_t* count, void* sink,
                        AvenDiaPin row, AvenBrowserSpace summary) -> int32_t {
        if (!static_cast<DiaScan*>(draft)->included[0]) {
          *count = 0;
          return 0;
        }
        auto& selected = static_cast<DiaScan*>(draft)->pinned;
        if (position == 1)
          selected = checked != 0;
        *count = selected;
        if (row) {
          for (int i = offset; i < offset + 10 && i < 11; ++i)
            row(sink, i + 1, "https://repeat.test/", "Home", !i && selected);
        }
        if (summary)
          static_cast<DiaScan*>(draft)->Summary(sink, summary);
        return 11;
      };
      picker->dia_reader_.sources = [](void*, const char* const*, int32_t,
                                       const uint8_t*,
                                       int32_t) -> int32_t { return 1; };
      picker->dia_reader_.profiles =
          [](void* draft, int32_t position, int32_t option, void* sink,
             AvenDiaProfile row, AvenBrowserSpace summary) -> int32_t {
        auto& selection = *static_cast<DiaScan*>(draft);
        if (position == 1 || position == -1)
          selection.owner = option;
        row(sink, 0, 1, "Dia Work");
        for (int i = 1; i <= 7; ++i)
          row(sink, i, i == 1 ? selection.owner : 0, nullptr);
        selection.Summary(sink, summary);
        return 1;
      };
      setup->import_section_.Children().Clear();
      setup->import_ = picker;
      picker->Mount(setup->import_section_);
      Check(picker->Begin(), "Dia fixture failed to open");
      picker->source_.SelectedIndex(3);
      Check(std::wstring(picker->file_.Text()).find(L"Markdown in Dia") !=
                std::wstring::npos,
            "Dia did not explain the export fallback");
      picker->ShowSources({{{L"Dia.md", L"Dia.md", AVEN_BROWSER_DIA, {}}}, {}});
      Check(!picker->Existing() && picker->action_.IsEnabled(),
            "Dia setup cannot preview its own Spaces");
      picker->saved_export_ = scan;
      picker->Advance();
      PumpUntil([&] { return picker->pins_.IsLoaded(); });
      const auto review = std::wstring(picker->message_.Text());
      Check(review.find(L"Repeated tabs") != std::wstring::npos &&
                review.find(L"Archived links") != std::wstring::npos,
            "Dia did not disclose duplicate behavior and unavailable data");
      Check(!picker->pins_.IsExpanded() &&
                picker->pin_rows_.Children().Size() == 10 &&
                !picker->previous_.IsEnabled() && picker->next_.IsEnabled(),
            "Dia did not start collapsed on its first page");
      Check(picker->dia_controls_.size() == 6 &&
                !picker->dia_previous_.IsEnabled() &&
                picker->dia_next_.IsEnabled(),
            "Dia must show six profile choices per page");
      auto original = picker->dia_controls_.front().menu;
      Check(original.SelectedIndex() == 0,
            "Dia assumed ownership from one profile");
      original.SelectedIndex(1);
      Check(scan->owner == 1, "Dia menu failed to link a Space");
      PumpUntil([&] { return original.IsLoaded(); });
      // Loaded can precede layout. Review initially focuses Import below
      // the menus, so reveal the focused menu before opening its popup.
      Check(original.IsEnabled() && original.IsTabStop() &&
                Automation::AutomationProperties::GetName(original) ==
                    L"Profile for Space 1. Home, Dia Work" &&
                original.Focus(FocusState::Keyboard),
            "Dia menu lacked its accessible label or keyboard focus");
      original.StartBringIntoView();
      PumpUntil(
          [&] {
            const auto point =
                original.TransformToVisual(setup->root_).TransformPoint({0, 0});
            return original.ActualWidth() > 0 && original.ActualHeight() > 0 &&
                   point.Y >= 0 &&
                   point.Y + original.ActualHeight() <=
                       setup->root_.ActualHeight();
          },
          "Keyboard focus did not reveal the Dia menu");
      original.IsDropDownOpen(true);
      PumpUntil([&] { return original.IsDropDownOpen(); },
                "Focused Dia menu did not open");
      Check(picker->Dismiss() && !original.IsDropDownOpen() &&
                picker->Reviewing("") && picker->draft_ == scan &&
                original.SelectedIndex() == 1 && scan->owner == 1,
            "Closing a Dia profile menu dismissed its review");
      picker->ShowDiaPage(6);
      original.SelectedIndex(0);
      Check(scan->owner == 1 && picker->dia_controls_.size() == 1 &&
                picker->dia_previous_.IsEnabled() &&
                !picker->dia_next_.IsEnabled(),
            "A retired Dia menu changed the current page");
      picker->ShowDiaPage(0);
      picker->pins_.IsExpanded(true);
      auto first = picker->pin_rows_.Children()
                       .GetAt(0)
                       .as<Grid>()
                       .Children()
                       .GetAt(0)
                       .as<Border>()
                       .Child()
                       .as<CheckBox>();
      first.IsChecked(true);
      Check(scan->pinned && picker->profile_counts_.counts.pins == 1 &&
                picker->profile_counts_.tabs == 10,
            "Dia selection did not update review counts");
      picker->ShowPins(10);
      first.IsChecked(false);
      Check(scan->pinned && picker->pin_rows_.Children().Size() == 1 &&
                picker->previous_.IsEnabled() && !picker->next_.IsEnabled(),
            "A retired checkbox changed the remaining Dia page");
      setup->Render(SetupPage::kBlocking, false);
      Check(!picker->dia_controls_.front().menu.IsEnabled() &&
                !picker->dia_next_.IsEnabled() &&
                !picker->dia_reset_.IsEnabled(),
            "Paused Dia controls remained editable");
      setup->Render(SetupPage::kBookmarks, true);
      Check(picker->dia_controls_.front().menu.IsEnabled() &&
                !picker->dia_previous_.IsEnabled() &&
                picker->dia_next_.IsEnabled() && picker->dia_reset_.IsEnabled(),
            "Resuming Dia import lost paging limits");
      Check(
          setup->import_ == picker && picker->pin_offset_ == 10 && scan->pinned,
          "Returning to setup lost the reviewed Dia occurrence");
      Check(picker->space_checks_.size() == 7 &&
                picker->selected_counts_.profiles == 7,
            "Dia Space selection did not reflect the full draft");
      auto stale = picker->space_checks_[0];
      stale.IsChecked(false);
      Check(!picker->dia_controls_.front().menu.IsEnabled() &&
                picker->pins_.Visibility() == Visibility::Collapsed &&
                picker->selected_counts_.profiles == 6 &&
                picker->selected_counts_.counts.pins == 0,
            "An excluded Space kept editable profile or pin controls");
      const auto reopen_review = [&] {
        using namespace Microsoft::UI::Xaml::Automation::Peers;
        using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
        PumpUntil([&] { return picker->back_.IsLoaded(); });
        FrameworkElementAutomationPeer::CreatePeerForElement(picker->back_)
            .GetPattern(PatternInterface::Invoke)
            .as<IInvokeProvider>()
            .Invoke();
        PumpUntil([&] { return picker->Editing(); });
        picker->Advance();
      };
      const auto check_scan = [&] {
        const std::wstring summary(picker->message_.Text());
        Check(picker->selected_counts_.counts.skipped == 1 &&
                  picker->selected_counts_.counts.duplicates == 2 &&
                  summary.find(L"1 skipped") != std::wstring::npos &&
                  summary.find(L"2 duplicates") != std::wstring::npos,
              "Space choices lost scan-wide skipped or duplicate counts");
      };
      picker->EditSpaces(picker->space_generation_, -1, false);
      picker->Advance();
      Check(!picker->action_.IsEnabled() && picker->Reviewing(""),
            "An empty selection was eligible to import");
      check_scan();
      reopen_review();
      Check(!picker->action_.IsEnabled() && picker->Reviewing("") &&
                picker->selected_counts_.details.empty() &&
                picker->selected_counts_.profiles == 0 &&
                picker->selected_counts_.counts.pins == 0,
            "Back restored destinations after clearing Spaces");
      check_scan();
      picker->EditSpaces(picker->space_generation_, -1, true);
      check_scan();
      stale = picker->space_checks_[0];
      picker->space_checks_[1].IsChecked(false);
      Check(picker->action_.IsEnabled() &&
                picker->selected_counts_.counts.pins == 1 &&
                picker->selected_counts_.details.size() == 6 &&
                picker->dia_controls_.front().menu.IsEnabled(),
            "Restoring a Space lost its pin selection");
      reopen_review();
      check_scan();
      stale.IsChecked(false);
      Check(picker->selected_counts_.details.size() == 6 && scan->included[0] &&
                !scan->included[1],
            "Back lost the selection or a retired Space row edited it");
      Check(picker->profile_counts_.counts.pins == 1 && picker->draft_ == scan,
            "Back replaced the reviewed Dia scan");
      Check(picker->dia_controls_.front().menu.SelectedIndex() == 1,
            "Back lost the Dia profile link");
      picker->UpdateDiaProfiles(-1, 0);
      Check(!scan->owner && scan->pinned &&
                picker->dia_controls_.front().menu.SelectedIndex() == 0,
            "Reset must unlink profiles and preserve pins");
      picker->Dismiss(false);
      Check(!picker->draft_ && !picker->saved_export_ && state.imports == 1,
            "Cancel saved a Dia preview or retained its draft");
    }
    setup->Render(SetupPage::kSearch, false);
    RadioButtons engines{nullptr};
    for (const auto& item : setup->body_.Children()) {
      if ((engines = item.try_as<RadioButtons>()))
        break;
    }
    Check(engines && engines.Items().Size() == 2,
          "Setup did not present the supplied engines");
    PumpUntil([&] { return engines.IsLoaded(); });
    engines.SelectedIndex(1);
    PumpUntil([&] { return setup->engine_ == 1; });
    setup->Move(SetupAction::kSave);
    Check(state.refused && setup->page_ == SetupPage::kSearch &&
              setup->leave_.Visibility() == Visibility::Visible &&
              engines.SelectedIndex() == 1,
          "Save refusal lost the draft or blocked the exit");
    setup->Move(SetupAction::kSave);
    Check(setup->page_ == SetupPage::kReady &&
              setup->primary_ == SetupAction::kDismiss,
          "Ready should offer browsing without a tour");
    setup->Move(SetupAction::kDismiss);
    PumpUntil([&] { return !Onboarding::Current() && state.closes == 1; });

    OwnedWindow second;
    HWND first_hwnd = nullptr, second_hwnd = nullptr;
    check_hresult(
        owner.value.as<::IWindowNative>()->get_WindowHandle(&first_hwnd));
    check_hresult(
        second.value.as<::IWindowNative>()->get_WindowHandle(&second_hwnd));
    State other;
    Check(Onboarding::Show(first_hwnd, callbacks), "Replay failed to open");
    Onboarding::RetireReplay(&other);
    Check(Onboarding::Current() && Onboarding::Current()->replay_,
          "Unrelated retirement closed the tour");
    Onboarding::RetireReplay(&state);
    callbacks.context = &other;
    Check(Onboarding::Show(second_hwnd, callbacks),
          "Surviving owner could not replay the tour");
    Onboarding::RetireReplay(&state);
    Check(Onboarding::Current() &&
              Onboarding::Current()->callbacks_.context == &other,
          "Late retirement dismissed the new owner's tour");
    Onboarding::RetireReplay(&other);
    Check(!Onboarding::Current() && state.closes == 1 && !other.closes,
          "Retired replay notified a stale owner");
    second.Close();
    owner.value.Activate();
  }

  static void ClearLibrarySearch(const LibrarySearchField& field) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    using Properties = Automation::AutomationProperties;
    PumpUntil(
        [&] {
          return field.clear.Visibility() == Visibility::Visible &&
                 field.clear.ActualWidth() > 0;
        },
        "A populated Library search did not offer Clear Search");
    Check(Properties::GetName(field.clear) == L"Clear Search" &&
              field.input.Padding().Right >= field.clear.ActualWidth() &&
              field.input.Padding().Left == field.input.Padding().Right,
          "Clear Search overlapped the query or lost its accessible label");
    Check(field.clear.Focus(FocusState::Keyboard),
          "Clear Search could not take keyboard focus");
    ButtonAutomationPeer(field.clear)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    PumpUntil(
        [&] {
          return field.input.Text().empty() &&
                 field.clear.Visibility() == Visibility::Collapsed &&
                 field.input.FocusState() != FocusState::Unfocused;
        },
        "Clear Search did not return to the empty editor");
  }

  static void FolioControls(OwnedWindow& owner, const Grid& host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    namespace fs = std::filesystem;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    const auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
    const auto open = reinterpret_cast<decltype(&aven_core_workspace_open)>(
        GetProcAddress(module, "aven_core_workspace_open"));
    const auto onboarding =
        reinterpret_cast<decltype(&aven_core_workspace_onboarding)>(
            GetProcAddress(module, "aven_core_workspace_onboarding"));
    const auto close = reinterpret_cast<decltype(&aven_core_workspace_close)>(
        GetProcAddress(module, "aven_core_workspace_close"));
    Check(module && open && onboarding && close && ResolveFolioApi(module),
          "Missing opt-in Folio ABI");
    const auto dir = fs::temp_directory_path() /
                     (L"aven-folios-" + std::to_wstring(GetCurrentProcessId()) +
                      L"-" + std::to_wstring(GetTickCount64()));
    Check(fs::create_directory(dir), "Cannot reserve isolated Folio workspace");
    struct Disposable {
      fs::path directory;
      ~Disposable() {
        std::error_code ignored;
        fs::remove_all(directory, ignored);
      }
    } scratch{dir};
    int32_t status = -1;
    const auto path = (dir / "Workspace.json").u8string();
    std::unique_ptr<void, decltype(close)> workspace(
        open(reinterpret_cast<const char*>(path.c_str()), &status, nullptr),
        close);
    Check(workspace && status == 0, "Cannot open isolated Folio workspace");
    const auto setup = [&](int action, int page) {
      return onboarding(workspace.get(), action, page, 0, 0, nullptr, nullptr,
                        nullptr);
    };
    Check(setup(0, 0) == 1, "Fixture onboarding not offered");
    const int page = setup(1, 0);
    Check(page > 0 && setup(7, page) == 0, "Could not finish onboarding");
    SidebarStyle style;
    host.RequestedTheme(ElementTheme::Light);
    host.Background(Brush({255, 233, 238, 244}));
    style.Apply({255, 29, 35, 43}, false);
    LibraryView library(style);
    auto root = library.Root();
    host.Children().Append(root);
    struct Owner {
      LibraryView& view;
      void* workspace;
      bool allowed = true;
      bool promoted = false;
      uint64_t capture = 0;
      std::string opened = {};
    } session{library, workspace.get()};
    library.BindRail(&session, [](void* p, LibrarySection section) {
      static_cast<Owner*>(p)->view.SelectSection(section, L"");
    });
    const auto resolve = +[](void* p, void** context, void** child) {
      const auto& state = *static_cast<Owner*>(p);
      *context = state.workspace;
      *child = nullptr;
      return state.allowed;
    };
    Check(!library.BindFolios(hwnd, &session, nullptr, resolve),
          "Folios available without a bridge");
    Check(library.BindFolios(hwnd, &session, module, resolve),
          "Could not bind the local Folio client");
    session.allowed = false;
    library.UpdateRail();
    Check(library.folios_section_.Visibility() == Visibility::Collapsed,
          "Folio rail visible without access");
    session.allowed = true;
    const auto width = host.ActualWidth();
    library.Layout(width, 0);
    Check(library.Open(false, 360, hwnd), "Could not open the Library");
    PumpUntil([&] {
      return library.folios_section_.IsLoaded() &&
             library.folios_section_.ActualWidth() > 0;
    });
    const auto invoke = [](const Button& button) {
      ButtonAutomationPeer(button)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
    };
    invoke(library.folios_section_);
    PumpUntil(
        [&] {
          return library.ShowingFolios() && library.folios_->search_.IsLoaded();
        },
        "Folios did not open from the rail");
    auto& panel = *library.folios_;
    Check(panel.entries_.empty() && !panel.editing(),
          "New Folio workspace was not empty");
    const auto& field = panel.search_field_;
    Check(field.input != library.search_ &&
              field.input.Background() == library.search_.Background() &&
              field.input.CornerRadius() == library.search_.CornerRadius() &&
              field.input.MinHeight() == library.search_.MinHeight() &&
              field.input.FontWeight().Weight ==
                  library.search_.FontWeight().Weight &&
              field.input.Padding() == library.search_.Padding() &&
              field.input.PlaceholderText() == L"Search Folios…" &&
              Automation::AutomationProperties::GetName(field.input) ==
                  L"Search Folios" &&
              field.clear.Visibility() == Visibility::Collapsed,
          "Folio search diverged from the common Library field");
    panel.search_.Text(L"Find a Folio");
    ClearLibrarySearch(field);
    Check(library.ShowingFolios() && library.search_.Text().empty(),
          "Clearing a Folio search changed another Library section");
    panel.search_.Text(L"missing");
    library.Escape();
    Check(library.ShowingFolios() && panel.search_.Text().empty(),
          "Escape dismissed a filtered Folio list");
    invoke(panel.list_.Children().GetAt(1).as<Button>());
    PumpUntil([&] { return panel.placed_ || panel.failed_; },
              "Canvas never received bounds");
    Check(panel.placed_ && !panel.failed_ &&
              IsWindowVisible(panel.canvas_.window()),
          "Eidos surface failed to mount");
    const auto verify_tools = [&] {
      const auto frame = panel.last_frame_;
      const auto region = CreateRectRgn(0, 0, 0, 0);
      Check(region && GetWindowRgn(panel.canvas_.window(), region) != ERROR,
            "Canvas has no control cutouts");
      bool exposed = true;
      for (const auto& item : {frame.palette, frame.zoom}) {
        exposed &=
            item.right > item.left && item.bottom > item.top &&
            !PtInRegion(region, (item.left + item.right) / 2 - frame.stage.left,
                        (item.top + item.bottom) / 2 - frame.stage.top);
      }
      DeleteObject(region);
      Check(exposed, "Canvas blocked the floating tools");
    };
    verify_tools();
    panel.title_.Text(L"Field notes");
    Check(panel.Rename() && panel.canvas_.Invoke(FolioNote) && panel.Flush(),
          "A local edit failed");
    PumpUntil([&] { return !IsRectEmpty(&panel.last_frame_.inspector); },
              "Selected note has no formatting controls");
    Check(panel.title_.Focus(FocusState::Programmatic), "Cannot focus title");
    panel.title_.Text(L"Uncommitted");
    library.Escape();
    Check(panel.editing() && panel.title_.Text() == L"Field notes",
          "Escape did not cancel a title edit");
    const auto bold = [&] {
      return panel.Take(panel.api_.info(panel.pane_))
          .GetNamedObject(L"status")
          .GetNamedObject(L"style")
          .GetNamedBoolean(L"bold", false);
    };
    const bool original = bold();
    Check(panel.canvas_.toggle_style('B') && bold() != original,
          "Bold did not change the note");
    Check(panel.canvas_.Invoke(FolioUndo) && panel.canvas_.Invoke(FolioRedo),
          "Could not undo and redo the note style");
    // History operations can clear selection. Re-select the centered note.
    auto canvas = panel.canvas_.window();
    RECT area{};
    Check(GetClientRect(canvas, &area), "Could not locate the note");
    const auto center = MAKELPARAM(area.right / 2, area.bottom / 2);
    SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, center);
    SendMessageW(canvas, WM_LBUTTONUP, 0, center);
    Check(bold() != original, "Redo did not restore the note style");
    // Exercise actual HWND paints while dragging. Log submission cost rather
    // than imposing a timing threshold on shared hosts and virtual displays.
    SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, center);
    Check(GetCapture() == canvas, "Note drag did not acquire capture");
    const auto start = std::chrono::steady_clock::now();
    constexpr int frames = 12;
    for (int i = 1; i <= frames; ++i) {
      SendMessageW(canvas, WM_MOUSEMOVE, MK_LBUTTON,
                   MAKELPARAM(area.right / 2 + i * 2, area.bottom / 2 + i));
      Check(GetUpdateRect(canvas, nullptr, FALSE) && UpdateWindow(canvas),
            "No canvas paint during note drag");
    }
    const std::chrono::duration<double, std::milli> elapsed =
        std::chrono::steady_clock::now() - start;
    std::printf("Folio drag %ld x %ld, %d frames, %.2f ms/frame\n", area.right,
                area.bottom, frames, elapsed.count() / frames);
    SendMessageW(
        canvas, WM_LBUTTONUP, 0,
        MAKELPARAM(area.right / 2 + frames * 2, area.bottom / 2 + frames));
    Check(GetCapture() != canvas && panel.canvas_.Invoke(FolioUndo),
          "Note drag did not commit");
    Check(panel.canvas_.Invoke(FolioZoom, 1.25) &&
              panel.canvas_.Invoke(FolioZoom, 0.8),
          "Canvas zoom failed after drag");
    SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, center);
    SendMessageW(canvas, WM_LBUTTONUP, 0, center);
    Check(bold() != original, "Undoing drag lost note formatting");
    auto& tools = panel.tools_;
    auto& lines = panel.inspector_.connections_;
    const auto state = [&] {
      return panel.Take(panel.api_.info(panel.pane_)).GetNamedObject(L"status");
    };
    const auto click = [&](LPARAM point) {
      SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, point);
      SendMessageW(canvas, WM_LBUTTONUP, 0, point);
    };
    auto& inspector = panel.inspector_;
    const auto selection_style = [&] {
      return state().GetNamedObject(L"style");
    };
    const auto align = [&](size_t index) {
      auto button = inspector.buttons_[index];
      PumpUntil(
          [&] {
            return button.IsLoaded() &&
                   button.Visibility() == Visibility::Visible;
          },
          "Alignment control unavailable");
      invoke(button);
      PumpUntil(
          [&] {
            return Automation::AutomationProperties::GetItemStatus(button) ==
                   L"Selected";
          },
          "Alignment did not become selected");
    };
    Check(selection_style().GetNamedString(L"vertical") == L"top" &&
              Automation::AutomationProperties::GetName(
                  inspector.buttons_[inspector.kRight]) == L"Align right",
          "New note alignment or accessibility changed");
    align(inspector.kRight);
    align(inspector.kBottom);
    Check(selection_style().GetNamedString(L"align") == L"right" &&
              selection_style().GetNamedString(L"vertical") == L"bottom" &&
              GetFocus() == canvas && bold() != original,
          "Note alignment changed focus or emphasis");
    Check(panel.canvas_.Invoke(FolioUndo), "Vertical alignment could not undo");
    click(center);
    Check(selection_style().GetNamedString(L"vertical") == L"top" &&
              selection_style().GetNamedString(L"align") == L"right",
          "Undo did not restore just the last alignment");
    SendMessageW(canvas, WM_KEYDOWN, VK_RETURN, 0);
    const auto inline_note = GetFocus();
    Check(inline_note && IsChild(canvas, inline_note),
          "Note did not enter inline editing");
    for (wchar_t ch : std::wstring_view(L"Fieldwork"))
      SendMessageW(inline_note, WM_CHAR, ch, 0);
    const auto focus_alignment = [&](size_t index, FocusState mode) {
      Check(inspector.buttons_[index].Focus(mode), "Could not focus alignment");
      // Let native focus loss and XAML focus changes run before invoking.
      const auto queue =
          Microsoft::UI::Dispatching::DispatcherQueue::GetForCurrentThread();
      auto done = std::make_shared<bool>(false);
      Check(queue.TryEnqueue(
                Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [done] { *done = true; }),
            "Could not queue focus check");
      PumpUntil([&] { return *done; }, "Inspector focus did not settle");
    };
    focus_alignment(inspector.kMiddle, FocusState::Pointer);
    Check(IsWindow(inline_note) && GetFocus() != inline_note,
          "Moving to note controls lost the inline editor");
    align(inspector.kMiddle);
    SendMessageW(inline_note, EM_SETSEL, 0, 5);
    SendMessageW(inline_note, WM_KEYDOWN, VK_SHIFT, 0);
    Check(panel.canvas_.toggle_style('I'), "Could not italicize a word");
    align(inspector.kCenter);
    const auto runs = state().GetNamedArray(L"textRuns");
    Check(runs.Size() == 2 && runs.GetObjectAt(0).GetNamedNumber(L"end") == 5 &&
              runs.GetObjectAt(0).GetNamedObject(L"style").GetNamedBoolean(
                  L"italic") &&
              !runs.GetObjectAt(1).GetNamedObject(L"style").GetNamedBoolean(
                  L"italic") &&
              SendMessageW(inline_note, EM_GETSEL, 0, 0) == MAKELONG(0, 5),
          "Alignment changed mixed emphasis or the selected text");
    Check(GetFocus() == inline_note &&
              inspector.current_.GetNamedString(L"vertical") == L"middle" &&
              selection_style().GetNamedString(L"align") == L"center" &&
              bold() != original,
          "Inline alignment lost focus or changed emphasis");
    const auto open_format = [&](size_t index) {
      const auto button = inspector.buttons_[index];
      PumpUntil(
          [&] {
            return button.IsLoaded() &&
                   button.Visibility() == Visibility::Visible;
          },
          "Formatting control unavailable");
      invoke(button);
      PumpUntil(
          [&] {
            return inspector.popup_ && inspector.popup_.IsOpen() &&
                   inspector.popup_.Content().as<FrameworkElement>().IsLoaded();
          },
          "Formatting panel did not open");
    };
    const auto control = [&](const hstring& id) {
      const auto find = [&](auto&& self,
                            const DependencyObject& node) -> FrameworkElement {
        if (auto field = node.try_as<FrameworkElement>();
            field &&
            Automation::AutomationProperties::GetAutomationId(field) == id)
          return field;
        for (int n = 0; n < VisualTreeHelper::GetChildrenCount(node); ++n)
          if (auto field = self(self, VisualTreeHelper::GetChild(node, n)))
            return field;
        return nullptr;
      };
      FrameworkElement field{nullptr};
      PumpUntil(
          [&] {
            const auto flyout =
                inspector.popup_ ? inspector.popup_ : lines.open_.as<Flyout>();
            field = find(find, flyout.Content());
            return field && field.IsLoaded();
          },
          "Missing formatting field");
      return field;
    };
    const auto closed = [&](HWND expected) {
      PumpUntil([&] { return !inspector.popup_ && GetFocus() == expected; },
                "Formatting did not restore native focus");
    };
    const auto color = [&](size_t index, const hstring& hex, HWND expected,
                           int opacity = -1) {
      open_format(index);
      auto field = control(L"FolioColorHex").as<TextBox>();
      field.Text(hex);
      if (opacity >= 0)
        control(L"FolioColorOpacity").as<TextBox>().Text(to_hstring(opacity));
      Check(inspector.done_.IsEnabled(), "Valid color rejected");
      invoke(inspector.done_);
      closed(expected);
    };
    const auto initial_ink = selection_style().GetNamedNumber(L"color");
    open_format(inspector.kTextColor);
    auto hex = control(L"FolioColorHex").as<TextBox>();
    Check(Automation::AutomationProperties::GetName(
              control(L"FolioColorSampler")) == L"Drag to pick a screen color",
          "Screen sampler has no accessible instruction");
    invoke(control(L"FolioColorSwatch6").as<Button>());
    PumpUntil([&] { return hex.Text() == L"#226ACF"; },
              "Swatch did not update the hex field");
    invoke(control(L"FolioColorRestore").as<Button>());
    PumpUntil(
        [&] {
          return selection_style().GetNamedNumber(L"color") == initial_ink;
        },
        "Restore did not reset the text preview");
    hex.Text(L"ABC");
    Check(selection_style().GetNamedNumber(L"color") == 0xAABBCC,
          "Short hex did not preview");
    hex.Text(L"AB");
    Check(!inspector.done_.IsEnabled() &&
              selection_style().GetNamedNumber(L"color") == initial_ink,
          "Invalid color remained active");
    Check(inspector.Escape(), "Could not cancel text color");
    closed(inline_note);
    color(inspector.kTextColor, L"#226ACF", inline_note);
    if (panel.api_.colors)
      Check(panel.canvas_.RecentColors() == std::vector<uint32_t>{0x226acf},
            "Canceled preview polluted recent colors");
    const auto colored = state().GetNamedArray(L"textRuns");
    Check(colored.Size() == 2 &&
              colored.GetObjectAt(0).GetNamedObject(L"style").GetNamedNumber(
                  L"color") == 0x226ACF &&
              colored.GetObjectAt(1).GetNamedObject(L"style").GetNamedNumber(
                  L"color") == initial_ink &&
              SendMessageW(inline_note, EM_GETSEL, 0, 0) == MAKELONG(0, 5),
          "Text color escaped its selected word");
    SendMessageW(inline_note, EM_SETSEL, 0, 9);
    SendMessageW(inline_note, WM_KEYDOWN, VK_SHIFT, 0);
    open_format(inspector.kTextColor);
    control(L"FolioColorHex").as<TextBox>().Text(L"00aa00");
    invoke(control(L"FolioColorRestore").as<Button>());
    PumpUntil([&] { return !inspector.pending_; },
              "Restore left an ink edit pending");
    invoke(inspector.done_);
    closed(inline_note);
    Check(state().GetNamedArray(L"textRuns").Size() == 2 &&
              state().GetNamedArray(L"textRuns")
                      .GetObjectAt(1)
                      .GetNamedObject(L"style")
                      .GetNamedNumber(L"color") == initial_ink,
          "Restoring a mixed selection recolored the second word");
    SendMessageW(inline_note, EM_SETSEL, 0, 5);
    SendMessageW(inline_note, WM_KEYDOWN, VK_SHIFT, 0);
    open_format(inspector.kSize);
    auto points = control(L"FolioCustomSize").as<TextBox>();
    points.Text(L"37");
    Check(selection_style().GetNamedNumber(L"size") == 37, "No size preview");
    points.Text(L"99");
    Check(selection_style().GetNamedNumber(L"size") == 16 && inspector.Escape(),
          "Invalid size persisted");
    closed(inline_note);
    open_format(inspector.kSize);
    control(L"FolioCustomSize").as<TextBox>().Text(L"21");
    inspector.popup_.Hide();
    PumpUntil(
        [&] {
          return !inspector.popup_ &&
                 selection_style().GetNamedNumber(L"size") == 21;
        },
        "Dismissing a custom size did not commit it");
    panel.canvas_.Focus();
    open_format(inspector.kPaper);
    invoke(control(L"FolioPaperMint").as<Button>());
    closed(inline_note);
    Check(selection_style().GetNamedNumber(L"fill") == 0xa4e8d4 &&
              selection_style().GetNamedNumber(L"color") == 0x226acf,
          "Paper changed text color");
    Check(panel.canvas_.Escape(), "Could not leave the aligned note");
    panel.canvas_.Tool(FolioPlaceText);
    Check(inspector.buttons_[inspector.kTop].Visibility() ==
              Visibility::Collapsed,
          "Standalone text offered vertical alignment");
    align(inspector.kRight);
    panel.canvas_.Tool(FolioPlaceNote);
    align(inspector.kBottom);
    Check(inspector.current_.GetNamedString(L"vertical") == L"bottom",
          "Sticky note default did not change");
    panel.canvas_.Tool(FolioSelect);
    click(center);
    Check(selection_style().GetNamedString(L"vertical") == L"middle" &&
              selection_style().GetNamedString(L"align") == L"center" &&
              Automation::AutomationProperties::GetItemStatus(
                  inspector.buttons_[inspector.kRight])
                  .empty(),
          "Tool defaults modified existing content");
    panel.canvas_.Tool(FolioPen);
    color(inspector.kStroke, L"c22", canvas, 73);
    Check(state().GetNamedObject(L"defaults")
                      .GetNamedObject(L"pen")
                      .GetNamedNumber(L"color") == 0xcc2222 &&
              inspector.current_.GetNamedNumber(L"opacity") == 73,
          "Pen defaults were not independent");
    open_format(inspector.kOpacity);
    control(L"FolioMeasure").as<Slider>().Value(40);
    Check(inspector.buttons_[inspector.kStroke]
                  .Content()
                  .as<StackPanel>()
                  .Children()
                  .GetAt(0)
                  .as<Border>()
                  .Background()
                  .as<SolidColorBrush>()
                  .Color()
                  .A == 102,
          "Pen opacity did not update the stroke sample");
    inspector.Escape();
    closed(canvas);
    open_format(inspector.kStroke);
    control(L"FolioColorOpacity").as<TextBox>().Text(L"51");
    Check(inspector.buttons_[inspector.kOpacity]
                  .Content()
                  .as<StackPanel>()
                  .Children()
                  .GetAt(1)
                  .as<TextBlock>()
                  .Text() == L"51%",
          "Stroke preview did not update pen opacity");
    inspector.Escape();
    closed(canvas);
    panel.canvas_.Tool(FolioArrow);
    Check(inspector.buttons_[inspector.kOpacity].Visibility() ==
              Visibility::Visible,
          "No arrow opacity");
    panel.canvas_.Tool(FolioEllipse);
    Check(inspector.buttons_[inspector.kRadius].Visibility() ==
              Visibility::Collapsed,
          "Ellipse has corners");
    panel.canvas_.Tool(FolioDiamond);
    Check(inspector.buttons_[inspector.kRadius].Visibility() ==
              Visibility::Visible,
          "Diamond missing radius");
    panel.canvas_.Tool(FolioRectangle);
    const auto corner = MAKELPARAM(area.right / 12, area.bottom / 12);
    const auto opposite = MAKELPARAM(area.right / 3, area.bottom / 4);
    SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, corner);
    SendMessageW(canvas, WM_MOUSEMOVE, MK_LBUTTON, opposite);
    SendMessageW(canvas, WM_LBUTTONUP, 0, opposite);
    Check(inspector.shape_ && !inspector.text_ &&
              state().GetNamedNumber(L"count") == 2,
          "A selected shape exposed label formatting outside editing");
    const auto measure = [&](size_t index, int value) {
      open_format(index);
      control(L"FolioMeasure").as<Slider>().Value(value);
      invoke(inspector.done_);
      closed(canvas);
    };
    measure(inspector.kRadius, 24);
    measure(inspector.kWidth, 7);
    Check(selection_style().GetNamedNumber(L"width") == 7 &&
              selection_style().GetNamedNumber(L"radius") == 24,
          "Shape measurements were lost");
    color(inspector.kStroke, L"318", canvas, 85);
    open_format(inspector.kFill);
    auto percent = control(L"FolioColorOpacity").as<TextBox>();
    percent.Text(L"101");
    Check(!inspector.done_.IsEnabled(), "Out-of-range opacity accepted");
    percent.Text(L"44");
    invoke(control(L"FolioColorSwatch6").as<Button>());
    PumpUntil(
        [&] { return selection_style().GetNamedNumber(L"fill") == 0x226acf; },
        "Fill swatch was unavailable");
    Check(selection_style().GetNamedNumber(L"fill_opacity") == 44,
          "Swatch changed opacity");
    Check(inspector.Escape(), "Could not cancel fill");
    closed(canvas);
    const auto before_cancel = panel.canvas_.RecentColors();
    const auto original_width = selection_style().GetNamedNumber(L"width");
    open_format(inspector.kWidth);
    inspector.dragging_ = 42;
    control(L"FolioMeasure").as<Slider>().Value(23);
    inspector.popup_.Hide();
    PumpUntil([&] { return !inspector.popup_; }, "Width popup did not close");
    Check(selection_style().GetNamedNumber(L"width") == original_width,
          "Dismissing an active drag committed its preview");
    const auto previous_fill = selection_style().GetNamedNumber(L"fill");
    open_format(inspector.kFill);
    control(L"FolioColorHex").as<TextBox>().Text(L"090807");
    inspector.composing_ = true;
    Check(inspector.composing() && inspector.Escape() && inspector.popup_,
          "Escape dismissed the picker during input composition");
    inspector.popup_.Hide();
    PumpUntil([&] { return !inspector.popup_; }, "Color popup did not close");
    Check(!inspector.composing() &&
              selection_style().GetNamedNumber(L"fill") == previous_fill &&
              panel.canvas_.RecentColors() == before_cancel,
          "Dismissing during composition committed an old preview");
    const auto previous_alpha =
        selection_style().GetNamedNumber(L"fill_opacity");
    color(inspector.kFill, L"#ffe597", canvas, 44);
    const auto diamond_center =
        MAKELPARAM(area.right * 5 / 24, area.bottom / 6);
    Check(panel.canvas_.Invoke(FolioUndo), "Fill could not undo");
    click(diamond_center);
    Check(selection_style().GetNamedNumber(L"fill") == previous_fill &&
              selection_style().GetNamedNumber(L"fill_opacity") ==
                  previous_alpha &&
              panel.canvas_.Invoke(FolioRedo),
          "Fill and opacity did not undo together");
    click(diamond_center);
    Check(selection_style().GetNamedNumber(L"fill") == 0xffe597 &&
              selection_style().GetNamedNumber(L"fill_opacity") == 44 &&
              selection_style().GetNamedNumber(L"color") == 0x331188 &&
              selection_style().GetNamedNumber(L"opacity") == 85,
          "Shape fill and border were not independent");
    const auto sample = inspector.buttons_[inspector.kFill]
                            .Content()
                            .as<StackPanel>()
                            .Children()
                            .GetAt(0)
                            .as<Border>();
    Check(sample.Background().as<SolidColorBrush>().Color().A == 112,
          "Fill swatch dropped opacity");
    open_format(inspector.kFill);
    control(L"FolioColorHex").as<TextBox>().Text(L"fff");
    Check(selection_style().GetNamedNumber(L"fill") == 0xffffff,
          "Fill preview missing");
    library.ActivateFolios(false);
    library.ActivateFolios(true);
    PumpUntil([&] { return panel.placed_; },
              "Could not resume after a style preview");
    canvas = panel.canvas_.window();
    panel.canvas_.Focus();
    Check(!inspector.popup_ &&
              selection_style().GetNamedNumber(L"fill") == 0xffe597,
          "Hiding the panel committed or retained a preview");
    SendMessageW(canvas, WM_KEYDOWN, VK_RETURN, 0);
    const auto label = GetFocus();
    Check(label && IsChild(canvas, label) &&
              state().GetNamedBoolean(L"editingShape", false),
          "Could not edit the shape label");
    SendMessageW(label, WM_CHAR, 'X', 0);
    SendMessageW(label, WM_KEYDOWN, VK_TAB, 0);
    Check(
        IsWindow(label) && inspector.buttons_[inspector.kFamily].FocusState() ==
                               FocusState::Keyboard,
        "Tab ended shape editing or missed the inspector");
    focus_alignment(inspector.kBottom, FocusState::Keyboard);
    Check(IsWindow(label) && state().GetNamedBoolean(L"editingShape", false),
          "Moving within formatting controls ended shape editing");
    align(inspector.kBottom);
    Check(GetFocus() == label &&
              SendMessageW(label, EM_GETSEL, 0, 0) == MAKELONG(1, 1),
          "Label alignment lost the inline caret");
    align(inspector.kLeft);
    Check(GetFocus() == label &&
              selection_style().GetNamedString(L"align") == L"left" &&
              selection_style().GetNamedString(L"vertical") == L"bottom" &&
              inspector.buttons_[inspector.kPaper].Visibility() ==
                  Visibility::Collapsed,
          "Label alignment changed focus or exposed note paper");
    color(inspector.kTextColor, L"188268", label);
    Check(selection_style().GetNamedNumber(L"text_color") == 0x188268 &&
              selection_style().GetNamedNumber(L"color") == 0x331188,
          "Label ink changed shape border");
    focus_alignment(inspector.kLeft, FocusState::Keyboard);
    Check(panel.title_.Focus(FocusState::Keyboard),
          "Could not leave formatting");
    PumpUntil(
        [&] {
          return !IsWindow(label) && inspector.shape_ && !inspector.text_;
        },
        "Leaving the inspector kept the label open");
    panel.canvas_.Focus();
    Check(panel.canvas_.Invoke(FolioDelete, 1) &&
              state().GetNamedNumber(L"count") == 1,
          "Could not leave the aligned shape label and delete the shape");
    click(center);
    const auto move_note = [&](LPARAM destination) {
      SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, center);
      SendMessageW(canvas, WM_MOUSEMOVE, MK_LBUTTON, destination);
      SendMessageW(canvas, WM_LBUTTONUP, 0, destination);
    };
    // Use thread-local key state in the disposable test window only.
    const auto chord = [&](bool control, bool shift, bool alt, auto action) {
      struct Keys {
        BYTE saved[256];
        ~Keys() { SetKeyboardState(saved); }
      } keys{};
      Check(GetKeyboardState(keys.saved), "No test keyboard");
      BYTE simulated[256]{};
      simulated[VK_CONTROL] = control ? 0x80 : 0;
      simulated[VK_SHIFT] = shift ? 0x80 : 0;
      simulated[VK_MENU] = alt ? 0x80 : 0;
      Check(SetKeyboardState(simulated), "Cannot set test keyboard state");
      action();
    };
    const auto press = [&](WPARAM key, bool control = false,
                           bool shift = false) {
      chord(control, shift, false, [&] {
        Check(SendMessageW(canvas, kFolioClaimsShortcut, key, 0),
              "Canvas did not claim a supported shortcut");
        SendMessageW(canvas, WM_KEYDOWN, key, 0);
        SendMessageW(canvas, WM_KEYUP, key, 0);
      });
    };
    for (const auto [key, tool] : {std::pair{'H', FolioPan},
                                   {'T', FolioPlaceText},
                                   {'N', FolioPlaceNote},
                                   {'R', FolioRectangle},
                                   {'O', FolioEllipse},
                                   {'D', FolioDiamond},
                                   {'P', FolioPen},
                                   {'A', FolioArrow},
                                   {'V', FolioSelect}}) {
      press(key);
      Check(panel.canvas_.tool() == tool, "Wrong tool after shortcut");
    }
    press('G');
    SendMessageW(canvas, WM_KEYDOWN, 'G', 1L << 30);
    Check(tools.snap_, "Repeated key toggled snap twice");
    press('G');
    Check(!tools.snap_, "Grid shortcut did not toggle off");
    Check(Automation::AutomationProperties::GetAcceleratorKey(
              tools.buttons_[tools.kPointer]) == L"V",
          "Select has no accelerator hint");
    press('P');
    // Use one pen contact. A system-generated mouse move during the nested
    // event loop must not become part of the synthetic stroke.
    const auto ink = [&](UINT message, LONG x, LONG y) {
      POINT point{x, y};
      Check(ClientToScreen(canvas, &point), "Missing pen coordinates");
      SendMessageW(canvas, message, 12, MAKELPARAM(point.x, point.y));
    };
    ink(WM_POINTERDOWN, area.right / 4, area.bottom / 4);
    ink(WM_POINTERUPDATE, area.right / 2, area.bottom / 4 + 2);
    ink(WM_POINTERUPDATE, area.right * 3 / 4, area.bottom / 4);
    const auto hold_began = GetTickCount64();
    PumpUntil([&] { return GetTickCount64() - hold_began >= 900; });
    Check(state().GetNamedNumber(L"count") == 1,
          "A held Pencil preview was committed before release");
    ink(WM_POINTERUP, area.right * 3 / 4, area.bottom / 4);
    Check(panel.canvas_.tool() == FolioSelect &&
              state().GetNamedNumber(L"count") == 2,
          "Held Pencil did not accept a fitted line");
    press('Z', true);
    Check(state().GetNamedNumber(L"count") == 1,
          "Held Pencil did not undo as one edit");
    Check(!tools.connect_.IsEnabled() &&
              !panel.canvas_.Invoke(FolioArmConnection, 0),
          "A single note offered a connector");
    Check(panel.canvas_.Invoke(FolioSetZoom, 0.45), "Cannot frame two notes");
    const auto left = MAKELPARAM(area.right / 4, area.bottom * 3 / 8);
    const auto right = MAKELPARAM(area.right * 3 / 4, area.bottom * 5 / 8);
    move_note(left);
    Check(panel.canvas_.Invoke(FolioNote) && tools.connect_.IsEnabled(),
          "Lines did not offer Connect objects for the second note");
    move_note(right);
    click(left);
    chord(true, false, false, [&] { click(right); });
    Check(state().GetNamedNumber(L"multiple", 0) == 2,
          "Ctrl-click did not extend selection");
    press('G', true);
    Check(state().GetNamedBoolean(L"grouped", false), "Group did not commit");
    root.UpdateLayout();
    PumpUntil([&] { return panel.inspector_.group_button_.IsLoaded(); },
              "Group controls not available");
    Check(panel.inspector_.count_.Text() == L"2 selected" &&
              Automation::AutomationProperties::GetAcceleratorKey(
                  panel.inspector_.group_button_) == L"Ctrl+Shift+G",
          "Missing selection count or ungroup hint");
    chord(true, false, false, [&] {
      Check(SendMessageW(canvas, kFolioClaimsShortcut, 'G', 0),
            "Group repeat escaped to the browser");
      SendMessageW(canvas, WM_KEYDOWN, 'G', 1L << 30);
    });
    const auto copy_target = MAKELPARAM(area.right / 4, area.bottom / 2);
    chord(false, false, true,
          [&] { SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, left); });
    SendMessageW(canvas, WM_MOUSEMOVE, MK_LBUTTON, copy_target);
    SendMessageW(canvas, WM_LBUTTONUP, 0, copy_target);
    Check(state().GetNamedNumber(L"count") == 4 &&
              state().GetNamedBoolean(L"grouped", false),
          "Alt-drag did not copy the group after modifier release");
    press('Z', true);
    Check(state().GetNamedNumber(L"count") == 2,
          "One undo did not remove just the copy");
    click(left);
    press('G', true, true);
    Check(!state().GetNamedBoolean(L"grouped", false),
          "Ungroup did not commit");
    invoke(panel.inspector_.group_button_);
    PumpUntil([&] { return state().GetNamedBoolean(L"grouped", false); },
              "Group button did not commit");
    invoke(panel.inspector_.group_button_);
    PumpUntil([&] { return !state().GetNamedBoolean(L"grouped", false); },
              "Ungroup button did not commit");
    click(MAKELPARAM(3, 3));
    SendMessageW(canvas, WM_KEYDOWN, 'C', 0);
    Check(state().GetNamedBoolean(L"connecting") &&
              lines.prompt_.Text() == L"Select the first object",
          "Missing first endpoint prompt");
    click(left);
    Check(lines.prompt_.Text() == L"Select the second object",
          "Endpoint did not advance the prompt");
    library.Escape();
    Check(panel.editing() && !state().GetNamedBoolean(L"connecting"),
          "Cancel left the connector armed or closed the document");
    click(left);
    const auto source = state().GetNamedNumber(L"selection");
    tools.Choose(tools.kLines, tools.kConnect);
    PumpUntil([&] { return lines.curve_.IsLoaded(); }, "No connector prompt");
    Check(state().GetNamedBoolean(L"connecting"), "Lines did not arm");
    click(MAKELPARAM(3, 3));
    Check(state().GetNamedNumber(L"selection") == source,
          "Miss lost the source note");
    invoke(lines.curve_);
    PumpUntil([&] { return panel.canvas_.smoothConnections(); },
              "Cannot change route");
    SendMessageW(canvas, WM_MOUSEMOVE, 0, right);
    Check(UpdateWindow(canvas), "Connector hover did not paint");
    click(right);
    PumpUntil(
        [&] {
          return lines.label_.IsLoaded() &&
                 lines.label_.Visibility() == Visibility::Visible;
        },
        "No selected connection controls");
    const auto link = [&] { return state().GetNamedObject(L"link"); };
    Check(!state().GetNamedBoolean(L"connecting") &&
              link().GetNamedObject(L"style").GetNamedBoolean(L"smooth"),
          "The second endpoint did not create a curve");
    invoke(lines.elbow_);
    PumpUntil(
        [&] {
          return !link().GetNamedObject(L"style").GetNamedBoolean(L"smooth");
        },
        "Could not switch an existing connector to right angles");
    invoke(lines.curve_);
    PumpUntil(
        [&] {
          return link().GetNamedObject(L"style").GetNamedBoolean(L"smooth");
        },
        "Could not restore the connector curve");
    Check(panel.canvas_.Invoke(FolioBend, 1) &&
              link().GetNamedArray(L"bends").Size() == 1 &&
              panel.canvas_.Invoke(FolioBend, 0) &&
              link().GetNamedArray(L"bends").Size() == 0,
          "Manual bend changes did not reach the drawing");
    const auto selected =
        static_cast<uint32_t>(state().GetNamedNumber(L"selection"));
    invoke(lines.color_);
    PumpUntil(
        [&] { return lines.open_ && lines.done_ && lines.done_.IsLoaded(); },
        "Connection color panel did not open");
    control(L"FolioColorHex").as<TextBox>().Text(L"123456");
    control(L"FolioColorOpacity").as<TextBox>().Text(L"79");
    invoke(lines.done_);
    PumpUntil([&] { return !lines.open_ && GetFocus() == canvas; },
              "Connector color did not commit");
    Check(
        link().GetNamedObject(L"style").GetNamedNumber(L"color") == 0x123456 &&
            link().GetNamedObject(L"style").GetNamedNumber(L"opacity") == 79,
        "New connector ink was lost");
    if (panel.api_.colors) {
      const auto recent = panel.canvas_.RecentColors();
      Check(!recent.empty() && recent.front() == 0x123456,
            "Connector and text colors did not share the palette");
    }
    auto line_style = link().GetNamedObject(L"style");
    using Windows::Data::Json::JsonValue;
    line_style.SetNamedValue(L"end", JsonValue::CreateStringValue(L"arrow"));
    line_style.SetNamedValue(L"start", JsonValue::CreateStringValue(L"dot"));
    line_style.SetNamedValue(L"label", JsonValue::CreateStringValue(L"Next"));
    line_style.SetNamedValue(L"width", JsonValue::CreateNumberValue(5));
    const auto encoded = to_string(line_style.Stringify());
    line_style.SetNamedValue(L"label", JsonValue::CreateStringValue(
                                           hstring(std::wstring(161, L'x'))));
    Check(!panel.canvas_.ConnectionStyle(
              selected, to_string(line_style.Stringify()), true),
          "Canvas accepted an oversized label");
    Check(panel.canvas_.ConnectionStyle(selected, encoded, true) &&
              panel.canvas_.ConnectionStyle(selected, "", true) &&
              link().GetNamedObject(L"style").GetNamedString(L"label").empty(),
          "Preview leaked a label into the document");
    Check(
        panel.canvas_.ConnectionStyle(selected, encoded, false) &&
            link().GetNamedObject(L"style").GetNamedString(L"label") == L"Next",
        "Connection style was not applied");
    invoke(lines.label_);
    PumpUntil([&] { return lines.open_ && lines.done_.IsLoaded(); },
              "Label panel did not open");
    lines.label_field_.Text(L"Discard");
    library.Escape();
    Check(
        panel.editing() && !lines.open_ &&
            link().GetNamedObject(L"style").GetNamedString(L"label") == L"Next",
        "Escape saved the draft or left the editor");
    PumpUntil([&] { return GetFocus() == canvas; },
              "Cancel did not restore canvas focus");
    invoke(lines.label_);
    PumpUntil([&] { return lines.open_ && lines.done_.IsLoaded(); },
              "Label panel did not reopen");
    lines.label_field_.Text(hstring(std::wstring(161, L'x')));
    PumpUntil([&] { return !lines.done_.IsEnabled(); },
              "Long label unexpectedly valid");
    invoke(lines.remove_);
    PumpUntil([&] { return !lines.open_ && GetFocus() == canvas; },
              "Could not remove an invalid label");
    Check(link().GetNamedObject(L"style").GetNamedString(L"label").empty(),
          "Invalid draft blocked removal");
    invoke(lines.label_);
    PumpUntil([&] { return lines.open_ && lines.done_.IsLoaded(); },
              "Could not relabel after removal");
    lines.label_field_.Text(L"Next step");
    invoke(lines.follow_);
    invoke(lines.done_);
    PumpUntil([&] { return !lines.open_ && GetFocus() == canvas; },
              "Label was not committed");
    const auto saved_line = [&] {
      auto style = link().GetNamedObject(L"style");
      return style.GetNamedString(L"label") == L"Next step" &&
             style.GetNamedBoolean(L"follow") &&
             style.GetNamedString(L"start") == L"dot" &&
             style.GetNamedString(L"end") == L"arrow";
    };
    Check(saved_line(), "Label panel did not save the style");
    // Moving an attached note changes the route's midpoint. The connector
    // must still be selectable there, including after a history change.
    const auto raised = MAKELPARAM(area.right * 3 / 4, area.bottom * 3 / 8);
    SendMessageW(canvas, WM_LBUTTONDOWN, MK_LBUTTON, right);
    SendMessageW(canvas, WM_MOUSEMOVE, MK_LBUTTON, raised);
    SendMessageW(canvas, WM_LBUTTONUP, 0, raised);
    click(MAKELPARAM(area.right / 2, area.bottom * 3 / 8));
    Check(saved_line() && panel.canvas_.Invoke(FolioUndo),
          "Connection did not follow a moving note");
    click(center);
    Check(saved_line(), "Undo did not move the connection back");
    const std::string id = panel.id_;
    Check(!id.empty(), "No Folio ID");
    const auto flush = panel.api_.flush;
    panel.api_.flush = [](AvenCoreFolio) -> int32_t { return 0; };
    library.Dismiss();
    Check(!library.FlushFolios() && panel.editing() && panel.unsaved_ &&
              panel.retry_.Visibility() == Visibility::Visible,
          "Failed save did not offer a retry");
    panel.api_.flush = flush;
    Check(library.FlushFolios() && !panel.unsaved_, "Save retry failed");
    library.ActivateFolios(false);
    Check(!panel.visible_ && !panel.canvas_.window(),
          "Deactivation exposed a Folio");
    library.ActivateFolios(true);
    PumpUntil([&] { return panel.placed_; }, "Could not resume canvas");
    panel.tools_.Focus();
    library.Escape();
    Check(!panel.editing() && panel.entries_.size() == 1 &&
              panel.entries_.front().name == L"Field notes",
          "Returning to Folios lost the new entry");
    invoke(panel.entries_.front().button);
    PumpUntil([&] { return panel.placed_; }, "Could not reopen document");
    Check(panel.id_ == id && panel.title_.Text() == L"Field notes" &&
              panel.canvas_.Invoke(FolioFit),
          "Reopen changed the title or disabled the canvas");
    if (panel.api_.colors) {
      const auto recent = panel.canvas_.RecentColors();
      Check(!recent.empty() && recent.front() == 0x123456,
            "Reopening the document lost recent colors");
    }
    const auto reopened = panel.canvas_.window();
    Check(GetClientRect(reopened, &area), "No reopened canvas");
    const auto midpoint = MAKELPARAM(area.right / 2, area.bottom / 2);
    SendMessageW(reopened, WM_LBUTTONDOWN, MK_LBUTTON, midpoint);
    SendMessageW(reopened, WM_LBUTTONUP, 0, midpoint);
    Check(saved_line(), "Reopening lost the connection style");
    Check(
        panel.canvas_.Invoke(FolioDelete) && panel.canvas_.Invoke(FolioUndo) &&
            panel.canvas_.Invoke(FolioRedo) && panel.canvas_.Invoke(FolioUndo),
        "Connection deletion history did not round trip");
    SendMessageW(reopened, WM_LBUTTONDOWN, MK_LBUTTON, midpoint);
    SendMessageW(reopened, WM_LBUTTONUP, 0, midpoint);
    Check(saved_line(), "Undo did not restore the connection");
    // A queued Library action must not end a pen or touch gesture.
    POINT contact{area.right / 2, area.bottom / 2};
    Check(ClientToScreen(reopened, &contact), "Missing pointer coordinates");
    SendMessageW(reopened, WM_POINTERDOWN, 7, MAKELPARAM(contact.x, contact.y));
    Check(panel.canvas_.manipulating() && GetCapture() != reopened,
          "Implicit pointer capture did not start");
    panel.Manage({FolioPanel::Action::Duplicate, id,
                  panel.entries_.front().generation, panel.list_generation_});
    Check(panel.id_ == id && panel.entries_.size() == 1 &&
              panel.canvas_.manipulating() &&
              (panel.compact_ || !panel.notice_.Text().empty()),
          "A row action interrupted the gesture");
    SendMessageW(reopened, WM_POINTERCAPTURECHANGED, 7, 0);
    Check(!panel.canvas_.manipulating(), "The pointer gesture did not end");
    // Use the row's actual flyout and confirmation, including keyboard-style
    // activation through the WinUI peer. Never touch the installed Library.
    const auto choose = [&](const FolioPanel::Entry& entry, uint32_t index) {
      const auto menu = entry.menu;
      const auto more = entry.more;
      Check(more && menu, "The Folio row has no actions");
      PumpUntil([&] { return more.IsLoaded() && more.ActualWidth() > 0; },
                "The row menu did not load");
      Check(more.Focus(FocusState::Keyboard), "Cannot focus the row menu");
      invoke(more);
      PumpUntil([&] { return menu.IsOpen(); }, "Could not open the row menu");
      const auto item = menu.Items().GetAt(index).as<MenuFlyoutItem>();
      PumpUntil([&] { return item.IsLoaded(); }, "Row action was not loaded");
      MenuFlyoutItemAutomationPeer(item)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
    };
    const auto show_list = [&] {
      if (panel.compact_ && panel.editing())
        panel.Back();
      PumpUntil(
          [&] {
            return panel.list_.ActualWidth() > 0 &&
                   panel.list_.Visibility() == Visibility::Visible &&
                   !panel.entries_.empty() && panel.entries_.front().more &&
                   panel.entries_.front().more.IsLoaded();
          },
          "Library list did not return");
    };
    const auto ask_removal = [&](const FolioPanel::Entry& entry) {
      choose(entry, 1);
      PumpUntil(
          [&] {
            return panel.confirmation_ && panel.confirmation_.IsOpen() &&
                   panel.confirm_ && panel.confirm_.IsLoaded();
          },
          "Missing removal confirmation");
    };
    show_list();
    panel.search_.Text(L"Field");
    choose(panel.entries_.front(), 0);
    PumpUntil(
        [&] {
          return panel.placed_ && panel.id_ != id && panel.entries_.size() == 2;
        },
        "Duplicate did not open a new document");
    const auto verify_zoom = [&] {
      const auto scale =
          panel.Take(panel.api_.info(panel.pane_)).GetNamedNumber(L"zoom");
      Check(tools.percent_.Text() ==
                to_hstring(static_cast<int>(std::lround(scale * 100))) + L"%",
            "The zoom label does not match the fitted document");
    };
    verify_zoom();
    const auto copy = panel.id_;
    Check(!copy.empty() && panel.title_.Text() == L"Field notes (Copy)" &&
              panel.search_.Text().empty() &&
              state().GetNamedNumber(L"count") == 2,
          "Duplicate changed the drawing or kept the filter");
    show_list();
    Check(panel.entries_.front().id == copy,
          "Copy is missing from the Library");
    ask_removal(panel.entries_.front());
    library.Escape();
    PumpUntil(
        [&] { return !panel.confirmation_ || !panel.confirmation_.IsOpen(); },
        "Escape did not dismiss removal");
    Check(panel.entries_.size() == 2 && panel.trash_.empty(),
          "Cancel moved the document");
    ask_removal(panel.entries_.front());
    invoke(panel.confirm_);
    PumpUntil([&] { return panel.trash_.size() == 1 && !panel.editing(); },
              "Trash did not close the copied document");
    Check(panel.entries_.size() == 1 && panel.entries_.front().id == id &&
              panel.trash_.front().id == copy,
          "Trash moved the wrong document");
    if (!panel.trash_expanded_)
      invoke(panel.trash_toggle_);
    PumpUntil(
        [&] {
          return panel.trash_.front().button.IsLoaded() &&
                 panel.trash_expanded_;
        },
        "Trash was not expanded");
    panel.search_.Text(L"(Copy)");
    PumpUntil(
        [&] {
          return panel.entries_.front().host.Visibility() ==
                 Visibility::Collapsed;
        },
        "Searching Trash kept an unrelated active row");
    ask_removal(panel.trash_.front());
    invoke(panel.cancel_);
    PumpUntil(
        [&] { return !panel.confirmation_ || !panel.confirmation_.IsOpen(); },
        "Delete did not cancel");
    Check(panel.trash_.size() == 1, "Canceled deletion removed the document");
    invoke(panel.trash_.front().button);
    PumpUntil(
        [&] {
          return panel.placed_ && panel.id_ == copy && panel.trash_.empty();
        },
        "Restore did not reopen the same document");
    Check(panel.search_.Text().empty() && state().GetNamedNumber(L"count") == 2,
          "Restore kept a search filter or lost drawing objects");
    host.RequestedTheme(ElementTheme::Dark);
    host.Background(Brush({255, 31, 35, 43}));
    style.Apply({255, 235, 235, 235}, false);
    PumpUntil([&] { return panel.root().ActualTheme() == ElementTheme::Dark; });
    root.UpdateLayout();
    verify_zoom();
    verify_tools();
    show_list();
    Check(panel.entries_.front().id == copy, "Missing restored document");
    ask_removal(panel.entries_.front());
    invoke(panel.confirm_);
    PumpUntil([&] { return panel.trash_.size() == 1 && panel.trash_expanded_; },
              "Trash did not expand on removal");
    ask_removal(panel.trash_.front());
    invoke(panel.confirm_);
    PumpUntil([&] { return panel.trash_.empty(); }, "Permanent removal failed");
    Check(panel.entries_.size() == 1 && panel.entries_.front().id == id,
          "Permanent removal changed the original");
    show_list();
    invoke(panel.entries_.front().button);
    PumpUntil([&] { return panel.placed_ && panel.id_ == id; },
              "Original did not reopen");
    Check(
        panel.api_.images() &&
            tools.buttons_[tools.kImage].Visibility() == Visibility::Visible &&
            Automation::AutomationProperties::GetAcceleratorKey(
                tools.buttons_[tools.kImage]) == L"I",
        "Image action is unavailable");
    // Synthetic 240 x 144 indexed PNG with four horizontal bands. The last
    // band is half-transparent to exercise premultiplied texture upload.
    static constexpr uint8_t bands[] = {
        0x89, 0x50, 0x4e, 0x47, 0xd,  0xa,  0x1a, 0xa,  0x0,  0x0,  0x0,  0xd,
        0x49, 0x48, 0x44, 0x52, 0x0,  0x0,  0x0,  0xf0, 0x0,  0x0,  0x0,  0x90,
        0x2,  0x3,  0x0,  0x0,  0x0,  0x4b, 0xcf, 0xe,  0x5b, 0x0,  0x0,  0x0,
        0xc,  0x50, 0x4c, 0x54, 0x45, 0x12, 0x5c, 0x83, 0xff, 0x8b, 0x4d, 0xff,
        0xc5, 0x73, 0x5b, 0x34, 0x5d, 0xba, 0x3c, 0xe4, 0x90, 0x0,  0x0,  0x0,
        0x1,  0x74, 0x52, 0x4e, 0x53, 0x80, 0xad, 0x5e, 0x5b, 0x46, 0x0,  0x0,
        0x0,  0x35, 0x49, 0x44, 0x41, 0x54, 0x78, 0xda, 0xed, 0xcb, 0xc1, 0x9,
        0x0,  0x20, 0xc,  0x4,  0xb0, 0x2e, 0xe9, 0x92, 0x2e, 0x59, 0x87, 0x38,
        0x50, 0x2c, 0xc9, 0x3f, 0xb5, 0x2,  0x25, 0xcb, 0xf2, 0x9c, 0xbc, 0x3,
        0xb2, 0x2c, 0xcb, 0xb2, 0x2c, 0xcb, 0xf2, 0xa3, 0xdc, 0x1,  0xf9, 0x9f,
        0xc,  0x0,  0x0,  0x0,  0x0,  0xd7, 0x1d, 0xbf, 0xac, 0x92, 0xec, 0xf4,
        0x3d, 0x48, 0x5b, 0x0,  0x0,  0x0,  0x0,  0x49, 0x45, 0x4e, 0x44, 0xae,
        0x42, 0x60, 0x82};
    FolioImages::Pixels pixels;
    Check(FolioImages::Decode(bands, sizeof(bands), pixels, 120) &&
              pixels.source_width == 240 && pixels.source_height == 144 &&
              pixels.width == 120 && pixels.height == 72 &&
              pixels.rgba[0] == 255 && pixels.rgba.back() == 128 &&
              pixels.rgba[pixels.rgba.size() - 2] <= 66,
          "Unexpected WIC image size, color or opacity");
    Check(!FolioImages::Decode(bands, sizeof(bands) - 1, pixels) &&
              !FolioImages::Decode(bands, 32 * 1024 * 1024 + 1, pixels) &&
              FolioImages::Read(L"\\\\server\\image.png").empty(),
          "Accepted invalid image input");
    const auto image_path = dir / L"bands.png";
    {
      std::ofstream file(image_path, std::ios::binary);
      file.write(reinterpret_cast<const char*>(bands), sizeof(bands));
      Check(file.good(), "Could not write local image");
    }
    const auto drop = [&](const fs::path& path) {
      const auto target = panel.canvas_.window();
      RECT box{};
      Check(GetClientRect(target, &box), "No drawing to drop on");
      const auto bytes = path.native().size() * sizeof(wchar_t);
      auto block =
          GlobalAlloc(GHND, sizeof(DROPFILES) + bytes + 2 * sizeof(wchar_t));
      auto* files = static_cast<DROPFILES*>(GlobalLock(block));
      Check(files != nullptr, "No drop buffer");
      files->pFiles = sizeof(DROPFILES);
      files->pt = {box.right * 3 / 4, box.bottom / 3};
      files->fWide = TRUE;
      std::memcpy(files + 1, path.c_str(), bytes);
      GlobalUnlock(block);
      SendMessageW(target, WM_DROPFILES, reinterpret_cast<WPARAM>(block), 0);
      Check(panel.image_ != nullptr, "Canvas ignored file drop");
    };
    const auto before_image = state().GetNamedNumber(L"count");
    drop(dir / L"missing.png");
    PumpUntil([&] { return !panel.image_; }, "Missing image did not resolve");
    Check(panel.image_notice_.Visibility() == Visibility::Visible &&
              state().GetNamedNumber(L"count") == before_image,
          "Missing image changed the drawing");
    root.UpdateLayout();
    panel.canvas_.Focus();
    const auto image_session = panel.canvas_.session_;
    const auto image_target = image_session->window;
    const auto drop_bytes = [&] {
      FolioDrop::Payload payload;
      payload.image.assign(bands, bands + sizeof(bands));
      Check(image_session->Receive(std::move(payload), {80, 80}) &&
                panel.image_ && !image_session->CanDrop(),
            "Image bytes did not reserve the drop");
    };
    panel.canvas_.Tool(FolioSelect);
    drop_bytes();
    Check(panel.canvas_.Escape() && !panel.image_ && panel.editing(),
          "Escape in Select did not cancel pending image placement");
    drop_bytes();
    Check(panel.canvas_.Invoke(FolioNote) && !panel.image_ &&
              panel.canvas_.Invoke(FolioUndo) &&
              state().GetNamedNumber(L"count") == before_image,
          "An intervening edit retained a pending image");

    // Deliver a decoded image at a deterministic point in each gesture.
    // Pumping the queue can end synthetic contacts before the worker runs.
    auto prepare = [&] {
      const auto request = panel.BeginImage();
      Check(
          request && FolioImages::Decode(bands, sizeof(bands), request->pixels),
          "Failed to prepare the decoded drop");
      request->bytes.assign(bands, bands + sizeof(bands));
      request->at = FolioCanvas::WorldPoint{80, 80};
      return request;
    };
    POINT first{80, 80}, second{160, 80};
    Check(ClientToScreen(image_target, &first) &&
              ClientToScreen(image_target, &second),
          "Missing image drop screen coordinates");
    const auto pinch_start = MAKELPARAM(first.x, first.y);
    const auto pinched = prepare();
    SendMessageW(image_target, WM_POINTERDOWN, 11, pinch_start);
    SendMessageW(image_target, WM_POINTERDOWN, 12,
                 MAKELPARAM(second.x, second.y));
    SendMessageW(image_target, WM_POINTERUPDATE, 12,
                 MAKELPARAM(second.x + 20, second.y));
    panel.FinishImage(pinched, 240, 144);
    Check(!!image_session->deferred, "Pinch lost the image completion");
    Check(panel.image_ && state().GetNamedNumber(L"count") == before_image,
          "The image was inserted during a pinch");
    SendMessageW(image_target, WM_POINTERUP, 11, pinch_start);
    PumpUntil([&] { return !panel.image_; }, "Pinch did not resume the drop");
    Check(state().GetNamedNumber(L"count") == before_image + 1 &&
              panel.canvas_.Invoke(FolioUndo),
          "Pinch lost the image or its undo step");

    const auto panned = prepare();
    SendMessageW(image_target, WM_MBUTTONDOWN, MK_MBUTTON, MAKELPARAM(80, 80));
    SendMessageW(image_target, WM_MOUSEMOVE, MK_MBUTTON, MAKELPARAM(96, 80));
    panel.FinishImage(panned, 240, 144);
    Check(!!image_session->deferred, "Pan lost the image completion");
    Check(panel.image_ && state().GetNamedNumber(L"count") == before_image,
          "The image was inserted while panning");
    SendMessageW(image_target, WM_MBUTTONUP, 0, MAKELPARAM(96, 80));
    PumpUntil([&] { return !panel.image_; }, "Pan did not resume the drop");
    Check(state().GetNamedNumber(L"count") == before_image + 1 &&
              panel.canvas_.Invoke(FolioUndo),
          "Pan lost the image or its undo step");

    drop(image_path);
    const auto dropped = panel.image_->at.value();
    SendMessageW(image_target, WM_MOUSEWHEEL, MAKEWPARAM(0, WHEEL_DELTA),
                 pinch_start);
    Check(panel.image_ && panel.image_->at == dropped,
          "Wheel zoom discarded the file drop");
    SendMessageW(panel.canvas_.window(), WM_KEYDOWN, VK_RIGHT, 0);
    SendMessageW(panel.canvas_.window(), WM_KEYUP, VK_RIGHT, 0);
    PumpUntil([&] { return !panel.image_; }, "Image drop did not resolve");
    Check(panel.image_notice_.Visibility() == Visibility::Collapsed &&
              state().GetNamedNumber(L"count") == before_image + 1 &&
              panel.Flush(),
          "Image did not save");
    const auto origin = state().GetNamedArray(L"mediaOrigin");
    double point[] = {origin.GetNumberAt(0), origin.GetNumberAt(1)};
    Check(panel.api_.drop_point(panel.pane_, point) &&
              std::abs(point[0] + 120 - dropped[0]) < 0.01 &&
              std::abs(point[1] + 72 - dropped[1]) < 0.01,
          "Panning while reading moved the drop");
    root.UpdateLayout();
    verify_tools();
    Check(fs::remove(image_path), "Image kept the source open");
    if (GetProcAddress(module, "aven_core_folio_image_step"))
      Check(panel.api_.image_editor(), "Raster image editor was not resolved");
    const auto image_id = panel.inspector_.image_id();
    const auto image_record = [&] {
      return state().GetNamedObject(L"media").GetNamedObject(
          to_hstring(image_id));
    };
    // Dictionary order can vary between status responses.
    const auto same_image =
        [&](const Windows::Data::Json::JsonObject& expected) {
          const auto actual = image_record();
          if (actual.Size() != expected.Size())
            return false;
          for (const auto& entry : expected) {
            if (!actual.HasKey(entry.Key()) ||
                actual.GetNamedValue(entry.Key()).Stringify() !=
                    entry.Value().Stringify())
              return false;
          }
          return true;
        };
    Windows::Data::Json::JsonObject edited_record{nullptr};
    if (panel.api_.image_editor()) {
      auto& editor = panel.image_editor_;
      PumpUntil(
          [&] { return image_id && panel.inspector_.edit_image_.IsLoaded(); },
          "Image has no edit action");
      const auto original_image = image_record();
      const auto opened = [&] {
        PumpUntil(
            [&] {
              return panel.draft_ && editor.step_ &&
                     editor.stage_.ActualWidth() > 0;
            },
            "Image editor did not open");
        Check(!IsWindowVisible(panel.canvas_.window()) &&
                  panel.body_.Visibility() == Visibility::Collapsed &&
                  editor.frame_.width == 240 && editor.frame_.height == 144 &&
                  editor.frame_.turns == 0 && !editor.frame_.flipped,
              "Image editor did not isolate the original");
      };
      const auto returned = [&] {
        PumpUntil(
            [&] {
              return panel.placed_ && !panel.draft_ &&
                     GetFocus() == panel.canvas_.window();
            },
            "Image editor did not return focus to the canvas");
        verify_tools();
      };
      invoke(panel.inspector_.edit_image_);
      opened();
      editor.Action(1);
      editor.Action(6);
      Check(editor.frame_.turns == 3 && editor.frame_.height == 240,
            "Preset or rotation did not reach the draft");
      Check(same_image(original_image) && panel.Escape(),
            "Preview wrote to the document or ignored Escape");
      returned();
      Check(same_image(original_image), "Canceled image edit persisted");
      // Cancel before the decoder completion can publish. A late result
      // must never replace the draft opened next with the keyboard.
      const auto location = state().GetNamedArray(L"mediaOrigin");
      const double dpi = GetDpiForWindow(panel.canvas_.window()) / 96.;
      const auto hit = MAKELPARAM(
          lround((location.GetNumberAt(0) + 120 * location.GetNumberAt(2)) *
                 dpi),
          lround((location.GetNumberAt(1) + 72 * location.GetNumberAt(2)) *
                 dpi));
      SendMessageW(panel.canvas_.window(), WM_LBUTTONDBLCLK, MK_LBUTTON, hit);
      SendMessageW(panel.canvas_.window(), WM_LBUTTONUP, 0, hit);
      Check(panel.draft_ && panel.Escape(),
            "Double-click did not open an image draft");
      returned();
      SendMessageW(panel.canvas_.window(), WM_KEYDOWN, VK_RETURN, 0);
      opened();
      editor.Action(3);
      editor.Action(7);
      editor.Action(8);
      editor.Action(9);
      Check(editor.frame_.turns == 0 && !editor.frame_.flipped &&
                editor.frame_.crop.width == 1 && editor.frame_.height == 144 &&
                editor.locked_,
            "Reset did not recover the original");
      editor.Action(1);
      Check(editor.Drag(editor.frame_, 4, 0.1, 0) &&
                std::abs(editor.frame_.crop.x - 0.3) < 0.0001 &&
                editor.Drag(editor.frame_, 8, -0.1, -0.2),
            "Free crop did not move and resize");
      editor.Action(7);
      editor.Action(8);
      editor.fields_[0].Text(L"8193");
      PumpUntil([&] { return !editor.done_.IsEnabled(); },
                "Invalid image width enabled Done");
      editor.Action(8);
      Check(!editor.done_.IsEnabled() && editor.fields_[0].Text() == L"8193" &&
                !editor.preset_[0].IsEnabled() &&
                !editor.Drag(editor.frame_, 8, -0.1, 0) &&
                editor.frame_.flipped,
            "Another action accepted invalid image dimensions");
      editor.fields_[0].Text(L"168");
      PumpUntil(
          [&] {
            return editor.done_.IsEnabled() && editor.frame_.width == 168;
          },
          "Valid image width did not enable Done");
      Check(editor.frame_.height == 175 && editor.frame_.turns == 1 &&
                editor.frame_.flipped,
            "Locked size did not follow the oriented crop");
      editor.Action(10);
      editor.fields_[1].Text(L"210");
      PumpUntil([&] { return editor.frame_.height == 210; },
                "Image height did not change");
      Check(editor.frame_.width == 168 && same_image(original_image),
            "Unlocked size changed both axes or escaped the draft");
      invoke(editor.done_);
      returned();
      const auto changed_image = image_record();
      edited_record = changed_image;
      Check(changed_image.GetNamedBoolean(L"flipped") &&
                changed_image.GetNamedNumber(L"turns") == 1 &&
                changed_image.GetNamedNumber(L"height") == 210 &&
                changed_image.GetNamedNumber(L"width") == 168 &&
                std::abs(changed_image.GetNamedArray(L"crop").GetNumberAt(2) -
                         0.8) < 0.0001 &&
                panel.Flush(),
            "Done did not commit all image changes");
      Check(panel.canvas_.Invoke(FolioUndo) && same_image(original_image),
            "Undo did not restore the original image in one step");
    } else {
      Check(!image_id, "Image editor shown without draft support");
    }
    Check(panel.canvas_.Invoke(FolioUndo) &&
              state().GetNamedNumber(L"count") == before_image,
          "Image drop did not undo as a single edit");
    Check(panel.canvas_.Invoke(FolioRedo) &&
              state().GetNamedNumber(L"count") == before_image + 1 &&
              panel.Flush(),
          "Image did not redo");
    if (edited_record)
      Check(panel.canvas_.Invoke(FolioRedo) && same_image(edited_record) &&
                panel.Flush(),
            "Image edit did not redo");
    panel.Back();
    show_list();
    // A restored rectangle alone does not prove the original was recovered.
    static unsigned uploads = 0;
    static auto register_decoder = panel.api_.set_image_decoder;
    uploads = 0;
    panel.api_.set_image_decoder = [](AvenCoreFolio pane,
                                      AvenCoreFolioImageDecoder decoder) {
      if (!decoder)
        return register_decoder(pane, nullptr);
      return register_decoder(
          pane, [](const uint8_t* data, size_t length, uint32_t limit,
                   void* context, AvenCoreFolioImageSink sink) {
            if (!FolioImages::Decoder(data, length, limit, context, sink))
              return false;
            ++uploads;
            return true;
          });
    };
    invoke(panel.entries_.front().button);
    PumpUntil([&] { return panel.placed_ && panel.id_ == id; },
              "Image document did not reopen");
    Check(state().GetNamedNumber(L"count") == before_image + 1,
          "Reopened image missing");
    if (edited_record)
      Check(same_image(edited_record), "Reopened image lost edits");
    Check(uploads == 1 && panel.canvas_.Paint() && uploads == 1,
          "Repaint did not reuse the restored texture");
    verify_tools();
    drop(dir / L"late.png");
    library.SelectSection(LibrarySection::kArchive, L"");
    Check(!panel.editing() && !panel.visible_ && !panel.image_,
          "Switch retained a canvas or pending drop");
    if (library.folio_api_.tab) {
      const auto apply = reinterpret_cast<decltype(&aven_core_workspace_apply)>(
          GetProcAddress(module, "aven_core_workspace_apply"));
      const auto visit = reinterpret_cast<decltype(&aven_core_workspace_visit)>(
          GetProcAddress(module, "aven_core_workspace_visit"));
      Check(apply && visit && library.BindFolioTabs([](void* p, bool promoted) {
        static_cast<Owner*>(p)->promoted |= promoted;
      }),
            "Failed to bind native tabs");
      if (library.folio_api_.links()) {
        Check(library.tabs.BindLinks(
                  {[](void* p, IDataObject*, const char*, uint64_t id) {
                     static_cast<Owner*>(p)->capture = id;
                     return true;
                   },
                   [](void* p, const char* url) {
                     static_cast<Owner*>(p)->opened = url;
                     return true;
                   }}),
              "Could not bind native link actions");
      }
      host.Children().InsertAt(0, library.tabs.root());
      library.tabs.Connect(panel);
      auto* reference =
          apply(workspace.get(), AVEN_WORKSPACE_ADD_TAB, "",
                "https://example.invalid/", "Reference", &status, nullptr);
      Check(reference && !status, "Could not prepare the other pane");
      library.folio_api_.dispose(reference);
      library.SelectSection(LibrarySection::kFolios, L"");
      show_list();
      choose(panel.entries_.front(), 1);
      PumpUntil([&] { return session.promoted; }, "The split action failed");
      library.Close();
      struct Native {
        std::string tab, document;
      } native;
      visit(workspace.get(), &native,
            [](void* p, int32_t kind, const char* tab, const char*, const char*,
               const char*, const char* url, const char* doc, uint32_t flags) {
              if (kind == AVEN_WORKSPACE_TAB &&
                  (flags & AVEN_WORKSPACE_SELECTED) &&
                  (flags & AVEN_WORKSPACE_FOLIO) && !*url)
                *static_cast<Native*>(p) = {tab, doc};
            });
      Check(native.document == id, "Split lost the document");
      RECT bounds{};
      Check(GetClientRect(hwnd, &bounds), "No tab viewport");
      bounds.left = bounds.right / 2;
      FolioTabDisplay slot{native.tab.c_str(), native.document.c_str(), bounds,
                           true, true};
      Check(library.UpdateFolioTabs(&slot, 1), "Native split failed to mount");
      auto& embedded = *library.tabs.panes_.front().panel;
      PumpUntil([&] { return embedded.placed_; }, "No native split canvas");
      Check(embedded.list_.Visibility() == Visibility::Collapsed &&
                embedded.back_.Visibility() == Visibility::Collapsed &&
                embedded.tab_actions_.Visibility() == Visibility::Visible &&
                embedded.id_ == id,
            "Split included Library controls");
      if (library.folio_api_.links()) {
        auto current = embedded.canvas_.session_;
        RECT rect{};
        Check(GetClientRect(current->window, &rect), "Missing split boundary");
        const POINT middle{rect.right / 2, rect.bottom / 2};
        winrt::com_ptr<IDataObject> source;
        Check(SUCCEEDED(SHCreateDataObject(nullptr, 0, nullptr, nullptr,
                                           IID_PPV_ARGS(source.put()))),
              "No synthetic source");
        const auto link = [&](const wchar_t* url) {
          FolioDrop::Payload payload;
          payload.url = url;
          payload.source = source.get();
          return current->Receive(std::move(payload), middle);
        };
        Check(!link(L"https://user@example.org/") && !session.capture,
              "Credential URL reached the source");
        Check(link(L"https://example.org/notes") && session.capture &&
                  current->pending == session.capture,
              "No pending preview");
        chord(true, false, false, [&] {
          Check(current->ZoomKey(VK_ADD) && current->ZoomKey('0') &&
                    current->pending == session.capture,
                "Keyboard zoom canceled a pending preview");
        });
        current->drag = FolioCanvas::Session::Drag::kHand;
        library.tabs.FinishLink(session.capture, bands, sizeof(bands));
        Check(current->pending && current->deferred,
              "Panning lost a pending drop");
        current->Release();
        PumpUntil([&] { return !current->pending; },
                  "Pan did not release a drop");
        Check(!current->pending && embedded.canvas_.Paint() &&
                  current->OpenLink() &&
                  session.opened == "https://example.org/notes",
              "Lost destination on split capture");
        Check(embedded.canvas_.Invoke(FolioUndo) && !current->OpenLink(),
              "Could not undo dropped card");
        session.capture = 0;
        Check(link(L"https://youtu.be/abcdefghijk") && !session.capture &&
                  current->OpenLink() &&
                  session.opened ==
                      "https://www.youtube.com/watch?v=abcdefghijk" &&
                  embedded.canvas_.Invoke(FolioUndo),
              "Provider triggered a capture");
        Check(link(L"https://example.org/obsolete") && session.capture &&
                  embedded.canvas_.Invoke(FolioNote) &&
                  !embedded.FinishLink(session.capture, bands, sizeof(bands)) &&
                  embedded.canvas_.Invoke(FolioUndo),
              "Delayed preview replaced an intervening edit");
        Check(link(L"https://example.org/blocked"),
              "Could not stage a revoked capture");
        session.allowed = false;
        library.tabs.FinishLink(session.capture, bands, sizeof(bands));
        session.allowed = true;
        Check(!current->pending && current->CanDrop(),
              "Denied completion blocked new drops");
      }
      Check(embedded.canvas_.Invoke(FolioNote),
            "Native split edit was refused");
      if (library.folio_api_.links()) {
        auto current = embedded.canvas_.session_;
        winrt::com_ptr<IDataObject> source;
        Check(SUCCEEDED(SHCreateDataObject(nullptr, 0, nullptr, nullptr,
                                           IID_PPV_ARGS(source.put()))),
              "No delayed source");
        FolioDrop::Payload payload;
        payload.source = source.get();
        payload.url = L"https://example.org/cancel";
        session.capture = 0;
        Check(current->Receive(std::move(payload), {42, 42}) &&
                  session.capture && current->pending == session.capture,
              "Could not start delayed preview");
      }
      Check(library.UpdateFolioTabs(nullptr, 0) && !embedded.canvas_.window(),
            "Hidden tab kept a native window");
      Check(library.tabs.Action(FolioTabAction::kSelect, native.tab, nullptr,
                                true) &&
                library.UpdateFolioTabs(&slot, 1),
            "Native split did not resume");
      PumpUntil([&] { return embedded.placed_; }, "No restored split canvas");
      if (session.capture)
        Check(!embedded.FinishLink(session.capture, bands, sizeof(bands)),
              "A delayed capture changed the reattached editor");
      if (GetForegroundWindow() == hwnd)
        Check(GetFocus() == embedded.canvas_.window(),
              "Selected Folio did not regain keyboard focus");
      Check(embedded.canvas_.Invoke(FolioUndo),
            "Lost undo across tab selection");
      session.allowed = false;
      Check(!library.UpdateFolioTabs(&slot, 1) && !embedded.canvas_.window(),
            "Native pane survived access loss");
      session.allowed = true;
      Check(library.tabs.Action(FolioTabAction::kCloseSelected, native.tab) &&
                !library.UpdateFolioTabs(&slot, 1) &&
                library.UpdateFolioTabs(nullptr, 0) &&
                library.tabs.panes_.empty(),
            "Closed tab accepted a stale layout");
    } else {
      library.Close();
    }
    host.Children().Clear();
  }

  static void EmptySearchControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    using namespace Microsoft::UI::Xaml::Automation::Peers;
    using Microsoft::UI::Xaml::Automation::Provider::IInvokeProvider;
    using Properties = Automation::AutomationProperties;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT client{};
    Check(GetClientRect(hwnd, &client), "Empty search has no client bounds");
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    const double width = client.right / scale, height = client.bottom / scale;
    struct Session {
      AvenView* view = nullptr;
      unsigned queries = 0, pauses = 0, resets = 0, submissions = 0, ends = 0;
      bool preview = false;
      bool suggestion = false;
      bool provider = false;
      bool erase_during_query = false;
    } session;
    UiCallbacks ui{};
    ui.context = &session;
    ui.layout = [](void*, int, int, int, int, bool) {};
    ui.action = [](void* context, Action action, size_t) {
      auto& state = *static_cast<Session*>(context);
      if (action == Action::kNewTab)
        state.view->OpenCommandBar(true, L"");
      if (action == Action::kEndCommandSession) {
        ++state.ends;
        state.provider = false;
      }
    };
    ui.command_results = [](void* context, const wchar_t* query, int move,
                            bool clear, void* sink, CommandResults show) {
      auto& state = *static_cast<Session*>(context);
      Check(!query, "Empty page fell through to legacy ranking");
      if (move == kPauseEmptySearch) {
        ++state.pauses;
      } else {
        state.preview = false;
        ++state.resets;
      }
      if (clear)
        state.provider = false;
      show(sink, nullptr, 0, state.provider ? L"Synthetic" : L"");
    };
    ui.command_submit = [](void*, size_t, bool, bool) {
      return CommandResult::kNone;
    };
    AvenView view(ui, hwnd, false, true, false);
    session.view = &view;
    auto& bar = view.command_bar_;
    CommandPresentationCallbacks presentation{};
    presentation.context = &session;
    presentation.query = [](void* context, const wchar_t* query, int move, bool,
                            void* sink, CommandPresentationResults show) {
      auto& state = *static_cast<Session*>(context);
      const uint64_t ticket = ++state.queries;
      if (std::wstring_view(query) == L"docs") {
        if (move)
          state.preview = move > 0;
        const auto text =
            state.suggestion ? L"docs guide" : L"https://example.invalid/docs";
        const CommandPresentationRow rows[] = {
            {"row",
             CommandPresentationKind::kNavigation,
             query,
             L"",
             L"Search",
             !state.preview,
             true,
             {"row", 0, ticket}},
            {"match",
             state.suggestion ? CommandPresentationKind::kSuggestion
                              : CommandPresentationKind::kOpenTab,
             text,
             L"",
             L"Open",
             state.preview,
             true,
             {"match", 0, ticket}}};
        show(sink, {ticket, rows, 2, nullptr, false,
                    state.preview ? text : nullptr, state.preview});
        return;
      }
      state.preview = false;
      if (std::exchange(state.erase_during_query, false)) {
        state.view->command_bar_.input_.Text(L"");
        state.view->RefreshCommandResults();
      }
      const CommandPresentationRow row{
          "row",     CommandPresentationKind::kNavigation,
          query,     L"",
          L"Search", true,
          true,      {"row", 0, ticket, nullptr, nullptr, 0, nullptr, 0}};
      show(sink, {ticket, &row, 1, nullptr, true});
    };
    presentation.hover = [](void*, uint64_t, size_t) { return false; };
    presentation.submit = [](void* context, uint64_t ticket, size_t, bool,
                             bool provider, bool) {
      auto& state = *static_cast<Session*>(context);
      Check(ticket == state.queries, "Empty search submitted a stale result");
      if (state.view->command_bar_.Query() == L"docs")
        Check(state.preview,
              "Return submitted the draft instead of the preview");
      ++state.submissions;
      state.provider = provider;
      return provider ? CommandResult::kProvider : CommandResult::kDismiss;
    };
    Check(view.BindCommandPresentation(presentation),
          "Could not bind empty search projection");
    owner.value.Content(view.Root());
    view.Resize(width, height, 0);
    const auto select_space = [&](const char* id) {
      const SidebarRowDisplay row{
          SidebarRowKind::kSpace, id, L"Space", L"", true, false, false};
      view.UpdateSpacePicker(&row, 1, nullptr, [](void*, const char*) {});
    };
    select_space("one");
    view.Update(nullptr, 0, L"", false, false, false, true);
    Check(view.empty_.Visibility() == Visibility::Collapsed,
          "Search visible over the page");
    view.Update(nullptr, 0, L"", false, false, false, false);
    PumpUntil([&] { return view.empty_search_.IsLoaded(); });
    const auto activate = [&] {
      ButtonAutomationPeer(view.empty_search_)
          .GetPattern(PatternInterface::Invoke)
          .as<IInvokeProvider>()
          .Invoke();
      PumpUntil([&] {
        return bar.empty_search() && Input::FocusManager::GetFocusedElement(
                                         view.Root().XamlRoot()) == bar.input_;
      });
    };
    for (const bool right : {false, true}) {
      view.ConfigureRegularWindow(right, true);
      SpaceStyleDisplay palette{};
      palette.appearance =
          right ? SpaceAppearance::kDark : SpaceAppearance::kLight;
      palette.effective_opacity = 1;
      view.background_.SetSpaceStyle(palette);
      view.ApplyTheme();
      if (!view.background_.style().high_contrast()) {
        PumpUntil(
            [&] {
              return view.Root().ActualTheme() ==
                     (right ? ElementTheme::Dark : ElementTheme::Light);
            },
            "Empty search did not adopt the requested Space theme");
        // The component mounts the view without AvenWindow's theme observer.
        view.ApplyTheme();
      }
      view.Root().UpdateLayout();
      const auto button = view.empty_search_;
      const auto rgb = [](Windows::UI::Color color) {
        return essential::RGB{color.R / 255.0, color.G / 255.0,
                              color.B / 255.0};
      };
      const auto fill = rgb(button.Background().as<SolidColorBrush>().Color());
      const auto contrast = [&](const SolidColorBrush& brush) {
        const auto ink = brush.Color();
        return essential::Contrast(
            fill, essential::Mix(fill, rgb(ink), ink.A / 255.0));
      };
      const auto label =
          contrast(view.empty_label_.Foreground().as<SolidColorBrush>());
      const auto glass =
          view.empty_contents_.Children().GetAt(0).as<FontIcon>();
      const auto icon = contrast(glass.Foreground().as<SolidColorBrush>());
      std::printf(
          "empty_search_theme=%s label_contrast=%.2f icon_contrast=%.2f\n",
          view.background_.style().high_contrast() ? "system"
          : right                                  ? "dark"
                                                   : "light",
          label, icon);
      if (!view.background_.style().high_contrast())
        Check((essential::Luminance(fill) < 0.5) == right && label >= 4.5 &&
                  icon >= 3,
              "Empty search contrast or appearance changed");
      Check(view.empty_.Visibility() == Visibility::Visible &&
                Properties::GetName(button) == L"Search or enter a URL" &&
                button.IsTabStop() && button.IsEnabled() &&
                button.Focus(FocusState::Keyboard),
            "Closing the last tab lost the accessible search field");
      const auto resting =
          button.TransformToVisual(view.Root()).TransformPoint({0, 0});
      const auto queries = session.queries, submissions = session.submissions;
      activate();
      view.Root().UpdateLayout();
      const auto active =
          bar.panel_.TransformToVisual(view.Root()).TransformPoint({0, 0});
      Check(!bar.covers_page() && !bar.native_scrim_.visible() &&
                bar.scrim_.Opacity() == 0 && bar.root_.Opacity() == 1 &&
                !bar.transition_ &&
                view.empty_.Visibility() == Visibility::Collapsed &&
                bar.results_.Visibility() == Visibility::Collapsed &&
                bar.frequent_.Children().Size() == 0 &&
                (!bar.empty_field_.anchored() ||
                 (std::abs(active.X - resting.X) <= 2 &&
                  std::abs(active.Y - resting.Y) <= 2)),
            "Empty search moved, dimmed, or retained the resting button");
      bar.input_.Text(L" \u3000");
      bar.Resolve(1);
      Check(!bar.Submit() && session.queries == queries &&
                session.submissions == submissions,
            "Blank input queried history or submitted");
      bar.input_.Text(L"synthetic");
      bar.Resolve();
      Check(bar.controls_.size() == 1 && bar.ranked_.Children().Size() == 2 &&
                bar.results_.Visibility() == Visibility::Visible,
            "Direct input and the history warning did not coexist");
      view.Resize(540, 520, 0);
      Check(!bar.empty_field_.anchored() &&
                bar.panel_.Width() == appearance::CommandBarWidth(540),
            "Narrow search lost normal window placement");
      view.Resize(width, height, 0);
      bar.input_.Text(L"docs");
      bar.Resolve(1);
      Check(session.preview && bar.preview_draft_,
            "Second result did not preview");
      bar.composing_ = true;
      Check(!bar.Submit(), "Composition committed a draft");
      const auto composing_queries = session.queries;
      const auto composing_pauses = session.pauses;
      const auto composing_resets = session.resets;
      bar.input_.Text(L" ");
      PumpUntil(
          [&] {
            return bar.controls_.empty() &&
                   bar.results_.Visibility() == Visibility::Collapsed;
          },
          "Blank composition retained the previous search");
      Check(session.queries == composing_queries &&
                session.pauses == composing_pauses + 1 &&
                session.resets == composing_resets && !bar.Submit(),
            "Blank preedit ranked, submitted or cleared the draft");
      bar.FinishComposition();
      Check(session.queries == composing_queries &&
                session.resets == composing_resets + 1 && !session.preview &&
                !bar.preview_draft_ && !bar.presentation_ticket_ &&
                !bar.Submit(),
            "Committing blank text left the selected result active");
      bar.input_.Text(L"synthetic");
      bar.Resolve();
      Check(bar.Submit({}, true) && bar.input_.Text().empty() &&
                bar.provider_.Text() == L"Synthetic" && !bar.Submit(),
            "Provider selection queried or accepted blank text");
      bar.Resolve(0, true);
      Check(bar.provider_.Text().empty(), "Provider could not be removed");
      session.erase_during_query = true;
      bar.input_.Text(L"discard");
      bar.Resolve();
      Check(bar.controls_.empty() && !bar.presentation_ticket_ &&
                bar.input_.Text().empty() && session.resets &&
                bar.results_.Visibility() == Visibility::Collapsed,
            "A stale result survived the cleared query");
      bar.input_.Text(L"cancel");
      bar.Resolve();
      bar.Dismiss();
      Check(!bar.presented() && bar.input_.Text().empty() &&
                view.empty_.Visibility() == Visibility::Visible &&
                view.browsing_.IsHitTestVisible(),
            "Cancellation left a draft or blocked the restored page");
    }
    activate();
    bar.input_.Text(L"first space");
    bar.Resolve();
    select_space("two");
    Check(!bar.presented() && bar.input_.Text().empty(),
          "Changing Spaces retained the draft");
    activate();
    bar.input_.Text(L"retire during quit");
    bar.Resolve();
    const PreparedCloseKey key{1, 1};
    Check(view.SetApplicationQuit(key, true), "Could not suspend empty search");
    select_space("one");
    select_space("two");
    Check(view.SetApplicationQuit(key, false) && !bar.presented() &&
              bar.input_.Text().empty(),
          "Canceled quit restored a draft after switching Spaces");
    view.library_.LockedSpaceRoot().Visibility(Visibility::Visible);
    view.LayoutPage();
    Check(view.empty_.Visibility() == Visibility::Collapsed,
          "Search appeared over a locked Space");
    view.library_.LockedSpaceRoot().Visibility(Visibility::Collapsed);
    view.LayoutPage();
    activate();
    bar.input_.Text(L"https://example.invalid/");
    bar.Resolve();
    Check(bar.Submit() && !bar.presented() && session.ends == 5 &&
              session.submissions == 3,
          "Accepted result failed to end exactly one session");
    activate();
    bar.input_.Text(L"another synthetic phrase");
    bar.Resolve();
    view.Root().UpdateLayout();
    ButtonAutomationPeer(bar.controls_.at("row")->button)
        .GetPattern(PatternInterface::Invoke)
        .as<IInvokeProvider>()
        .Invoke();
    Check(!bar.presented() && session.ends == 6 && session.submissions == 4,
          "Invoking the displayed result did not close the session");
    for (const bool suggestion : {false, true}) {
      activate();
      session.suggestion = suggestion;
      bar.input_.Text(L"docs");
      bar.Resolve(1);
      const auto preview = bar.input_.Text();
      Check(session.preview && bar.Query() == L"docs" && preview != bar.Query(),
            "Missing second result preview");
      const auto pauses = session.pauses, resets = session.resets;
      const auto submissions = session.submissions;
      bar.composing_ = true;
      bar.input_.Text(L"");
      PumpUntil([&] { return session.pauses != pauses; },
                "Blank preedit did not pause lookups");
      Check(session.resets == resets && bar.controls_.empty() && !bar.Submit(),
            "Preedit retired the selection or retained an actionable row");
      bar.input_.Text(preview);
      bar.FinishComposition();
      Check(bar.Query() == L"docs" && bar.input_.Text() == preview &&
                bar.controls_.at("match")->selected && bar.Submit() &&
                !bar.presented() && session.submissions == submissions + 1,
            "Canceling composition lost the preview or submitted a search");
    }
    const auto before = session.queries;
    view.OpenCommandBar(true, L"");
    Check(!bar.empty_search() && session.queries > before &&
              bar.results_.Visibility() == Visibility::Visible,
          "Ordinary New Tab lost its empty-query behavior");
    bar.Dismiss(false);
    owner.value.Content(application_host);
    PumpUntil([&] { return !view.Root().IsLoaded(); });
  }

  static void AboutReleaseControls(OwnedWindow& owner,
                                   const Grid& application_host) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT client{};
    Check(GetClientRect(hwnd, &client), "Release component client unavailable");
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    struct State {
      bool page = false;
      unsigned actions = 0, links = 0;
      Action last = Action::kSelect;
    } state;
    UiCallbacks callbacks{};
    callbacks.context = &state;
    callbacks.action = [](void* context, Action action, size_t) {
      auto& state = *static_cast<State*>(context);
      state.last = action;
      ++state.actions;
    };
    callbacks.layout = [](void* context, int, int, int, int, bool visible) {
      static_cast<State*>(context)->page = visible;
    };
    callbacks.download_action = [](void*, DownloadAction, uint64_t) {};
    AvenView view(callbacks, hwnd, false, true, false);
    owner.value.Content(view.Root());
    view.Resize(client.right / scale, client.bottom / scale, 0);
    PumpUntil([&] { return view.Root().IsLoaded(); });
    TabDisplay tabs[] = {{L"Existing", true, 41}, {L"Another", false, 42}};
    const auto refresh = [&] {
      view.Update(tabs, 2, L"https://example.invalid", false, false, false,
                  true);
    };
    refresh();
    const ReleaseBlockDisplay rows[] = {
        {0, L"New in Aven", L""},
        {2, L"Details", L""},
        {6, L"  code", L""},
        {7, L"Read more", L"https://example.invalid/new"}};
    const OpenReleaseLink open = [](void* context, const wchar_t* url) {
      ++static_cast<State*>(context)->links;
      Check(std::wstring_view(url) == L"https://example.invalid/new",
            "Unexpected release link");
      return true;
    };
    view.SetRelease(L"1.0.2", L"155.1", {}, &state, open, true);
    Check(view.title_bar_.about && !view.title_bar_.whats_new && state.page,
          "No receipt created a release page");
    view.title_bar_.about();
    const auto about = view.about_.window_;
    view.title_bar_.about();
    Check(about && view.about_.window_ == about,
          "About created a duplicate window");
    const auto panel =
        about.Content().as<ScrollViewer>().Content().as<StackPanel>();
    const auto info = panel.Children().GetAt(2).as<TextBlock>();
    Check(info.IsTextSelectionEnabled() &&
              std::wstring_view(info.Text())
                  .starts_with(L"Aven 1.0.2\nChromium 155.1\nWindows"),
          "Missing or unselectable troubleshooting information");
    const auto notices = panel.Children().GetAt(6).as<Expander>();
    notices.IsExpanded(true);
    PumpUntil([&] { return !!notices.Content(); }, "Notices failed to expand");
    about.Close();
    PumpUntil([&] { return !view.about_.window_; });
    view.SetRelease(L"1.0.2", L"155.1", rows, &state, open, true);
    auto& release = view.release_;
    PumpUntil([&] {
      return release.Reader().IsLoaded() && release.Row().IsLoaded();
    });
    Check(release.selected() && !state.page &&
              release.close_.Visibility() == Visibility::Visible &&
              Automation::AutomationProperties::GetLandmarkType(
                  release.Reader()) ==
                  Automation::Peers::AutomationLandmarkType::Main,
          "Release receipt did not select the native reader");
    const auto page = release.Reader().Content().as<StackPanel>();
    const auto code =
        page.Children().GetAt(4).as<ScrollViewer>().Content().as<TextBlock>();
    Check(code.Text() == L"  code" && code.IsTextSelectionEnabled(),
          "Code indentation or selection lost");
    tabs[0].selected = false;
    tabs[1].selected = true;
    refresh();
    Check(!release.selected() && state.page &&
              release.Row().Visibility() == Visibility::Visible,
          "Selecting a tab lost the release row or failed to restore browsing");
    view.SetRelease(L"1.0.2", L"155.1", rows, &state, open, true);
    Check(!release.selected() && release.Reader().Content() == page,
          "Duplicate receipt selected notes twice");
    view.title_bar_.whats_new();
    Check(
        view.CloseSidebarSelection() && !view.CloseSidebarSelection() &&
            state.page && release.Row().Visibility() == Visibility::Collapsed &&
            state.actions == 0 && state.links == 0 &&
            view.sidebar_page_id_ == 42,
        "Closing notes dispatched a workspace action or lost the selected tab");
    view.title_bar_.whats_new();
    Check(release.selected(), "Help did not reopen the release");
    const auto link = page.Children().GetAt(5).as<HyperlinkButton>();
    const auto peer = Automation::Peers::HyperlinkButtonAutomationPeer(link);
    peer.GetPattern(Automation::Peers::PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    PumpUntil([&] { return state.links == 1 && !release.selected(); },
              "An explicit HTTPS action did not return to browsing");
    release.SetSpace("one");
    release.Select();
    release.SetSpace("two");
    Check(!release.selected() &&
              release.Row().Visibility() == Visibility::Collapsed,
          "Release row followed an unrelated Space");
    release.SetSpace("one");
    Check(!release.selected() &&
              release.Row().Visibility() == Visibility::Visible,
          "Returning to a Space reselected or lost its release");
    view.Update(nullptr, 0, L"Empty", false, false, false, false);
    view.title_bar_.whats_new();
    view.Perform(Action::kLocation);
    Check(state.actions == 1 && state.last == Action::kNewTab &&
              release.selected(),
          "Location while reading targeted a hidden page");
    refresh();
    Check(!release.selected() && state.page &&
              release.Row().Visibility() == Visibility::Visible,
          "First tab after an empty reader remained hidden");
    view.title_bar_.whats_new();
    view.Perform(Action::kLocation);
    Check(state.actions == 2 && state.last == Action::kNewTab &&
              release.selected() && view.sidebar_page_id_ == 42,
          "Location navigated the underlying tab or discarded notes on cancel");
    release.Close();
    owner.value.Content(application_host);

    for (const bool replacement : {false, true}) {
      AvenView next(callbacks, hwnd, false, true, false);
      owner.value.Content(next.Root());
      next.Resize(client.right / scale, client.bottom / scale, 0);
      PumpUntil([&] { return next.Root().IsLoaded(); });
      next.Update(tabs, 2, L"https://example.invalid", false, false, false,
                  true);
      if (!replacement)
        next.Update(tabs, 2, L"https://example.invalid/next", false, false,
                    false, true);
      next.SetRelease(L"1.0.2", L"155.1", rows, &state, open, !replacement);
      Check(
          next.title_bar_.about && next.title_bar_.whats_new && state.page &&
              !next.release_.selected() &&
              next.release_.Row().Visibility() ==
                  (replacement ? Visibility::Collapsed : Visibility::Visible),
          "Late receipt or replacement stole focus or lost its menu bindings");
      next.title_bar_.whats_new();
      Check(next.release_.selected() && !state.page &&
                next.CloseSidebarSelection(),
            "Release unavailable from Help after primary recreation");
      owner.value.Content(application_host);
    }
  }

  static void UpdateReadyControls(OwnedWindow& owner,
                                  const Grid& application_host) {
    using namespace Automation::Peers;
    struct State {
      HWND hwnd = nullptr;
      UpdateReadyDisplay display{11, true, true, false};
      int writes = 0, restarts = 0;
      bool refuse = true, allowed = true;
      std::function<void()> publish;
    } state;
    check_hresult(
        owner.value.as<::IWindowNative>()->get_WindowHandle(&state.hwnd));
    SidebarStyle style;
    style.Apply({255, 235, 235, 235}, false);
    StackPanel sidebar;
    sidebar.Width(168);
    Button fallback;
    fallback.Content(box_value(L"Sidebar"));
    UpdateReadyBadge badge;
    sidebar.Children().Append(fallback);
    sidebar.Children().Append(badge.Root());
    owner.value.Content(sidebar);
    PumpUntil([&] { return fallback.IsLoaded(); });
    Check(fallback.Focus(FocusState::Keyboard) &&
              badge.Root().Visibility() == Visibility::Collapsed,
          "Update fixture did not start hidden");
    const UpdateReadyRequest request =
        +[](void* context, HWND owner, uint64_t offer, UpdateReadyAction action,
            bool enabled) {
          auto& state = *static_cast<State*>(context);
          Check(owner == state.hwnd && offer && offer == state.display.offer,
                "Update action did not belong to this owner and offer");
          if (action == UpdateReadyAction::kAutomatic) {
            ++state.writes;
            if (state.refuse)
              return false;
            state.display.automatic = enabled;
          } else {
            ++state.restarts;
            state.display.restarting = true;
          }
          state.publish();
          return true;
        };
    state.publish = [&] {
      badge.Update(
          style, state.hwnd, &state, state.display, request,
          [&] { return state.allowed; }, fallback);
    };
    state.publish();
    auto row = badge.row_;
    PumpUntil(
        [&] { return row && row->announced && row->header.ActualWidth() > 0; });
    Check(!row->expanded && !row->Focused() && badge.last_announced_ == 11 &&
              Automation::AutomationProperties::GetName(row->header) ==
                  L"Aven Update Ready",
          "Showing Update Ready stole focus or lost its accessible name");
    row->Hover(true);
    Check(row->dwell && row->dwell.Interval() == std::chrono::milliseconds(240),
          "Update hover dwell changed");
    row->Hover(false);
    Check(!row->dwell && !row->expanded, "Rapid leave did not cancel dwell");
    row->Hover(true);
    PumpUntil([&] { return row->expanded && !row->motion; });
    row->Hover(false);
    Check(row->dwell && row->dwell.Interval() == std::chrono::milliseconds(90),
          "Update exit dwell changed");
    row->Hover(true);
    Check(!row->dwell && row->expanded, "Rapid return collapsed details");
    row->Hover(false);
    PumpUntil([&] { return !row->expanded && !row->motion; });
    Check(row->header.Focus(FocusState::Keyboard), "Update focus failed");
    const auto invoke = [](const Button& button) {
      ButtonAutomationPeer(button)
          .GetPattern(PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
    };
    invoke(row->header);
    PumpUntil([&] { return row->expanded && !row->motion; });
    Check(row->restart.ActualWidth() <= row->card.ActualWidth() &&
              row->automatic.ActualWidth() <= row->card.ActualWidth() &&
              row->restart.ActualHeight() > 0 &&
              row->reveal.ActualHeight() + 1 >= row->details.ActualHeight() &&
              row->automatic.Focus(FocusState::Keyboard),
          "Update controls clipped or could not take keyboard focus");
    row->Hover(false);
    PumpUntil([&] { return !row->dwell; });
    Check(row->expanded, "Hover exit interrupted keyboard interaction");
    const auto toggle = [&] {
      CheckBoxAutomationPeer(row->automatic)
          .GetPattern(PatternInterface::Toggle)
          .as<Automation::Provider::IToggleProvider>()
          .Toggle();
    };
    toggle();
    PumpUntil([&] { return state.writes == 1; });
    Check(row->automatic.IsChecked().Value() && !row->message.Text().empty(),
          "Update write failure lost the saved value or retry feedback");
    state.refuse = false;
    toggle();
    PumpUntil([&] { return state.writes == 2; });
    Check(!state.display.automatic && !row->automatic.IsChecked().Value() &&
              row->message.Text().empty(),
          "Update write retry did not reflect the saved state");
    state.display.automatic = true;
    state.publish();
    Check(row == badge.row_ && row->automatic.IsChecked().Value() &&
              row->Focused(true),
          "General refresh replaced the focused badge");
    row->Hover(true);
    Check(row->header.Focus(FocusState::Pointer) &&
              row->automatic.Focus(FocusState::Pointer),
          "Automatic Updates could not take pointer focus");
    toggle();
    PumpUntil([&] { return state.writes == 3; });
    row->Hover(false);
    PumpUntil([&] { return !row->expanded && !row->motion; },
              "Pointer exit did not collapse after toggling updates");
    Check(row->header.FocusState() == FocusState::Pointer,
          "Collapse converted pointer focus to keyboard focus");
    row->Hover(true);
    PumpUntil([&] { return row->expanded && !row->motion; });
    row->Hover(false);
    PumpUntil([&] { return !row->expanded && !row->motion; },
              "Second pointer exit left Update Ready expanded");
    Check(row->header.Focus(FocusState::Keyboard), "Update refocus failed");
    invoke(row->header);
    PumpUntil([&] { return row->expanded && !row->motion; });
    state.allowed = false;
    row->Act(UpdateReadyAction::kRestart);
    Check(!state.restarts, "Inactive owner initiated restart");
    state.allowed = true;
    invoke(row->restart);
    PumpUntil([&] { return state.restarts == 1; });
    row->Act(UpdateReadyAction::kRestart);
    Check(!row->restart.IsEnabled() && state.restarts == 1,
          "Pending restart accepted a second action");
    state.display.restarting = false;
    state.publish();
    Check(row->restart.IsEnabled() && !row->message.Text().empty(),
          "Restart veto did not restore retry");
    Check(row->restart.Focus(FocusState::Keyboard) && badge.DismissFocused() &&
              !row->expanded &&
              row->header.FocusState() != FocusState::Unfocused,
          "Dismissing update details lost focus");
    row->Expand(true, false);
    Check(!row->motion && row->details.Opacity() == 1 &&
              row->restart.Focus(FocusState::Keyboard),
          "Immediate expansion did not settle");
    row->Hover(false);
    state.display = {};
    state.publish();
    Check(!badge.row_ && !row->dwell && !row->motion &&
              badge.Root().Visibility() == Visibility::Collapsed &&
              fallback.FocusState() != FocusState::Unfocused,
          "Invalidation retained update UI or lost fallback focus");
    state.display = {12, false, true, false};
    state.publish();
    row->Act(UpdateReadyAction::kRestart);
    Check(state.restarts == 1 && badge.row_ != row &&
              badge.last_announced_ == 12 && !badge.row_->expanded,
          "Retired controls targeted a replacement offer");
    badge.row_->Expand(true, false);
    badge.row_->Act(UpdateReadyAction::kRestart);
    Check(state.restarts == 2 && state.display.restarting,
          "Fresh offer did not accept restart");
    state.display = {};
    state.publish();
    owner.value.Content(application_host);
    PumpUntil([&] { return !sidebar.IsLoaded(); });
  }

  static void GeneralSettingsControls(OwnedWindow& owner,
                                      const Grid& application_host,
                                      bool opening_only = false) {
    struct State {
      bool restore = true, warning = true, automatic = true, allowed = true,
           refuse = false, duplicate = false, omit_status = false,
           update_capable = true, ready = false;
      unsigned reads = 0, writes = 0, quit_writes = 0, auto_writes = 0,
               checks = 0, restarts = 0, defaults = 0;
    } state;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    const GeneralSettingsCallbacks callbacks{
        +[](void* context, HWND, void* sink, GeneralSettingsSnapshot visit) {
          auto& state = *static_cast<State*>(context);
          ++state.reads;
          const GeneralSettingsDisplay display{
              state.restore,
              true,
              true,
              state.warning,
              true,
              state.omit_status ? nullptr : L"",
              state.automatic,
              state.update_capable,
              state.update_capable,
              state.ready,
              state.update_capable && state.ready,
              state.update_capable
                  ? L"Synthetic update status"
                  : L"Synthetic update configuration unavailable"};
          visit(sink, display);
          if (state.duplicate)
            visit(sink, display);
          return true;
        },
        +[](void* context, HWND, bool value, void* sink,
            void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          if (state.refuse) {
            report(sink, L"Fixture write refused");
            return false;
          }
          state.restore = value;
          return true;
        },
        +[](void* context, HWND, bool value, void* sink,
            void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.quit_writes;
          if (state.refuse) {
            report(sink, L"Fixture quit write refused");
            return false;
          }
          state.warning = value;
          return true;
        },
        +[](void* context, HWND, bool value, void* sink,
            void (*error)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.auto_writes;
          if (state.refuse) {
            error(sink, L"Fixture automatic write refused");
            return false;
          }
          state.automatic = value;
          return true;
        },
        +[](void* context, HWND, void*, void (*)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.checks;
          state.ready = true;
          return true;
        },
        +[](void* context, HWND, void*, void (*)(void*, const wchar_t*)) {
          ++static_cast<State*>(context)->restarts;
          return true;
        },
        +[](void* context, HWND, void*, void (*)(void*, const wchar_t*)) {
          ++static_cast<State*>(context)->defaults;
          return true;
        }};
    auto lifetime = std::make_shared<int>(0);
    GeneralSettings general(&state, hwnd, callbacks, lifetime,
                            [&] { return state.allowed; });
    StackPanel sections;
    sections.Children().Append(general.root());
    sections.Children().Append(general.updates());
    ListView navigation;
    navigation.MaxHeight(120);
    navigation.SelectedItem(AppendSettingsSections(navigation));
    StackPanel settings;
    settings.Children().Append(navigation);
    SettingsCapabilities capabilities;
    capabilities.general = capabilities.default_apps = capabilities.updates =
        true;
    settings.Children().Append(SettingsPlaceholders(SettingsSection::kGeneral,
                                                    capabilities, sections));
    owner.value.Content(settings);
    PumpUntil([&] { return general.root().IsLoaded(); });
    Check(general.Refresh() && general.restore_.IsOn() &&
              general.restore_.IsEnabled() && general.default_.IsEnabled(),
          "General controls did not read actual preferences/capabilities");
    Check(general.Refresh() && state.reads == 2 && !state.writes &&
              !state.quit_writes && !state.auto_writes && !state.checks &&
              !state.restarts && !state.defaults,
          "Opening or refreshing General invoked a host action");
    using Properties = Automation::AutomationProperties;
    Check(navigation.SelectedIndex() == 0 &&
              Properties::GetName(
                  navigation.SelectedItem().as<ListViewItem>()) == L"General",
          "Settings did not open on General");
    for (const auto& item : navigation.Items()) {
      const auto title = Properties::GetName(item.as<ListViewItem>());
      Check(title != L"Account" && title != L"Your Aven",
            "Standalone Settings exposed an account section");
    }
    const auto check_general = [&](auto&& self,
                                   const DependencyObject& node) -> void {
      const auto text = node.try_as<TextBlock>();
      const auto label = text ? text.Text() : Properties::GetName(node);
      Check(label != L"Account" && label != L"Your Aven",
            "Standalone General exposed an account placeholder");
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        self(self, VisualTreeHelper::GetChild(node, index));
    };
    settings.UpdateLayout();
    check_general(check_general, settings);
    if (opening_only) {
      owner.value.Content(application_host);
      PumpUntil([&] { return !general.root().IsLoaded(); });
      return;
    }
    general.restore_.IsOn(false);
    PumpUntil([&] { return state.writes == 1; });
    Check(!state.restore && !general.restore_.IsOn(),
          "Restore switch did not save and reread its effective value");
    state.refuse = true;
    general.restore_.IsOn(true);
    PumpUntil([&] { return state.writes == 2; });
    Check(!general.restore_.IsOn() &&
              general.error_.Text() == L"Fixture write refused",
          "A refused General write invented success or lost its error");
    general.quit_warning_.IsOn(false);
    PumpUntil([&] { return state.quit_writes == 1; });
    Check(general.quit_warning_.IsOn() && state.warning &&
              general.error_.Text() == L"Fixture quit write refused",
          "A refused quit preference write changed its effective value");
    state.refuse = false;
    general.quit_warning_.IsOn(false);
    PumpUntil([&] { return state.quit_writes == 2; });
    Check(!general.quit_warning_.IsOn() && !state.warning,
          "Quit warning switch did not persist and reread its actual value");
    general.automatic_.IsOn(false);
    PumpUntil([&] { return state.auto_writes == 1; });
    Check(!state.automatic && !general.automatic_.IsOn(),
          "Automatic update preference did not persist/read back");
    state.refuse = true;
    general.automatic_.IsOn(true);
    PumpUntil([&] { return state.auto_writes == 2; });
    Check(!general.automatic_.IsOn() &&
              general.error_.Text() == L"Fixture automatic write refused",
          "Refused automatic update write invented success");
    state.refuse = false;
    state.update_capable = false;
    general.Refresh();
    general.Invoke(GeneralSettings::Action::kCheckUpdates);
    Check(!general.automatic_.IsEnabled() && !general.check_.IsEnabled() &&
              state.checks == 0,
          "An unavailable distribution exposed working update actions");
    state.update_capable = true;
    general.Refresh();
    general.Invoke(GeneralSettings::Action::kCheckUpdates);
    Check(general.restart_.Visibility() == Visibility::Visible &&
              general.check_.Visibility() == Visibility::Collapsed,
          "Prepared update did not replace the check action");
    general.Invoke(GeneralSettings::Action::kCheckUpdates);
    Check(state.checks == 1 && general.restart_.IsEnabled(),
          "Update check did not publish its actual ready capability");
    general.Invoke(GeneralSettings::Action::kRestartUpdate);
    Check(state.restarts == 1,
          "Update restart did not use its admitted host action");
    state.allowed = false;
    general.Invoke(GeneralSettings::Action::kRestartUpdate);
    Check(state.restarts == 1,
          "Inactive Settings retained update restart authority");
    general.Invoke(GeneralSettings::Action::kDefaultApps);
    Check(state.defaults == 0, "Inactive General action reached the host");
    state.allowed = true;
    general.Invoke(GeneralSettings::Action::kDefaultApps);
    Check(state.defaults == 1, "Default-app action did not use its host adapter");
    state.omit_status = true;
    Check(general.Refresh() && general.restore_.IsEnabled() &&
              general.default_.IsEnabled() && general.status_text_.empty(),
          "Optional missing status disabled working General controls");
    state.duplicate = true;
    Check(!general.Refresh() && !general.restore_.IsEnabled() &&
              !general.default_.IsEnabled(),
          "General accepted a malformed double snapshot");
    lifetime.reset();
    general.Invoke(GeneralSettings::Action::kDefaultApps);
    Check(state.defaults == 1 && !general.Refresh(),
          "A retired Settings owner retained General action authority");
    QuitConfirmation prompt(general.root().XamlRoot(), false, true);
    QuitConfirmation no_tab(general.root().XamlRoot(), true, false);
    Check(prompt.dialog.SecondaryButtonText() == L"Close Current Tab" &&
              no_tab.dialog.SecondaryButtonText().empty() &&
              QuitConfirmation::Resolve(ContentDialogResult::None, true) ==
                  QuitAction::kCancel &&
              QuitConfirmation::Resolve(ContentDialogResult::Primary, true) ==
                  QuitAction::kQuit &&
              QuitConfirmation::Resolve(ContentDialogResult::Secondary, true) ==
                  QuitAction::kCloseCurrentTab &&
              QuitConfirmation::Resolve(ContentDialogResult::Secondary,
                                        false) == QuitAction::kCancel,
          "Quit alternate lost capability/action separation");
    Check(prompt.dialog.PrimaryButtonText() == L"Quit Aven" &&
              prompt.dialog.CloseButtonText() == L"Cancel" &&
              prompt.dialog.DefaultButton() == ContentDialogButton::Close &&
              prompt.ask.IsChecked().Value(),
          "Quit confirmation lost safe default/Ask state");
    bool completed = false, approved = true, ask_again = true;
    auto operation = prompt.dialog.ShowAsync();
    operation.Completed([&](const auto& result, const auto status) {
      approved = status == Windows::Foundation::AsyncStatus::Completed &&
                 result.GetResults() == ContentDialogResult::Primary;
      ask_again = prompt.ask.IsChecked().Value();
      completed = true;
    });
    PumpUntil([&] { return prompt.dialog.IsLoaded(); });
    prompt.ask.IsChecked(false);
    prompt.dialog.Hide();
    PumpUntil([&] { return completed; });
    Check(!approved && !ask_again,
          "Quit cancellation approved exit or discarded Ask preference");
    owner.value.Content(application_host);
    PumpUntil([&] { return !general.root().IsLoaded(); });
  }

  static void ContentBlockingControls(OwnedWindow& owner,
                                      const Grid& application_host) {
    using Properties = Automation::AutomationProperties;
    struct State {
      bool ads = true, trackers = true, available = true, refuse = false;
      bool allow_ads = true, allow_trackers = false;
      unsigned writes = 0;
    } state;
    const ContentBlockingSettingsCallbacks callbacks{
        [](void* context, HWND, void* sink,
           void (*global)(void*, bool, bool, bool),
           void (*row)(void*, const char*, bool, bool)) {
          const auto& state = *static_cast<State*>(context);
          global(sink, state.ads, state.trackers, state.available);
          if (state.allow_ads || state.allow_trackers)
            row(sink, "example.test", state.allow_ads, state.allow_trackers);
          row(sink, "sub.example.test", false, true);
          return true;
        },
        [](void* context, HWND, ContentBlockingAction action, const char* host,
           bool ads, bool trackers, void* sink,
           void (*report)(void*, const wchar_t*)) {
          auto& state = *static_cast<State*>(context);
          ++state.writes;
          if (state.refuse) {
            report(sink, L"Save refused");
            return false;
          }
          if (action == ContentBlockingAction::kAds)
            state.ads = ads;
          else if (action == ContentBlockingAction::kTrackers)
            state.trackers = trackers;
          else if (action == ContentBlockingAction::kSetSite &&
                   std::string_view(host) == "example.test") {
            state.allow_ads = ads;
            state.allow_trackers = trackers;
          } else {
            return false;
          }
          return true;
        }};
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    const auto life = std::make_shared<int>(0);
    ContentBlockingSettings settings(&state, hwnd, callbacks, life,
                                     [] { return true; });
    owner.value.Content(settings.root());
    PumpUntil([&] { return settings.root().IsLoaded(); });
    Check(settings.Refresh() && settings.row_controls_.size() == 2 &&
              Properties::GetName(settings.ads_) == L"Block ads" &&
              Properties::GetName(settings.trackers_) == L"Block trackers",
          "Privacy lost a switch or host");
    settings.site_.Text(L"draft.test");
    settings.ads_.IsOn(false);
    Check(!state.ads && state.trackers && state.writes == 1,
          "Ad blocking changed tracker blocking");
    state.refuse = true;
    settings.trackers_.IsOn(false);
    Check(
        settings.trackers_.IsOn() && settings.error_.Text() == L"Save refused",
        "A failed save did not restore the persisted switch");
    state.refuse = false;
    // Simulate a change in another profile before Settings receives a refresh.
    state.allow_trackers = true;
    const auto row = settings.row_controls_.front();
    row.first.IsOn(false);
    Check(!state.allow_ads && state.allow_trackers && state.writes == 3 &&
              settings.row_controls_.size() == 2 &&
              settings.row_controls_.front().first == row.first &&
              row.second.IsOn() && settings.site_.Text() == L"draft.test",
          "A stale ad switch overwrote a tracker update or rebuilt its row");
    state.allow_trackers = false;
    row.first.IsOn(true);
    Check(state.writes == 3 && settings.row_controls_.size() == 1 &&
              settings.rows_.front().host == "sub.example.test" &&
              !settings.error_.Text().empty(),
          "A stale row recreated a deleted exception");
    state.available = false;
    Check(settings.Refresh() && !settings.ads_.IsEnabled() &&
              !settings.trackers_.IsEnabled() &&
              !settings.error_.Text().empty(),
          "Unavailable protection lacks an explanation");

    SidebarStyle style;
    PageActions panel(style, hwnd);
    Grid host;
    host.Width(304);
    host.Children().Append(panel.panel_);
    owner.value.Content(host);
    PumpUntil([&] { return panel.panel_.IsLoaded(); });
    PageToolsDisplay tools;
    tools.blocking = tools.block_trackers = tools.allow_trackers = true;
    panel.UpdateTools(&tools);
    panel.Counts(2, 2, 3);
    Check(
        !panel.ads_switch_.IsEnabled() && panel.trackers_switch_.IsEnabled() &&
            panel.trackers_switch_.IsOn() && !panel.ads_switch_.IsOn() &&
            !Properties::GetHelpText(panel.ads_switch_).empty() &&
            Properties::GetHelpText(panel.trackers_switch_).empty() &&
            !panel.blocking_reason_.Text().empty() &&
            panel.counts_.Text() == L"Blocked requests: 3   ·   Ads: 2   ·   Trackers: 2",
        "Page Actions lost independent availability or overlap counts");
    tools.block_ads = tools.allow_ads = true;
    tools.allow_trackers = false;
    panel.UpdateTools(&tools);
    panel.Counts(0, 0, 0);
    Check(panel.ads_switch_.IsOn() && !panel.trackers_switch_.IsOn() &&
              panel.blocking_reason_.Visibility() == Visibility::Collapsed &&
              Properties::GetHelpText(panel.ads_switch_).empty() &&
              panel.model_.ads_count == 0 && panel.model_.tracker_count == 0 &&
              panel.model_.request_count == 0,
          "Updated protection retained a stale allowance, reason or count");
    owner.value.Content(application_host);
    PumpUntil([&] { return application_host.IsLoaded() && !host.IsLoaded(); });
  }

  static void PageConnectionHeader(OwnedWindow& owner,
                                   const Grid& application_host) {
    using Properties = Automation::AutomationProperties;
    SidebarStyle style;
    std::vector<PageAction> actions;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    PageActions panel(style, hwnd);
    panel.Bind(&actions, [](void* context, PageAction action) {
      static_cast<std::vector<PageAction>*>(context)->push_back(action);
    });
    Grid host;
    host.Width(304);
    const wchar_t* origin =
        L"https://subdomain-with-a-very-long-name.example.test:8443";
    PageActionDisplay display{origin, L"Connection is secure", 100, false, true,
                              true};
    PageConnectionDisplay connection{L"connection.secure", L"Encrypted", false,
                                     true, false};
    // Page Actions receives the page before the popover attaches.
    panel.Update(&display, &connection);
    host.Children().Append(panel.panel_);
    owner.value.Content(host);
    PumpUntil(
        [&] {
          return panel.panel_.IsLoaded() && panel.origin_.ActualWidth() > 0;
        },
        "Page Actions header did not mount");
    host.UpdateLayout();
    const auto width = panel.origin_.ActualWidth();
    Check(panel.connection_.ActualWidth() == 28 &&
              std::wstring_view(panel.origin_.Text()).find(L"…") !=
                  std::wstring_view::npos &&
              Properties::GetName(panel.origin_) == origin &&
              panel.certificate_.Visibility() == Visibility::Visible &&
              Properties::GetName(panel.certificate_) == display.security &&
              Properties::GetHelpText(panel.certificate_) ==
                  L"Encrypted View Certificate",
          "Certificate lost its fixed slot, complete origin or status");
    panel.open_ = std::make_shared<int>(0);
    Automation::Peers::ButtonAutomationPeer(panel.certificate_)
        .GetPattern(Automation::Peers::PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    PumpUntil([&] { return !actions.empty(); });
    Check(actions.front() == PageAction::kCertificate,
          "The header button did not request certificate inspection");
    panel.certificate_.Focus(FocusState::Programmatic);
    connection.can_inspect = false;
    panel.Update(&display, &connection);
    host.UpdateLayout();
    Check(panel.certificate_.Visibility() == Visibility::Collapsed &&
              panel.security_.Visibility() == Visibility::Visible &&
              panel.close_.FocusState() != FocusState::Unfocused &&
              panel.origin_.ActualWidth() == width,
          "Losing the certificate moved the host or stranded focus");
    panel.Dismiss();
    PumpUntil([&] { return actions.size() == 2; });
    Check(actions.size() == 2 && actions.back() == PageAction::kDismiss,
          "Dismissal inspected the certificate");
    panel.Close();

    struct Site {
      bool ads = true;
      bool priv = false;
      bool pinned = false;
      std::wstring css = L"body{color:red}";
    } site;
    PageToolBinding binding{
        &site, 7,
        [](void* ctx, uint64_t generation, PageTool command, const wchar_t* key,
           bool enabled, void* output, PageToolVisitor visit) {
          auto& site = *static_cast<Site*>(ctx);
          if (generation != 7)
            return false;
          if (command == PageTool::kAllowAds) {
            site.ads = enabled;
            return true;
          }
          if (command == PageTool::kCSS) {
            site.css = key;
            return true;
          }
          if (command == PageTool::kPin) {
            site.pinned = !site.pinned;
            return true;
          }
          if (command == PageTool::kReadStreaming) {
            Check(!site.priv, "Private page requested streaming information");
            PageToolState info{};
            info.status = L"Playback test status";
            visit(output, &info);
            return true;
          }
          if (command != PageTool::kRead && command != PageTool::kReadPins)
            return false;
          PageToolState snapshot{};
          snapshot.host = L"example.test";
          snapshot.profile = L"Work";
          snapshot.css = site.css.c_str();
          snapshot.status = L"";
          snapshot.blocking = snapshot.styles = !site.priv;
          snapshot.private_page = site.priv;
          snapshot.allow_ads = site.ads;
          snapshot.ads = 7;
          snapshot.trackers = 3;
          snapshot.requests = 8;
          PageToolChoice action{L"ext", L"Example", L"2", site.pinned,
                                true,   nullptr,    0};
          if (!site.priv) {
            snapshot.extensions = &action;
            snapshot.extension_count = 1;
          }
          visit(output, &snapshot);
          return true;
        },
        false};
    PageToolsDisplay tools;
    tools.can_share = tools.can_save = tools.can_print = true;
    tools.blocking = tools.block_ads = tools.block_trackers = true;
    tools.styles = true;
    tools.allow_ads = true;
    panel.Update(&display, &connection, &tools);
    binding.toolbar = true;
    panel.SetTools(&binding);
    binding.toolbar = false;
    panel.SetTools(&binding);
    // Section transitions re-place a real popup relative to its anchor.
    host.Children().Clear();
    panel.Anchor().VerticalAlignment(VerticalAlignment::Top);
    host.Children().Append(panel.Anchor());
    panel.scroll_.MaxHeight(155);
    PumpUntil(
        [&] { return panel.Anchor().IsLoaded() && !panel.panel_.IsLoaded(); },
        "Page Actions anchor did not mount");
    Check(panel.Open(), "Page Actions could not open from the mounted anchor");
    PumpUntil(
        [&] {
          return panel.panel_.IsLoaded() &&
                 panel.scroll_.ScrollableHeight() > 0;
        },
        "Short Page Actions popup did not finish layout");
    Check(
        panel.scroll_.ScrollableHeight() > 0 &&
            panel.icon_.Visibility() == Visibility::Visible &&
            panel.share_.IsEnabled() &&
            panel.appearance_.Visibility() == Visibility::Visible &&
            !panel.reader_button_.IsEnabled() && !panel.picture_.IsEnabled() &&
            !panel.media_.IsEnabled() && panel.ads_switch_.IsOn() &&
            !panel.trackers_switch_.IsOn() &&
            panel.counts_.Text() == L"Blocked requests: 8   ·   Ads: 7   ·   Trackers: 3",
        "A short window lost scrolling, blocking counts or capabilities");
    Check(
        panel.playback_.Visibility() == Visibility::Visible &&
            !panel.playback_.IsExpanded() &&
            Properties::GetName(panel.playback_) == L"Video playback, Chromium",
        "Regular playback summary is missing or opened on its own");
    panel.playback_.IsExpanded(true);
    host.UpdateLayout();
    Check(panel.playback_detail_.Text() == L"Playback test status" &&
              panel.playback_detail_.TextWrapping() == TextWrapping::Wrap &&
              panel.scroll_.ScrollableHeight() > 0 && actions.size() == 2,
          "Playback details lost their status or changed the page");
    panel.PresentTools();
    Check(!panel.playback_.IsExpanded(), "Playback stayed open on reentry");
    panel.ads_switch_.IsOn(false);
    Check(!site.ads, "The site exception was not revoked");
    Check(PageActions::PinLabel(panel.model_.extensions.front(),
                                panel.model_.profile) ==
              L"Pin Example to this Space (“Work” profile)",
          "Pin control does not identify the Space and effective profile");
    panel.RunTool(PageTool::kPin, L"ext");
    Check(panel.ExtensionPins()[0].Visibility() == Visibility::Visible &&
              Properties::GetName(panel.ExtensionPins()[0]) == L"Example, 2",
          "Pinned action did not appear beside the address");
    const PageToolBinding different_profile{&site, 8, binding.perform, true};
    panel.SetTools(&different_profile);
    Check(panel.ExtensionPins()[0].Visibility() == Visibility::Collapsed,
          "An unavailable profile inherited the previous profile’s pin");
    binding.toolbar = true;
    panel.SetTools(&binding);
    binding.toolbar = false;
    Check(panel.ExtensionPins()[0].Visibility() == Visibility::Visible,
          "Returning to the original profile lost its extension pin");
    panel.SetTools(nullptr);
    Check(panel.ExtensionPins()[0].Visibility() == Visibility::Collapsed,
          "A retired toolbar binding retained a pin");
    panel.appearance_.Focus(FocusState::Programmatic);
    panel.ShowSection(PageActions::Section::kAppearance);
    Check(panel.detail_host_.Text() == origin &&
              panel.back_.FocusState() != FocusState::Unfocused,
          "Appearance lost the committed origin or keyboard focus");
    panel.Escape();
    Check(panel.section_ == PageActions::Section::kOverview &&
              actions.size() == 2 &&
              panel.appearance_.FocusState() != FocusState::Unfocused,
          "Escape during entry dismissed the panel or lost the invoker");
    PumpUntil([&] { return !panel.slide_; });
    panel.ShowSection(PageActions::Section::kAppearance);
    PumpUntil([&] { return !panel.slide_; });
    Check(panel.overview_.Visibility() == Visibility::Collapsed &&
              panel.scroll_.ScrollableHeight() > 0 &&
              !panel.transparent_.IsEnabled() &&
              panel.enable_.Visibility() == Visibility::Visible,
          "Appearance lost the global transparency gate or scrolling");
    panel.ShowSection(PageActions::Section::kCSS);
    Check(panel.css_.Text() == L"body{color:red}",
          "The CSS editor lost the stored draft");
    panel.css_.Text(L"body{color:blue}");
    panel.RunTool(PageTool::kCSS, std::wstring(panel.css_.Text()));
    Check(site.css == L"body{color:blue}" &&
              panel.section_ == PageActions::Section::kAppearance,
          "Saving CSS did not return to appearance");
    panel.Escape();
    panel.Escape();
    PumpUntil([&] { return actions.size() == 3; });
    Check(actions.back() == PageAction::kDismiss,
          "Second Escape did not close the panel");
    panel.Close();
    tools = {};
    tools.is_private = site.priv = true;
    tools.muted = tools.can_mute = true;
    panel.Update(&display, &connection, &tools);
    panel.SetTools(&binding);
    panel.PresentTools();
    Check(panel.appearance_.Visibility() == Visibility::Collapsed &&
              panel.playback_.Visibility() == Visibility::Collapsed &&
              panel.playback_detail_.Text().empty() &&
              panel.settings_.Visibility() == Visibility::Collapsed &&
              panel.extensions_.Visibility() == Visibility::Collapsed &&
              !panel.share_.IsEnabled() && panel.media_.IsEnabled() &&
              Properties::GetName(panel.media_) == L"Unmute Tab" &&
              panel.private_note_.Visibility() == Visibility::Visible,
          "Private restrictions disappeared or media targeted the wrong state");
    panel.Close();
    display.insecure = true;
    display.security = L"Connection is not secure";
    connection.symbol = L"connection.insecure";
    connection.detail = L"Avoid sensitive input";
    panel.Update(&display, &connection);
    Check(panel.security_.Text() == icons::FontGlyph(L"connection.insecure") &&
              Properties::GetName(panel.security_) == display.security &&
              Properties::GetHelpText(panel.security_) == connection.detail,
          "Read-only connection status lost its warning or spoken advice");
    const SitePermissionDisplay request{1,        L"https://request.test",
                                        L"",      L"Notifications",
                                        L"Allow", L"Block",
                                        false,    true};
    panel.SetPermission(&request, nullptr);
    panel.Update(&display, &connection);
    Check(
        panel.connection_.Visibility() == Visibility::Collapsed &&
            panel.normal_.Visibility() == Visibility::Collapsed &&
            Properties::GetName(panel.panel_) == L"Site Permission Request" &&
            Properties::GetName(panel.close_) ==
                L"Dismiss Site Permission Request" &&
            unbox_value<hstring>(ToolTipService::GetToolTip(panel.close_)) ==
                Properties::GetName(panel.close_) &&
            Properties::GetName(panel.Anchor()) == L"Site Permission Request" &&
            Properties::GetName(panel.origin_) == L"Site Permission Request" &&
            panel.Anchor().Foreground() == style.accent(),
        "A page update overrode a quiet permission request");
    panel.SetPermission(nullptr, nullptr);
    const PasswordPromptDisplay prompt{2, L"https://request.test", false, true};
    panel.SetPassword(&prompt, nullptr);
    Check(Properties::GetName(panel.panel_) == L"Password Prompt" &&
              Properties::GetName(panel.close_) == L"Dismiss Password Prompt",
          "The password prompt retained the permission action");
    panel.SetPassword(nullptr, nullptr);
    Check(Properties::GetName(panel.panel_) == L"Page Actions panel" &&
              Properties::GetName(panel.close_) == L"Close Page Actions" &&
              Properties::GetName(panel.origin_) == origin &&
              panel.connection_.Visibility() == Visibility::Visible,
          "Permission dismissal did not restore the page origin");
    connection = {L"info.circle", L"", false, false, true};
    display = {
        L"chrome://settings", L"Aven internal page", 100, false, false, false};
    panel.Update(&display, &connection);
    Check(panel.normal_.Visibility() == Visibility::Collapsed &&
              panel.certificate_.Visibility() == Visibility::Collapsed &&
              panel.security_.Text() == icons::FontGlyph(L"info.circle"),
          "Internal information exposed a page action");
    panel.Update(nullptr);
    Check(!panel.Anchor().IsEnabled() && panel.origin_.Text().empty(),
          "Retired page still exposes connection information");
    owner.value.Content(application_host);
    PumpUntil([&] { return !panel.panel_.IsLoaded(); });
  }

  static void TitleBarLayout(OwnedWindow& owner, const Grid& application_host) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT frame{}, client{};
    Check(GetWindowRect(hwnd, &frame) && GetClientRect(hwnd, &client),
          "Title fixture has no measured window/client bounds");
    const double scale = std::max(96u, GetDpiForWindow(hwnd)) / 96.0;
    const double minimum_client =
        BrowserTitleBar::kMinimumWindowWidth -
        (frame.right - frame.left - client.right) / scale;
    const auto caption = owner.value.AppWindow().TitleBar();
    const double reserve =
        std::max(caption.LeftInset(), caption.RightInset()) / scale;
    for (const bool private_window : {false, true}) {
      SidebarStyle style;
      BrowserTitleBar title(style);
      AddressBar address(style);
      std::array<Button, 4> navigation;
      for (auto& button : navigation)
        button = style.MakeButton(L"Title action", true);
      title.SetControls(navigation, address);
      PageActions actions(style, nullptr);
      auto copy_button =
          private_window ? style.MakeCopyLinkButton() : actions.CopyAnchor();
      title.AttachPageActions(
          copy_button, actions.ExtensionStrip(), actions.ReaderAnchor(),
          actions.Anchor(),
          [&](double width) { actions.FitExtensions(width); });
      actions.toolbar_tools_.generation = 1;
      PageActions::ToolModel snapshot;
      snapshot.priv = private_window;
      if (!private_window)
        snapshot.profile = L"Default";
      snapshot.status = L"Open a tab to see extension actions.";
      actions.RenderPins(snapshot);
      actions.RefreshLauncher();
      const auto management =
          private_window ? Visibility::Collapsed : Visibility::Visible;
      Check(actions.ExtensionStrip().Visibility() == Visibility::Visible &&
                actions.launcher_.IsHitTestVisible() &&
                actions.extension_hint_.Text() ==
                    L"Open a tab to see extension actions." &&
                actions.manage_extensions_.Visibility() == management &&
                actions.add_extension_.Visibility() == management,
            "Empty launcher lost its hint or exposed the wrong management "
            "controls");
      actions.toolbar_tools_.generation = 2;
      snapshot.status.clear();
      snapshot.extensions = {{L"one", L"First", L"123456", true, true, {}},
                             {L"two", L"Second", L"", true, true, {}},
                             {L"three", L"Third", L"", true, true, {}}};
      actions.RenderPins(snapshot);
      actions.ReaderAnchor().Visibility(Visibility::Visible);
      if (!private_window)
        actions.SetCopy(true);
      address.Update(L"https://example.invalid/long/address/that/must/truncate",
                     false);
      Grid host;
      host.HorizontalAlignment(HorizontalAlignment::Left);
      host.VerticalAlignment(VerticalAlignment::Top);
      host.Children().Append(title.Root());
      owner.value.Content(host);
      PumpUntil([&] { return title.Root().IsLoaded(); });
      for (const double width : {minimum_client, 820.0, 1240.0}) {
        for (const bool captions_left : {false, true}) {
          const double left = captions_left ? reserve : 0;
          const double right = captions_left ? 0 : reserve;
          for (const double height : {32.0, 48.0}) {
            host.Width(width);
            host.Height(height);
            title.Layout(width, left, right, height, 320, width);
            host.UpdateLayout();
            const auto regions = title.ControlRegions(host, 1);
            Check(regions.size() == 10 + actions.extension_capacity_,
                  "Compact title lost an interactive control region");
            const auto controls = title.Controls();
            const auto bounds = [&](const FrameworkElement& control) {
              return control.TransformToVisual(host).TransformBounds(
                  {0, 0, static_cast<float>(control.ActualWidth()),
                   static_cast<float>(control.ActualHeight())});
            };
            const double rounding = 1 / scale;
            for (const auto& control : controls) {
              if (control.Visibility() != Visibility::Visible)
                continue;
              const auto rect = bounds(control);
              Check(rect.Width > 0 && std::abs(rect.Height - 28) <= rounding &&
                        rect.X >= left - rounding && rect.Y >= -rounding &&
                        rect.X + rect.Width <= width - right + rounding &&
                        rect.Y + rect.Height <= height + rounding,
                    "Title control clips native captions or the compact row");
            }
            const auto label = address.Control().Content().as<Grid>();
            const auto text = label.Children().GetAt(1).as<TextBlock>();
            const auto line = bounds(text);
            const auto area = bounds(address.Control());
            Check(text.TextLineBounds() == TextLineBounds::Tight &&
                      std::abs(line.Y + line.Height / 2 - area.Y -
                               area.Height / 2) <= rounding,
                  "Address line lost vertical centering");
            const auto icon = copy_button.Content().as<FontIcon>();
            Check(icon.Glyph() == icons::FontGlyph(L"link") &&
                      icon.FontSize() == 16,
                  "Copy Link must use the regular shared link icon");
            const auto back = bounds(controls[2]);
            const auto reload = bounds(controls[4]);
            const auto field = bounds(controls[5]);
            Check(field.X >= reload.X + reload.Width + 12 - rounding &&
                      field.Width >= 40 - rounding &&
                      field.Width <= 240 + rounding,
                  "Compact address or navigation separation was lost");
            const auto copy = bounds(copy_button);
            double edge = field.X + field.Width;
            for (const auto& pin : actions.ExtensionPins()) {
              if (pin.Visibility() != Visibility::Visible)
                continue;
              const auto rect = bounds(pin);
              Check(std::abs(rect.X - edge) <= rounding &&
                        pin.TabIndex() < actions.ReaderAnchor().TabIndex(),
                    "Extension should precede Reader");
              edge = rect.X + rect.Width;
            }
            const auto launcher = bounds(actions.launcher_);
            Check(std::abs(launcher.X - edge) <= rounding &&
                      actions.launcher_.TabIndex() <
                          actions.ReaderAnchor().TabIndex(),
                  "Launcher lost its slot");
            actions.hovered_extensions_ = true;
            actions.RevealLauncher();
            host.UpdateLayout();
            Check(actions.launcher_.IsHitTestVisible() &&
                      bounds(actions.launcher_).X == launcher.X &&
                      bounds(controls[2]).X == back.X,
                  "Hover moved navigation or launcher");
            actions.hovered_extensions_ = false;
            actions.RevealLauncher();
            edge = launcher.X + launcher.Width;
            const auto reader = bounds(actions.ReaderAnchor());
            Check(std::abs(reader.X - edge) <= rounding,
                  "Reader lost its slot before Copy Link");
            edge = reader.X + reader.Width;
            const auto anchor = bounds(actions.Anchor());
            Check(
                std::abs(copy.X - edge - 4) <= rounding &&
                    std::abs(anchor.X - copy.X - copy.Width - 4) <= rounding &&
                    controls[controls.size() - 2] == copy_button,
                "Address/Copy Link/Page Actions order changed");
            if (width == 1240 && !captions_left)
              Check(std::abs(back.X - 320) <= rounding,
                    "Wide title navigation is not aligned to the page");
            for (size_t i = 0; i < controls.size(); ++i)
              Check(controls[i].TabIndex() == static_cast<int>(i),
                    "Title keyboard order differs from visual order");
            address.Update(L"Search or Enter URL…", false);
            host.UpdateLayout();
            const auto empty = bounds(address.Control());
            Check(empty.Width == field.Width && empty.X == field.X &&
                      address.Control().IsHitTestVisible(),
                  "Empty address changed the layout or disabled input");
            for (const auto x : {empty.X + 1, empty.X + empty.Width - 1}) {
              const Windows::Foundation::Point point{
                  x, empty.Y + empty.Height / 2};
              Check(VisualTreeHelper::FindElementsInHostCoordinates(
                        point, address.Control(), false)
                        .First()
                        .HasCurrent(),
                    "An edge of the empty field missed the address button");
            }
            address.Update(L"http://example.test", true);
            host.UpdateLayout();
            Check(bounds(address.Control()).Width == field.Width,
                  "A connection change moved the address field");
            const auto group =
                address.Root().Parent().as<Grid>().Parent().as<Grid>();
            Check(group.ColumnDefinitions().Size() == 3 &&
                      group.Children().Size() == 3,
                  "Address group retains an extra private identity slot");
          }
        }
      }
      owner.value.Content(application_host);
      PumpUntil([&] { return !title.Root().IsLoaded(); });
    }
  }

  static void LibraryViewportBounds(OwnedWindow& owner,
                                    const Grid& application_host) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    RECT client{};
    Check(GetClientRect(hwnd, &client),
          "Viewport fixture has no client bounds");
    const double scale = std::max(96u, GetDpiForWindow(hwnd)) / 96.0;
    const double width = client.right / scale, height = client.bottom / scale;
    for (const bool right : {false, true}) {
      for (const bool shown : {false, true}) {
        struct Layouts {
          std::array<int, 4> bounds{};
          unsigned calls = 0;
          bool visible = false;
          bool fail_library_layout = false;
          bool dismiss_command_query = false;
          AvenView* view = nullptr;
        } observed;
        UiCallbacks callbacks{};
        callbacks.context = &observed;
        callbacks.layout = [](void* context, int x, int y, int width,
                              int height, bool visible) {
          auto& current = *static_cast<Layouts*>(context);
          if (current.fail_library_layout && !visible) {
            current.fail_library_layout = false;
            throw hresult_error(E_ABORT);
          }
          current.bounds = {x, y, width, height};
          current.visible = visible;
          ++current.calls;
        };
        callbacks.action = [](void*, Action, size_t) {};
        callbacks.command_results = [](void* context, const wchar_t*, int, bool,
                                       void*, CommandResults) {
          auto& current = *static_cast<Layouts*>(context);
          if (current.dismiss_command_query) {
            current.dismiss_command_query = false;
            current.view->command_bar_.Dismiss(false, false);
          }
        };
        AvenView view(callbacks, hwnd, false, false, false);
        observed.view = &view;
        view.ConfigureRegularWindow(right, shown);
        view.Update(nullptr, 0, L"Fixture", false, false, false, true);
        owner.value.Content(view.Root());
        view.Resize(width, height, 0);
        view.ReopenArchiveStatus(L"Fixture status");
        PumpUntil([&] { return view.Root().IsLoaded(); });
        observed.dismiss_command_query = true;
        view.OpenCommandBar(false, L"Interrupted command", hwnd);
        Check(!observed.dismiss_command_query &&
                  !view.command_bar_.presented() &&
                  !view.command_bar_.covers_page() &&
                  view.command_bar_.Root().Children().Size() == 1 &&
                  view.command_bar_.Root().Children().GetAt(0).Visibility() ==
                      Visibility::Collapsed &&
                  view.browsing_.IsHitTestVisible(),
              "Reentrant command dismissal resurrected UI or blocked browsing");
        view.OpenCommandBar(false, L"Ordinary command", hwnd);
        Check(
            view.command_bar_.presented() && !view.browsing_.IsHitTestVisible(),
            "Presented command UI admitted browsing input");
        view.command_bar_.Dismiss(true, false);
        Check(!view.command_bar_.presented() &&
                  !view.command_bar_.covers_page() &&
                  view.browsing_.IsHitTestVisible(),
              "Command dismissal waited for the dimmer to release input");
        view.command_bar_.FinishClosingForMenu();
        view.Resize(width, height, 0);
        Check(view.browsing_.IsHitTestVisible(),
              "Retired command UI retained browsing input authority");
        observed.fail_library_layout = true;
        Check(!view.OpenDownloadLibrary() && !observed.fail_library_layout &&
                  !view.library_.open() && !view.library_.presented() &&
                  !view.library_.Root().IsHitTestVisible() &&
                  !view.library_.search_focus_ticket_ &&
                  view.browsing_.IsHitTestVisible(),
              "Failed Library opening retained temporary input authority");
        if (SidebarAnimationsEnabled()) {
          bool interrupted = false;
          auto canceled = view.library_.Root().LayoutUpdated(
              auto_revoke, [&](auto&&, auto&&) {
                if (!interrupted && view.library_.open() &&
                    !view.library_.motion_) {
                  interrupted = true;
                  view.CloseLibrary(false);
                }
              });
          const bool opened = view.OpenDownloadLibrary();
          canceled.revoke();
          Check(interrupted && !opened && !view.library_.open() &&
                    view.browsing_.IsHitTestVisible(),
                "Interrupted Library opening stranded browsing input");
          view.library_.SettleMotion();
        }
        view.SetBrowsingInputBlocked(true);
        view.CloseLibrary(false);
        Check(view.browsing_.IsHitTestVisible(),
              "Closing an already absent Library retained a stale input block");
        const auto before = observed.bounds;
        Grid drawer{nullptr};
        TextBlock status{nullptr};
        for (const auto& child : view.Root().Children()) {
          if (Automation::AutomationProperties::GetName(child) == L"Library")
            drawer = child.as<Grid>();
          if (const auto text = child.try_as<TextBlock>();
              text && text.Text() == L"Fixture status")
            status = text;
        }
        Check(status && status.Visibility() == Visibility::Visible,
              "Browsing fixture lost its visible reopen status");
        Check(drawer && view.OpenDownloadLibrary() &&
                  !view.browsing_.IsHitTestVisible() &&
                  observed.bounds == before && !observed.visible &&
                  status.Visibility() == Visibility::Collapsed,
              "Library entry changed the viewport or revealed reopen status");
        const auto opening_calls = observed.calls;
        bool frame = false;
        auto rendered = CompositionTarget::Rendering(
            auto_revoke, [&](auto&&, auto&&) { frame = true; });
        PumpUntil([&] { return frame; });
        rendered.revoke();
        Check(observed.calls == opening_calls && observed.bounds == before,
              "Library animation published a per-frame native layout");
        view.SelectLibrarySection(LibrarySection::kMedia, L"");
        Check(observed.bounds == before,
              "Library section selection changed the browsing viewport");
        view.Resize(width - 40, height - 30, 0);
        const auto resized = observed.bounds;
        Check(resized != before,
              "Window resize did not update the ordinary browsing viewport");
        view.CloseLibrary(false);
        Check(observed.bounds == resized && observed.visible &&
                  view.browsing_.IsHitTestVisible() &&
                  status.Visibility() == Visibility::Visible,
              "Library return changed the viewport or hid reopen status");
        const auto closing_calls = observed.calls;
        PumpUntil([&] { return drawer.Visibility() == Visibility::Collapsed; });
        Check(observed.calls == closing_calls && observed.bounds == resized,
              "Library completion published a new native viewport rectangle");
        Check(view.OpenDownloadLibrary() && !view.browsing_.IsHitTestVisible(),
              "Library could not reopen after retiring its input authority");
        view.CloseLibrary(false);
        Check(view.browsing_.IsHitTestVisible(),
              "Reopened Library did not return browsing input");
        owner.value.Content(application_host);
        PumpUntil([&] { return !view.Root().IsLoaded(); });
      }
    }
  }

  static void MediaPresentationControls(
      OwnedWindow& owner,
      const Grid& application_host,
      const std::function<void(HWND, const char*)>& capture) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SidebarStyle style;
    unsigned queries = 0, actions = 0;
    struct Calls {
      unsigned* queries;
      unsigned* actions;
    } calls{&queries, &actions};
    LibraryView library(style);
    library.Bind(&queries, [](void*, ArchiveAction, const wchar_t*) {});
    library.BindDownloads(&queries, [](void*, DownloadLibraryAction,
                                       const wchar_t*) { return true; });
    library.BindMediaPanel(
        hwnd, &calls,
        [](void* context, MediaPanelAction action, uint64_t, const wchar_t*) {
          auto& calls = *static_cast<Calls*>(context);
          if (action == MediaPanelAction::kQuery)
            ++*calls.queries;
          else
            ++*calls.actions;
          // Synthetic callbacks never read clipboard contents or open a file.
          return action == MediaPanelAction::kQuery;
        },
        [] {});
    Grid scene, viewport;
    scene.Children().Append(viewport);
    viewport.HorizontalAlignment(HorizontalAlignment::Left);
    viewport.Children().Append(library.Root());
    owner.value.Content(scene);
    const auto theme = [&](bool dark) {
      const Windows::UI::Color surface =
          dark ? Windows::UI::Color{255, 30, 30, 30}
               : Windows::UI::Color{255, 248, 248, 248};
      scene.Background(Brush(surface));  // Opaque synthetic capture backdrop.
      scene.RequestedTheme(dark ? ElementTheme::Dark : ElementTheme::Light);
      style.Apply(dark ? Windows::UI::Color{255, 238, 238, 238}
                       : Windows::UI::Color{255, 24, 24, 24},
                  false);
      library.ApplyTheme(surface);
    };
    const auto layout = [&](double width) {
      viewport.Width(width);
      library.Layout(width, 0);
      scene.UpdateLayout();
    };
    std::vector<DependencyObject> nodes;
    std::function<void(const DependencyObject&)> visit;
    visit = [&](const DependencyObject& item) {
      nodes.push_back(item);
      for (int i = 0; i < VisualTreeHelper::GetChildrenCount(item); ++i)
        visit(VisualTreeHelper::GetChild(item, i));
    };
    const auto scan = [&] {
      scene.UpdateLayout();
      nodes.clear();
      visit(library.Root());
    };
    const auto visible = [&](DependencyObject item) {
      while (item) {
        if (const auto ui = item.try_as<UIElement>();
            ui && ui.Visibility() != Visibility::Visible)
          return false;
        if (item == library.Root())
          return true;
        item = VisualTreeHelper::GetParent(item);
      }
      return false;
    };
    const auto text = [&](const wchar_t* value) {
      TextBlock found{nullptr};
      for (const auto& item : nodes)
        if (const auto label = item.try_as<TextBlock>();
            label && label.Text() == value && visible(label)) {
          Check(!found, "Media fixture has duplicate visible state text");
          found = label;
        }
      return found;
    };
    const auto button = [&](const wchar_t* name) {
      Button found{nullptr};
      for (const auto& item : nodes)
        if (const auto value = item.try_as<Button>();
            value && Automation::AutomationProperties::GetName(value) == name)
          found = value;
      return found;
    };
    const auto bounds = [&](const FrameworkElement& element) {
      return element.TransformToVisual(scene).TransformBounds(
          {0, 0, static_cast<float>(element.ActualWidth()),
           static_cast<float>(element.ActualHeight())});
    };
    theme(false);
    layout(820);
    Check(library.Open(false, 420, hwnd, LibrarySection::kMedia),
          "Synthetic Media presentation did not open");
    library.UpdateMediaPanel(nullptr, 0, false, false, false, false, L"");
    PumpUntil(
        [&] {
          scan();
          return library.Root().IsLoaded() && library.Root().Opacity() == 1 &&
                 text(L"Copy text, images or files") &&
                 text(L"No recent media");
        },
        "Synthetic empty Media did not mount");
    TextBox search{nullptr};
    for (const auto& item : nodes)
      if (const auto field = item.try_as<TextBox>();
          field && Automation::AutomationProperties::GetName(field) ==
                       L"Search Media & Clipboard")
        search = field;
    Check(!!search, "Media search field is unavailable");
    const auto search_parent = VisualTreeHelper::GetParent(search).as<Grid>();
    const auto clips =
        VisualTreeHelper::GetParent(text(L"Copy text, images or files"))
            .as<Border>();
    const auto files =
        VisualTreeHelper::GetParent(text(L"No recent media")).as<Border>();
    Check(!text(L"Pictures, Videos, Music & Aven Downloads") &&
              !text(L"This session only. Temporary items disappear after 2 "
                    L"minutes."),
          "Ordinary Media details still appear as body paragraphs");
    const auto options = button(L"Clipboard History Options");
    const auto refresh = button(L"Refresh Media Folders");
    Check(
        options && refresh &&
            Automation::AutomationProperties::GetHelpText(options).size() >
                40 &&
            ToolTipService::GetToolTip(options) &&
            std::wstring(
                Automation::AutomationProperties::GetHelpText(refresh).c_str())
                    .find(L"Pictures, Videos, Music and Aven Downloads") !=
                std::wstring::npos &&
            ToolTipService::GetToolTip(refresh),
        "Media option/source details lost their named accessible controls");
    const std::wstring limits(
        Automation::AutomationProperties::GetHelpText(refresh).c_str());
    const auto file_status = [&] {
      return Automation::AutomationProperties::GetItemStatus(refresh);
    };
    Check(limits.find(L"50,000") != std::wstring::npos &&
              limits.find(L"2,000") != std::wstring::npos &&
              limits.find(L"500 Aven downloads") != std::wstring::npos &&
              file_status() == L"No recent media",
          "Media scan limits or empty result unavailable to automation");
    const auto settle = [&] {
      PumpUntil(
          [&] {
            return !library.motion_ && !library.section_motion_ &&
                   !library.outgoing_motion_;
          },
          "Synthetic Media layout did not settle before observation");
      scan();
    };
    const auto aligned = [&] {
      settle();
      const auto field = bounds(search);
      Check(search_parent.Margin().Left == 12 &&
                search_parent.Margin().Right == 12 &&
                search_parent.Margin().Top == 12,
            "Shared Library search retained the former inset");
      for (const auto& box : {clips, files}) {
        const auto frame = bounds(box);
        const auto padding = box.Padding();
        const auto radius = box.CornerRadius();
        const auto empty_text = box.Child().as<TextBlock>();
        std::printf(
            "MEDIA_EMPTY_DIAG box=%s search_x=%.17g search_width=%.17g "
            "box_x=%.17g box_width=%.17g min_height=%.17g height=%.17g "
            "padding=%.17g,%.17g,%.17g,%.17g "
            "radius=%.17g,%.17g,%.17g,%.17g "
            "brush=%p expected_brush=%p brush_same=%d hit_test=%d "
            "control=%d wrap=%u expected_wrap=%u selectable=%d ax=%u raw_ax=%u "
            "header_width=%.17g column_spacing=%.17g filter_visible=%d "
            "filter_width=%.17g clocks=%d,%d,%d\n",
            box == clips ? "clipboard" : "files", double(field.X),
            double(field.Width), double(frame.X), double(frame.Width),
            box.MinHeight(), box.ActualHeight(), padding.Left, padding.Top,
            padding.Right, padding.Bottom, radius.TopLeft, radius.TopRight,
            radius.BottomRight, radius.BottomLeft,
            static_cast<void*>(get_abi(box.Background())),
            static_cast<void*>(get_abi(style.empty_essentials())),
            int(box.Background() == style.empty_essentials()),
            int(box.IsHitTestVisible()), int(bool(box.try_as<Control>())),
            unsigned(empty_text.TextWrapping()), unsigned(TextWrapping::Wrap),
            int(empty_text.IsTextSelectionEnabled()),
            unsigned(Automation::AutomationProperties::GetAccessibilityView(
                empty_text)),
            unsigned(Automation::Peers::AccessibilityView::Raw),
            search_parent.ActualWidth(), search_parent.ColumnSpacing(),
            int(library.filter_button_.Visibility() == Visibility::Visible),
            library.filter_button_.ActualWidth(), int(bool(library.motion_)),
            int(bool(library.section_motion_)),
            int(bool(library.outgoing_motion_)));
      }
      std::fflush(stdout);
      for (const auto& box : {clips, files}) {
        const auto frame = bounds(box);
        Check(std::abs(frame.X - field.X) < 1e-3 &&
                  std::abs(frame.Width - field.Width) < 1e-3 &&
                  box.MinHeight() == 72 && box.ActualHeight() >= 72 &&
                  box.Padding().Left == 12 && box.Padding().Top == 12 &&
                  box.CornerRadius().TopLeft == 12 &&
                  box.Background() == style.empty_essentials() &&
                  !box.IsHitTestVisible() && !box.try_as<Control>() &&
                  box.Child().as<TextBlock>().TextWrapping() ==
                      TextWrapping::Wrap &&
                  !box.Child().as<TextBlock>().IsTextSelectionEnabled() &&
                  Automation::AutomationProperties::GetAccessibilityView(
                      box.Child()) != Automation::Peers::AccessibilityView::Raw,
              "Media empty box lost alignment, tonal wrapping space or static "
              "role");
      }
      Check(std::abs(bounds(text(L"Clipboard")).X - field.X) < 1e-3 &&
                std::abs(bounds(options).X + bounds(options).Width - field.X -
                         field.Width) < 1e-3,
            "Media heading/actions do not align with search");
    };
    const auto record = [&](const char* name) {
      settle();
      if (capture)
        capture(hwnd, name);
    };
    aligned();
    record("media-empty-light-wide");
    theme(true);
    aligned();
    record("media-empty-dark-wide");
    layout(526);
    aligned();
    record("media-empty-dark-narrow");
    const auto slider = library.media_resize_;
    Check(slider.Minimum() == 240 && slider.Maximum() == 240 &&
              slider.Value() == 240 &&
              Automation::AutomationProperties::GetItemStatus(slider) ==
                  L"240 effective pixels wide",
          "Narrow Media slider advertised an unavailable range");
    library.UpdateMediaPanel(nullptr, 0, true, false, false, false, L"");
    scan();
    Check(text(L"Loading media…") &&
              files.Visibility() == Visibility::Visible &&
              !refresh.IsEnabled() && file_status() == L"Loading media…",
          "Loading media hid its quiet state or left refresh active");
    library.UpdateMediaPanel(nullptr, 0, false, true, false, false, L"");
    scan();
    Check(text(L"No clipboard items") &&
              text(L"Clipboard history is paused.") &&
              !text(L"Copy text, images or files") && options.IsEnabled(),
          "Paused empty history still promises active collection");
    record("media-paused-dark-narrow");
    library.UpdateMediaPanel(nullptr, 0, false, false, false, true, L"");
    scan();
    const auto private_text =
        text(L"Clipboard history is unavailable in private windows.");
    Check(private_text && !text(L"Copy text, images or files") &&
              !options.IsEnabled() && clips.ActualHeight() >= 72 &&
              clips.ActualHeight() >= private_text.ActualHeight() + 24,
          "Private Media promises clipboard collection or enables its options");
    record("media-private-dark-narrow");
    const auto query_before = queries;
    search.Text(L"missing-fixture");
    PumpUntil([&] { return queries > query_before; },
              "Media text change did not reach its synthetic query callback");
    library.UpdateMediaPanel(nullptr, 0, false, false, false, false, L"");
    PumpUntil(
        [&] {
          scan();
          return queries > 0 && text(L"No clipboard matches") &&
                 text(L"No matching files");
        },
        "Media search did not retain both concise no-match states");
    aligned();
    record("media-search-dark-narrow");
    const auto clear_before = queries;
    search.Text(L"");
    PumpUntil([&] { return queries > clear_before; },
              "Media query clear did not reach its synthetic callback");
    theme(false);
    layout(820);
    Check(!library.motion_ && slider.Value() == 420 &&
              slider.Maximum() == 534 &&
              library.PageInsets(320, 0).first == 426,
          "A narrow window replaced the preferred Media width");
    slider.Value(slider.Value() + slider.SmallChange());
    Check(!library.motion_ && slider.Value() == 440 &&
              library.PageInsets(320, 0).first == 446 &&
              library.Root().Width() == 446,
          "Media keyboard adjustment lagged behind the page boundary");
    layout(650);
    Check(!library.motion_ && slider.Value() == 364 &&
              library.PageInsets(320, 0).first == 370 &&
              library.Root().Width() == 370,
          "A window resize left Media hanging over the page");
    library.BeginMediaResize();
    library.DragMediaResize(-20);
    Check(!library.motion_ && slider.Value() == 344 &&
              library.PageInsets(320, 0).first == 350 &&
              library.Root().Width() == 350,
          "Media drag did not start at the currently visible boundary");
    layout(820);
    library.DragMediaResize(20);
    Check(slider.Value() == 344 && !library.media_resize_start_,
          "Interrupted drag changed the new Media layout");
    slider.Value(420);
    const double now = static_cast<double>(std::time(nullptr));
    const MediaPanelRow rows[] = {
        {101, L"Synthetic clip", L"Clipboard", L"text", now, 0, true, false},
        {102, L"synthetic-image.png", L"Fixture Media", L"image", now, 0, false,
         true}};
    library.UpdateMediaPanel(rows, 2, false, false, true, false, L"");
    scan();
    const auto clip = button(L"Paste Synthetic clip");
    const auto file = button(L"Preview synthetic-image.png");
    Check(clip && file && visible(clip) && visible(file) &&
              clips.Visibility() == Visibility::Collapsed &&
              files.Visibility() == Visibility::Collapsed &&
              file_status() == L"1 media file",
          "Populated Media retained empty boxes or lost its cards");
    library.UpdateMediaPanel(rows, 2, false, false, true, false, L"");
    scan();
    Check(button(L"Paste Synthetic clip") == clip &&
              button(L"Preview synthetic-image.png") == file,
          "Media refresh replaced retained populated card controls");
    record("media-populated-light-wide");
    library.UpdateMediaPanel(nullptr, 0, false, false, false, false,
                             L"Could not read synthetic media folder.");
    scan();
    Check(text(L"Could not read synthetic media folder.") &&
              text(L"No available media") && !text(L"No recent media") &&
              file_status() ==
                  L"No available media. Could not read synthetic media folder.",
          "Actionable Media notice was suppressed or moved into help");
    record("media-error-light-wide");
    search.Text(L"retained-query");
    PumpUntil([&] { return library.last_search_text_ == L"retained-query"; });
    library.UpdateMediaPanel(nullptr, 0, true, false, false, false, L"");
    library.UpdateMediaPanel(nullptr, 0, false, false, false, false,
                             L"Couldn’t read Videos.");
    Check(search.Text() == L"retained-query" &&
              file_status() ==
                  L"No matches in available files. Couldn’t read Videos.",
          "Scan completion replaced the Media draft or hid a partial search");
    library.BeginMediaResize();
    for (const auto section :
         {LibrarySection::kDownloads, LibrarySection::kArchive,
          LibrarySection::kMedia}) {
      library.SelectSection(section, L"retained-query");
      settle();
      Check(
          search.Parent() == search_parent &&
              search.Text() == L"retained-query" &&
              search_parent.Margin().Left == 12 &&
              search_parent.Margin().Right == 12 &&
              search_parent.Margin().Top == 12,
          "Library section changed its cached search field/query/shared inset");
    }
    library.DragMediaResize(40);
    Check(!library.media_resize_start_ && slider.Value() == 420,
          "A retired section kept an active Media resize gesture");
    library.BeginMediaResize();
    library.Close();
    Check(!library.media_resize_start_ && !library.Root().IsHitTestVisible(),
          "Closing Media retained an interactive resize boundary");
    Check(library.Open(false, 320, hwnd, LibrarySection::kMedia),
          "Interrupted Media close could not reopen");
    layout(820);
    search.Text(L"during-open");
    library.UpdateMediaPanel(nullptr, 0, true, false, false, false, L"");
    slider.Value(400);
    Check(!library.motion_ && library.PageInsets(320, 0).first == 406 &&
              library.Root().Width() == 406 &&
              library.Root().IsHitTestVisible() &&
              search.Text() == L"during-open",
          "Media reversal interrupted the draft or detached the page edge");
    library.AbortOpen();
    // The collapsed drawer disables its entire input subtree. Check the
    // inherited enabled state once the same control has a live parent again.
    Check(file_status().empty() && !refresh.IsEnabled(),
          "A retired Media panel retained its status or allowed input");
    Check(library.Open(false, 320, hwnd, LibrarySection::kMedia) &&
              file_status().empty() && refresh.IsEnabled(),
          "Reopened Media retained a previous scan's pending state");
    library.AbortOpen();
    owner.value.Content(application_host);
    PumpUntil([&] { return !scene.IsLoaded(); });
    std::puts(
        "sidebar_component=media_quiet_states_alignment_and_search_checked");
  }

  static void LibrarySearchHandoff(OwnedWindow& owner,
                                   const Grid& application_host) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SidebarStyle style;
    bool observe_close = false;
    std::vector<double> close_insets;
    struct Queries {
      unsigned archive = 0, downloads = 0, media = 0;
      bool accept_close = false;
      unsigned close_begins = 0, close_ends = 0;
      uint64_t close_token = 0, last_close_token = 0;
    } queries;
    LibraryView library(style);
    library.Bind(&queries,
                 [](void* context, ArchiveAction action, const wchar_t*) {
                   if (action == ArchiveAction::kSearch)
                     ++static_cast<Queries*>(context)->archive;
                 });
    library.BindDownloads(
        &queries,
        [](void* context, DownloadLibraryAction action, const wchar_t*) {
          if (action == DownloadLibraryAction::kSearch)
            ++static_cast<Queries*>(context)->downloads;
          return true;
        });
    library.BindMediaPanel(
        hwnd, &queries,
        [](void* context, MediaPanelAction action, uint64_t token,
           const wchar_t*) {
          auto& state = *static_cast<Queries*>(context);
          if (action == MediaPanelAction::kQuery)
            ++state.media;
          if (action == MediaPanelAction::kPageCloseBegin) {
            ++state.close_begins;
            if (state.accept_close)
              state.close_token = state.last_close_token = token;
            return state.accept_close;
          }
          if (action == MediaPanelAction::kPageCloseEnd) {
            Check(token == state.close_token,
                  "Media close released a different transition token");
            ++state.close_ends;
            state.close_token = 0;
          }
          return true;
        },
        [&] {
          if (observe_close)
            close_insets.push_back(library.PageInsets(320, 0).first);
        });
    library.BindSpacesManager(
        hwnd, &queries,
        [](void*, const SpacesManagerRequest&) { return false; },
        [](void*, uint64_t, const SpaceStyleDisplay&) { return false; });
    SpacesManagerProfile profile{"motion-profile", L"Motion Profile", L""};
    std::array<SpacesManagerRow, 4> rows{};
    const char* ids[] = {"essential-a", "essential-b", "pin", "tab"};
    for (size_t index = 0; index < rows.size(); ++index) {
      auto& row = rows[index];
      row.display = {index < 2    ? SidebarRowKind::kEssential
                     : index == 2 ? SidebarRowKind::kPin
                                  : SidebarRowKind::kRegular,
                     ids[index],
                     L"Motion Row",
                     L"",
                     false,
                     false,
                     index < 3,
                     profile.id};
      row.ticket = 12 + index;
      row.folder_id = "";
      row.url = row.pinned_url = L"https://motion.example.test/";
      row.website_profile = "";
    }
    SpacesManagerColumn column{};
    column.id = "motion-space";
    column.profile_id = profile.id;
    column.name = L"Motion Space";
    column.symbol = L"circle.fill";
    column.profile_name = profile.name;
    column.tint = L"";
    column.selected = true;
    column.ticket = 11;
    column.capabilities =
        SpacesManagerCapability(SpacesManagerAction::kEditSpace);
    column.style = {column.id, column.name, column.symbol, column.tint};
    column.rows = rows.data();
    column.row_count = rows.size();
    column.profiles = &profile;
    column.profile_count = 1;
    Check(library.UpdateSpacesManager(&column, 1, &profile, 1, {}, {}, L""),
          "Library handoff manager fixture was refused");
    Grid host;
    host.Children().Append(library.Root());
    owner.value.Content(host);
    const auto restore = [&] {
      owner.value.Content(application_host);
      PumpUntil(
          [&] { return application_host.IsLoaded() && !host.IsLoaded(); });
    };
    const auto drain_queries = [&] {
      const auto drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [drained] { *drained = true; }),
            "Library query publication barrier was refused");
      PumpUntil([&] { return *drained; });
    };
    try {
      library.Layout(900, 40);
      PumpUntil([&] { return library.Root().XamlRoot() != nullptr; });
      const auto search = library.search_;
      for (const auto section :
           {LibrarySection::kDownloads, LibrarySection::kArchive,
            LibrarySection::kMedia}) {
        queries = {};
        library.Open(false, 320, hwnd, LibrarySection::kSpaces);
        PumpUntil([&] { return !library.motion_; });
        drain_queries();
        Check(queries.archive == 0 && queries.downloads == 0 &&
                  queries.media == 0,
              "Programmatic Spaces entry emitted a search command");
        library.Root().UpdateLayout();
        auto& card = *library.spaces_manager_.entries_.at(column.id);
        PumpUntil(
            [&] { return card.edit.FocusState() != FocusState::Unfocused; },
            "Spaces did not focus the selected column's mounted Edit button");
        const auto row = card.sidebar->RowRoot("pin");
        const auto transitions = card.sidebar->rows_.ChildrenTransitions();
        const auto essential_transitions =
            card.sidebar->essentials_.ChildrenTransitions();
        const auto before = row.TransformToVisual(card.root).TransformPoint({});
        Check(library.search_header_.Visibility() == Visibility::Collapsed,
              "Spaces exposed the shared Library search editor");
        library.SelectSection(section, L"fixture");
        library.Root().UpdateLayout();
        const auto started = GetTickCount64();
        PumpUntil([&] { return GetTickCount64() - started >= 60; });
        const auto after = row.TransformToVisual(card.root).TransformPoint({});
        std::printf(
            "library_handoff section=%u pin_before=%.3f,%.3f "
            "pin_after=%.3f,%.3f transitions=%u search_opacity=%.3f "
            "elapsed=%llu clocks=%u,%u,%u\n",
            static_cast<unsigned>(section), before.X, before.Y, after.X,
            after.Y, card.sidebar->rows_.ChildrenTransitions().Size(),
            search.Opacity(),
            static_cast<unsigned long long>(GetTickCount64() - started),
            static_cast<unsigned>(!!library.motion_),
            static_cast<unsigned>(!!library.section_motion_),
            static_cast<unsigned>(!!library.outgoing_motion_));
        Check(std::abs(before.X - after.X) < 0.5 &&
                  std::abs(before.Y - after.Y) < 0.5,
              "Outgoing Spaces rows moved inside their retained card");
        Check(!card.sidebar->rows_.ChildrenTransitions().Size() &&
                  !card.sidebar->essentials_.ChildrenTransitions().Size(),
              "Outgoing Spaces retained a second, nested row transition");
        Check(library.search_ == search && search.Opacity() == 1 &&
                  library.filter_button_.Opacity() == 1 &&
                  library.search_header_.Visibility() == Visibility::Visible &&
                  search.Parent() == library.search_header_ &&
                  library.search_header_.Parent() == library.panel_ &&
                  search.ActualWidth() > 0 && search.IsHitTestVisible() &&
                  search.IsEnabled() && search.IsTabStop(),
              "Leaving Spaces lost its visible, usable shared search editor");
        drain_queries();
        Check(
            queries.archive == 0 && queries.downloads == 0 &&
                queries.media == 0,
            "Programmatic Library query publication emitted a search command");
        search.Text(L"typed fixture");
        PumpUntil([&] {
          return queries.archive + queries.downloads + queries.media != 0;
        });
        drain_queries();
        Check(
            queries.archive == (section == LibrarySection::kArchive) &&
                queries.downloads == (section == LibrarySection::kDownloads) &&
                queries.media == (section == LibrarySection::kMedia),
            "Shared Library search did not dispatch to its current section");
        PumpUntil(
            [&] { return !library.outgoing_ && !library.section_motion_; });
        ClearLibrarySearch(library.search_field_);
        drain_queries();
        Check(queries.archive == 2 * (section == LibrarySection::kArchive) &&
                  queries.downloads ==
                      2 * (section == LibrarySection::kDownloads) &&
                  queries.media == 2 * (section == LibrarySection::kMedia),
              "Clear Search did not dispatch once to the current section");
        Check(card.sidebar->rows_.ChildrenTransitions() == transitions &&
                  card.sidebar->essentials_.ChildrenTransitions() ==
                      essential_transitions,
              "Spaces retirement did not restore its own row transitions");
      }
      {
        bool shared_geometry = true, centered = true;
        UIElement text_content{nullptr};
        ScrollViewer text_scroll{nullptr};
        LibraryView::VisitSectionTree(
            search, [&](const DependencyObject& node) {
              if (const auto scroll = node.try_as<ScrollViewer>();
                  scroll && scroll.Name() == L"ContentElement") {
                text_scroll = scroll;
                text_content = scroll.Content().try_as<UIElement>();
              }
              return !text_content;
            });
        Check(
            !!text_content,
            "Native Library search did not expose its public content element");
        double header_x = 0, header_y = 0, header_height = 0;
        bool first_header = true;
        for (const auto section :
             {LibrarySection::kDownloads, LibrarySection::kArchive,
              LibrarySection::kMedia}) {
          library.SelectSection(section, L"");
          library.SettleMotion();
          library.panel_.Width(320);
          library.Root().UpdateLayout();
          const auto empty_origin =
              search.TransformToVisual(library.panel_).TransformPoint({});
          const auto empty_height = search.ActualHeight();
          search.Text(L"Header fixture");
          library.Root().UpdateLayout();
          const auto filled_origin =
              search.TransformToVisual(library.panel_).TransformPoint({});
          const auto filled_height = search.ActualHeight();
          const auto line = search.GetRectFromCharacterIndex(0, false);
          // Native character coordinates belong to the public content view.
          const auto transform = text_content.TransformToVisual(search);
          const auto content_origin = transform.TransformPoint({});
          const auto field_line = transform.TransformBounds(line);
          const auto padding = search.Padding();
          const auto border = search.BorderThickness();
          const double center_offset =
              field_line.Y + field_line.Height * 0.5 - filled_height * 0.5;
          centered &= field_line.Height > 0 && field_line.Y >= 0 &&
                      field_line.Y + field_line.Height <= filled_height &&
                      text_scroll.ViewportHeight() + 0.5 >= line.Height &&
                      std::abs(center_offset) <= 1;
          if (first_header) {
            header_x = empty_origin.X;
            header_y = empty_origin.Y;
            header_height = empty_height;
            first_header = false;
          }
          shared_geometry &= library.search_ == search &&
                             std::abs(header_x - empty_origin.X) < 0.5 &&
                             std::abs(header_y - empty_origin.Y) < 0.5 &&
                             std::abs(header_height - empty_height) < 0.5 &&
                             std::abs(empty_origin.X - filled_origin.X) < 0.5 &&
                             std::abs(empty_origin.Y - filled_origin.Y) < 0.5 &&
                             std::abs(empty_height - filled_height) < 0.5;
          std::printf(
              "library_shared_header section=%u empty=%.3f,%.3f/%.3f "
              "filled=%.3f,%.3f/%.3f raw_y=%.3f text_y=%.3f "
              "content_y=%.3f text_height=%.3f field_height=%.3f "
              "center_offset=%.3f padding=%.3f,%.3f border=%.3f,%.3f "
              "viewport=%.3f extent=%.3f scroll_y=%.3f\n",
              static_cast<unsigned>(section), empty_origin.X, empty_origin.Y,
              empty_height, filled_origin.X, filled_origin.Y, filled_height,
              line.Y, field_line.Y, content_origin.Y, field_line.Height,
              filled_height, center_offset, padding.Top, padding.Bottom,
              border.Top, border.Bottom, text_scroll.ViewportHeight(),
              text_scroll.ExtentHeight(), text_scroll.VerticalOffset());
          drain_queries();
        }
        const auto font_size = search.FontSize();
        const auto normal_height = search.ActualHeight();
        search.FontSize(font_size * 1.5);
        library.Root().UpdateLayout();
        const auto enlarged_line = search.GetRectFromCharacterIndex(0, false);
        const auto enlarged_transform = text_content.TransformToVisual(search);
        const auto enlarged_content_origin =
            enlarged_transform.TransformPoint({});
        const auto enlarged_field_line =
            enlarged_transform.TransformBounds(enlarged_line);
        const auto padding = search.Padding();
        const auto border = search.BorderThickness();
        const auto enlarged_height = search.ActualHeight();
        std::printf(
            "library_enlarged_line height=%.3f/%.3f raw_y=%.3f text_y=%.3f "
            "content_y=%.3f text_height=%.3f viewport=%.3f extent=%.3f "
            "scroll_y=%.3f\n",
            normal_height, enlarged_height, enlarged_line.Y,
            enlarged_field_line.Y, enlarged_content_origin.Y,
            enlarged_field_line.Height, text_scroll.ViewportHeight(),
            text_scroll.ExtentHeight(), text_scroll.VerticalOffset());
        Check(enlarged_field_line.Height > 0 &&
                  enlarged_height > normal_height &&
                  enlarged_field_line.Y >= 0 &&
                  enlarged_field_line.Y + enlarged_field_line.Height <=
                      enlarged_height &&
                  text_scroll.ViewportHeight() + 0.5 >= enlarged_line.Height &&
                  std::abs(enlarged_field_line.Y +
                           enlarged_field_line.Height * 0.5 -
                           enlarged_height * 0.5) <= 1 &&
                  enlarged_height + 1 >= enlarged_line.Height + padding.Top +
                                             padding.Bottom + border.Top +
                                             border.Bottom,
              "Enlarged Library text clipped inside its shared search field");
        search.FontSize(font_size);
        library.Root().UpdateLayout();
        library.SelectSection(LibrarySection::kDownloads, L"");
        library.SettleMotion();
        TextBlock old_label;
        old_label.Text(L"Retired section fixture");
        library.rows_.Children().Append(old_label);
        library.SelectSection(LibrarySection::kArchive, L"");
        if (SidebarAnimationsEnabled()) {
          const auto outgoing = library.outgoing_;
          const auto clock = library.outgoing_motion_;
          Check(outgoing && clock,
                "Library exit did not retain its independent fade clock");
          clock.Pause();
          clock.SeekAlignedToLastTick(std::chrono::milliseconds(130));
          const double fading = outgoing.Opacity();
          clock.Stop();
          const double stopped = outgoing.Opacity();
          std::printf(
              "library_exit_endpoint midfade=%.6f stopped=%.6f retained=%u\n",
              fading, stopped, static_cast<unsigned>(!!outgoing.Content()));
          Check(fading > 0 && fading < 1 && stopped == 0 &&
                    outgoing.Content() && library.outgoing_ == outgoing,
                "A stopped Library exit repainted its retired section");
        }
        Check(shared_geometry && centered,
              "Shared Library search moved or its native line is not centered");
        library.SettleMotion();
      }
      Check(library.UpdateSpacesManager(nullptr, 0, &profile, 1, {}, {}, L""),
            "Empty manager publication was refused");
      library.SelectSection(LibrarySection::kSpaces, L"");
      library.SettleMotion();
      library.SelectSection(LibrarySection::kDownloads, L"");
      const std::array held_clocks{library.motion_, library.section_motion_,
                                   library.outgoing_motion_};
      for (const auto& clock : held_clocks) {
        if (clock)
          clock.Pause();
      }
      const bool phase_before = library.manager_transitions_suspended_;
      Check(!SidebarAnimationsEnabled() ||
                (phase_before && library.section_motion_ &&
                 library.outgoing_motion_),
            "Fresh manager publication did not start inside a held phase");
      const auto publication_started = GetTickCount64();
      Check(library.UpdateSpacesManager(&column, 1, &profile, 1, {}, {}, L""),
            "Rows arriving during Spaces retirement were refused");
      auto& arriving = *library.spaces_manager_.entries_.at(column.id)->sidebar;
      std::printf(
          "library_fresh_rows phase_before=%u phase_after=%u "
          "clocks=%u,%u,%u elapsed_ms=%llu captured=%zu "
          "row_transitions=%u essential_transitions=%u loaded=%u\n",
          static_cast<unsigned>(phase_before),
          static_cast<unsigned>(library.manager_transitions_suspended_),
          static_cast<unsigned>(!!library.motion_),
          static_cast<unsigned>(!!library.section_motion_),
          static_cast<unsigned>(!!library.outgoing_motion_),
          static_cast<unsigned long long>(GetTickCount64() -
                                          publication_started),
          library.manager_transitions_.size(),
          arriving.rows_.ChildrenTransitions().Size(),
          arriving.essentials_.ChildrenTransitions().Size(),
          static_cast<unsigned>(arriving.Root().IsLoaded()));
      Check(!SidebarAnimationsEnabled() ||
                (library.manager_transitions_suspended_ &&
                 library.section_motion_ && library.outgoing_motion_),
            "Fresh manager publication escaped its paused Library clocks");
      Check(!SidebarAnimationsEnabled() ||
                (!arriving.rows_.ChildrenTransitions().Size() &&
                 !arriving.essentials_.ChildrenTransitions().Size()),
            "New Spaces rows escaped the existing retirement phase");
      library.SettleMotion();
      Check(!SidebarAnimationsEnabled() ||
                (arriving.rows_.ChildrenTransitions().Size() == 1 &&
                 arriving.essentials_.ChildrenTransitions().Size() == 1),
            "Forced settlement lost arriving Spaces row transitions");
      for (const bool publish : {true, false}) {
        SidebarRowTransitions(arriving.rows_, true, false);
        const auto previous_parent = library.spaces_parent_;
        const auto manager_root = library.spaces_manager_.Root();
        uint32_t child_index = 0;
        Check(previous_parent &&
                  previous_parent.Children().IndexOf(manager_root, child_index),
              "Retired Spaces root lost its owned collection before reentry");
        std::printf("library_owned_root=spaces_reentry publish=%u\n",
                    static_cast<unsigned>(publish));
        library.SelectSection(LibrarySection::kSpaces, L"");
        Check(!previous_parent.Children().IndexOf(manager_root, child_index) &&
                  library.section_panel_.Children().IndexOf(manager_root,
                                                            child_index),
              "Spaces reentry retained its root in the unrealized old parent");
        library.SelectSection(LibrarySection::kSpaces, L"");
        Check(library.section_panel_.Children().IndexOf(manager_root,
                                                        child_index),
              "Same-section Spaces refresh lost its owned root");
        library.SettleMotion();
        library.SelectSection(LibrarySection::kDownloads, L"");
        const Microsoft::UI::Xaml::Media::Animation::TransitionCollection empty{
            nullptr};
        arriving.rows_.ChildrenTransitions(empty);
        const auto intended = arriving.rows_.ChildrenTransitions();
        if (publish)
          Check(
              library.UpdateSpacesManager(&column, 1, &profile, 1, {}, {}, L""),
              "Empty row-transition publication was refused");
        library.SettleMotion();
        Check(arriving.rows_.ChildrenTransitions() == intended,
              "Spaces settlement overwrote a newer empty transition intent");
      }
      std::puts("library_owned_root=media_reentry");
      library.SelectSection(LibrarySection::kMedia, L"");
      const auto media_parent = library.section_panel_;
      const auto media_root = library.media_panel_.Root();
      uint32_t media_index = 0;
      library.SelectSection(LibrarySection::kMedia, L"same section");
      Check(library.section_panel_ == media_parent &&
                media_parent.Children().IndexOf(media_root, media_index),
            "Same-section Media refresh reparented its unrealized root");
      library.SelectSection(LibrarySection::kArchive, L"");
      Check(!media_parent.Children().IndexOf(media_root, media_index),
            "Media exit left its root owned by the old section");
      library.SelectSection(LibrarySection::kMedia, L"");
      Check(
          library.section_panel_.Children().IndexOf(media_root, media_index) &&
              !media_parent.Children().IndexOf(media_root, media_index),
          "Media reentry retained its root in the unrealized old parent");
      library.SelectSection(LibrarySection::kArchive, L"");
      library.SettleMotion();
      const ArchiveRowDisplay archived{L"private-fixture",
                                       L"Private fixture title",
                                       L"fixture.test", L"", true};
      library.Update(&archived, 1, L"", false);
      const auto retired = library.rows_.Children().GetAt(0).as<Button>();
      const auto retired_title = retired.Content()
                                     .as<Grid>()
                                     .Children()
                                     .GetAt(1)
                                     .as<StackPanel>()
                                     .Children()
                                     .GetAt(0)
                                     .as<TextBlock>();
      library.SelectSection(LibrarySection::kMedia, L"");
      const auto outgoing = library.outgoing_;
      std::printf(
          "library_retired_row opacity=%.3f hit=%u tab=%u accessibility=%u "
          "loaded=%u\n",
          retired_title.Opacity(),
          static_cast<unsigned>(retired.IsHitTestVisible()),
          static_cast<unsigned>(retired.IsTabStop()),
          static_cast<unsigned>(
              Automation::AutomationProperties::GetAccessibilityView(retired)),
          static_cast<unsigned>(retired.IsLoaded()));
      Check(retired_title.Opacity() == 1 && !retired.IsHitTestVisible() &&
                !retired.IsTabStop() &&
                Automation::AutomationProperties::GetAccessibilityView(
                    retired) == Automation::Peers::AccessibilityView::Raw,
            "Outgoing Library text did not fade with its inert section");
      library.SelectSection(LibrarySection::kMedia, L"authority refresh");
      Check(!library.outgoing_ && !library.outgoing_motion_ &&
                !library.section_motion_ && !library.motion_ &&
                (!outgoing || !outgoing.Content()) && search.Opacity() == 1,
            "Same-section authority refresh retained private outgoing paint");
      for (const bool removed : {false, true}) {
        column.protected_space = true;
        column.locked = false;
        column.row_count = rows.size();
        Check(library.UpdateSpacesManager(&column, 1, &profile, 1, {}, {}, L""),
              "Unlocked private manager publication was refused");
        library.SelectSection(LibrarySection::kDownloads, L"");
        library.SettleMotion();
        const CompletedDownloadDisplay download{L"Private fixture filename",
                                                L"fixture.test", L""};
        library.UpdateDownloads(&download, 1, L"", false);
        const auto filename = library.rows_.Children()
                                  .GetAt(0)
                                  .as<Grid>()
                                  .Children()
                                  .GetAt(0)
                                  .as<StackPanel>()
                                  .Children()
                                  .GetAt(0)
                                  .as<TextBlock>();
        library.SelectSection(LibrarySection::kArchive, L"");
        const auto retired = library.outgoing_;
        Check(filename.Opacity() == 1,
              "Download filename disappeared before its section fade");
        column.locked = true;
        column.row_count = 0;
        Check(library.UpdateSpacesManager(removed ? nullptr : &column,
                                          removed ? 0 : 1, &profile, 1, {}, {},
                                          L""),
              "Private manager access withdrawal was refused");
        Check(!library.outgoing_ && !library.outgoing_motion_ &&
                  (!retired || !retired.Content()) && search.Opacity() == 1 &&
                  library.search_header_.Visibility() == Visibility::Visible,
              "Manager withdrawal retained private outgoing paint");
      }
      library.SelectSection(LibrarySection::kMedia, L"");
      library.SettleMotion();
      library.Root().UpdateLayout();
      const double media_inset = library.PageInsets(320, 0).first;
      Check(media_inset > 320,
            "Media close fixture has no distinct live page inset");
      close_insets = {media_inset};
      queries.accept_close = true;
      const bool close_animated = SidebarAnimationsEnabled();
      observe_close = true;
      library.Close();
      Check(library.PageInsets(320, 0) == std::pair{320.0, 0.0} &&
                (close_animated
                     ? library.takeover() && library.blocks_page() &&
                           queries.close_token && !queries.close_ends
                     : !library.takeover() && !queries.close_token &&
                           queries.close_ends == 1 && !library.motion_),
            "Media close lost its animated or reduced-motion ownership");
      close_insets.push_back(library.PageInsets(320, 0).first);
      if (const auto clock = library.motion_) {
        clock.Pause();
        for (const auto milliseconds : {40, 80, 130, 190, 240}) {
          clock.SeekAlignedToLastTick(std::chrono::milliseconds(milliseconds));
          library.Root().UpdateLayout();
          close_insets.push_back(library.PageInsets(320, 0).first);
        }
        clock.Resume();
        PumpUntil([&] { return !library.presented(); },
                  "Media close did not reach its natural settled endpoint");
      }
      close_insets.push_back(library.PageInsets(320, 0).first);
      observe_close = false;
      for (size_t index = 0; index < close_insets.size(); ++index) {
        std::printf("library_media_close sample=%zu inset=%.6f\n", index,
                    close_insets[index]);
        Check(close_insets[index] >= 320 - 0.5 &&
                  close_insets[index] <= media_inset + 0.5 &&
                  (!index || std::abs(close_insets[index] - 320) < 0.5),
              "Media close changed its ordinary target during retirement");
      }
      Check(!library.motion_ && !library.presented() && !library.takeover() &&
                !queries.close_token && queries.close_ends == 1 &&
                std::abs(close_insets.back() - 320) < 0.5,
            "Media close did not release its final ordinary page inset");
      queries.accept_close = false;
      library.Open(false, 320, hwnd, LibrarySection::kMedia);
      library.SettleMotion();
      library.Close();
      Check(!library.takeover() && !library.media_close_ &&
                queries.close_ends == 1,
            "Unavailable native close handshake claimed page ownership");
      library.SettleMotion();
      queries.accept_close = true;
      library.Open(false, 320, hwnd, LibrarySection::kMedia);
      library.SettleMotion();
      library.Close();
      const auto canceled_token = queries.last_close_token;
      if (const auto clock = library.motion_) {
        clock.Pause();
        clock.SeekAlignedToLastTick(std::chrono::milliseconds(130));
        library.Root().UpdateLayout();
      }
      close_insets.clear();
      observe_close = true;
      library.Open(false, 320, hwnd, LibrarySection::kMedia);
      Check(close_insets.empty(),
            "Media reopen published an intermediate ordinary page layout");
      if (const auto clock = library.motion_) {
        clock.Pause();
        clock.SeekAlignedToLastTick(std::chrono::milliseconds(130));
        library.Root().UpdateLayout();
        Check(!close_insets.empty(),
              "Prepared Media reopen did not resume layout notifications");
        clock.Resume();
      }
      observe_close = false;
      Check(canceled_token && !queries.close_token && queries.close_ends == 2 &&
                !library.takeover() && library.media_open(),
            "Media reentry retained its earlier close ownership");
      library.SettleMotion();
      library.Close();
      Check(queries.last_close_token &&
                queries.last_close_token != canceled_token &&
                (close_animated ? !!queries.close_token : !queries.close_token),
            "A second Media close reused an earlier transition token");
      host.Children().Clear();
      PumpUntil(
          [&] { return !library.Root().IsLoaded() && !queries.close_token; },
          "Native unload did not release Media close ownership");
      Check(queries.close_ends == 3 && !library.motion_ && !library.takeover(),
            "Unloaded Media close retained its transition or input hold");
      restore();
    } catch (...) {
      restore();
      throw;
    }
  }

  static void LibraryMotion(OwnedWindow& owner, const Grid& application_host) {
    HWND fixture_owner = nullptr;
    check_hresult(
        owner.value.as<::IWindowNative>()->get_WindowHandle(&fixture_owner));
    SidebarStyle style;
    LibraryView library(style);
    Grid motion_host, browser_visual;
    Button browsing_action;
    const auto browsing_view =
        Automation::AutomationProperties::GetAccessibilityView(browsing_action);
    const bool browsing_tab_stop = browsing_action.IsTabStop();
    browser_visual.Children().Append(browsing_action);
    motion_host.Children().Append(browser_visual);
    motion_host.Children().Append(library.Root());
    library.BindBrowsing({browser_visual});
    const auto accessibility =
        Automation::AutomationProperties::GetAccessibilityView(library.Root());
    unsigned actions = 0;
    library.Bind(&actions,
                 [](void* context, ArchiveAction action, const wchar_t* text) {
                   std::printf(
                       "library_callback family=archive kind=%u "
                       "text=%.128ls\n",
                       static_cast<unsigned>(action), text ? text : L"<null>");
                   ++*static_cast<unsigned*>(context);
                 });
    library.BindMedia(
        nullptr,
        [](void*, MediaLibraryAction, uint64_t, const wchar_t*) {
          return false;
        },
        nullptr);
    ToolTip passive_tooltip;
    Microsoft::UI::Xaml::Controls::Primitives::Popup blocking_popup;
    const auto restore = [&] {
      blocking_popup.IsOpen(false);
      blocking_popup.Child(nullptr);
      passive_tooltip.IsOpen(false);
      ToolTipService::SetToolTip(library.media_section_, nullptr);
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !library.Root().IsLoaded();
          },
          "Library motion fixture did not unload");
    };
    try {
      owner.value.Content(motion_host);
      library.Layout(600, 40);
      PumpUntil([&] { return library.Root().XamlRoot() != nullptr; },
                "Library motion fixture was not rooted before Open");
      bool cold_layout = false;
      auto prepared = library.Root().LayoutUpdated(auto_revoke, [&](auto&&,
                                                                    auto&&) {
        if (library.open() && !library.motion_ &&
            library.Root().Visibility() == Visibility::Visible &&
            library.Root().Opacity() == 0 && browser_visual.Opacity() == 1 &&
            library.search_.ActualWidth() > 0 &&
            library.section_panel_.ActualHeight() > 0)
          cold_layout = true;
      });
      library.Open(false, 320, fixture_owner);
      prepared.revoke();
      const bool animated = SidebarAnimationsEnabled();
      Check(!animated || cold_layout,
            "Cold Library clock started before its transparent tree was laid "
            "out");
      Check(
          !browsing_action.IsTabStop() &&
              Automation::AutomationProperties::GetAccessibilityView(
                  browsing_action) == Automation::Peers::AccessibilityView::Raw,
          "Retained browsing visual kept keyboard or accessibility input");
      if (animated) {
        Check(library.motion_.Children().Size() == 3,
              "Library entry lost drawer/browsing fade or panel width motion");
        for (const auto& timeline : library.motion_.Children())
          CheckSpline(timeline, 260, {0.32f, 0.72f}, {0, 1});
        const auto width_keys = library.motion_.Children()
                                    .GetAt(2)
                                    .as<Microsoft::UI::Xaml::Media::Animation::
                                            DoubleAnimationUsingKeyFrames>()
                                    .KeyFrames();
        library.motion_.Pause();
        library.motion_.SeekAlignedToLastTick(std::chrono::milliseconds(130));
        std::printf(
            "library_open_clock width=%.3f start=%.3f end=%.3f target=%.3f "
            "browser_visibility=%u browser_opacity=%.6f root_opacity=%.6f\n",
            library.panel_.Width(), width_keys.GetAt(0).Value(),
            width_keys.GetAt(1).Value(), library.pane_width_,
            static_cast<unsigned>(browser_visual.Visibility()),
            browser_visual.Opacity(), library.Root().Opacity());
        Check(width_keys.GetAt(0).Value() == 240 &&
                  width_keys.GetAt(1).Value() == 460 &&
                  library.pane_width_ == 460,
              "Compact 600-DIP Archive entry lost its 240-to-460 width tween");
        Check(library.panel_.Width() > 240 && library.panel_.Width() < 460 &&
                  browser_visual.Visibility() == Visibility::Visible &&
                  std::abs(browser_visual.Opacity() + library.Root().Opacity() -
                           1) < 0.0001,
              "Library clock did not resize its own panel and crossfade "
              "browsing");
        library.motion_.Resume();
      } else {
        Check(!library.motion_ && library.Root().Opacity() == 1 &&
                  browser_visual.Visibility() == Visibility::Collapsed,
              "Reduced-motion Library entry retained a clock");
      }
      PumpUntil([&] { return library.Root().IsLoaded(); });
      Check(library.open() && library.input_.IsEnabled() &&
                library.Root().IsHitTestVisible(),
            "Opening Library did not admit its current controls");
      PumpUntil(
          [&] { return library.search_.FocusState() != FocusState::Unfocused; },
          "Loaded Library search did not receive its owner-qualified focus");
      Check(!library.search_focus_ticket_,
            "Library search retained a completed focus request");
      library.SetDownloadsAvailable(true);
      library.SelectSection(LibrarySection::kMedia, L"");
      Check(library.media_section_.Focus(FocusState::Programmatic),
            "The current Library section button refused native focus");
      PumpUntil(
          [&] { return library.search_.FocusState() != FocusState::Unfocused; },
          "The current section button blocked Library search handoff");
      Check(!library.search_focus_ticket_,
            "Section-triggered Library search retained its focus request");
      passive_tooltip.Content(box_value(L"Library fixture"));
      passive_tooltip.IsHitTestVisible(false);
      passive_tooltip.IsTabStop(false);
      ToolTipService::SetToolTip(library.media_section_, passive_tooltip);
      Check(library.media_section_.Focus(FocusState::Programmatic),
            "Passive-tooltip fixture could not focus its current section");
      passive_tooltip.IsOpen(true);
      PumpUntil(
          [&] {
            for (const auto& popup :
                 Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(
                     library.Root().XamlRoot())) {
              if (popup.Child() == passive_tooltip)
                return true;
            }
            return false;
          },
          "The owned passive ToolTip did not enter the current XamlRoot");
      library.FocusSearchWhenReady();
      PumpUntil(
          [&] { return library.search_.FocusState() != FocusState::Unfocused; },
          "A passive ToolTip blocked Library search focus");
      Check(!library.search_focus_ticket_,
            "Passive-tooltip handoff retained its completed request");
      passive_tooltip.IsOpen(false);
      Check(library.media_section_.Focus(FocusState::Programmatic),
            "Interactive-popup fixture could not focus its current section");
      Button popup_action;
      popup_action.Content(box_value(L"Fixture action"));
      blocking_popup.Child(popup_action);
      blocking_popup.XamlRoot(library.Root().XamlRoot());
      blocking_popup.IsOpen(true);
      passive_tooltip.IsOpen(true);
      PumpUntil(
          [&] {
            bool passive = false, interactive = false;
            for (const auto& popup :
                 Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(
                     library.Root().XamlRoot())) {
              passive |= popup.Child() == passive_tooltip;
              interactive |= popup == blocking_popup;
            }
            return passive && interactive;
          },
          "The owned passive and interactive Popups did not coexist");
      library.FocusSearchWhenReady();
      const auto popup_drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [popup_drained] { *popup_drained = true; }),
            "The Library popup-refusal barrier was refused");
      PumpUntil([&] { return *popup_drained; });
      Check(library.search_.FocusState() == FocusState::Unfocused &&
                library.search_focus_ticket_,
            "Library search took focus through an interactive Popup");
      blocking_popup.IsOpen(false);
      blocking_popup.Child(nullptr);
      passive_tooltip.IsOpen(false);
      ToolTipService::SetToolTip(library.media_section_, nullptr);
      const auto rail = library.surface_.Children().GetAt(0).as<Grid>();
      const auto back = rail.Children().GetAt(1).as<Button>();
      library.SelectSection(LibrarySection::kArchive, L"");
      Check(back.Focus(FocusState::Programmatic),
            "The unrelated Library Back control refused native focus");
      const auto focus_drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [focus_drained] { *focus_drained = true; }),
            "The Library focus queue barrier was refused");
      PumpUntil([&] { return *focus_drained; });
      Check(back.FocusState() != FocusState::Unfocused &&
                library.search_.FocusState() == FocusState::Unfocused,
            "Deferred Library search stole unrelated control focus");
      library.Close();
      Check(!library.search_focus_ticket_,
            "Closing Library retained deferred search focus");
      library.Dismiss();
      Check(
          !library.open() && !library.input_.IsEnabled() &&
              !library.Root().IsHitTestVisible() && actions == 0 &&
              Automation::AutomationProperties::GetAccessibilityView(
                  library.Root()) == Automation::Peers::AccessibilityView::Raw,
          "Retiring Library retained input, accessibility or action authority");
      const auto closing = library.motion_generation_;
      library.Open(true, 320, fixture_owner);
      Check(library.open() && library.motion_generation_ != closing &&
                library.input_.IsEnabled() && library.pane_width_ == 280 &&
                Automation::AutomationProperties::GetAccessibilityView(
                    library.Root()) == accessibility,
            "Reopening Library retained old closure or old-mode geometry");
      library.SelectSection(LibrarySection::kArchive, L"");
      const auto section = library.section_motion_;
      const auto generation = library.section_generation_;
      library.Layout(600, 40);
      Check(library.pane_width_ == 460 && library.section_motion_ == section &&
                library.section_generation_ == generation,
            "Library pane retarget canceled the current section transition");
      library.SettleMotion(false);
      Check(library.section_motion_ == section,
            "Root completion stopped a newer section transition");
      library.Layout(700, 50);
      Check(library.open() && !library.motion_ && !library.section_motion_ &&
                library.panel_.Width() == 340,
            "Library resize retained a clock targeting stale geometry");
      library.Close();
      Check(browsing_action.IsTabStop() == browsing_tab_stop &&
                Automation::AutomationProperties::GetAccessibilityView(
                    browsing_action) == browsing_view,
            "Library return lost browsing keyboard/accessibility state");
      if (animated) {
        for (const auto& timeline : library.motion_.Children())
          CheckSpline(timeline, 260, {0.32f, 0.72f}, {0, 1});
      } else {
        Check(!library.motion_ &&
                  library.Root().Visibility() == Visibility::Collapsed,
              "Reduced-motion Library exit retained a decoration");
      }
      PumpUntil(
          [&] {
            return !library.motion_ &&
                   library.Root().Visibility() == Visibility::Collapsed;
          },
          "Library exit did not finish");
      Check(!library.open() && actions == 0,
            "Decorative Library completion dispatched an action");
      unsigned downloads_actions = 0, media_actions = 0;
      library.BindMedia(
          &media_actions,
          [](void* context, MediaLibraryAction action, uint64_t token,
             const wchar_t* text) {
            std::printf(
                "library_callback family=media kind=%u token=%llu "
                "text=%.128ls\n",
                static_cast<unsigned>(action),
                static_cast<unsigned long long>(token),
                text ? text : L"<null>");
            ++*static_cast<unsigned*>(context);
            return false;
          },
          fixture_owner);
      library.BindDownloads(
          &downloads_actions,
          [](void* context, DownloadLibraryAction action, const wchar_t* text) {
            std::printf(
                "library_callback family=downloads kind=%u "
                "text=%.128ls\n",
                static_cast<unsigned>(action), text ? text : L"<null>");
            ++*static_cast<unsigned*>(context);
            return false;
          });
      library.Open(true, 320, fixture_owner);
      PumpUntil([&] { return library.filter_button_.IsLoaded(); });
      library.Layout(600, 40);
      const auto download_panel = library.section_panel_;
      library.UpdateMedia(LibrarySection::kMedia, nullptr, 0, nullptr, 0,
                          L"all", -1, L"", false);
      Check(library.section_panel_ != download_panel &&
                library.section_ == LibrarySection::kMedia &&
                library.prompt_.Visibility() == Visibility::Collapsed &&
                library.preview_.Visibility() == Visibility::Visible &&
                library.pane_width_ == 280 &&
                library.media_grid_.MaximumRowsOrColumns() == 1,
            "Internal Library section replacement skipped current layout");
      const auto check_empty_width = [&] {
        library.Root().UpdateLayout();
        const auto content = library.rows_.Children().GetAt(0).as<StackPanel>();
        Check(content.ActualWidth() > 0 &&
                  std::abs(content.ActualWidth() -
                           library.list_.ViewportWidth()) < 0.5,
              "Library empty message did not fill its visible results column");
      };
      library.UpdateMedia(LibrarySection::kDownloads, nullptr, 0, nullptr, 0,
                          L"all", -1, L"No Downloads Yet", false);
      check_empty_width();
      const auto download_empty =
          library.rows_.Children().GetAt(0).as<StackPanel>();
      const auto download_title =
          download_empty.Children().GetAt(1).as<TextBlock>();
      Check(library.status_.Visibility() == Visibility::Collapsed &&
                library.list_.Content() == library.rows_ &&
                download_title.Text() == L"No Downloads Yet" &&
                library.search_.FontSize() == 14 &&
                library.search_.FontWeight().Weight == 500,
            "Downloads empty results remained a status line or changed search "
            "typography");
      library.UpdateMedia(LibrarySection::kMedia, nullptr, 0, nullptr, 0,
                          L"all", -1, L"No Media Yet", false);
      check_empty_width();
      const auto media_empty =
          library.rows_.Children().GetAt(0).as<StackPanel>();
      const auto media_title = media_empty.Children().GetAt(1).as<TextBlock>();
      library.SelectSection(LibrarySection::kArchive, L"");
      library.Update(nullptr, 0, L"", false);
      check_empty_width();
      const auto archive_empty =
          library.rows_.Children().GetAt(0).as<StackPanel>();
      const auto archive_title =
          archive_empty.Children().GetAt(1).as<TextBlock>();
      for (const auto& message : {download_empty, media_empty, archive_empty}) {
        const auto title = message.Children().GetAt(1).as<TextBlock>();
        Check(message.Margin() == Thickness{0, 80, 0, 0} &&
                  title.FontSize() == download_title.FontSize() &&
                  title.FontWeight().Weight ==
                      download_title.FontWeight().Weight &&
                  title.TextAlignment() == TextAlignment::Center &&
                  title.TextWrapping() == TextWrapping::Wrap &&
                  Automation::AutomationProperties::GetLiveSetting(title) ==
                      Automation::Peers::AutomationLiveSetting::Polite &&
                  message.Children().GetAt(2).as<TextBlock>().FontSize() == 12,
              "Library collection empty states lost their shared role or "
              "placement");
      }
      Check(
          media_title.Text() == L"No Media Yet" &&
              archive_title.Text() == L"No Archived Tabs" &&
              library.prompt_.VerticalAlignment() == VerticalAlignment::Center,
          "Library empty-state copy or right prompt alignment changed");
      library.SelectSection(LibrarySection::kArchive, L"missing");
      library.Update(nullptr, 0, L"No archived tabs match this search.", false);
      Check(library.status_.Visibility() == Visibility::Collapsed &&
                library.rows_.Children()
                        .GetAt(0)
                        .as<StackPanel>()
                        .Children()
                        .GetAt(1)
                        .as<TextBlock>()
                        .Text() == L"No Matches",
            "Archive no-match state duplicated its status or lost its meaning");
      library.Update(nullptr, 0, L"", true);
      Check(library.rows_.Children().Size() == 0,
            "Pending archive restoration was presented as an empty collection");
      library.Update(nullptr, 0, L"Could not read archived tabs.", false);
      Check(library.status_.Text() == L"Could not read archived tabs." &&
                library.status_.Visibility() == Visibility::Visible &&
                library.rows_.Children().Size() == 0,
            "Archive failure was presented as an empty collection");
      library.SelectSection(LibrarySection::kMedia, L"missing");
      library.UpdateMedia(LibrarySection::kMedia, nullptr, 0, nullptr, 0,
                          L"all", -1, L"No Matches", false);
      Check(library.list_.Content() == library.rows_ &&
                library.rows_.Children()
                        .GetAt(0)
                        .as<StackPanel>()
                        .Children()
                        .GetAt(1)
                        .as<TextBlock>()
                        .Text() == L"No Matches",
            "Empty Media grid swallowed its no-match message");
      library.UpdateMedia(LibrarySection::kMedia, nullptr, 0, nullptr, 0,
                          L"all", -1, L"Loading media…", false);
      Check(library.status_.Text() == L"Loading media…" &&
                library.status_.Visibility() == Visibility::Visible &&
                library.rows_.Children().Size() == 0 &&
                Automation::AutomationProperties::GetLiveSetting(
                    library.status_) ==
                    Automation::Peers::AutomationLiveSetting::Polite,
            "Loading media lost its genuine polite status");
      const MediaLibraryRow item{
          741, L"fixture.wav", L"Completed", L"audio", 0, 1, 1, 0, false};
      library.UpdateMedia(LibrarySection::kMedia, &item, 1, nullptr, 0, L"all",
                          -1, L"", false);
      Check(library.list_.Content() == library.media_grid_ &&
                library.media_grid_.Children().Size() == 1 &&
                library.list_.ReadLocalValue(
                    Control::HorizontalContentAlignmentProperty()) ==
                    DependencyProperty::UnsetValue(),
            "Populated Media retained the empty-result content host");
      const double previous_width = library.layout_width_;
      library.Layout(700, library.layout_top_);
      library.SelectSection(LibrarySection::kArchive, L"");
      library.SettleMotion();
      library.Root().UpdateLayout();
      Check(library.prompt_.Visibility() == Visibility::Visible &&
                library.prompt_.ActualHeight() > 0,
            "Archive selection prompt has no actual layout");
      const auto archive_center =
          library.prompt_.TransformToVisual(library.surface_)
              .TransformPoint(
                  {0, static_cast<float>(library.prompt_.ActualHeight() / 2)});
      for (const auto section :
           {LibrarySection::kMedia, LibrarySection::kDownloads}) {
        library.SelectSection(section, L"");
        library.SettleMotion();
        library.Root().UpdateLayout();
        const auto message = library.preview_scroll_.Content().as<StackPanel>();
        const auto center =
            message.TransformToVisual(library.surface_)
                .TransformPoint(
                    {0, static_cast<float>(message.ActualHeight() / 2)});
        Check(message.ActualHeight() > 0 &&
                  library.preview_.ActualHeight() > message.ActualHeight() &&
                  Grid::GetRow(library.preview_scroll_) == 0 &&
                  Grid::GetRowSpan(library.preview_scroll_) == 2 &&
                  std::abs(center.Y - archive_center.Y) <= 1,
              "Empty preview content is not centered in the full right pane");
      }
      library.PreviewMedia(0, MediaPreviewState::kLoading, L"fixture.wav", L"",
                           L"audio/wav", nullptr, false);
      library.Root().UpdateLayout();
      const auto header_bottom =
          library.preview_header_.TransformToVisual(library.preview_)
              .TransformPoint({0, static_cast<float>(
                                      library.preview_header_.ActualHeight())});
      const auto content_top =
          library.preview_scroll_.TransformToVisual(library.preview_)
              .TransformPoint({0, 0});
      Check(library.preview_header_.Visibility() == Visibility::Visible &&
                Grid::GetRow(library.preview_scroll_) == 1 &&
                Grid::GetRowSpan(library.preview_scroll_) == 1 &&
                library.preview_scroll_.ReadLocalValue(
                    FrameworkElement::VerticalAlignmentProperty()) ==
                    DependencyProperty::UnsetValue() &&
                content_top.Y >= header_bottom.Y,
            "Selected-file loading content overlaps its metadata header");
      library.ClearPreview();
      Check(library.preview_scroll_.ReadLocalValue(
                Control::VerticalContentAlignmentProperty()) ==
                DependencyProperty::UnsetValue(),
            "Message centering leaked into a subsequent file preview");
      library.Layout(previous_width, library.layout_top_);
      library.SelectSection(LibrarySection::kDownloads, L"");
      library.SettleMotion();
      library.Root().UpdateLayout();
      const auto old_search = library.search_;
      const auto old_panel = library.section_panel_;
      const auto old_panel_top =
          old_panel.TransformToVisual(library.surface_).TransformPoint({}).Y;
      const auto old_panel_height = old_panel.ActualHeight();
      const auto old_preview = library.preview_;
      const auto old_prompt = library.prompt_;
      const auto old_filter = library.filter_button_;
      const bool old_search_enabled = old_search.IsEnabled();
      const bool old_filter_enabled = old_filter.IsEnabled();
      const auto old_generation = library.content_generation_;
      std::printf(
          "library_action_totals phase=before_filter counts=%u,%u,%u "
          "generation=%llu\n",
          actions, downloads_actions, media_actions,
          static_cast<unsigned long long>(old_generation));
      library.ShowFilters();
      const auto old_menu = library.filter_menu_;
      const auto menu_closed = std::make_shared<bool>(false);
      old_menu.Closed([menu_closed](auto&&, auto&&) { *menu_closed = true; });
      const auto old_reset = old_menu.Items().GetAt(0).as<MenuFlyoutItem>();
      library.SelectSection(LibrarySection::kArchive, L"");
      const auto outgoing = library.outgoing_;
      uint32_t index = 0;
      const auto outgoing_grid =
          outgoing ? outgoing.Content().as<Grid>() : Grid{nullptr};
      if (outgoing) {
        library.Root().UpdateLayout();
        const auto retired_top =
            old_panel.TransformToVisual(library.surface_).TransformPoint({}).Y;
        const auto header_margin = library.search_header_.Margin();
        std::printf(
            "library_retired_body y=%.3f/%.3f height=%.3f/%.3f "
            "header_height=%.3f header_margin=%.3f,%.3f\n",
            old_panel_top, retired_top, old_panel_height,
            old_panel.ActualHeight(), library.search_header_.ActualHeight(),
            header_margin.Top, header_margin.Bottom);
        Check(std::abs(old_panel_top - retired_top) < 0.5 &&
                  std::abs(old_panel_height - old_panel.ActualHeight()) < 0.5,
              "Retiring a Library body changed its header-relative bounds");
      }
      Check(
          (animated ? outgoing_grid &&
                          outgoing_grid.Children().IndexOf(old_panel, index) &&
                          index == 0 && outgoing_grid.Children().Size() == 3 &&
                          outgoing.IsEnabled() && !outgoing.IsHitTestVisible()
                    : !outgoing && !library.outgoing_motion_ &&
                          !library.section_motion_ &&
                          library.section_panel_.Opacity() == 1 &&
                          library.section_offsets_[0].X() == 0) &&
              old_search == library.search_ && old_search.IsHitTestVisible() &&
              old_search.Opacity() == 1 &&
              old_filter == library.filter_button_ &&
              old_filter.Opacity() == 1 &&
              Automation::AutomationProperties::GetAccessibilityView(
                  old_search) != Automation::Peers::AccessibilityView::Raw &&
              library.content_generation_ != old_generation &&
              !library.filter_menu_,
          "Outgoing Library section lost its real tree or retained input "
          "authority");
      const auto inert = [](auto&& self,
                            const DependencyObject& current) -> bool {
        if (const auto element = current.try_as<UIElement>()) {
          const auto control = element.try_as<Control>();
          const auto accessibility =
              Automation::AutomationProperties::GetAccessibilityView(element);
          if (element.IsHitTestVisible() ||
              accessibility != Automation::Peers::AccessibilityView::Raw ||
              (control && control.IsTabStop())) {
            std::printf(
                "library_inert_node panel=%u border=%u content=%u control=%u "
                "hit=%u tab=%d accessibility=%u loaded=%d\n",
                static_cast<unsigned>(!!current.try_as<Panel>()),
                static_cast<unsigned>(!!current.try_as<Border>()),
                static_cast<unsigned>(!!current.try_as<ContentControl>()),
                static_cast<unsigned>(!!control),
                static_cast<unsigned>(element.IsHitTestVisible()),
                control ? static_cast<int>(control.IsTabStop()) : -1,
                static_cast<unsigned>(accessibility),
                current.try_as<FrameworkElement>()
                    ? static_cast<int>(
                          current.as<FrameworkElement>().IsLoaded())
                    : -1);
            return false;
          }
        }
        for (int i = 0; i < VisualTreeHelper::GetChildrenCount(current); ++i) {
          if (!self(self, VisualTreeHelper::GetChild(current, i)))
            return false;
        }
        return true;
      };
      std::printf(
          "library_inert_controls outgoing_tab=%u search_enabled=%u/%u "
          "filter_enabled=%u/%u\n",
          static_cast<unsigned>(outgoing && outgoing.IsTabStop()),
          static_cast<unsigned>(old_search.IsEnabled()),
          static_cast<unsigned>(old_search_enabled),
          static_cast<unsigned>(old_filter.IsEnabled()),
          static_cast<unsigned>(old_filter_enabled));
      Check((!outgoing || !outgoing.IsTabStop()) &&
                old_search.IsEnabled() == old_search_enabled &&
                old_filter.IsEnabled() == old_filter_enabled &&
                inert(inert, old_panel) && inert(inert, old_preview) &&
                inert(inert, old_prompt),
            "Outgoing Library retained accessibility or keyboard input, or "
            "changed its enabled appearance");
      PumpUntil([&] { return *menu_closed && !old_menu.IsOpen(); },
                "Retired Library filter did not acknowledge closure");
      const auto peer = Automation::Peers::FrameworkElementAutomationPeer::
          CreatePeerForElement(old_reset);
      const auto invoke =
          peer ? peer.GetPattern(Automation::Peers::PatternInterface::Invoke)
                     .try_as<winrt::Microsoft::UI::Xaml::Automation::Provider::
                                 IInvokeProvider>()
               : nullptr;
      Check(!!invoke, "Retired Library filter had no native invoke provider");
      const auto clicks = std::make_shared<unsigned>(0);
      old_reset.Click([clicks](auto&&, auto&&) { ++*clicks; });
      const auto before_drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                [before_drained] { *before_drained = true; }),
            "Library pre-invoke query barrier was refused");
      PumpUntil([&] { return *before_drained; });
      const std::array before_actions{actions, downloads_actions,
                                      media_actions};
      std::printf(
          "library_action_totals phase=before_invoke counts=%u,%u,%u "
          "generation=%llu old_generation=%llu text=%.128ls\n",
          actions, downloads_actions, media_actions,
          static_cast<unsigned long long>(library.content_generation_),
          static_cast<unsigned long long>(old_generation),
          library.search_.Text().c_str());
      bool refused = false;
      try {
        invoke.Invoke();
      } catch (const hresult_error& error) {
        const HRESULT result = error.code().value;
        if (result != UIA_E_ELEMENTNOTAVAILABLE &&
            result != UIA_E_ELEMENTNOTENABLED)
          throw;
        refused = true;
      }
      if (!refused)
        PumpUntil([&] { return *clicks != 0; },
                  "Retired filter invoke produced no native event");
      auto drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                [drained] { *drained = true; }),
            "Library retired-action barrier was refused");
      PumpUntil([&] { return *drained; });
      std::printf(
          "library_action_totals phase=after_invoke counts=%u,%u,%u "
          "refused=%u clicks=%u\n",
          actions, downloads_actions, media_actions,
          static_cast<unsigned>(refused), *clicks);
      Check(before_actions ==
                std::array{actions, downloads_actions, media_actions},
            "A retired Library filter changed current command counts");
      Check(actions == 0 && downloads_actions == 0 && media_actions == 0,
            "A retired Library search or filter dispatched against its "
            "replacement");
      const auto log_lifecycle = [&](const char* phase) {
        std::printf(
            "library_lifecycle phase=%s loaded=%u visibility=%u parent=%u "
            "host_loaded=%u application_loaded=%u rooted=%u open=%u "
            "outgoing=%u clocks=%u,%u,%u\n",
            phase, static_cast<unsigned>(library.Root().IsLoaded()),
            static_cast<unsigned>(library.Root().Visibility()),
            static_cast<unsigned>(library.Root().Parent() == motion_host),
            static_cast<unsigned>(motion_host.IsLoaded()),
            static_cast<unsigned>(application_host.IsLoaded()),
            static_cast<unsigned>(!!library.Root().XamlRoot()),
            static_cast<unsigned>(library.open()),
            static_cast<unsigned>(!!library.outgoing_),
            static_cast<unsigned>(!!library.motion_),
            static_cast<unsigned>(!!library.section_motion_),
            static_cast<unsigned>(!!library.outgoing_motion_));
        std::fflush(stdout);
      };
      log_lifecycle("retired_invoke_done");
      constexpr wchar_t retained_query[] = L"retained search";
      const auto mounted_editor = library.search_;
      library.SelectSection(LibrarySection::kDownloads, retained_query);
      mounted_editor.Select(2, 5);
      if (animated) {
        const auto rapid_outgoing = library.outgoing_;
        const auto source_panel = library.section_panel_;
        library.section_motion_.Pause();
        library.section_motion_.SeekAlignedToLastTick(
            std::chrono::milliseconds(60));
        const double source_opacity = source_panel.Opacity();
        const double source_x = library.section_offsets_[0].X();
        library.SelectSection(LibrarySection::kMedia, retained_query);
        const auto fresh = library.section_motion_.Children();
        Check(source_opacity > 0 && source_opacity < 1 &&
                  (!animated || (source_x > 0 && source_x < 12)) &&
                  source_panel.Opacity() == source_opacity &&
                  source_panel.RenderTransform().as<TranslateTransform>().X() ==
                      source_x &&
                  library.section_panel_ != source_panel && fresh.Size() == 6 &&
                  fresh.GetAt(0)
                          .as<Microsoft::UI::Xaml::Media::Animation::
                                  DoubleAnimationUsingKeyFrames>()
                          .KeyFrames()
                          .GetAt(0)
                          .Value() == 0 &&
                  fresh.GetAt(1)
                          .as<Microsoft::UI::Xaml::Media::Animation::
                                  DoubleAnimationUsingKeyFrames>()
                          .KeyFrames()
                          .GetAt(0)
                          .Value() == 12,
              "Rapid Library replacement reused its outgoing pose for fresh "
              "incoming controls");
        for (const auto& timeline : fresh)
          CheckSpline(timeline, 260, {0.32f, 0.72f}, {0, 1});
        for (const auto& timeline : library.outgoing_motion_.Children())
          CheckSpline(timeline, 260, {0.32f, 0.72f}, {0, 1});
        const auto latest = library.outgoing_;
        const auto latest_grid = latest.Content().as<Grid>();
        Check(latest != rapid_outgoing && !rapid_outgoing.Content() &&
                  !library.surface_.Children().IndexOf(rapid_outgoing, index) &&
                  latest_grid.Children().IndexOf(source_panel, index) &&
                  index == 0 && library.surface_.Children().Size() == 5,
              "Rapid Library switching accumulated an old outgoing section");
        const auto incoming_clock = library.section_motion_;
        const auto outgoing_clock = library.outgoing_motion_;
        library.SettleMotion(false);
        Check(library.outgoing_ == latest &&
                  library.section_motion_ == incoming_clock &&
                  library.outgoing_motion_ == outgoing_clock,
              "Root completion interrupted independent Library section clocks");
        PumpUntil(
            [&] { return !library.outgoing_ && !library.section_motion_; },
            "Library section handoff did not finish");
        Check(!latest.Content() && library.section_panel_.IsHitTestVisible() &&
                  library.input_.IsEnabled() && actions == 0 &&
                  downloads_actions == 0 && media_actions == 0,
              "Library section completion cleared its incoming controls or "
              "dispatched an action");
      } else {
        library.SelectSection(LibrarySection::kMedia, retained_query);
        Check(!library.outgoing_ && !library.outgoing_motion_ &&
                  !library.section_motion_ &&
                  library.section_panel_.Opacity() == 1 &&
                  library.preview_.Opacity() == 1 &&
                  library.section_offsets_[0].X() == 0,
              "Reduced-motion section replacement retained old visuals");
      }
      library.SelectSection(LibrarySection::kArchive, retained_query);
      Check(library.search_ == mounted_editor &&
                mounted_editor.Text() == retained_query &&
                mounted_editor.SelectionStart() == 2 &&
                mounted_editor.SelectionLength() == 5,
            "Rapid Library switches changed the mounted editor or selection");
      const auto before_close = library.outgoing_;
      const auto closed_search = library.search_;
      library.Close();
      library.Open(true, 320, fixture_owner);
      drained = std::make_shared<bool>(false);
      Check(library.Root().DispatcherQueue().TryEnqueue(
                [drained] { *drained = true; }),
            "Library retired-action barrier was refused");
      PumpUntil([&] { return *drained; });
      Check((!before_close || !before_close.Content()) && !library.outgoing_ &&
                library.search_ == closed_search &&
                library.search_.Opacity() == 1 &&
                library.search_.IsHitTestVisible() && actions == 0 &&
                downloads_actions == 0 && media_actions == 0,
            "Reopening Library revived retiring section controls");
      library.Close();
      library.SettleMotion();
      browser_visual.Visibility(Visibility::Visible);
      library.Open(true, 360, fixture_owner);
      if (animated) {
        library.motion_.Pause();
        library.motion_.SeekAlignedToLastTick(std::chrono::milliseconds(130));
        const double browsing_opacity = browser_visual.Opacity();
        Check(browsing_opacity > 0 && browsing_opacity < 1,
              "Same-width Library did not crossfade its browsing visual");
        library.Close();
        library.motion_.Pause();
        library.motion_.SeekAlignedToLastTick(std::chrono::milliseconds(0));
        Check(browser_visual.Opacity() == browsing_opacity,
              "Interrupted Library return discarded its browsing opacity");
        const auto closing_generation = library.motion_generation_;
        library.Open(true, 360, fixture_owner);
        library.motion_.Pause();
        library.motion_.SeekAlignedToLastTick(std::chrono::milliseconds(0));
        Check(library.motion_generation_ != closing_generation &&
                  browser_visual.Opacity() == browsing_opacity,
              "Reopened Library reused stale completion or jumped its opacity");
      } else {
        Check(!library.motion_ && browser_visual.Opacity() == 0 &&
                  browser_visual.Visibility() == Visibility::Collapsed,
              "Reduced-motion Library retained its browsing visual");
      }
      library.SettleMotion();
      log_lifecycle("before_cold_layout_checks");
      if (animated) {
        library.Close();
        library.SettleMotion();
        bool closed_during_layout = false;
        Microsoft::UI::Xaml::Media::Animation::Storyboard closing{nullptr};
        auto canceled =
            library.Root().LayoutUpdated(auto_revoke, [&](auto&&, auto&&) {
              if (!closed_during_layout && library.open() && !library.motion_) {
                closed_during_layout = true;
                library.Close();
                closing = library.motion_;
              }
            });
        library.Open(true, 320, fixture_owner);
        canceled.revoke();
        Check(closed_during_layout && !library.open() &&
                  library.motion_ == closing && !library.search_focus_ticket_,
              "Cold Library layout resumed a canceled opening or stole focus");
        library.SettleMotion();
        bool reopened_during_layout = false;
        Microsoft::UI::Xaml::Media::Animation::Storyboard reopened{nullptr};
        TextBox reopened_search{nullptr};
        auto replaced = library.Root().LayoutUpdated(auto_revoke, [&](auto&&,
                                                                      auto&&) {
          if (!reopened_during_layout && library.open() && !library.motion_) {
            reopened_during_layout = true;
            library.Close();
            library.SettleMotion();
            library.Open(true, 320, fixture_owner);
            reopened = library.motion_;
            reopened_search = library.search_;
          }
        });
        const bool superseded_open = library.Open(true, 320, fixture_owner);
        replaced.revoke();
        Check(superseded_open && reopened_during_layout && library.open() &&
                  library.motion_ == reopened &&
                  library.search_ == reopened_search,
              "Cold Library layout overwrote a newer opening and section");
        library.Close();
        library.SettleMotion();
        bool resized_during_layout = false;
        auto resized = library.Root().LayoutUpdated(auto_revoke, [&](auto&&,
                                                                     auto&&) {
          if (!resized_during_layout && library.open() && !library.motion_) {
            resized_during_layout = true;
            library.Layout(600, 42);
          }
        });
        library.Open(true, 320, fixture_owner);
        resized.revoke();
        Check(resized_during_layout && library.open() && !library.motion_ &&
                  library.Root().Opacity() == 1 && library.layout_top_ == 42 &&
                  browser_visual.Visibility() == Visibility::Collapsed,
              "Cold Library layout animated stale owner geometry after resize");
      }
      log_lifecycle("before_final_loaded");
      PumpUntil([&] { return library.Root().IsLoaded(); },
                "Library was not loaded before its unload check");
      log_lifecycle("before_final_select");
      library.SelectSection(LibrarySection::kArchive, L"");
      log_lifecycle("after_final_select");
      const auto before_unload = library.outgoing_;
      bool unloaded = false;
      auto unloading =
          library.Root().Unloaded(auto_revoke, [&](auto&&, auto&&) {
            unloaded = true;
            log_lifecycle("native_unloaded");
          });
      uint32_t root_index;
      Check(motion_host.Children().IndexOf(library.Root(), root_index),
            "Library unload fixture lost its owned root");
      log_lifecycle("before_child_detach");
      motion_host.Children().RemoveAt(root_index);
      log_lifecycle("after_child_detach");
      PumpUntil([&] { return unloaded; },
                "Library did not acknowledge its native Unloaded event");
      log_lifecycle("after_unloaded_ack");
      std::printf(
          "library_unload acknowledged=%u outgoing=%u clocks=%u,%u,%u\n",
          static_cast<unsigned>(unloaded),
          static_cast<unsigned>(!!library.outgoing_),
          static_cast<unsigned>(!!library.motion_),
          static_cast<unsigned>(!!library.section_motion_),
          static_cast<unsigned>(!!library.outgoing_motion_));
      Check(!library.Root().IsLoaded() && !library.Root().Parent() &&
                !library.outgoing_ && !library.outgoing_motion_ &&
                (!before_unload || !before_unload.Content()),
            "Library unload retained its outgoing section");
      restore();
    } catch (...) {
      try {
        restore();
      } catch (...) {
        std::fprintf(stderr, "AVEN_LIBRARY_MOTION_RESTORE_FAILED\n");
      }
      throw;
    }
  }

  static void WebsiteProfileMenu(SpacesManager& manager) {
    auto& column = *manager.entries_.at("space-a");
    auto& sidebar = *column.sidebar;
    const auto tab =
        std::ranges::find(sidebar.last_, "tab-a", &SidebarSpaces::Row::id);
    Check(tab != sidebar.last_.end(), "Profile menu anchor is missing");
    const auto button = sidebar.controls_[tab - sidebar.last_.begin()].button;
    const auto previous = button.ContextFlyout();
    const auto capability =
        SpacesManagerCapability(SpacesManagerAction::kSetWebsiteProfile);
    auto& first = column.rows.at(2);
    auto& second = column.rows.at(3);
    first.capabilities |= capability;
    second.capabilities |= capability;
    first.panes = {{first.id, L"First", true}, {second.id, L"Second", false}};
    second.website_profile = "drag-profile";
    column.profiles = {{"drag-profile", L"Drag Profile", L""}};
    const auto attach = [&](std::optional<size_t> pane) {
      MenuFlyout menu;
      // Keep the flyout open even when Website Profile is unavailable.
      MenuFlyoutItem sibling;
      sibling.Text(L"Duplicate");
      menu.Items().Append(sibling);
      manager.AppendTabActions(menu, button, first.id, pane);
      button.ContextFlyout(menu);
    };
    const auto verify = [&](std::optional<bool> assigned,
                            bool accepts = false) {
      const auto menu = button.ContextFlyout().as<MenuFlyout>();
      // IsOpen can flip before the presenter is ready to accept Hide.
      bool opened = false, closed = false;
      auto on_open =
          menu.Opened(auto_revoke, [&](auto&&, auto&&) { opened = true; });
      auto on_close =
          menu.Closed(auto_revoke, [&](auto&&, auto&&) { closed = true; });
      menu.ShowAt(button);
      PumpUntil([&] { return opened && menu.IsOpen(); },
                "Website Profile menu did not open");
      const auto submenu = [&](const wchar_t* title) {
        for (const auto& entry : menu.Items()) {
          const auto item = entry.try_as<MenuFlyoutSubItem>();
          if (item && item.Text() == title)
            return item;
        }
        return MenuFlyoutSubItem{nullptr};
      };
      const auto profiles = submenu(L"Website Profile");
      const auto move = submenu(L"Move to");
      Check(profiles && move, "Missing profile or move submenu");
      const bool movable = !first.panes.empty();
      Check(move.Text() == L"Move to" &&
                move.Visibility() ==
                    (movable ? Visibility::Visible : Visibility::Collapsed) &&
                move.Items().Size() == (movable ? 4u : 0u),
            "Move to followed a missing split pane or a website rule");
      if (movable) {
        const auto current = move.Items().GetAt(0).as<ToggleMenuFlyoutItem>();
        Check(current.IsChecked() && !current.IsEnabled() &&
                  move.Items().GetAt(1).as<MenuFlyoutItem>().IsEnabled() ==
                      accepts &&
                  move.Items().GetAt(3).as<MenuFlyoutItem>().Text() ==
                      L"New Space…",
              "Move to lost the current or available Spaces");
      }
      Check(profiles.Text() == L"Website Profile" &&
                profiles.Visibility() ==
                    (assigned ? Visibility::Visible : Visibility::Collapsed) &&
                profiles.Items().Size() == (assigned ? 2u : 0u),
            "The profile menu exposed a missing or unavailable website");
      if (assigned) {
        const auto none = profiles.Items().GetAt(0).as<ToggleMenuFlyoutItem>();
        const auto other = profiles.Items().GetAt(1).as<ToggleMenuFlyoutItem>();
        Check(none.Text() == L"No Website Rule" &&
                  none.IsChecked() != *assigned &&
                  other.Text() == L"Drag Profile" &&
                  other.IsChecked() == *assigned,
              "The profile menu reused an assignment from another tab");
      }
      menu.Hide();
      PumpUntil([&] { return closed && !menu.IsOpen(); },
                "Website Profile menu did not close");
    };
    attach(std::nullopt);
    verify(false, true);
    attach(1);
    verify(true);
    const auto ticket = second.ticket++;
    Check(!manager.Send(column.id, SpacesManagerAction::kSetWebsiteProfile,
                        second.id, {}, {}, {},
                        SpacesManagerProtectionMethod::kNone, ticket),
          "An earlier profile choice targeted a new row revision");
    second.website_profile.clear();
    verify(false);
    second.capabilities &= ~capability;
    verify(std::nullopt);
    first.panes.clear();
    verify(std::nullopt);
    button.ContextFlyout(previous);
  }

  static void SpacesManagerDrag(OwnedWindow& owner,
                                const Grid& application_host) {
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SidebarStyle style;
    SpacesManager manager(style);
    struct ReturnState {
      SpacesManager* manager;
      unsigned calls = 0;
    } returns{&manager};
    manager.Bind(
        hwnd, &returns,
        [](void* context, const SpacesManagerRequest& request) {
          auto& state = *static_cast<ReturnState*>(context);
          if (request.action == SpacesManagerAction::kCheckMoveTab) {
            Check(std::string_view(request.destination_space) == "space-b" &&
                      request.placement == SpacesManagerPlacement::kUnchanged,
                  "The menu validated the wrong destination or placement");
            // Simulate a full destination refusing the second pane.
            return std::string_view(request.row) == "tab-a";
          }
          if (request.action == SpacesManagerAction::kReturnPinnedURL) {
            Check(state.manager->CanInvoke(request.request),
                  "Manager Return lost current invocation admission");
            ++state.calls;
          }
          return true;
        },
        [](void*, uint64_t, const SpaceStyleDisplay&) { return false; });
    SpacesManagerProfile profile{"drag-profile", L"Drag Profile", L""};
    std::array<std::array<SpacesManagerRow, 4>, 2> rows{};
    const char* ids[2][4] = {{"pin-a", "divider-a", "tab-a", "tab-b"},
                             {"pin-b", "divider-b", "tab-c", "tab-d"}};
    std::array<SpacesManagerColumn, 2> columns{};
    for (size_t column = 0; column < columns.size(); ++column) {
      for (size_t index = 0; index < rows[column].size(); ++index) {
        auto& row = rows[column][index];
        row.display = {index == 0   ? SidebarRowKind::kPin
                       : index == 1 ? SidebarRowKind::kDivider
                                    : SidebarRowKind::kRegular,
                       ids[column][index],
                       L"Drag Row",
                       L"",
                       false,
                       false,
                       index == 0,
                       profile.id};
        row.ticket = 10 + column * 10 + index;
        row.folder_id = row.website_profile = "";
        row.url = L"https://drag.example.test/away";
        row.pinned_url = L"https://drag.example.test/";
        row.pin_away = index == 0;
        row.capabilities =
            SpacesManagerCapability(SpacesManagerAction::kMoveTab) |
            SpacesManagerCapability(SpacesManagerAction::kCheckMoveTab) |
            SpacesManagerCapability(SpacesManagerAction::kReturnPinnedURL);
      }
      auto& value = columns[column];
      value.id = column ? "space-b" : "space-a";
      value.profile_id = profile.id;
      value.name = column ? L"Space B" : L"Space A";
      value.symbol = L"circle.fill";
      value.profile_name = profile.name;
      value.tint = L"";
      value.ticket = 1 + column;
      value.selected = !column;
      value.style = {value.id, value.name, value.symbol, value.tint};
      value.rows = rows[column].data();
      value.row_count = rows[column].size();
    }
    const auto publish = [&] {
      Check(manager.Update(columns, std::span(&profile, 1), {}, {}, L""),
            "Spaces drag fixture publication refused");
    };
    publish();
    Grid host;
    host.Children().Append(manager.Root());
    owner.value.Content(host);
    PumpUntil([&] {
      return manager.Root().IsLoaded() &&
             manager.entries_.at("space-b")->sidebar->scroll_.ActualHeight() >
                 150;
    });
    WebsiteProfileMenu(manager);
    publish();
    manager.Root().UpdateLayout();
    const auto center = [](Windows::Foundation::Rect frame) {
      return Windows::Foundation::Point{frame.X + frame.Width / 2,
                                        frame.Y + frame.Height / 2};
    };
    for (const auto& source : columns) {
      for (const auto& destination : columns) {
        auto& source_sidebar = *manager.entries_.at(source.id)->sidebar;
        auto& column = *manager.entries_.at(destination.id);
        auto& sidebar = *column.sidebar;
        const auto controls = [&](SidebarRowKind kind) {
          const auto found =
              std::ranges::find(sidebar.last_, kind, &SidebarSpaces::Row::kind);
          Check(found != sidebar.last_.end(), "Spaces drag row is absent");
          return sidebar.controls_[found - sidebar.last_.begin()].root;
        };
        for (const size_t source_index : {size_t{0}, size_t{2}}) {
          manager.drag_.emplace();
          manager.drag_->space = source.id;
          manager.drag_->row =
              rows[std::string_view(source.id) == columns[0].id ? 0 : 1]
                  [source_index]
                      .display.id;
          const auto source_row =
              std::ranges::find(source_sidebar.last_, manager.drag_->row,
                                &SidebarSpaces::Row::id);
          const auto& control =
              source_sidebar
                  .controls_[source_row - source_sidebar.last_.begin()];
          manager.drag_->source =
              make_weak(control.root.as<FrameworkElement>());
          manager.drag_->button = make_weak(control.button);
          manager.drag_->started = true;
          const auto viewport = manager.Bounds(sidebar.scroll_);
          const auto divider =
              manager.Bounds(controls(SidebarRowKind::kDivider));
          const Windows::Foundation::Point pins{viewport.X + viewport.Width / 2,
                                                divider.Y + divider.Height / 2};
          const Windows::Foundation::Point tabs{
              viewport.X + viewport.Width / 2,
              viewport.Y + viewport.Height - 2};
          manager.drop_ = manager.ResolveDrop(pins);
          Check(manager.drop_ &&
                    manager.drop_->placement == SpacesManagerPlacement::kPins &&
                    manager.drop_->bounds.Y + manager.drop_->bounds.Height <=
                        divider.Y + divider.Height,
                "Pins background extends across the Tabs area");
          manager.drop_ = manager.ResolveDrop(tabs);
          Check(manager.drop_ &&
                    manager.drop_->placement == SpacesManagerPlacement::kTabs &&
                    manager.drop_->bounds.Y >= divider.Y + divider.Height,
                "Previous Pins target swallowed the Tabs area");
          const auto regular =
              manager.Bounds(controls(SidebarRowKind::kRegular));
          const auto row_drop = manager.ResolveDrop(
              {regular.X + regular.Width / 2, regular.Y + 1});
          if (std::string_view(source.id) != destination.id ||
              source_index == 0)
            Check(row_drop && row_drop->bounds.Height == 2 &&
                      !row_drop->anchor.empty(),
                  "Cached background displaced an exact tab-row target");
          else
            Check(!row_drop, "The retained source accepts a self drop");
          manager.drop_ = manager.ResolveDrop(pins);
          Check(manager.drop_ &&
                    manager.drop_->placement == SpacesManagerPlacement::kPins,
                "Previous Tabs target swallowed the Pins area");
          if (source_index == 2) {
            const auto pin = manager.Bounds(controls(SidebarRowKind::kPin));
            manager.drag_->groupable = true;
            Check(!manager.ResolveDrop(center(pin)),
                  "An unavailable folder editor offered a center drop");
            column.folder_bound = true;
            const auto above = manager.ResolveDrop({pin.X + 10, pin.Y + 1});
            manager.drop_ = above;
            manager.PreviewDrop();
            manager.Root().UpdateLayout();
            Check(!manager.drop_placeholder_.Parent() &&
                      manager.Bounds(controls(SidebarRowKind::kPin)) == pin,
                  "An edge placeholder displaced the pin center");
            const auto group = manager.ResolveDrop(center(pin));
            const auto below =
                manager.ResolveDrop({pin.X + 10, pin.Y + pin.Height - 1});
            Check(above && !above->group && above->bounds.Height == 2 &&
                      group && group->group && group->anchor == above->anchor &&
                      below && !below->group && below->bounds.Height == 2,
                  "A manager pin lost its edge, group, edge targets");
            column.folder_bound = false;
          }
          manager.drop_ = manager.ResolveDrop(source_index ? pins : tabs);
          const auto placement = manager.drop_->placement;
          manager.PreviewDrop();
          Check(!!manager.drop_placeholder_.Parent(),
                "An incoming section move did not reserve a row");
          const auto placeholder = manager.Bounds(manager.drop_placeholder_);
          const auto held = manager.ResolveDrop(center(placeholder));
          Check(held && held->placement == placement,
                "The held placeholder lost its exact placement");
          const auto crossed = manager.ResolveDrop(source_index ? tabs : pins);
          Check(crossed && crossed->placement != placement,
                "The placeholder retained a pointer in another section");
          manager.RestoreDropLayout();
          Check(!manager.ResolveDrop(center(manager.Bounds(control.root))),
                "The retained source accepts a self drop");
          manager.drop_ =
              manager.ResolveDrop(center(manager.Bounds(sidebar.essentials_)));
          Check(manager.drop_ && manager.drop_->placement ==
                                     SpacesManagerPlacement::kEssentials,
                "A column background swallowed its Essentials target");
          manager.FinishDrag(false);
        }
        const auto away =
            std::ranges::find(source_sidebar.last_, SidebarRowKind::kPin,
                              &SidebarSpaces::Row::kind);
        const auto& control =
            source_sidebar.controls_[away - source_sidebar.last_.begin()];
        const auto key = away->id + ":" +
                         std::to_string(reinterpret_cast<uintptr_t>(
                             get_abi(control.pin_return)));
        Check(control.pin_return &&
                  manager.entries_.at(source.id)->drag_buttons.contains(key),
              "The away-pin favicon lacks the manager drag start handler");
      }
    }
    auto& return_sidebar = *manager.entries_.at(columns[0].id)->sidebar;
    const auto return_row = std::ranges::find(
        return_sidebar.last_, SidebarRowKind::kPin, &SidebarSpaces::Row::kind);
    const auto& return_control =
        return_sidebar.controls_[return_row - return_sidebar.last_.begin()];
    return_control.pin_return.Focus(FocusState::Programmatic);
    const auto return_token = return_sidebar.PinnedReturnToken(return_row->id);
    Check(return_token != 0, "Away pin has no current Return token");
    manager.drag_.emplace();
    manager.drag_->space = columns[0].id;
    manager.drag_->row = return_row->id;
    return_sidebar.InvokePinnedReturn(return_row->id, return_token + 1);
    Check(returns.calls == 0, "Pending press admits a stale Return token");
    return_sidebar.InvokePinnedReturn(return_row->id, return_token);
    Check(returns.calls == 1, "A plain pending press blocks normal Return");
    manager.drag_->started = true;
    return_sidebar.InvokePinnedReturn(return_row->id, return_token);
    Check(returns.calls == 1, "A lifted manager drag admits Return");
    manager.FinishDrag(false);
    Check(return_sidebar.TabClickBlocked(return_row->id) && returns.calls == 1,
          "The canceled drag no longer suppresses its matching Click");
    PumpUntil([&] {
      return manager.suppressed_space_.empty() &&
             manager.suppressed_row_.empty();
    });
    Check(!return_sidebar.TabClickBlocked(return_row->id),
          "Queued gesture retirement kept a fresh Return click blocked");
    return_sidebar.InvokePinnedReturn(return_row->id, return_token);
    Check(returns.calls == 2,
          "Canceled gesture did not restore Return admission");
    columns[1].rows = nullptr;
    columns[1].row_count = 0;
    publish();
    manager.Root().UpdateLayout();
    auto& empty = *manager.entries_.at(columns[1].id)->sidebar;
    Check(empty.pins_end_ && !empty.pins_end_slot_,
          "An empty column lacks its reserved Pins target");
    manager.drag_.emplace();
    manager.drag_->space = columns[0].id;
    manager.drag_->row = ids[0][0];
    manager.drop_ =
        manager.ResolveDrop(center(manager.Bounds(empty.pins_end_)));
    Check(manager.drop_ &&
              manager.drop_->placement == SpacesManagerPlacement::kPins,
          "An empty column does not accept Pins");
    const auto empty_viewport = manager.Bounds(empty.scroll_);
    const auto empty_tabs =
        manager.ResolveDrop({empty_viewport.X + empty_viewport.Width / 2,
                             empty_viewport.Y + empty_viewport.Height - 2});
    const auto empty_pins = manager.Bounds(empty.pins_end_);
    Check(empty_tabs &&
              empty_tabs->placement == SpacesManagerPlacement::kTabs &&
              empty_tabs->bounds.Y >= empty_pins.Y + empty_pins.Height,
          "An empty column's Pins target swallowed Tabs");
    Check(manager.CancelDrag() && !manager.drag_ && !manager.drop_,
          "Escape left the manager gesture or its insertion target active");

    auto folder = rows[1];
    folder[0].display = {
        SidebarRowKind::kFolder, "folder", L"Folder", L"", false, false, false};
    for (size_t i : {size_t{1}, size_t{2}}) {
      folder[i].display = {SidebarRowKind::kFolderTab,
                           i == 1 ? "one" : "two",
                           L"Child",
                           L"",
                           false,
                           false,
                           true,
                           profile.id};
      folder[i].folder_id = "folder";
    }
    folder[3].display = {SidebarRowKind::kPin,
                         "next",
                         L"Next",
                         L"",
                         false,
                         false,
                         true,
                         profile.id};
    columns[1].rows = folder.data();
    columns[1].row_count = folder.size();
    publish();
    manager.Root().UpdateLayout();
    manager.drag_.emplace();
    manager.drag_->space = columns[0].id;
    manager.drag_->row = ids[0][0];
    manager.drag_->started = true;
    const auto header = manager.Bounds(empty.controls_.at(1).button);
    const auto child = manager.Bounds(empty.controls_.at(3).root);
    const auto inside = manager.ResolveDrop(center(header));
    Check(inside && inside->placement == SpacesManagerPlacement::kFolder &&
              inside->folder == "folder" && inside->anchor == "folder",
          "An expanded folder header lost the first child insertion");
    auto point = center(child);
    point.Y = child.Y + 3;
    const auto before = manager.ResolveDrop(point);
    Check(before && before->folder == "folder" && before->anchor == "two",
          "A child insertion detached a pin from its folder");
    point.Y = child.Y + child.Height - 1;
    manager.drop_ = manager.ResolveDrop(point);
    Check(manager.drop_ &&
              manager.drop_->placement ==
                  SpacesManagerPlacement::kAfterPinnedSibling &&
              manager.drop_->folder.empty() &&
              manager.drop_->anchor == "folder",
          "The lower edge of a populated folder swallowed the next root pin");
    ++columns[1].ticket;
    publish();
    Check(!manager.drag_ && !manager.drop_,
          "A stale destination survived publication from another window");
    std::vector<std::string> overflow_ids;
    std::vector<SpacesManagerRow> overflow_rows(81);
    overflow_ids.reserve(overflow_rows.size());
    for (size_t index = 0; index < overflow_rows.size(); ++index) {
      overflow_ids.push_back("overflow-" + std::to_string(index));
      auto& row = overflow_rows[index];
      row.display = {index < 40    ? SidebarRowKind::kPin
                     : index == 40 ? SidebarRowKind::kDivider
                                   : SidebarRowKind::kRegular,
                     overflow_ids.back().c_str(),
                     L"Overflow Row",
                     L"",
                     false,
                     false,
                     index < 40,
                     profile.id};
      row.ticket = 100 + index;
      row.folder_id = row.website_profile = "";
      row.url = row.pinned_url = L"https://drag.example.test/overflow";
    }
    columns[1].rows = overflow_rows.data();
    columns[1].row_count = overflow_rows.size();
    publish();
    manager.Root().UpdateLayout();
    auto& overflow = *manager.entries_.at(columns[1].id)->sidebar;
    PumpUntil([&] { return overflow.scroll_.ScrollableHeight() > 0; });
    manager.drag_.emplace();
    manager.drag_->space = columns[0].id;
    manager.drag_->row = ids[0][0];
    const auto check_gap = [&](size_t first, SpacesManagerPlacement placement) {
      const auto viewport = manager.Bounds(overflow.scroll_);
      const auto above = manager.Bounds(overflow.controls_[first + 1].root);
      const auto below = manager.Bounds(overflow.controls_[first + 2].root);
      const Windows::Foundation::Point point{
          viewport.X + viewport.Width / 2,
          (above.Y + above.Height + below.Y) / 2};
      Check(below.Y > above.Y + above.Height &&
                SpacesManager::Contains(viewport, point),
            "The native scrolled-row gap is not visible");
      const auto drop = manager.ResolveDrop(point);
      Check(drop && drop->anchor.empty() && drop->bounds.Height > 2 &&
                drop->placement == placement && drop->bounds.Y >= viewport.Y &&
                drop->bounds.Y + drop->bounds.Height <=
                    viewport.Y + viewport.Height,
            "A background drop outline escapes its actual scroll viewport");
    };
    auto visible = manager.Bounds(overflow.scroll_);
    auto divider = manager.Bounds(overflow.controls_[41].root);
    Check(divider.Y > visible.Y + visible.Height,
          "Overflow Pins did not put the real divider below the viewport");
    check_gap(0, SpacesManagerPlacement::kPins);
    Check(overflow.scroll_.ChangeView(
              nullptr, overflow.scroll_.ScrollableHeight(), nullptr, true),
          "The mounted overflow list refused native scrolling");
    PumpUntil([&] {
      return std::abs(overflow.scroll_.VerticalOffset() -
                      overflow.scroll_.ScrollableHeight()) < 0.5;
    });
    manager.Root().UpdateLayout();
    visible = manager.Bounds(overflow.scroll_);
    divider = manager.Bounds(overflow.controls_[41].root);
    Check(divider.Y + divider.Height < visible.Y,
          "Native scrolling did not put the divider above the viewport");
    check_gap(79, SpacesManagerPlacement::kTabs);
    manager.FinishDrag(false);
    columns[1].locked = true;
    publish();
    manager.drag_.emplace();
    manager.drag_->space = columns[0].id;
    manager.drag_->row = ids[0][0];
    Check(!manager.ResolveDrop(
              center(manager.Bounds(manager.entries_.at(columns[1].id)->root))),
          "A locked Space accepts a drop target");
    manager.FinishDrag(false);
    owner.value.Content(application_host);
    PumpUntil([&] { return !manager.Root().IsLoaded(); });
    std::puts("Spaces manager distinct targets and away-pin binding passed");
  }

  static void CommandPreviewControls(OwnedWindow& owner,
                                     const Grid& application_host) {
    struct State {
      std::wstring query;
      bool selected = false;
      bool available = true;
      bool stale = false;
      bool suggestion = false;
      unsigned submits = 0;
      std::wstring address =
          L"https://example.test/docs/a-long-page-name/with-a-long-path"
          L"?query=one%20two&sort=recent#heading";
    } state;
    UiCallbacks callbacks{};
    callbacks.action = [](void*, Action, size_t) {};
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SidebarStyle style;
    CommandBar bar(callbacks, style, [](bool, bool) {}, hwnd);
    style.Apply({255, 26, 32, 43}, false);
    bar.ApplyTheme({255, 248, 249, 252});
    CommandPresentationCallbacks presentation{};
    presentation.context = &state;
    presentation.query = [](void* context, const wchar_t* query, int move, bool,
                            void* sink, CommandPresentationResults show) {
      auto& data = *static_cast<State*>(context);
      if (data.stale)
        return;
      if (data.query != query || move < 0 || !data.available)
        data.selected = false;
      if (move > 0 && data.available)
        data.selected = true;
      data.query = query;
      const auto offered =
          data.suggestion ? L"docs guide" : data.address.c_str();
      const CommandPresentationRow rows[] = {
          {"input",
           CommandPresentationKind::kNavigation,
           query,
           L"",
           L"Search",
           !data.selected,
           true,
           {"input", 0, 1}},
          {"match",
           data.suggestion ? CommandPresentationKind::kSuggestion
                           : CommandPresentationKind::kOpenTab,
           data.suggestion ? offered : L"Documentation",
           L"",
           L"Open",
           data.selected,
           true,
           {"match", 0, 1}}};
      show(sink, {1, rows, data.available ? 2u : 1u, nullptr, false,
                  data.selected ? offered : nullptr, data.selected});
    };
    presentation.hover = [](void* context, uint64_t, size_t index) {
      static_cast<State*>(context)->selected = index == 1;
      return true;
    };
    presentation.submit = [](void* context, uint64_t, size_t, bool,
                             bool provider_only, bool) {
      auto& data = *static_cast<State*>(context);
      if (!provider_only && data.query == L"docs") {
        Check(data.selected, "Return submitted the fallback search");
        ++data.submits;
        return CommandResult::kDismiss;
      }
      return CommandResult::kNone;
    };
    presentation.split_state = [](void*) { return CommandSplitState::kFull; };
    Check(bar.BindPresentation(presentation), "Could not bind preview fixture");
    owner.value.Content(bar.Root());
    PumpUntil([&] { return bar.Root().IsLoaded(); });
    bar.Resize(510, 480);
    bar.Open(L"docs", true);
    bar.SettleOpening();
    auto field = bar.input_;
    PumpUntil([&] { return field.FocusState() != FocusState::Unfocused; });
    bar.Resolve(1);
    Check(field.Text() == state.address &&
              field.SelectedText() == field.Text() && state.query == L"docs" &&
              bar.Query() == L"docs" && !state.submits,
          "Preview replaced the draft or failed to select the long address");
    bar.Root().UpdateLayout();
    std::puts("Command URL preview ready");
    bar.Resolve(-1);
    state.address = L"https://example.test/docs#guide";
    bar.Resolve(1);
    Check(field.Text() == state.address && bar.Query() == L"docs",
          "A second URL preview changed the lookup");
    bar.Root().UpdateLayout();
    std::puts("Command short URL preview ready");
    field.Select(3, 0);
    bar.RefreshResults();
    Check(field.SelectionStart() == 3 && !bar.AcceptCompletion(false),
          "A refresh or Right displaced a native caret");
    bar.Resolve(-1);
    Check(field.Text() == L"docs", "Returning to input lost the draft");
    state.suggestion = true;
    bar.Resolve(1);
    Check(field.Text() == L"docs guide" && field.SelectedText() == L" guide",
          "Exact query prefix was replaced");
    // Simulate preedit and cancellation with the real TextChanged handler.
    const auto edits = std::make_shared<unsigned>(0);
    auto observe =
        field.TextChanged(auto_revoke, [edits](auto&&, auto&&) { ++*edits; });
    const auto type = [&](const wchar_t* text) {
      const auto before = *edits;
      field.Text(text);
      PumpUntil([&] { return *edits != before; });
    };
    bar.composing_ = true;
    Check(!bar.AcceptCompletion(true), "Tab overrode composition");
    type(L"docs preedit");
    Check(state.query == L"docs" && state.selected && bar.preview_draft_,
          "Intermediate IME text discarded the draft");
    type(L"docs guide");
    bar.FinishComposition();
    Check(state.query == L"docs" && state.selected && bar.preview_draft_,
          "Cancelling composition committed a preview");
    bar.composing_ = true;
    type(L"docs preedit");
    type(L"docs");
    bar.FinishComposition();
    Check(state.query == L"docs" && !state.selected && !bar.preview_draft_ &&
              field.Text() == L"docs",
          "Completing the original draft restored its rejected suffix");
    bar.Resolve(1);
    bar.composing_ = true;
    type(L"docs edited");
    bar.FinishComposition();
    Check(state.query == L"docs edited" && !state.selected,
          "Committed IME text did not become the next query");
    type(L"docs");
    bar.Resolve(1);
    field.SelectedText(L"");
    PumpUntil([&] { return !state.selected && field.Text() == L"docs"; });
    bar.Resolve(1);
    Check(bar.Submit({}, false, {}, {}, true) && !state.submits &&
              !bar.split_warning_.Text().empty() && bar.split_notice_.Parent(),
          "A full split failed to warn before completion");
    Check(bar.AcceptCompletion(false) && field.SelectionStart() == 10 &&
              !field.SelectionLength() && state.query == L"docs guide",
          "Right did not accept the suggested query for editing");
    Check(bar.split_warning_.Text().empty() && !bar.split_notice_.Parent(),
          "Accepted completion retained the previous split warning");
    field.Text(L"docs");
    PumpUntil([&] { return state.query == L"docs"; });
    state.suggestion = false;
    Check(presentation.hover(&state, 1, 1), "Pointer selection failed");
    bar.RefreshResults();
    Check(
        bar.AcceptCompletion(true) && state.query == state.address &&
            field.SelectionStart() == static_cast<int>(state.address.size()) &&
            !field.SelectionLength(),
        "Tab failed to accept the pointer-selected address");
    field.SelectedText(L"-edited");
    PumpUntil([&] { return state.query == state.address + L"-edited"; });
    field.Text(L"docs");
    PumpUntil([&] { return state.query == L"docs"; });
    bar.Resolve(1);
    state.available = false;
    bar.AcceptCompletion(true);
    Check(field.Text() == L"docs" && !bar.preview_draft_ && !state.submits,
          "Accepted a stale completion");
    state.available = true;
    bar.Resolve(1);
    const auto row = bar.controls_.at("match");
    state.stale = true;
    bar.RefreshResults();
    Check(field.Text() == L"docs" && !bar.preview_draft_ && !state.submits &&
              !bar.AcceptCompletion(true),
          "An inactive owner retained its preview");
    state.stale = false;
    Check(bar.CurrentRow(row) &&
              bar.Submit(row->index, false, row->query, row->ticket) &&
              state.submits == 1 && !bar.presented(),
          "A refused background refresh disabled the displayed row");
    Check(!bar.CurrentRow(row), "A closed command bar accepted a row");
    bar.Open(L"docs", true);
    bar.Resolve(1);
    state.stale = true;
    bar.RefreshResults();
    bar.RefreshResults();
    state.stale = false;
    state.available = false;
    Check(!bar.Submit() && bar.presented() && state.submits == 1 &&
              field.Text() == L"docs",
          "Return replaced an unavailable preview with the default result");
    state.available = true;
    bar.Resolve(1);
    Check(field.FocusState() != FocusState::Unfocused && bar.Submit() &&
              state.submits == 2 && !bar.presented() && !bar.preview_draft_,
          "Return changed the target or left a preview open");
    bar.Open(L"other", true);
    Check(field.Text() == L"other", "Reopening restored a stale completion");
    bar.Dismiss(false, false);
    owner.value.Content(application_host);
    PumpUntil([&] { return !bar.Root().IsLoaded(); });
  }

  static int Run(void* context) {
    std::puts("sidebar_component=run_entered");
    try {
      OwnedWindow owner;
      const auto closed = std::make_shared<bool>(false);
      owner.value.Closed([closed](auto&&, auto&&) { *closed = true; });
      Grid application_host;
      owner.value.Content(application_host);
      owner.value.Activate();
      PumpUntil([&] {
        return application_host.IsLoaded() && application_host.XamlRoot();
      });
      {
        SidebarStyle style;
        style.Apply({255, 235, 235, 235}, false);
        std::puts("sidebar_component=style_ready");
        {
          // The complete run mounts the same controls as the focused modes.
          // Pump the dispatcher there too, including layout after flyouts.
          // Match the existing browser's public custom-message-loop filter.
          const auto module =
              GetModuleHandleW(L"Microsoft.UI.Windowing.Core.dll");
          Check(module, "Protection component input provider is not loaded");
          protection_pretranslate_ =
              reinterpret_cast<decltype(protection_pretranslate_)>(
                  GetProcAddress(module, "ContentPreTranslateMessage"));
          Check(protection_pretranslate_,
                "Protection component public message filter is unavailable");
          std::puts("sidebar_component=protection_house_pretranslate_ready");
        }
        if (static_cast<Fixtures*>(context)->about_release_only) {
          AboutReleaseControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("about_release_checks=passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->update_ready_only) {
          UpdateReadyControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-156 update ready passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->chromium_tabs_only) {
          ChromiumTabControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-319 Chromium tabs passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->split_import_only) {
          SplitImportControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-323 split import passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->command_preview_only) {
          CommandPreviewControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Command preview passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->profile_autofill_only) {
          ProfilesSettingsControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Profile autofill passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->general_settings_only) {
          GeneralSettingsControls(owner, application_host, true);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-136 general settings passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->firefox_import_only) {
          FirefoxImportControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-321 Firefox import passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->search_providers_only) {
          SearchProviderControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("QUI-44 search providers passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->site_appearance_only) {
          SiteTransparencyControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        if (static_cast<Fixtures*>(context)->protection_only) {
          SpacesProtectionState(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        if (static_cast<Fixtures*>(context)->library_motion_only) {
          LibrarySearchHandoff(owner, application_host);
          LibraryMotion(owner, application_host);
          LibraryViewportBounds(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        if (static_cast<Fixtures*>(context)->frequent_sites_only) {
          FrequentSitesControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Frequent sites passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->middle_click_only) {
          MiddleClickControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Middle-click tests passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->application_icons_only) {
          ApplicationIconControls(owner, application_host, true);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Application icons passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->resize_pointer_only) {
          SplitResizeControlsFixture(owner, application_host, true);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        if (static_cast<Fixtures*>(context)->site_editor_only) {
          SiteTransparencyControls(owner, application_host, true);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Site editor passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->folios_only) {
          FolioControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Folio Library passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->empty_search_only) {
          EmptySearchControls(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          std::puts("Empty search passed");
          return 0;
        }
        if (static_cast<Fixtures*>(context)->getting_started_only) {
          GettingStartedControls(owner);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        if (static_cast<Fixtures*>(context)->spaces_drag_only) {
          SpacesManagerDrag(owner, application_host);
          owner.Close();
          PumpUntil([&] { return *closed; });
          return 0;
        }
        SpacesManagerDrag(owner, application_host);
        PinnedReturnInput();
        ClearControl();
        ClearSnapshot(owner, application_host);
        TabBodyBrushes();
        std::puts("sidebar_component=folder_icons");
        FolderIcons();
        std::puts("sidebar_component=folder_snapshots");
        FolderSnapshots();
        EssentialFlyout(application_host);
        std::puts("sidebar_component=folder_composition");
        FolderComposition(application_host);
        std::puts("sidebar_component=drag_faces_before");
        DragFaces(owner, application_host);
        std::puts("sidebar_component=drag_faces_after");
        MountedSpringWitness(owner, application_host);
        MountedContinuity(owner, application_host);
        SpaceOverflow(owner, application_host);
        FooterSpaceSettings(owner, application_host);
        QuickViewMotion(owner);
        RegularPinContinuity(owner, application_host);
        LongListLiftTiming(owner, application_host);
        SplitDropControls(owner, application_host);
        SidebarSplitJoinControls(owner, application_host);
        SplitResizeControlsFixture(owner, application_host);
        TabWindowDragControls(owner, application_host);
        TabWindowMenuControls(owner, application_host);
        SplitVisualControls(owner, application_host);
        PrivateSplitControls();
        DragPlacement(owner, application_host);
        // The default run also mounts other browser surfaces. Allow the
        // full sidebar sequence to run independently of those windows.
        if (!static_cast<Fixtures*>(context)->sidebar_only) {
          MediaPresentationControls(owner, application_host, {});
          LibrarySearchHandoff(owner, application_host);
          LibraryMotion(owner, application_host);
          LibraryViewportBounds(owner, application_host);
          TitleBarLayout(owner, application_host);
          ContentBlockingControls(owner, application_host);
          PageConnectionHeader(owner, application_host);
          ApplicationIconControls(owner, application_host);
          ShortcutHints();
          ShortcutSettingsControls(owner, application_host);
          GeneralSettingsControls(owner, application_host);
          UpdateReadyControls(owner, application_host);
          GettingStartedControls(owner);
          ProfilesSettingsControls(owner, application_host);
          LinksSettingsControls(owner, application_host);
          GlanceQuickViewControls(owner);
          SiteTransparencyControls(owner, application_host);
          EmptySearchControls(owner, application_host);
          SharedChromeSurface(owner, application_host);
        }
        std::puts("sidebar_component=continuity_before");
        Continuity(owner, application_host);
        std::puts("sidebar_component=space_picker_state_before");
        SpacePickerState();
        std::puts("sidebar_component=favicon_continuity_before");
        FaviconContinuity(*static_cast<Fixtures*>(context));
        ReturnFaviconContinuity(*static_cast<Fixtures*>(context));
        std::puts("sidebar_component=continuity_after");
        std::puts("sidebar_component=placement_drag_checked");
        unsigned actions = 0;
        uint64_t last_ticket = 0;
        SidebarSpaces sidebar(
            style, [](auto, auto, auto) {}, [] {}, [] { return true; },
            [](bool) {}, [](const Button&) {}, true, nullptr);
        std::puts("sidebar_component=sidebar_ready");
        const auto publish = [&](std::span<const SidebarRowDisplay> rows,
                                 uint64_t ticket, HWND owner = nullptr) {
          const PinnedSidebarTarget targets[] = {
              {"space-a", 1}, {"tab-a", ticket}, {"tab-b", 3}};
          sidebar.Update(
              rows, targets,
              [&](auto, uint64_t value) {
                ++actions;
                last_ticket = value;
              },
              owner);
        };
        const SidebarRowDisplay first[] = {
            {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false,
             false},
            {SidebarRowKind::kRegular, "tab-a", L"A document", L"", true, false,
             false},
        };
        publish(first, 2);
        const auto check_pinned_heading = [&](const wchar_t* title,
                                              const wchar_t* disclosure) {
          sidebar.SettleSpaceHeading();
          const auto visual = sidebar.space_heading_visual_;
          const auto label = sidebar.pinned_heading_.Content().try_as<Grid>();
          Check(visual && label == visual->label &&
                    label.Children().Size() == 2 &&
                    label.ColumnDefinitions().Size() == 2 &&
                    label.Children().GetAt(0) == visual->icons &&
                    label.Children().GetAt(1).as<TextBlock>().Text() == title &&
                    visual->title.FontSize() == 12 &&
                    visual->title.FontWeight().Weight == 600 &&
                    visual->chevron.Glyph() == L"\uE76C" &&
                    visual->rotation.Angle() ==
                        (std::wstring_view(disclosure) == L"\uE76C" ? 0 : 90),
                "Pinned Space heading lost its shared icon/disclosure or "
                "typography");
          Inert(visual->icons);
        };
        const auto visual = sidebar.space_heading_visual_;
        SidebarSpaces::PresentSpaceHeading(visual, true, false);
        Check(visual->icon.Opacity() == 0 && visual->chevron.Opacity() == 1,
              "Immediate/reduced-motion disclosure did not replace the icon");
        SidebarSpaces::PresentSpaceHeading(visual, false, false);
        Check(visual->icon.Opacity() == 1 && visual->chevron.Opacity() == 0 &&
                  !visual->motion && actions == 0,
              "Disclosure reset changed commands or retained an animation");
        const auto initial_heading = sidebar.pinned_heading_.Content();
        const auto initial_heading_background =
            sidebar.pinned_heading_.Background();
        for (unsigned repeat = 0; repeat < 2; ++repeat) {
          publish(first, 2);
          sidebar.Refresh(sidebar.last_[0], sidebar.controls_[0]);
          check_pinned_heading(L"Home", L"\uE70D");
          Check(sidebar.pinned_heading_.Content() == initial_heading &&
                    sidebar.pinned_heading_.Background() ==
                        initial_heading_background,
                "Identical pinned rows replaced the heading visual or styling");
        }
        unsigned prepared_offers = 0;
        sidebar.BindPinnedSidebarPlacement(
            [](const auto&, uint64_t) {
              return std::optional<
                  std::vector<std::pair<std::string, std::wstring>>>(
                  std::in_place);
            },
            [&](const auto&, uint64_t, auto, const auto&) {
              return ++prepared_offers;
            },
            [](uint64_t) { return true; }, [] { return true; });
        const auto original = sidebar.controls_[1].root;
        const auto button = sidebar.controls_[1].button;
        Check(sidebar.essentials_.Visibility() == Visibility::Visible,
              "Empty Essentials disappeared");
        Check(sidebar.rows_.Children().Size() == 2,
              "Empty Pins affordance missing");
        Check(sidebar.last_.size() == 2, "Empty affordance created model rows");

        const SidebarRowDisplay inserted[] = {
            first[0],
            first[1],
            {SidebarRowKind::kRegular, "tab-b", L"B document", L"", false,
             false, false},
        };
        publish(inserted, 22);
        const auto second_button = sidebar.controls_[2].button;
        const auto has_essential_choice = [](const Button& source) {
          const auto menu = source.ContextFlyout().try_as<MenuFlyout>();
          return menu &&
                 std::ranges::any_of(menu.Items(), [](const auto& item) {
                   const auto choice = item.template try_as<MenuFlyoutItem>();
                   return choice && choice.Text() == L"Add to Essentials";
                 });
        };
        const auto* first_target =
            sidebar.CurrentPinnedPlacementRow("tab-a", button);
        const auto* second_target =
            sidebar.CurrentPinnedPlacementRow("tab-b", second_button);
        Check(has_essential_choice(button) &&
                  has_essential_choice(second_button) && first_target &&
                  first_target->id == "tab-a" && first_target->ticket == 22 &&
                  second_target && second_target->id == "tab-b" &&
                  second_target->ticket == 3 && prepared_offers == 0,
              "Constructing source-specific context choices prepared offers or "
              "lost the exact current source");
        Check(!sidebar.CurrentPinnedPlacementRow("tab-a", second_button) &&
                  !sidebar.CurrentPinnedPlacementRow("tab-b", button),
              "A context choice accepted a different source control");
        second_button.IsEnabled(false);
        Check(!sidebar.CurrentPinnedPlacementRow("tab-b", second_button),
              "A disabled context source retained placement eligibility");
        second_button.IsEnabled(true);
        Check(sidebar.controls_[1].root == original &&
                  sidebar.controls_[1].button == button,
              "Insertion replaced a surviving row");
        sidebar.InvokePinnedRow(button, "tab-a", PinnedSidebarAction::kSelect);
        Check(actions == 1 && last_ticket == 22,
              "Retained row used an obsolete action ticket");
        const SidebarRowDisplay reordered[] = {first[0], inserted[2], first[1]};
        publish(reordered, 23);
        Check(sidebar.controls_[2].root == original,
              "Reordering replaced the grabbed row");
        const auto* refreshed_target =
            sidebar.CurrentPinnedPlacementRow("tab-a", button);
        Check(refreshed_target && refreshed_target->ticket == 23 &&
                  prepared_offers == 0,
              "Retained context source used an obsolete ticket or prepared "
              "during refresh");

        std::puts("sidebar_component=drag_visual_begin");
        const auto& row = sidebar.last_[2];
        sidebar.controls_[2].hovered = true;
        sidebar.RefreshTabVisual(row, sidebar.controls_[2]);
        SidebarSpaces::RowControls ghost;
        ghost.hovered = true;
        const auto preview = sidebar.TabRow(row, ghost, false);
        sidebar.RefreshTabVisual(row, ghost);
        Check(preview.Height() == original.Height() &&
                  ghost.button.Padding() == button.Padding() &&
                  preview.CornerRadius() == original.CornerRadius() &&
                  preview.Background() == original.Background() &&
                  preview.ColumnDefinitions().GetAt(1).Width() ==
                      original.ColumnDefinitions().GetAt(1).Width(),
              "Drag visual differs from the real row's state or geometry");
        const auto source_label = button.Content().as<Grid>();
        const auto ghost_label = ghost.button.Content().as<Grid>();
        Check(
            source_label.ColumnDefinitions().GetAt(0).Width() ==
                    ghost_label.ColumnDefinitions().GetAt(0).Width() &&
                source_label.Children().GetAt(1).as<TextBlock>().Text() ==
                    ghost_label.Children().GetAt(1).as<TextBlock>().Text() &&
                source_label.Children().GetAt(1).as<TextBlock>().FontSize() ==
                    ghost_label.Children().GetAt(1).as<TextBlock>().FontSize(),
            "Drag icon spacing, title or typography differs");
        sidebar.MakeDragVisualInert(preview);
        Inert(preview);
        Check(actions == 1,
              "Constructing a drag visual invoked a model action");

        std::puts("sidebar_component=space_snapshot_begin");
        const auto original_accessibility =
            Automation::AutomationProperties::GetAccessibilityView(original);
        button.IsEnabled(false);
        sidebar.BlockSpacePointerInput();
        sidebar.BlockSpacePointerInput();
        sidebar.BeginDrag("tab-a", button, nullptr);
        Check(!sidebar.content_.IsHitTestVisible() && !sidebar.drag_ &&
                  !button.IsEnabled() && !sidebar.TabClickBlocked("tab-a") &&
                  Automation::AutomationProperties::GetAccessibilityView(
                      original) == original_accessibility,
              "Space motion changed child availability/AX or admitted a drag");
        sidebar.CancelMotion();
        Check(sidebar.content_.IsHitTestVisible() && !button.IsEnabled(),
              "Cancel did not restore parent input or changed child "
              "availability");
        sidebar.content_.IsHitTestVisible(false);
        sidebar.BlockSpacePointerInput();
        sidebar.AnimateSpace(1);
        sidebar.StopSpaceMotion();
        Check(!sidebar.content_.IsHitTestVisible(),
              "Motion settlement overwrote an already inert parent");
        sidebar.content_.IsHitTestVisible(true);
        button.IsEnabled(true);

        sidebar.SnapshotSpace();
        Check(sidebar.outgoing_space_.Visibility() == Visibility::Visible &&
                  !sidebar.outgoing_space_.IsHitTestVisible(),
              "Outgoing Space is interactive");
        Inert(sidebar.outgoing_space_.Child());
        sidebar.StopSpaceMotion();
        Check(
            !sidebar.outgoing_space_.Child() && sidebar.space_offset_.X() == 0,
            "Interrupted Space transition retained an obsolete view");
        SidebarRowTransitions(sidebar.rows_, false);
        Check(sidebar.rows_.ChildrenTransitions().Size() == 0,
              "Reduced-motion path retained row transitions");

        publish(first, 24);
        Check(sidebar.controls_[1].root == original,
              "Removal replaced a surviving row");
        Check(
            !sidebar.CurrentPinnedPlacementRow("tab-b", second_button),
            "A retired source control retained context placement eligibility");
        const SidebarRowDisplay pinned[] = {
            first[0],
            {SidebarRowKind::kPin, "tab-a", L"A document", L"", true, false,
             true},
        };
        publish(pinned, 25);
        Check(sidebar.rows_.Children().Size() == 2 &&
                  sidebar.rows_.Children().GetAt(0) ==
                      sidebar.controls_[1].root &&
                  sidebar.rows_.Children().GetAt(1) == sidebar.pins_end_slot_ &&
                  sidebar.pins_end_slot_ &&
                  sidebar.pins_end_slot_.Height() == 0,
              "A real pin lost its row or logical root-Pins append slot");
        const SidebarRowDisplay essential[] = {
            first[0],
            {SidebarRowKind::kEssential, "tab-a", L"A document", L"", true,
             false, true},
        };
        publish(essential, 26);
        Check(
            sidebar.essentials_.Children().Size() == 1 &&
                sidebar.essentials_.Children().GetAt(0) ==
                    sidebar.controls_[1].root &&
                sidebar.controls_[1].root.Children().Size() == 1 &&
                sidebar.controls_[1].root.Children().GetAt(0) ==
                    sidebar.controls_[1].button &&
                sidebar.controls_[1].root.Height() == 52 &&
                sidebar.controls_[1].button.Height() == 52 &&
                sidebar.rows_.Children().Size() == 1,
            "Essentials projection did not retain its real tile in the editor "
            "container");
        const auto essential_button = sidebar.controls_[1].button;
        const auto essential_root = sidebar.controls_[1].root;
        const auto essential_icon = essential_button.Content();
        Check(SidebarSpaces::CanRenameInline(sidebar.last_[1]),
              "Essential tile cannot use the existing inline editor");
        publish(essential, 26);
        Check(sidebar.controls_[1].root == essential_root &&
                  sidebar.controls_[1].button == essential_button &&
                  essential_button.Content() == essential_icon &&
                  Automation::AutomationProperties::GetName(essential_button) ==
                      L"Essential A document",
              "Repeated publication replaced the Essential tile or its "
              "accessible name");
        sidebar.BindPinnedInlineTabRename(
            {nullptr,
             +[](void*, const char*, const wchar_t*) { return uint64_t{1}; },
             +[](void*, uint64_t, const wchar_t*) {
               return InlineTabRenameResult::kDone;
             }},
            +[](void*, uint64_t, uint64_t) { return true; },
            [] { return true; }, [] { return true; },
            +[](void*, uint64_t) -> const wchar_t* { return L"A document"; });
        const auto has_rename = [&] {
          const auto menu =
              sidebar.controls_[1].button.ContextFlyout().try_as<MenuFlyout>();
          return menu &&
                 std::ranges::any_of(menu.Items(), [](const auto& item) {
                   const auto action = item.template try_as<MenuFlyoutItem>();
                   return action && action.Text() == L"Rename…";
                 });
        };
        Check(has_rename(), "Selected Essential has no existing Rename action");
        SidebarRowDisplay inactive[] = {essential[0], essential[1]};
        inactive[1].selected = false;
        publish(inactive, 26);
        Check(has_rename(), "Unselected Essential lost metadata Rename");
        sidebar.BindPinnedInlineTabRename(
            sidebar.inline_rename_callbacks_, sidebar.validate_pinned_rename_,
            [] { return true; }, [] { return true; });
        Check(!has_rename(),
              "Legacy binding exposed Essential Rename without canonical text");
        sidebar.BindPinnedInlineTabRename({}, nullptr, {}, {});
        publish(first, 27);
        Check(sidebar.rows_.Children().Size() == 2 && sidebar.last_.size() == 2,
              "Unpin did not restore the ordinary projection");
        Favicons(sidebar, *static_cast<const Fixtures*>(context));
        HighResolutionFavicons(sidebar, *static_cast<const Fixtures*>(context));
        LiveFaviconEvents(owner, application_host,
                          *static_cast<const Fixtures*>(context));
        std::string menu_space;
        unsigned menu_builds = 0;
        std::function<bool()> menu_current;
        const auto bind_menu = [&](const Button&, const std::string& id,
                                   std::function<bool()> current) {
          ++menu_builds;
          menu_space = id;
          menu_current = std::move(current);
          return MenuFlyout();
        };
        const auto prepare = [&] {
          return sidebar.PrepareSpaceSettingsMenu(
              sidebar.space_settings_scope_->heading);
        };
        sidebar.BindSpaceSettings(bind_menu);
        Check(menu_builds == 0 && !sidebar.pinned_heading_.ContextFlyout(),
              "The heading cached a menu before the manager could bind");
        const auto current_menu = prepare();
        Check(menu_space == "space-a" && sidebar.space_settings_.IsEnabled() &&
                  current_menu,
              "Space settings did not resolve the heading's current Space");
        const auto current_source = menu_current;
        Check(menu_builds == 1 && current_source(),
              "The first Space menu source is not current");
        const SidebarRowDisplay collapsed[] = {
            {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, true,
             false},
            first[1],
        };
        publish(collapsed, 28);
        Check(menu_builds == 1 && current_source() &&
                  sidebar.space_settings_scope_->popup == current_menu,
              "A harmless same-Space publication rebuilt the settings menu");
        const auto refreshed = prepare();
        Check(refreshed && refreshed != current_menu && menu_builds == 2 &&
                  !current_source() && menu_current(),
              "A second request reused the first menu or its authority");
        const auto refreshed_source = menu_current;
        sidebar.BindSpaceSettings(bind_menu);
        Check(!refreshed_source() && prepare() && menu_builds == 3 &&
                  menu_current() &&
                  sidebar.space_settings_scope_->popup != refreshed,
              "Replacing the factory retained an old Space menu admission");
        const auto rebound_source = menu_current;
        HWND menu_owner = nullptr;
        check_hresult(
            owner.value.as<::IWindowNative>()->get_WindowHandle(&menu_owner));
        publish(collapsed, 28, menu_owner);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!rebound_source() && menu_current(),
              "Changing owner retained the previous menu admission");
        const auto owner_source = menu_current;
        publish(collapsed, 28);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!owner_source() && !rebound_source() && menu_current(),
              "Restoring an owner revived its previous menu admission");
        const auto restored_source = menu_current;
        Check(sidebar.pinned_heading_.Content() == initial_heading,
              "Collapse replaced the mounted Space heading visual");
        const auto label = sidebar.pinned_heading_.Content();
        sidebar.Refresh(sidebar.last_[0], sidebar.controls_[0]);
        Check(sidebar.pinned_heading_.Content() == label &&
                  sidebar.rows_.Children().Size() == 1,
              "Unchanged disclosure rebuilt its content or showed collapsed "
              "Pins");
        check_pinned_heading(L"Home", L"\uE76C");
        const SidebarRowDisplay other_space[] = {
            {SidebarRowKind::kSpace, "space-b", L"Work", L"", true, false,
             false},
        };
        publish(other_space, 29);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!restored_source() && menu_current(),
              "Switching Space retained the previous menu admission");
        const auto other_source = menu_current;
        check_pinned_heading(L"Work", L"\uE70D");
        publish(collapsed, 30);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!other_source() && !rebound_source() && menu_current(),
              "Returning to a Space revived an already retired menu");
        check_pinned_heading(L"Home", L"\uE76C");
        sidebar.Refresh(sidebar.last_[0], sidebar.controls_[0]);
        check_pinned_heading(L"Home", L"\uE76C");
        const auto pinned_source = menu_current;
        sidebar.Update(collapsed);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!pinned_source() && menu_current(),
              "Changing browser mode retained its previous menu admission");
        const auto legacy_source = menu_current;
        publish(collapsed, 30);
        Check(!!prepare(), "A new Space scope did not resolve its menu");
        Check(!legacy_source() && !pinned_source() && menu_current(),
              "Restoring browser mode revived its previous menu admission");
        std::function<bool()> retired_during_factory;
        Controls::Primitives::FlyoutBase reentrant_menu{nullptr};
        sidebar.BindSpaceSettings([&](const Button&, const std::string&,
                                      std::function<bool()> current) {
          retired_during_factory = std::move(current);
          sidebar.BindSpaceSettings(bind_menu);
          reentrant_menu = prepare();
          return MenuFlyout();
        });
        Check(!prepare() && retired_during_factory &&
                  !retired_during_factory() && menu_current() &&
                  sidebar.space_settings_scope_->popup == reentrant_menu,
              "An old factory completion replaced the reentrant binding menu");
        const auto generation = sidebar.space_motion_generation_;
        sidebar.CancelMotion();
        Check(sidebar.space_motion_generation_ > generation &&
                  !sidebar.outgoing_space_.Child(),
              "Cancellation left an old Space completion eligible");
        const auto retired_source = menu_current;
        const auto retired_heading = sidebar.space_heading_visual_;
        sidebar.Update({});
        Check(!retired_source(),
              "Retiring the sidebar retained the menu's pending authority");
        Check(!sidebar.space_heading_visual_ && !retired_heading->motion &&
                  retired_heading->icon.Opacity() == 1 &&
                  retired_heading->chevron.Opacity() == 0,
              "Retired heading retained an animation or focus affordance");
        Check(!sidebar.active() && sidebar.last_.empty(),
              "Retired sidebar retained an active model");
        std::puts("sidebar_component=legacy_sidebar_begin");
        SidebarSpaces legacy(
            style, [](auto, auto, auto) {}, [] {}, [] { return true; },
            [](bool) {}, [](const Button&) {}, true, nullptr);
        const auto initial_legacy_scope = legacy.space_settings_scope_;
        Check(initial_legacy_scope && initial_legacy_scope->id.empty() &&
                  legacy.heading_.ContextFlyout() &&
                  legacy.CurrentSpaceSettingsScope(initial_legacy_scope),
              "Construction removed the initial legacy heading Edit menu");
        SidebarRowDisplay spaces[] = {
            {SidebarRowKind::kSpace, "space-a", L"Home", L"", true, false,
             false},
            {SidebarRowKind::kSpace, "space-b", L"Work", L"", false, true,
             false},
        };
        const auto heading_title = [&] {
          return legacy.heading_.Content()
              .as<Grid>()
              .Children()
              .GetAt(1)
              .as<TextBlock>()
              .Text();
        };
        legacy.Update(spaces);
        Check(!legacy.CurrentSpaceSettingsScope(initial_legacy_scope),
              "The first publication retained the constructor menu admission");
        Check(heading_title() == L"Home", "Initial shared heading is wrong");
        const auto shared_heading = legacy.heading_;
        spaces[0].selected = false;
        spaces[1].selected = true;
        legacy.Update(spaces);
        Check(heading_title() == L"Work",
              "Shared heading did not render Space B");
        spaces[0].selected = true;
        spaces[1].selected = false;
        legacy.Update(spaces);
        Check(legacy.heading_ == shared_heading && heading_title() == L"Home" &&
                  legacy.displayed_heading_space_ == "space-a",
              "A to B to A reused stale shared-heading content");
        const auto selected_legacy_scope = legacy.space_settings_scope_;
        legacy.Update({});
        const auto empty_legacy_scope = legacy.space_settings_scope_;
        Check(!legacy.CurrentSpaceSettingsScope(selected_legacy_scope) &&
                  empty_legacy_scope && empty_legacy_scope->id.empty() &&
                  legacy.CurrentSpaceSettingsScope(empty_legacy_scope) &&
                  legacy.heading_.ContextFlyout(),
              "An empty legacy publication lost Edit or kept the old Space");
        const auto empty_legacy_menu = legacy.heading_.ContextFlyout();
        legacy.Update({});
        Check(legacy.CurrentSpaceSettingsScope(empty_legacy_scope) &&
                  legacy.heading_.ContextFlyout() == empty_legacy_menu,
              "An unchanged empty legacy publication rebuilt its Edit menu");
        std::puts("sidebar_component=private_motion_state_begin");
        PrivateWindow privacy({}, [] {}, true);
        privacy.sidebar_host_.Content(privacy.sidebar_frame_);
        Button disabled;
        disabled.IsEnabled(false);
        privacy.sidebar_frame_.Children().Append(disabled);
        privacy.sidebar_visible_ = false;
        privacy.sidebar_motion_shown_ = false;
        privacy.StopSidebarMotion(false);
        const auto private_width = appearance::kSidebarWidth;
        Check(privacy.PresentedSidebarWidth(private_width) == 0,
              "Hidden private sidebar retained a page rail");
        privacy.sidebar_motion_.emplace(SidebarFrame{private_width, 0},
                                        SidebarFrame{});
        const auto private_start = SidebarSlide::Clock::now();
        privacy.sidebar_motion_->Advance(private_start);
        privacy.sidebar_motion_->Advance(private_start +
                                         std::chrono::microseconds(63700));
        Check(privacy.PresentedSidebarWidth(private_width) ==
                      std::round(private_width * 0.23) &&
                  !privacy.sidebar_visible_ &&
                  !privacy.sidebar_host_.IsHitTestVisible() &&
                  !privacy.sidebar_host_.IsEnabled(),
              "Closing private sidebar lost its actual rail or remained "
              "interactive");
        const auto private_generation = privacy.sidebar_motion_generation_;
        privacy.StopSidebarMotion(false);
        Check(privacy.sidebar_motion_generation_ > private_generation &&
                  privacy.PresentedSidebarWidth(private_width) == 0 &&
                  privacy.sidebar_host_.Visibility() == Visibility::Collapsed &&
                  !disabled.IsEnabled(),
              "Private close settlement retained the old rail or changed a "
              "child");
        privacy.sidebar_visible_ = true;
        privacy.sidebar_motion_shown_ = true;
        privacy.StopSidebarMotion(false);
        Check(privacy.PresentedSidebarWidth(private_width) == private_width &&
                  privacy.sidebar_host_.Visibility() == Visibility::Visible &&
                  privacy.sidebar_host_.IsHitTestVisible() &&
                  privacy.sidebar_host_.IsEnabled() && !disabled.IsEnabled(),
              "Private reopen failed to restore its ancestor input boundary");
        std::puts(
            "Sidebar unmounted component construction/state checks passed");
      }
      owner.Close();
      PumpUntil([&] { return *closed; });
      return 0;
    } catch (const winrt::hresult_error& error) {
      std::printf("WinUI error 0x%08lx\n", error.code().value);
      std::printf("WinUI message: %s\n",
                  winrt::to_string(error.message()).c_str());
    } catch (const std::exception& error) {
      std::puts(error.what());
    }
    return 1;
  }

  static void SpacesProtectionState(OwnedWindow& owner,
                                    const Grid& application_host) {
    SpacesManagerApi bridge{
        kSpacesManagerVersion, sizeof(SpacesManagerApi),
        [](HWND, void*, SpacesManagerCallback, SpacesManagerCommitStyle) {
          return true;
        },
        [](HWND, void*, const SpacesManagerColumn*, size_t,
           const SpacesManagerProfile*, size_t,
           const SpacesManagerProtectionState&, const SpacesManagerResult&,
           const wchar_t*) { return true; },
        [](HWND, void*, uint64_t) { return true; }};
    Check(ValidSpacesManagerApi(&bridge),
          "Spaces API rejected its exact layout");
    bridge.version = 2;
    Check(!ValidSpacesManagerApi(&bridge),
          "Spaces API accepted a column without grain");
    bridge.version = kSpacesManagerVersion;
    --bridge.size;
    Check(!ValidSpacesManagerApi(&bridge),
          "Spaces API accepted a mismatched struct size");
    struct Provider {
      SpacesManager* manager = nullptr;
      uint64_t request = 0, precheck_request = 0;
      uint64_t draft_ticket = 0;
      std::string draft_profile;
      unsigned validations = 0, submissions = 0, cancellations = 0;
      unsigned installations = 0;
      unsigned authentication_reads = 0;
      uint32_t credential = 0, protection_mode = 0;
      std::wstring text, argument;
      bool refuse = false;
      std::function<bool(uint64_t, const SpaceStyleDisplay&)> save;
      SpacesManagerProtectionMethod method =
          SpacesManagerProtectionMethod::kNone;
    } provider;
    SidebarStyle style;
    style.Apply({255, 235, 235, 235}, false);
    SpacesManager manager(style);
    provider.manager = &manager;
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    manager.Bind(
        hwnd, &provider,
        [](void* context, const SpacesManagerRequest& request) {
          auto& state = *static_cast<Provider*>(context);
          if (request.action == SpacesManagerAction::kCheckMoveTab) {
            state.precheck_request = request.request;
            return state.manager->CanInvoke(request.request);
          }
          if (request.action == SpacesManagerAction::kValidateName)
            return request.text_count != 0;
          if (request.action == SpacesManagerAction::kCreateSpaceDraft) {
            state.draft_ticket = request.ticket;
            state.draft_profile = request.destination_space;
            return true;
          }
          if (request.action == SpacesManagerAction::kReadAuthentication) {
            ++state.authentication_reads;
            return true;
          }
          if (request.action == SpacesManagerAction::kValidateSecret) {
            ++state.validations;
            // Synthetic provider admission only; shared Core policy has its own
            // tests.
            return std::wstring_view(request.text, request.text_count) ==
                       L"owned-passcode" &&
                   std::wstring_view(request.argument,
                                     request.argument_count) ==
                       L"owned-passcode";
          }
          if (request.action == SpacesManagerAction::kCancelRequest)
            ++state.cancellations;
          if (request.action == SpacesManagerAction::kInstallStorageSupport) {
            ++state.installations;
            state.request = request.request;
            return state.manager->CanInvoke(request.request);
          }
          if (request.action == SpacesManagerAction::kCreateSpace ||
              request.action == SpacesManagerAction::kProtectSpace ||
              request.action == SpacesManagerAction::kRemoveProtection ||
              request.action == SpacesManagerAction::kUnlockSpace) {
            state.request = request.request;
            state.method = request.method;
            state.credential = request.credential;
            state.protection_mode = request.protection_mode;
            state.text.assign(request.text, request.text_count);
            state.argument.assign(request.argument, request.argument_count);
            ++state.submissions;
            if (state.refuse)
              return false;
          }
          return true;
        },
        [](void* context, uint64_t ticket, const SpaceStyleDisplay& style) {
          const auto& save = static_cast<Provider*>(context)->save;
          return !save || save(ticket, style);
        });
    SpacesManagerProfile profile{"profile-a", L"Profile A", L""};
    SpacesManagerColumn column{};
    column.id = "space-a";
    column.profile_id = "profile-a";
    column.name = L"Owned Space";
    column.symbol = L"circle.fill";
    column.profile_name = L"Profile A";
    column.tint = L"";
    column.selected = true;
    column.ticket = 11;
    column.capabilities =
        ((SpacesManagerCapability(SpacesManagerAction::kInstallStorageSupport)
          << 1) -
         1) |
        kSpacesStorageRequired | kSpacesStorageReady;
    column.style = {column.id, column.name, column.symbol, column.tint};
    column.profiles = &profile;
    column.profile_count = 1;
    SpacesManagerProtectionState access{};
    access.supports_hardware_auth = true;
    column.authentication = {true, false, 3, true, false, false};
    SpacesManagerResult result{};
    const auto publish = [&] {
      Check(manager.Update(std::span(&column, 1), std::span(&profile, 1),
                           access, result, L""),
            "Synthetic manager update refused");
    };
    Grid host;
    host.RequestedTheme(ElementTheme::Dark);
    host.Children().Append(manager.Root());
    host.Children().Append(manager.LockedRoot());
    owner.value.Content(host);
    PumpUntil([&] { return host.IsLoaded() && manager.Root().IsLoaded(); },
              "Protection manager host did not mount");
    Check(PinnedGlancePopupsClear(hwnd) && !PinnedGlancePopupsClear(nullptr),
          "Glance popup guard refused a clear owner or accepted no owner");
    {
      struct NativeWindow {
        HWND value;
        ~NativeWindow() {
          if (value)
            DestroyWindow(value);
        }
      };
      const auto make_popup = [](HWND owner) {
        return NativeWindow{CreateWindowExW(
            WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, L"STATIC",
            L"Owned Glance popup fixture", WS_POPUP, 0, 0, 32, 32, owner,
            nullptr, GetModuleHandleW(nullptr), nullptr)};
      };
      const auto popup = make_popup(hwnd);
      Check(popup.value && GetWindow(popup.value, GW_OWNER) == hwnd &&
                PinnedGlancePopupsClear(hwnd),
            "Hidden owned popup blocked the clear Glance owner");
      ShowWindow(popup.value, SW_SHOWNOACTIVATE);
      EnableWindow(popup.value, false);
      Check(IsWindowVisible(popup.value) && !IsWindowEnabled(popup.value) &&
                PinnedGlancePopupsClear(hwnd),
            "Disabled owned popup blocked the clear Glance owner");
      EnableWindow(popup.value, true);
      Check(IsWindowEnabled(popup.value) && !PinnedGlancePopupsClear(hwnd),
            "Visible enabled owned popup did not block Glance");
      ShowWindow(popup.value, SW_HIDE);
      const auto nested = make_popup(popup.value);
      Check(nested.value && GetAncestor(nested.value, GA_ROOTOWNER) == hwnd,
            "Nested Glance fixture lost its actual owned chain");
      ShowWindow(nested.value, SW_SHOWNOACTIVATE);
      Check(!IsWindowVisible(popup.value) && IsWindowVisible(nested.value) &&
                IsWindowEnabled(nested.value) && !PinnedGlancePopupsClear(hwnd),
            "Visible enabled nested owned popup did not block Glance");
      ShowWindow(nested.value, SW_HIDE);
      const auto unrelated = make_popup(nullptr);
      Check(unrelated.value, "Unrelated Glance fixture owner was not created");
      const auto other_popup = make_popup(unrelated.value);
      Check(other_popup.value,
            "Unrelated Glance fixture popup was not created");
      ShowWindow(other_popup.value, SW_SHOWNOACTIVATE);
      Check(IsWindowVisible(other_popup.value) && PinnedGlancePopupsClear(hwnd),
            "An unrelated owned popup blocked Glance");
      const NativeWindow child{CreateWindowExW(
          0, L"STATIC", L"Owned Glance child fixture", WS_CHILD, 0, 0, 8, 8,
          hwnd, nullptr, GetModuleHandleW(nullptr), nullptr)};
      Check(child.value && !PinnedGlancePopupsClear(child.value),
            "Glance popup guard accepted a child window as its owner");
    }
    Check(PinnedGlancePopupsClear(hwnd),
          "Glance popup fixture left an owned blocking surface");
    std::puts("spaces_protection_phase=native_Glance_popup_guard_passed");
    const auto named = [&](auto&& self, const DependencyObject& node,
                           const wchar_t* name) -> DependencyObject {
      const auto framework = node.try_as<FrameworkElement>();
      if (Automation::AutomationProperties::GetName(node) == name ||
          (framework && framework.Name() == name))
        return node;
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        if (const auto found =
                self(self, VisualTreeHelper::GetChild(node, index), name))
          return found;
      return nullptr;
    };
    const auto close_form = [&](const char* phase) {
      const auto dialog = manager.dialog_;
      const auto events = std::make_shared<std::array<unsigned, 4>>();
      const auto closing = dialog.Closing(
          auto_revoke,
          [events](auto&&, const ContentDialogClosingEventArgs& args) {
            ++(*events)[0];
            (*events)[3] = args.Cancel();
          });
      const auto closed = dialog.Closed(
          auto_revoke, [events](auto&&, auto&&) { ++(*events)[1]; });
      const auto unloaded = dialog.Unloaded(
          auto_revoke, [events](auto&&, auto&&) { ++(*events)[2]; });
      const auto drained = std::make_shared<bool>(false);
      std::printf(
          "spaces_protection_phase=%s close_begin dialog=%p loaded=%d\n", phase,
          get_abi(dialog), dialog.IsLoaded());
      try {
        Check(dialog.DispatcherQueue().TryEnqueue(
                  Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                  [drained] { *drained = true; }),
              "Protection close queue drain was refused");
        PumpUntil([&] { return *drained; },
                  "Protection close queue did not drain");
        manager.DismissForms();
        PumpUntil([&] { return !manager.dialog_; },
                  "Protection form close cleanup timed out");
      } catch (...) {
        const auto xaml = dialog.XamlRoot();
        std::printf(
            "spaces_protection_close_failure phase=%s drained=%d closing=%u "
            "closed=%u unloaded=%u closing_cancel=%u same_dialog=%d loaded=%d "
            "visible=%d enabled=%d popups=%u busy=%d result_busy=%d\n",
            phase, *drained, (*events)[0], (*events)[1], (*events)[2],
            (*events)[3], manager.dialog_ == dialog, dialog.IsLoaded(),
            dialog.Visibility() == Visibility::Visible, dialog.IsEnabled(),
            xaml ? VisualTreeHelper::GetOpenPopupsForXamlRoot(xaml).Size() : 0,
            manager.busy_, manager.form_result_busy_);
        throw;
      }
      std::printf(
          "spaces_protection_phase=%s close_passed drained=%d "
          "closing=%u closed=%u unloaded=%u\n",
          phase, *drained, (*events)[0], (*events)[1], (*events)[2]);
    };
    const auto card = [&] {
      return named(named, manager.dialog_, L"BackgroundElement")
          .try_as<FrameworkElement>();
    };
    const auto card_bounds = [&] {
      const auto element = card();
      return element ? element.TransformToVisual(nullptr).TransformBounds(
                           {0, 0, static_cast<float>(element.ActualWidth()),
                            static_cast<float>(element.ActualHeight())})
                     : Windows::Foundation::Rect{};
    };
    const auto wait_card = [&](double width, const char* phase) {
      const auto dialog = manager.dialog_;
      Windows::Foundation::Rect previous{};
      ULONGLONG stable_since = 0;
      try {
        PumpUntil(
            [&] {
              Check(manager.dialog_ == dialog,
                    "Mounted protection dialog changed");
              const auto bounds = card_bounds();
              const bool same = bounds.X == previous.X &&
                                bounds.Y == previous.Y &&
                                bounds.Width == previous.Width &&
                                bounds.Height == previous.Height;
              previous = bounds;
              if (!dialog.IsLoaded() || std::abs(bounds.Width - width) > 1 ||
                  !same) {
                stable_since = 0;
                return false;
              }
              if (!stable_since)
                stable_since = GetTickCount64();
              if (GetTickCount64() - stable_since < 100)
                return false;
              const auto owner_size = dialog.XamlRoot().Size();
              Check(std::abs(bounds.X + bounds.Width / 2 -
                             owner_size.Width / 2) <= 1 &&
                        std::abs(bounds.Y + bounds.Height / 2 -
                                 owner_size.Height / 2) <= 1,
                    "Visible protection card is not centered in its owner");
              return true;
            },
            "Protection visible card layout timed out");
      } catch (...) {
        std::printf(
            "spaces_protection_card_failure phase=%s target_width=%.1f "
            "same_dialog=%d loaded=%d raw_width=%.1f min_width=%.1f "
            "max_width=%.1f actual_width=%.1f actual_height=%.1f "
            "last_bounds=%.1f,%.1f,%.1f,%.1f stable_ms=%llu\n",
            phase, width, manager.dialog_ == dialog, dialog.IsLoaded(),
            dialog.Width(), dialog.MinWidth(), dialog.MaxWidth(),
            dialog.ActualWidth(), dialog.ActualHeight(), previous.X, previous.Y,
            previous.Width, previous.Height,
            stable_since ? GetTickCount64() - stable_since : 0);
        throw;
      }
    };
    publish();
    manager.create_.Focus(FocusState::Programmatic);
    PumpUntil([&] { return manager.FocusWithin(manager.Root()); },
              "Mounted manager did not receive precheck focus");
    Check(manager.editor_ && manager.editor_->autosave(),
          "Manager editor did not enable the existing autosave binding");
    std::wstring preview_name, preview_tint;
    manager.SetPreview([&](const SpaceStyleDisplay& style) {
      preview_name = style.name;
      preview_tint = style.tint;
    });
    manager.EditSpace(column.id);
    const auto editor_name = [&]() -> TextBox {
      for (const auto& popup :
           VisualTreeHelper::GetOpenPopupsForXamlRoot(host.XamlRoot())) {
        if (const auto child = popup.Child())
          if (const auto field = named(named, child, L"Name").try_as<TextBox>())
            return field;
      }
      return named(named, manager.editor_->Root(), L"Name").try_as<TextBox>();
    };
    PumpUntil([&] { return manager.editor_->presented() && editor_name(); },
              "Manager autosave editor did not mount");
    {
      auto& editor = *manager.editor_;
      editor.Layout(760, 520, 320, true);
      editor.SetSection(true);
      PumpUntil(
          [&] {
            return editor.wheel_.ActualWidth() == 204 &&
                   editor.add_color_.ActualHeight() > 0;
          },
          "Minimum-height wheel did not mount");
      const auto top = [&](const FrameworkElement& element) {
        return element.TransformToVisual(editor.theme_)
            .TransformPoint({0, 0})
            .Y;
      };
      const auto bottom = top(editor.wheel_) + editor.wheel_.ActualHeight();
      Check(top(editor.gradient_) >= bottom &&
                top(editor.remove_color_) >= bottom &&
                top(editor.add_color_) >= bottom,
            "A gradient command can cover a minimum-size wheel handle");
      editor.SetSection(false);
      manager.Layout(host.ActualWidth(), host.ActualHeight());
    }
    const auto name = editor_name();
    name.Text(L"Owned newer draft");
    ++column.ticket;
    column.capabilities |= kSpacesEditorCurrent;
    publish();
    Check(manager.editor_->presented() && name.Text() == L"Owned newer draft",
          "Unrelated ticket rotation retired a dirty manager draft");
    column.name = L"Owned acknowledged earlier";
    column.style.name = column.name;
    publish();
    Check(name.Text() == L"Owned newer draft",
          "Saved publication overwrote an in-progress manager draft");
    unsigned style_commits = 0;
    provider.save = [&](uint64_t ticket, const SpaceStyleDisplay& submitted) {
      Check(ticket == column.ticket &&
                std::string_view(submitted.id) == column.id &&
                std::wstring_view(submitted.name) == L"Owned newer draft",
            "Manager autosave submitted a different target or stale draft");
      ++style_commits;
      column.name = L"Owned acknowledged final";
      column.tint = L"#547596";
      column.style = submitted;
      column.style.id = column.id;
      column.style.name = column.name;
      column.style.symbol = column.symbol;
      column.style.tint = column.tint;
      ++column.ticket;
      publish();
      Check(manager.editor_->presented() && name.Text() == L"Owned newer draft",
            "Synchronous saved publication replaced the live manager draft");
      return true;
    };
    manager.editor_->Close();
    Check(style_commits == 1 && !manager.editor_->presented() &&
              preview_name == L"Owned acknowledged final" &&
              preview_tint == L"#547596",
          "Manager dismissal did not flush once or restore the acknowledged "
          "saved appearance");
    column.capabilities &= ~kSpacesEditorCurrent;
    {
      SpacesManagerColumn pair[] = {column, column};
      auto& inactive = pair[1];
      inactive.id = "space-b";
      inactive.name = L"Inactive";
      inactive.ticket = column.ticket + 1;
      inactive.selected = false;
      inactive.style.id = inactive.id;
      inactive.style.name = inactive.name;
      Check(manager.Update(pair, std::span(&profile, 1), access, result, L""),
            "Inactive manager card refused");
      const auto pencil = manager.entries_.at(inactive.id)->edit;
      Check(pencil.Focus(FocusState::Keyboard),
            "Inactive Space pencil refused focus");
      manager.EditSpace(inactive.id);
      PumpUntil(
          [&] {
            const auto field = editor_name();
            return manager.editor_->presented() && field &&
                   field.Text() == inactive.name &&
                   Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                       field;
          },
          "Inactive Space did not focus its Name field");
      manager.editor_->Close();
      PumpUntil(
          [&] {
            return Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                   pencil;
          },
          "Inactive Space editor did not restore its pencil");
      publish();
    }
    provider.save = [](uint64_t, const SpaceStyleDisplay&) { return false; };
    for (const bool hidden : {false, true}) {
      manager.EditSpace(column.id);
      PumpUntil([&] { return manager.editor_->presented() && editor_name(); },
                "Could not open stale editor fixture");
      editor_name().Text(L"Unsaved local name");
      if (hidden)
        manager.editor_->Deactivate();
      ++column.ticket;
      column.name = hidden ? L"External hidden" : L"External visible";
      column.style.name = column.name;
      publish();
      const PreparedCloseKey key{1, 1};
      bool cleared = false;
      Check(!manager.editor_->presented() &&
                !manager.editor_->SavedSpaceMatches(column.id) &&
                manager.SetApplicationQuit(key, true) &&
                manager.SnapshotApplicationQuit(
                    key, &cleared,
                    [](void* context, const SpaceStyleDisplay* base,
                       const SpaceStyleDisplay* draft) {
                      *static_cast<bool*>(context) = !base && !draft;
                    }) &&
                cleared && manager.SetApplicationQuit(key, false),
            "External style change retained a stale draft for quit");
    }
    provider.save = {};
    manager.SetPreview({});
    column.name = L"Owned Space";
    column.tint = L"";
    column.style = {column.id, column.name, column.symbol, column.tint};
    publish();
    {
      const auto more = manager.entries_.at(column.id)->more;
      const auto menu = more.ContextFlyout().as<MenuFlyout>();
      Check(more.Focus(FocusState::Keyboard),
            "Manager settings button refused focus");
      menu.ShowAt(more);
      MenuFlyoutItem rename{nullptr};
      for (const auto& item : menu.Items())
        if (const auto command = item.try_as<MenuFlyoutItem>();
            command && command.Text() == L"Rename Space…")
          rename = command;
      PumpUntil([&] { return rename && menu.IsOpen() && rename.IsLoaded(); },
                "Manager Rename command did not mount");
      Check(rename.Focus(FocusState::Keyboard),
            "Manager Rename command refused focus");
      Automation::Peers::FrameworkElementAutomationPeer::CreatePeerForElement(
          rename)
          .GetPattern(Automation::Peers::PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
      PumpUntil([&] { return manager.editor_->presented() && editor_name(); },
                "Manager settings did not open Rename");
      Check(!manager.SidebarEditorPresented(),
            "Manager settings editor acquired the sidebar reveal");
      manager.editor_->Close();
      PumpUntil(
          [&] {
            return Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                   more;
          },
          "Manager editor did not return focus to its settings button");
    }
    manager.create_.Focus(FocusState::Programmatic);
    PumpUntil([&] { return manager.FocusWithin(manager.Root()); },
              "Manager autosave dismissal did not restore current focus");
    std::puts(
        "spaces_protection_phase=manager_autosave_saved_projection_passed");
    manager.drag_.emplace();
    manager.drag_->space = column.id;
    manager.drag_->row = "owned-tab";
    manager.drag_->ticket = column.ticket;
    const SpacesManager::Drop drop{
        column.id, "", "", SpacesManagerPlacement::kTabs, {0, 0, 100, 37}};
    Check(manager.DispatchDrop(drop, SpacesManagerAction::kCheckMoveTab),
          "Mounted manager precheck lacked its invocation scope");
    Check(provider.precheck_request &&
              !manager.CanInvoke(provider.precheck_request),
          "Manager precheck retained invocation authority after return");
    manager.drag_->serial = ++manager.request_serial_;
    manager.QueueUnreleasedDragCancellation();
    manager.drag_.reset();
    manager.drag_.emplace();
    const auto replacement_serial = ++manager.request_serial_;
    manager.drag_->serial = replacement_serial;
    const auto cancellation_drained = std::make_shared<bool>(false);
    Check(manager.Root().DispatcherQueue().TryEnqueue(
              [cancellation_drained] { *cancellation_drained = true; }),
          "Manager queued cancellation barrier refused");
    PumpUntil([&] { return *cancellation_drained; },
              "Manager obsolete cancellation did not drain");
    Check(manager.drag_ && manager.drag_->serial == replacement_serial,
          "Queued cancellation retired a replacement manager gesture");
    manager.QueueUnreleasedDragCancellation();
    PumpUntil([&] { return !manager.drag_; },
              "Genuine unreleased manager gesture was not canceled");
    Check(!manager.drop_ && !manager.finishing_drag_,
          "Manager queued cancellation retained drop or cleanup state");
    manager.NewSpace(column.id);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Inline profile dialog did not mount");
    {
      const auto dialog = manager.dialog_;
      const auto body = manager.form_body_.get();
      const auto name = named(named, body, L"Name").as<TextBox>();
      const auto choices = named(named, body, L"Profile").as<ComboBox>();
      choices.SelectedIndex(1);
      const auto extra = named(named, body, L"Profile name").as<TextBox>();
      name.Text(L"New studio");
      extra.Text(L"Studio profile");
      ++column.ticket;
      publish();
      Check(manager.dialog_ == dialog && name.Text() == L"New studio" &&
                choices.SelectedIndex() == 1 &&
                extra.Text() == L"Studio profile" &&
                dialog.IsPrimaryButtonEnabled(),
            "Unrelated refresh discarded an inline profile or its Space");
      named(named, body, L"Private Space")
          .as<CheckBox>()
          .IsChecked(
              box_value(true).as<Windows::Foundation::IReference<bool>>());
      ++column.ticket;
      publish();
      PumpUntil([&] { return !manager.dialog_; },
                "Private creation followed a replaced ticket");
    }
    // A veto can arrive together with a profile replacement, or before it.
    // The replacement retains its predecessor's name and combo box index.
    for (const bool concurrent : {false, true}) {
      result = {};
      publish();
      manager.NewSpace(column.id);
      PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
                "New Space retry dialog did not mount");
      const auto dialog = manager.dialog_;
      const auto name =
          named(named, manager.form_body_.get(), L"Name").as<TextBox>();
      name.Text(L"Retry draft");
      ++column.ticket;
      publish();
      Check(manager.dialog_ == dialog && name.Text() == L"Retry draft",
            "Background tab update retired a regular Space draft");
      const auto primary = named(named, dialog, L"PrimaryButton").as<Button>();
      PumpUntil([&] { return primary.IsEnabled(); },
                "New Space name did not enable Create");
      Automation::Peers::ButtonAutomationPeer(primary)
          .GetPattern(Automation::Peers::PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
      const auto request = manager.active_request_;
      Check(provider.draft_ticket == column.ticket &&
                provider.draft_profile == profile.id,
            "Creation submitted an obsolete ticket or another profile");
      const auto cancelled = provider.cancellations;
      result = {request, true, false, L"Pending"};
      publish();
      Check(request && manager.active_request_ == request &&
                manager.form_result_busy_ && !name.IsEnabled(),
            "Pending creation lost the active request");
      result = {request, false, false, L"Try again"};
      if (!concurrent) {
        publish();
        Check(manager.dialog_ == dialog && !manager.active_request_ &&
                  !manager.form_result_busy_ && name.IsEnabled() &&
                  name.Text() == L"Retry draft" &&
                  dialog.IsPrimaryButtonEnabled(),
              "A refusal on the current ticket did not preserve the draft");
        result = {};
      }
      ++column.ticket;
      profile.id = "profile-replacement";
      publish();
      PumpUntil([&] { return !manager.dialog_; },
                "A stale retry dialog survived a replacement publication");
      profile.id = "profile-a";
      Check(!manager.active_request_ && provider.cancellations == cancelled,
            "A terminal refusal sent a second cancellation");
    }
    result = {};
    manager.drag_.emplace();
    manager.drag_->space = column.id;
    manager.drag_->row = "owned-tab";
    manager.drag_->started = true;
    manager.drop_ = drop;
    TextBlock ghost;
    ghost.Text(L"Owned private drag");
    manager.drag_layer_.Children().Append(ghost);
    column.protected_space = column.locked = true;
    publish();
    Check(!manager.drag_ && !manager.drop_ && !ghost.Parent(),
          "Lock retained a private drag image or drop target");
    column.protected_space = column.locked = false;
    publish();
    // Retain the closed popup tree while testing fresh form ownership.
    ContentDialog retired_dialog{nullptr};
    FrameworkElement retired_body{nullptr};
    TextBlock retired_error{nullptr};
    PasswordBox retired_secret{nullptr}, retired_confirmation{nullptr};
    Automation::Provider::IInvokeProvider retired_invoke{nullptr};
    for (const bool creation : {true, false}) {
      access.supports_device_auth = false;
      publish();
      if (creation)
        manager.CreateForm(SpacesManagerAction::kCreateSpace, column.id);
      else
        manager.ProtectionForm(column.id, false);
      PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
                creation ? "Private creation form did not mount"
                         : "Protection form did not mount");
      const auto body = manager.form_body_.get();
      Check(manager.form_secrets_.size() == 2 &&
                !named(named, body, L"Allow password fallback") &&
                !named(named, body, L"Protection"),
            "A new Space offered an unqualified authentication choice");
      if (creation) {
        const auto toggle = named(named, body, L"Private Space").as<CheckBox>();
        const auto describe = [&](const char* phase) {
          const auto bounds = card_bounds();
          std::printf(
              "spaces_protection_phase=%s checked=%d width=%.1f "
              "primary=%s dialog=%p owner=%p loaded=%d "
              "bounds=%.1f,%.1f,%.1f,%.1f\n",
              phase, toggle.IsChecked() && toggle.IsChecked().Value(),
              manager.dialog_.Width(),
              to_string(manager.dialog_.PrimaryButtonText()).c_str(),
              get_abi(manager.dialog_), hwnd, manager.dialog_.IsLoaded(),
              bounds.X, bounds.Y, bounds.Width, bounds.Height);
        };
        wait_card(350, "ordinary_initial");
        describe("ordinary_before_private_toggle");
        toggle.IsChecked(
            box_value(true).as<Windows::Foundation::IReference<bool>>());
        named(named, body, L"Name").as<TextBox>().Text(L"Owned draft");
        describe("private_checked_before_drain");
        try {
          wait_card(410, "private_checked");
        } catch (...) {
          describe("private_checked_drain_failed");
          throw;
        }
        describe("private_checked_after_drain");
      } else {
        wait_card(410, "protect_existing");
        Check(retired_dialog && retired_body && retired_error &&
                  retired_invoke && manager.dialog_ != retired_dialog &&
                  manager.form_body_.get() != retired_body &&
                  manager.form_error_ != retired_error,
              "Reopened protection form reused a retained dialog/body/error "
              "element");
        const auto current_dialog = manager.dialog_;
        const auto generation = manager.form_generation_;
        const auto title = unbox_value<hstring>(current_dialog.Title());
        const auto width = card_bounds().Width;
        const auto enabled = current_dialog.IsPrimaryButtonEnabled();
        const auto current_secret = manager.form_secrets_.front();
        const auto request = manager.active_request_;
        const auto submissions = provider.submissions;
        try {
          retired_invoke.Invoke();
        } catch (const hresult_error& error) {
          const HRESULT result = error.code().value;
          if (result != UIA_E_ELEMENTNOTAVAILABLE &&
              result != UIA_E_ELEMENTNOTENABLED)
            throw;
          std::printf(
              "spaces_protection_retired_invoke_refused hresult=0x%08x\n",
              static_cast<unsigned>(result));
        }
        const auto drained = std::make_shared<bool>(false);
        Check(current_dialog.DispatcherQueue().TryEnqueue(
                  Microsoft::UI::Dispatching::DispatcherQueuePriority::Low,
                  [drained] { *drained = true; }),
              "Retired form invoke queue drain was refused");
        PumpUntil([&] { return *drained; },
                  "Retired form invoke queue did not drain");
        Check(provider.submissions == submissions &&
                  manager.dialog_ == current_dialog &&
                  manager.form_body_.get() == body &&
                  manager.form_generation_ == generation &&
                  unbox_value<hstring>(current_dialog.Title()) == title &&
                  card_bounds().Width == width &&
                  current_dialog.IsPrimaryButtonEnabled() == enabled &&
                  manager.form_secrets_.front() == current_secret &&
                  manager.active_request_ == request && !manager.busy_ &&
                  !manager.form_result_busy_ &&
                  manager.form_secrets_.at(0).Password().empty() &&
                  manager.form_secrets_.at(1).Password().empty() &&
                  retired_secret.Password().empty() &&
                  retired_confirmation.Password().empty(),
              "Retained old primary invocation changed the fresh protection "
              "form or submitted a request");
        std::puts("spaces_protection_phase=retired_form_isolated");
      }
      Check(std::abs(card_bounds().Width - 410) <= 1,
            "Private creation/protection form lost its410-DIP width");
      if (creation) {
        Check(manager.dialog_.RequestedTheme() == ElementTheme::Dark &&
                  card().ActualTheme() == ElementTheme::Dark,
              "Protection form did not inherit its dark owner theme");
        style.Apply({255, 25, 25, 25}, false);
        host.RequestedTheme(ElementTheme::Light);
        PumpUntil(
            [&] {
              return manager.dialog_.RequestedTheme() == ElementTheme::Light &&
                     card().ActualTheme() == ElementTheme::Light;
            },
            "Mounted protection form did not follow its light owner theme");
        style.Apply({255, 235, 235, 235}, false);
        host.RequestedTheme(ElementTheme::Dark);
        PumpUntil(
            [&] {
              return manager.dialog_.RequestedTheme() == ElementTheme::Dark &&
                     card().ActualTheme() == ElementTheme::Dark;
            },
            "Mounted protection form did not follow its dark owner theme");
        Check(manager.dialog_.PrimaryButtonText() == L"Create Private Space",
              "Private creation label stayed Create");
        const auto toggle = named(named, body, L"Private Space").as<CheckBox>();
        toggle.IsChecked(
            box_value(false).as<Windows::Foundation::IReference<bool>>());
        std::printf(
            "spaces_protection_phase=ordinary_restored actual_width=%.1f "
            "raw_width=%.1f\n",
            manager.dialog_.ActualWidth(), manager.dialog_.Width());
        wait_card(350, "ordinary_restored");
        Check(manager.dialog_.PrimaryButtonText() == L"Create" &&
                  std::abs(card_bounds().Width - 350) <= 1,
              "Ordinary creation label/width was not restored");
        std::printf(
            "spaces_protection_phase=ordinary_restored_passed "
            "card_width=%.1f\n",
            card_bounds().Width);
        toggle.IsChecked(
            box_value(true).as<Windows::Foundation::IReference<bool>>());
      }
      auto secret = manager.form_secrets_.at(0);
      auto confirmation = manager.form_secrets_.at(1);
      secret.Password(L"owned-passcode");
      confirmation.Password(L"owned-passcode");
      column.capabilities |= kSpacesResetUnlock;
      publish();
      column.capabilities &= ~kSpacesResetUnlock;
      Check(secret.Password().empty() && confirmation.Password().empty() &&
                !manager.dialog_.IsPrimaryButtonEnabled(),
            "Windows lock retained an unsubmitted protection draft");
      secret.Password(L"owned-passcode");
      confirmation.Password(L"mismatch");
      Check(!manager.dialog_.IsPrimaryButtonEnabled(),
            "Mismatched password enabled submit");
      access.supports_device_auth = true;
      publish();
      Check(secret.Visibility() == Visibility::Visible &&
                !manager.dialog_.IsPrimaryButtonEnabled(),
            "Availability gain silently switched password identity or bypassed "
            "confirmation");
      confirmation.Password(L"owned-passcode");
      const auto validations_before_drain = provider.validations;
      try {
        PumpUntil([&] { return manager.dialog_.IsPrimaryButtonEnabled(); },
                  "Matching synthetic password stayed disabled");
      } catch (...) {
        const auto name = named(named, body, L"Name").try_as<TextBox>();
        std::printf(
            "spaces_protection_validity creation=%d name_length=%u "
            "secret_length=%u confirmation_length=%u validations_before=%u "
            "validations_after=%u busy=%d result_busy=%d primary=%d\n",
            creation, name ? name.Text().size() : 0, secret.Password().size(),
            confirmation.Password().size(), validations_before_drain,
            provider.validations, manager.busy_, manager.form_result_busy_,
            manager.dialog_.IsPrimaryButtonEnabled());
        throw;
      }
      Check(manager.dialog_.IsPrimaryButtonEnabled(),
            "Matching synthetic password stayed disabled");
      std::printf(
          "spaces_protection_phase=matching_password_passed "
          "creation=%d validations=%u\n",
          creation, provider.validations);
      access.supports_device_auth = false;
      publish();
      Check(secret.Visibility() == Visibility::Visible &&
                manager.dialog_.IsPrimaryButtonEnabled(),
            "Availability loss changed the existing password choice");
      const auto primary =
          named(named, manager.dialog_, L"PrimaryButton").as<Button>();
      const auto peer = Automation::Peers::ButtonAutomationPeer(primary);
      peer.GetPattern(Automation::Peers::PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
      Check(provider.submissions > 0 &&
                provider.method == SpacesManagerProtectionMethod::kPassword &&
                provider.credential == 1 && provider.protection_mode == 3,
            "Mounted password form submitted a different method after "
            "availability changed");
      Check(!secret.IsEnabled() && !confirmation.IsEnabled(),
            "Admitted request did not disable editing");
      result = {provider.request, false, false, L"Owned retry"};
      publish();
      Check(secret.IsEnabled() && confirmation.IsEnabled() &&
                !manager.dialog_.IsPrimaryButtonEnabled(),
            "Failed completion did not restore editing with cleared secrets");
      secret.Password(L"owned-passcode");
      confirmation.Password(L"owned-passcode");
      PumpUntil([&] { return manager.dialog_.IsPrimaryButtonEnabled(); },
                "Confirmed retry password did not enable its SDK mode3 action");
      const auto submissions = provider.submissions;
      access.supports_device_auth = true;
      publish();
      Check(!named(named, body, L"Allow password fallback") &&
                secret.Visibility() == Visibility::Visible &&
                manager.dialog_.IsPrimaryButtonEnabled(),
            "Conditional presence support changed the enrollment route");
      access.supports_hardware_auth = false;
      publish();
      Check(!manager.dialog_.IsPrimaryButtonEnabled() &&
                secret.Visibility() == Visibility::Collapsed &&
                confirmation.Visibility() == Visibility::Collapsed &&
                secret.Password().empty() && confirmation.Password().empty(),
            "Unavailable hardware retained secrets or enabled enrollment");
      access.supports_hardware_auth = true;
      publish();
      Check(!manager.dialog_.IsPrimaryButtonEnabled() &&
                secret.Visibility() == Visibility::Visible &&
                provider.submissions == submissions,
            "Restored hardware reused an earlier enrollment request");
      secret.Password(L"owned-passcode");
      confirmation.Password(L"owned-passcode");
      PumpUntil([&] { return manager.dialog_.IsPrimaryButtonEnabled(); },
                "Fresh confirmation could not restore password enrollment");
      std::printf("spaces_protection_phase=method_checks_passed creation=%d\n",
                  creation);
      manager.form_result_busy_ = true;
      manager.RefreshFormInputState();
      Check(!secret.IsEnabled() && !confirmation.IsEnabled() &&
                !manager.dialog_.IsPrimaryButtonEnabled(),
            "Busy protection form left fields editable");
      if (creation)
        Check(!named(named, body, L"Name").as<TextBox>().IsEnabled() &&
                  !named(named, body, L"Private Space")
                       .as<CheckBox>()
                       .IsEnabled(),
              "Busy creation left name/private choice editable");
      const auto original_controls = manager.form_control_state_;
      auto cancel =
          named(named, manager.dialog_, L"CloseButton").try_as<Button>();
      Check(cancel && cancel.IsEnabled(), "Busy form disabled Cancel");
      manager.form_result_busy_ = false;
      manager.RefreshFormInputState();
      Check(secret.IsEnabled() && confirmation.IsEnabled() &&
                manager.dialog_.IsPrimaryButtonEnabled(),
            "Completed form did not restore field state");
      for (const auto& [weak, enabled] : original_controls)
        if (const auto control = weak.get())
          Check(control.IsEnabled() == enabled,
                "Busy form restoration changed a nested control's original "
                "enabled state");
      std::printf("spaces_protection_phase=busy_checks_passed creation=%d\n",
                  creation);
      if (creation) {
        retired_dialog = manager.dialog_;
        retired_body = body;
        retired_error = manager.form_error_;
        retired_secret = secret;
        retired_confirmation = confirmation;
        retired_invoke =
            peer.GetPattern(Automation::Peers::PatternInterface::Invoke)
                .as<Automation::Provider::IInvokeProvider>();
        retired_secret.Password(L"owned-retired-secret");
        retired_confirmation.Password(L"owned-retired-confirmation");
      }
      close_form(creation ? "creation_checks" : "protection_checks");
      if (creation)
        Check(retired_secret.Password().empty() &&
                  retired_confirmation.Password().empty(),
              "Closing a retained creation form did not clear its secrets");
    }
    access.supports_device_auth = false;
    publish();
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Refusal protection form did not mount");
    manager.form_secrets_.at(0).Password(L"owned-passcode");
    manager.form_secrets_.at(1).Password(L"owned-passcode");
    provider.refuse = true;
    const auto rejected =
        named(named, manager.dialog_, L"PrimaryButton").as<Button>();
    PumpUntil(
        [&] {
          return manager.dialog_.IsPrimaryButtonEnabled() &&
                 rejected.IsEnabled();
        },
        "Matching refusal password did not enable submit");
    Automation::Peers::ButtonAutomationPeer(rejected)
        .GetPattern(Automation::Peers::PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    const auto errors = [&](auto&& self,
                            const DependencyObject& node) -> unsigned {
      const auto label = node.try_as<TextBlock>();
      unsigned count =
          label && std::wstring_view(label.Text()).find(L"Please try again") !=
                       std::wstring_view::npos;
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        count += self(self, VisualTreeHelper::GetChild(node, index));
      return count;
    };
    Check(errors(errors, manager.dialog_.Content().as<DependencyObject>()) == 1,
          "Synchronous protection refusal showed duplicate errors");
    close_form("refusal_checks");
    provider.refuse = false;
    owner.value.Content(application_host);
    PumpUntil([&] { return !host.IsLoaded(); },
              "Cold locked host did not unmount");
    column.protected_space = column.locked = true;
    column.method = SpacesManagerProtectionMethod::kPassword;
    publish();
    Check(manager.lock_unlock_.IsEnabled() &&
              manager.lock_secret_.Visibility() == Visibility::Collapsed,
          "Cold locked Space exposed or required password input");
    bool unmounted_dispatch_drained = false;
    host.DispatcherQueue().TryEnqueue(
        [&] { unmounted_dispatch_drained = true; });
    PumpUntil([&] { return unmounted_dispatch_drained; },
              "Unmounted locked focus did not drain");
    owner.value.Content(host);
    PumpUntil([&] { return manager.lock_unlock_.IsLoaded(); },
              "Locked Space button did not mount");
    const auto before_password = provider.submissions;
    Check(Input::FocusManager::GetFocusedElement(host.XamlRoot()) !=
                  manager.lock_secret_ &&
              manager.lock_secret_.Visibility() == Visibility::Collapsed,
          "Cold locked password field received automatic focus");
    manager.UnlockSelected();
    Check(provider.submissions == before_password &&
              !manager.lock_unlock_.IsEnabled(),
          "Starting password entry submitted authentication");
    PumpUntil(
        [&] {
          return Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                 manager.lock_secret_;
        },
        "Explicit Unlock did not focus the password field");
    Check(Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
                  manager.lock_secret_ &&
              manager.CanRestoreLockedSpaceFocus(),
          "Locked Space did not focus its password field");
    Button competing_focus;
    competing_focus.Content(box_value(L"Owned competing focus"));
    host.Children().Append(competing_focus);
    PumpUntil([&] { return competing_focus.IsLoaded(); },
              "Competing focus control did not mount");
    Check(competing_focus.Focus(FocusState::Programmatic) &&
              !manager.CanRestoreLockedSpaceFocus(),
          "Locked Space would steal focus from another XAML control");
    manager.lock_focus_set_ = false;
    publish();
    bool focus_dispatch_drained = false;
    host.DispatcherQueue().TryEnqueue([&] { focus_dispatch_drained = true; });
    PumpUntil([&] { return focus_dispatch_drained; },
              "Automatic locked focus did not drain");
    Check(Input::FocusManager::GetFocusedElement(host.XamlRoot()) ==
              competing_focus,
          "Automatic locked focus moved away from another control");
    host.Children().RemoveAtEnd();
    Check(manager.lock_secret_.Focus(FocusState::Programmatic),
          "Password focus did not return after the competing control left");
    manager.lock_secret_.Password(L"owned-passcode");
    PumpUntil([&] { return manager.lock_unlock_.IsEnabled(); },
              "Password input did not enable Unlock");
    Check(manager.lock_unlock_.IsEnabled(),
          "Password input did not enable Unlock");
    manager.UnlockSelected();
    const auto cancellations = provider.cancellations;
    access.busy = true;
    access.pending_space = column.id;
    publish();
    Check(!manager.lock_unlock_.IsEnabled() &&
              !manager.lock_secret_.IsEnabled() &&
              manager.lock_cancel_.IsEnabled() &&
              manager.lock_cancel_.Visibility() == Visibility::Visible,
          "Pending unlock left input enabled or disabled Cancel");
    Check(manager.HandleLockEscape() && !manager.lock_request_ &&
              manager.lock_secret_.Password().empty() &&
              provider.cancellations == cancellations + 1,
          "Escape did not cancel the exact pending lock request and clear "
          "secure input");
    access.busy = false;
    publish();
    Check(!manager.HandleLockEscape(),
          "Idle lock surface consumed ordinary Escape");
    manager.lock_secret_.Password(L"");
    Check(manager.lock_unlock_.IsEnabled() &&
              manager.lock_secret_.Visibility() == Visibility::Collapsed,
          "Escape did not return to the explicit Unlock button");
    column.method = SpacesManagerProtectionMethod::kPassword;
    publish();
    column.locked = false;
    publish();
    const auto reads_before_removal = provider.authentication_reads;
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Remove Protection form did not mount");
    Check(
        provider.authentication_reads == reads_before_removal + 1 &&
            !manager.dialog_.IsPrimaryButtonEnabled() &&
            manager.form_secrets_.front().Visibility() == Visibility::Collapsed,
        "Removal reused a previous unlock's options");
    publish();
    Check(manager.form_secrets_.front().Visibility() == Visibility::Visible &&
              !manager.dialog_.IsPrimaryButtonEnabled(),
          "An unlocked Space did not require fresh proof for removal");
    wait_card(410, "remove_protection");
    Check(std::abs(card_bounds().Width - 410) <= 1,
          "Remove Protection did not use410-DIP form width");
    close_form("remove_protection");
    column.locked = true;
    access.supports_device_auth = false;
    column.id = "space-password";
    const auto attempts = provider.submissions;
    publish();
    bool drained = false;
    host.DispatcherQueue().TryEnqueue([&] { drained = true; });
    PumpUntil([&] { return drained; }, "Password entry queue did not drain");
    Check(manager.lock_secret_.Visibility() == Visibility::Collapsed,
          "Switching locked Spaces opened password entry");
    manager.UnlockSelected();
    Check(provider.submissions == attempts &&
              manager.lock_secret_.Visibility() == Visibility::Visible,
          "Password Space entry started authentication without a secret");
    manager.lock_secret_.Password(L"owned-passcode");
    column.capabilities |= kSpacesResetUnlock;
    publish();
    Check(manager.lock_secret_.Password().empty() &&
              manager.lock_secret_.Visibility() == Visibility::Collapsed &&
              provider.submissions == attempts,
          "Session lock retained pending password input");
    column.capabilities &= ~kSpacesResetUnlock;
    manager.UnlockSelected();
    Check(manager.lock_secret_.Visibility() == Visibility::Visible,
          "A consumed system lock blocked the next explicit Unlock");
    access.supports_device_auth = true;
    publish();
    drained = false;
    host.DispatcherQueue().TryEnqueue([&] { drained = true; });
    PumpUntil([&] { return drained; },
              "Obsolete device availability queue did not drain");
    Check(provider.submissions == attempts && !manager.lock_unlock_.IsEnabled(),
          "Obsolete device availability bypassed SDK password entry");
    SpacePicker picker(style);
    const SidebarRowDisplay rows[] = {
        {SidebarRowKind::kSpace, "plain", L"Plain", L"circle.fill", true, false,
         false},
        {SidebarRowKind::kSpace, "locked", L"Locked", L"circle.fill", false,
         false, false},
        {SidebarRowKind::kSpace, "unlocked", L"Unlocked", L"circle.fill", false,
         false, false}};
    picker.Update(rows, &provider, [](void*, const char*) {}, true);
    picker.SetSpaceProtection({"locked", "unlocked"}, {"locked"});
    Check(picker.controls_[0].button.Content() == picker.controls_[0].icon &&
              picker.controls_[1]
                      .button.Content()
                      .as<Grid>()
                      .Children()
                      .GetAt(1)
                      .as<FontIcon>()
                      .Glyph() == icons::FontGlyph(L"lock.fill") &&
              picker.controls_[2]
                      .button.Content()
                      .as<Grid>()
                      .Children()
                      .GetAt(1)
                      .as<FontIcon>()
                      .Glyph() == icons::FontGlyph(L"lock.open.fill") &&
              Automation::AutomationProperties::GetName(
                  picker.controls_[2].button) ==
                  L"Space Unlocked, unlocked private Space",
          "Footer did not distinguish ordinary/locked/unlocked private states");
    const auto actions =
        column.capabilities & ~(kSpacesStorageRequired | kSpacesStorageReady);
    column.id = "space-encrypted";
    column.protected_space = column.locked = false;
    column.method = SpacesManagerProtectionMethod::kNone;
    column.capabilities = actions | kSpacesStorageRequired;
    access.supports_device_auth = false;
    access.busy = false;
    result = {};
    publish();
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Encrypted storage setup form did not mount");
    const auto storage_dialog = manager.dialog_;
    manager.form_secrets_.at(0).Password(L"owned-passcode");
    manager.form_secrets_.at(1).Password(L"owned-passcode");
    const auto install =
        named(named, manager.dialog_, L"Install storage support").as<Button>();
    Check(!manager.dialog_.IsPrimaryButtonEnabled() && install.IsEnabled() &&
              install.Visibility() == Visibility::Visible &&
              manager.form_secrets_.at(0).Visibility() == Visibility::Visible,
          "Missing storage enabled authentication-only setup or hid its "
          "installer");
    Automation::Peers::ButtonAutomationPeer(install)
        .GetPattern(Automation::Peers::PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    Check(provider.installations == 1 && provider.request &&
              manager.active_request_ == provider.request,
          "Storage setup did not use the exact owned form request");
    result = {provider.request, true, false, L"Installing storage support"};
    access.busy = true;
    publish();
    Check(!install.IsEnabled() && !manager.dialog_.IsPrimaryButtonEnabled(),
          "Pending storage installation left form actions enabled");
    access.busy = false;
    result = {provider.request, false, false, L"Setup was cancelled"};
    publish();
    Check(manager.dialog_ == storage_dialog &&
              manager.form_secrets_.at(0).Password() == L"owned-passcode" &&
              !manager.dialog_.IsPrimaryButtonEnabled(),
          "Cancelled installation committed or replaced the private draft");
    const auto installable_capabilities = column.capabilities;
    column.capabilities &=
        ~SpacesManagerCapability(SpacesManagerAction::kInstallStorageSupport);
    for (const wchar_t* guidance :
         {L"Restart Windows before using Private Spaces.",
          L"Bundled storage support could not be verified. Setup cannot "
          L"continue."}) {
      access.error = guidance;
      publish();
      Check(manager.storage_notice_.get().Text() == guidance &&
                install.Visibility() == Visibility::Collapsed &&
                !manager.dialog_.IsPrimaryButtonEnabled() &&
                manager.form_secrets_.at(0).Password() == L"owned-passcode",
            "Restart/unavailable storage guidance offered an unavailable "
            "installer or lost the owned draft");
    }
    access.error = L"";
    column.capabilities = installable_capabilities;
    column.capabilities |= kSpacesStorageReady;
    result = {provider.request, false, false, L"Storage support is installed"};
    publish();
    Check(manager.dialog_ == storage_dialog &&
              manager.dialog_.IsPrimaryButtonEnabled() &&
              install.Visibility() == Visibility::Collapsed,
          "Ready storage did not enable the same confirmed setup draft");
    close_form("encrypted_storage_setup");
    column.protected_space = column.locked = true;
    column.method = SpacesManagerProtectionMethod::kDeviceOwner;
    column.capabilities = actions | kSpacesStorageRequired |
                          kSpacesStorageReady | kSpacesStorageEncrypted;
    result = {};
    publish();
    access.supports_device_auth = true;
    column.authentication = {true, true, 2, false, true, false};
    column.authentication.presence_retry_until =
        SpacesManager::AuthenticationNow() + 1;
    publish();
    const auto reads_before_retry = provider.authentication_reads;
    Check(!manager.lock_unlock_.IsEnabled(),
          "SDK presence wait left Hello enabled");
    PumpUntil(
        [&] {
          return provider.authentication_reads > reads_before_retry &&
                 manager.lock_unlock_.IsEnabled();
        },
        "SDK presence wait did not expire and refresh its read-only hint");
    column.authentication.presence_retry_until = 0;
    const auto hello_attempts = provider.submissions;
    manager.ProtectionForm(column.id, true);
    Check(
        manager.dialog_ && provider.submissions == hello_attempts &&
            manager.form_secrets_.at(0).Visibility() == Visibility::Collapsed &&
            manager.dialog_.IsPrimaryButtonEnabled(),
        "Hello-only entry prompted automatically or required a nonexistent "
        "password");
    close_form("hello_only_unlock");
    access.supports_device_auth = false;
    publish();
    Check(!manager.lock_unlock_.IsEnabled() &&
              manager.lock_password_.Visibility() == Visibility::Collapsed &&
              !manager.lock_error_.Text().empty(),
          "Loss of Hello invented a password for a presence-only Space");
    column.authentication = {true, true, 1, true, true, false};
    publish();
    Check(!manager.lock_unlock_.IsEnabled() &&
              manager.lock_password_.Visibility() == Visibility::Visible,
          "An enrolled fallback was selected without explicit consent");
    manager.lock_password_.IsChecked(
        box_value(true).as<Windows::Foundation::IReference<bool>>());
    manager.UnlockSelected();
    manager.lock_secret_.Password(L"owned-passcode");
    // WinUI can dispatch PasswordChanged after the setter returns. Wait
    // for the form to process the edit without submitting a request.
    PumpUntil(
        [&] {
          return manager.lock_unlock_.IsEnabled() &&
                 manager.lock_secret_.Visibility() == Visibility::Visible;
        },
        "Explicit fallback did not enable the enrolled password");
    Check(provider.submissions == hello_attempts,
          "Editing the fallback field submitted an unlock request");
    access.supports_hardware_auth = false;
    publish();
    Check(!manager.lock_unlock_.IsEnabled() &&
              manager.lock_secret_.Password().empty() &&
              manager.lock_secret_.Visibility() == Visibility::Collapsed &&
              provider.submissions == hello_attempts,
          "TPM loss retained a password or retried authentication");
    manager.lock_password_.IsChecked(
        box_value(false).as<Windows::Foundation::IReference<bool>>());
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Removal without a device key did not mount");
    publish();
    Check(
        !manager.dialog_.IsPrimaryButtonEnabled() &&
            manager.form_secrets_.front().Visibility() == Visibility::Collapsed,
        "Removal with no device key allowed a weaker proof");
    close_form("unavailable_device_proof");
    access.supports_device_auth = true;
    publish();
    Check(manager.lock_unlock_.IsEnabled() &&
              manager.lock_password_.Visibility() == Visibility::Collapsed &&
              provider.submissions == hello_attempts,
          "Missing password provider blocked the independent presence key");
    column.authentication = {true, false, 3, true, false, false};
    publish();
    Check(manager.lock_unlock_.IsEnabled() &&
              provider.submissions == hello_attempts,
          "A recognized portable vault lost its existing password route");
    access.supports_hardware_auth = true;
    access.supports_device_auth = true;
    const std::wstring recovery_message =
        L"Authentication retry information is unavailable. The Space remains "
        L"protected; its recovery key is required.";
    auto borrowed_error = recovery_message;
    column.authentication = {};
    column.authentication.recovery_required = true;
    column.authentication.error = borrowed_error.c_str();
    publish();
    borrowed_error.assign(L"Retired borrowed SDK hint");
    const auto before_missing_retry = provider.submissions;
    Check(!manager.entries_.at(column.id)->authentication.known &&
              manager.lock_error_.Text() == recovery_message &&
              !manager.lock_unlock_.IsEnabled(),
          "Missing/damaged retry metadata lost its recovery guidance or "
          "enabled authentication");
    manager.UnlockSelected();
    Check(provider.submissions == before_missing_retry,
          "Missing retry state dispatched authentication from the locked "
          "surface");
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Recovery-required removal form did not mount");
    column.authentication.error = recovery_message.c_str();
    publish();
    const auto has_recovery_text = [&](auto&& self,
                                       const DependencyObject& node) -> bool {
      if (const auto text = node.try_as<TextBlock>();
          text && text.Text() == recovery_message)
        return true;
      for (int index = 0; index < VisualTreeHelper::GetChildrenCount(node);
           ++index)
        if (self(self, VisualTreeHelper::GetChild(node, index)))
          return true;
      return false;
    };
    Check(has_recovery_text(has_recovery_text, manager.form_body_.get()) &&
              !manager.dialog_.IsPrimaryButtonEnabled() &&
              provider.submissions == before_missing_retry,
          "Missing/damaged retry state lost its fresh-proof recovery message "
          "or enabled removal");
    close_form("missing_retry_recovery_required");
    column.authentication = {true, false, 3, true, false, false};
    column.method = SpacesManagerProtectionMethod::kPassword;
    column.capabilities = actions | kSpacesStorageRequired |
                          kSpacesStorageReady | kSpacesStorageEncrypted;
    for (const wchar_t* pending :
         {L"Private catalog is busy.",
          L"Private catalog storage is unavailable.", L""}) {
      access.busy = false;
      result = {};
      publish();
      manager.ProtectionForm(column.id, false);
      PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
                "Encrypted removal cancel fixture did not mount");
      publish();
      manager.form_secrets_.at(0).Password(L"owned-passcode");
      const auto submit =
          named(named, manager.dialog_, L"PrimaryButton").as<Button>();
      const auto removal_dialog = manager.dialog_;
      PumpUntil(
          [&] {
            return manager.dialog_ == removal_dialog &&
                   removal_dialog.IsLoaded() &&
                   removal_dialog.IsPrimaryButtonEnabled() &&
                   submit.IsLoaded() && submit.IsEnabled();
          },
          "Encrypted removal primary did not become enabled after password "
          "input");
      std::puts("spaces_protection_phase=encrypted_removal_primary_ready");
      Automation::Peers::ButtonAutomationPeer(submit)
          .GetPattern(Automation::Peers::PatternInterface::Invoke)
          .as<Automation::Provider::IInvokeProvider>()
          .Invoke();
      const auto request = provider.request;
      const auto cancellations_before = provider.cancellations;
      const auto secrets = manager.form_secrets_;
      Check(request && manager.active_request_ == request,
            "Removal fixture did not retain its exact request");
      access.busy = true;
      access.pending_space = column.id;
      result = {request, true, false, pending};
      publish();
      Check(!manager.dialog_.IsPrimaryButtonEnabled() &&
                !manager.form_error_.Text().empty(),
            "Pending catalog work enabled submission or hid progress");
      if (!*pending) {
        result = {};
        access.busy = false;
        column.capabilities |= kSpacesResetUnlock;
        publish();
        column.capabilities &= ~kSpacesResetUnlock;
        Check(manager.dialog_ == removal_dialog && !manager.active_request_ &&
                  !manager.form_result_busy_ && secrets.front().IsEnabled() &&
                  secrets.front().Password().empty() &&
                  !manager.dialog_.IsPrimaryButtonEnabled() &&
                  !manager.form_error_.Text().empty(),
              "Interrupted proof did not return to fresh entry");
        result = {request, false, true, L""};
        publish();
        Check(manager.dialog_ == removal_dialog &&
                  provider.cancellations == cancellations_before,
              "Obsolete removal success dismissed the interrupted form");
        close_form("encrypted_removal_system_lock");
        continue;
      }
      close_form("encrypted_removal_catalog_cancel");
      Check(provider.cancellations == cancellations_before + 1 &&
                !manager.active_request_ &&
                std::ranges::all_of(secrets,
                                    [](const auto& secret) {
                                      return secret.Password().empty();
                                    }),
            "BUSY/STORAGE removal Cancel lost the request or retained secure "
            "input");
      const auto submissions_before = provider.submissions;
      access.busy = false;
      result = {request, false, false, L"Obsolete catalog reply"};
      publish();
      Check(!manager.dialog_ && provider.submissions == submissions_before,
            "Obsolete catalog reply revived cancelled removal work");
    }
    ProtectionLiveEvents live(hwnd);
    PumpUntil([&] { return live.state_->ready.load(); },
              "Own-window live-status subscription did not start");
    Check(SUCCEEDED(live.state_->registered) &&
              SUCCEEDED(live.state_->notification_registered),
          "Own-window status event subscription was refused");
    const auto status_peer = [&](const TextBlock& status) {
      using Automation::Peers::AutomationLiveSetting;
      const auto peer = Automation::Peers::FrameworkElementAutomationPeer::
          CreatePeerForElement(status);
      Check(peer && peer.GetLiveSetting() == AutomationLiveSetting::Off &&
                Automation::AutomationProperties::GetLiveSetting(status) ==
                    AutomationLiveSetting::Off &&
                peer.GetName() == status.Text(),
            "Protection status is missing its real notification text peer");
    };
    const auto quiet = [](const TextBlock& status) {
      Check(Automation::AutomationProperties::GetLiveSetting(status) ==
                Automation::Peers::AutomationLiveSetting::Off,
            "Suppressed protection status retained live notifications");
    };
    const auto received = [&](const wchar_t* message) {
      PumpUntil([&] { return live.NotificationCount(message) != 0; },
                "Own-window protection notification was not received");
    };
    constexpr auto sealing_message =
        L"Sealing… Waiting for private storage to close.";
    column.capabilities = actions | kSpacesStorageRequired |
                          kSpacesStorageReady | kSpacesStorageEncrypted |
                          kSpacesStorageSealing;
    result = {};
    publish();
    manager.lock_secret_.Password(L"owned-passcode");
    Check(
        !manager.lock_unlock_.IsEnabled() &&
            !manager.lock_secret_.IsEnabled() &&
            unbox_value<hstring>(manager.lock_unlock_.Content()) == L"Sealing…",
        "Sealing storage claimed completion or admitted another unlock");
    status_peer(manager.lock_error_);
    received(sealing_message);
    column.capabilities |= kSpacesStorageRetrying;
    publish();
    constexpr auto retry_message =
        L"Private storage could not close. Aven will retry automatically.";
    received(retry_message);
    Check(!manager.lock_unlock_.IsEnabled() &&
              manager.lock_secret_.Password().empty(),
          "Retry released custody or retained input");
    column.capabilities &= ~kSpacesStorageRetrying;
    column.capabilities &= ~kSpacesStorageSealing;
    publish();
    Check(manager.lock_error_.Text().empty(),
          "A missing seal result was reported as success");
    column.capabilities |= kSpacesStorageSealing;
    publish();
    column.capabilities &= ~kSpacesStorageSealing;
    column.capabilities |= kSpacesStorageSealed;
    publish();
    constexpr auto sealed_message = L"Private storage is sealed.";
    received(sealed_message);
    column.capabilities &= ~kSpacesStorageSealed;
    publish();
    quiet(manager.lock_error_);
    constexpr auto retained_reason = L"Private recovery is still required.";
    SpacesManager::SetStatus(manager.lock_error_, retained_reason);
    received(retained_reason);
    publish();
    Check(manager.lock_error_.Text() == retained_reason,
          "Sealing cleanup cleared a different current recovery reason");
    const auto before_denied = provider.submissions;
    manager.UnlockSelected();
    PumpUntil(
        [&] {
          return manager.lock_secret_.IsEnabled() &&
                 manager.lock_secret_.ActualHeight() > 0;
        },
        "Password entry did not become ready after sealing");
    manager.lock_secret_.Password(L"owned-passcode");
    PumpUntil([&] { return manager.lock_unlock_.IsEnabled(); },
              "Password change did not enable the unlock action");
    manager.UnlockSelected();
    Check(provider.submissions == before_denied + 1 && manager.lock_request_ &&
              manager.lock_request_ == provider.request,
          "Wrong password result has no current request");
    constexpr auto wrong_proof = L"Wrong password. Try again.";
    result = {provider.request, false, false, wrong_proof};
    publish();
    status_peer(manager.lock_error_);
    Check(manager.lock_error_.Text() == wrong_proof,
          "Wrong password result was not displayed");
    received(wrong_proof);
    Check(manager.lock_secret_.IsEnabled() && manager.lock_cancel_.IsEnabled() &&
              manager.lock_cancel_.Visibility() == Visibility::Visible,
          "Refused password lost the option to cancel entry");
    column.protected_space = column.locked = false;
    column.method = SpacesManagerProtectionMethod::kNone;
    column.capabilities = actions | kSpacesStorageRequired;
    result = {};
    publish();
    manager.ProtectionForm(column.id, false);
    PumpUntil([&] { return manager.dialog_ && manager.dialog_.IsLoaded(); },
              "Live-status protection form did not mount");
    wait_card(410, "protection_live_status");
    quiet(manager.storage_notice_.get());
    const auto content = manager.dialog_.Content().as<StackPanel>();
    content.Visibility(Visibility::Collapsed);
    constexpr auto hidden_status =
        L"Hidden protection status must stay silent.";
    SpacesManager::SetStatus(manager.form_error_, hidden_status);
    quiet(manager.form_error_);
    content.Visibility(Visibility::Visible);
    content.Opacity(0);
    constexpr auto transparent_status =
        L"Transparent protection status must stay silent.";
    SpacesManager::SetStatus(manager.form_error_, transparent_status);
    quiet(manager.form_error_);
    content.Opacity(1);
    SpacesManager::SetStatus(manager.form_error_, L"");
    quiet(manager.form_error_);
    const auto secret = manager.form_secrets_.at(0);
    secret.Password(L"owned-passcode");
    manager.form_secrets_.at(1).Password(L"owned-passcode");
    Check(secret.Focus(FocusState::Programmatic),
          "Live-status fixture could not focus its owned password field");
    const auto focus =
        Input::FocusManager::GetFocusedElement(manager.dialog_.XamlRoot());
    constexpr auto guidance = L"Restart Windows before using Private Spaces.";
    access.error = guidance;
    publish();
    status_peer(manager.storage_notice_.get());
    received(guidance);
    Check(Input::FocusManager::GetFocusedElement(manager.dialog_.XamlRoot()) ==
              focus,
          "Storage status announcement moved keyboard focus");
    secret.Password(L"owned-passcode-typing");
    publish();
    secret.Password(L"owned-passcode");
    const auto install_status =
        named(named, manager.dialog_, L"Install storage support").as<Button>();
    Automation::Peers::ButtonAutomationPeer(install_status)
        .GetPattern(Automation::Peers::PatternInterface::Invoke)
        .as<Automation::Provider::IInvokeProvider>()
        .Invoke();
    constexpr auto installation = L"Storage setup was cancelled.";
    result = {provider.request, false, false, installation};
    publish();
    status_peer(manager.form_error_);
    received(installation);
    constexpr auto recovery =
        L"Private changes need recovery. Unlock this Space again.";
    SpacesManager::SetStatus(manager.form_error_, recovery);
    status_peer(manager.form_error_);
    received(recovery);
    SpacesManager::SetStatus(manager.form_error_, recovery);
    SpacesManager::SetStatus(manager.form_error_, L"");
    quiet(manager.form_error_);
    close_form("protection_live_status");
    live.Close();
    std::printf(
        "spaces_protection_live_counts sealing=%zu wrong_proof=%zu "
        "guidance=%zu installation=%zu recovery=%zu retained_reason=%zu "
        "hidden=%zu transparent=%zu empty=%zu password_input=%zu "
        "password_typing=%zu\n",
        live.Count(sealing_message), live.Count(wrong_proof),
        live.Count(guidance), live.Count(installation), live.Count(recovery),
        live.Count(retained_reason), live.Count(hidden_status),
        live.Count(transparent_status), live.Count(L""),
        live.Count(L"owned-passcode"), live.Count(L"owned-passcode-typing"));
    Check(live.Count(hidden_status) == 0 &&
              live.Count(transparent_status) == 0 &&
              live.Count(L"owned-passcode") == 0 &&
              live.Count(L"owned-passcode-typing") == 0,
          "Framework status events exposed hidden or password content");
    const auto lock_source = live.NotificationSource(sealing_message);
    const auto guidance_source = live.NotificationSource(guidance);
    const auto form_source = live.NotificationSource(installation);
    Check(!lock_source.empty() && !guidance_source.empty() &&
              !form_source.empty() && lock_source != guidance_source &&
              lock_source != form_source && guidance_source != form_source &&
              live.NotificationSource(retained_reason) == lock_source &&
              live.NotificationSource(wrong_proof) == lock_source &&
              live.NotificationSource(recovery) == form_source,
          "Protection notification used the wrong status source");
    const std::set<std::pair<std::wstring, std::string>> expected{
        {retry_message, lock_source},   {sealed_message, lock_source},
        {sealing_message, lock_source}, {retained_reason, lock_source},
        {wrong_proof, lock_source},     {guidance, guidance_source},
        {installation, form_source},    {recovery, form_source}};
    std::set<std::pair<std::wstring, std::string>> delivered;
    for (const auto& event : live.state_->notifications)
      delivered.emplace(event.display, event.source);
    // UI Automation can duplicate callbacks even with coalescing enabled.
    Check(delivered == expected,
          "Protection notification payload/source set changed or included "
          "empty/hidden/secret content");
    std::printf(
        "spaces_protection_notification_delivery raw=%zu semantic_pairs=%zu "
        "expected_pairs=%zu exactly_once_transport_unqualified=1 "
        "spoken_count_unqualified=1\n",
        live.state_->notifications.size(), delivered.size(), expected.size());
    owner.value.Content(application_host);
    PumpUntil([&] { return application_host.IsLoaded() && !host.IsLoaded(); },
              "Protection component host did not retire");
    std::puts(
        "Spaces mounted method identity, confirmation, busy/cancel, unlock and "
        "footer state checks passed");
  }

 private:
  static void RegularPinContinuity(OwnedWindow& owner,
                                   const Grid& application_host) {
    using namespace Automation::Peers;
    using namespace Automation::Provider;
    SidebarStyle style;
    style.Apply({255, 24, 24, 24}, false);
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    struct Events {
      std::vector<std::pair<std::string, uint64_t>> prepared;
      unsigned commits = 0, returns = 0, published_clicks = 0;
      std::vector<std::pair<PinnedSidebarAction, uint64_t>> dispatched;
      std::exception_ptr failure;
    };
    const auto events = std::make_shared<Events>();
    sidebar.BindPinnedSidebarPin(
        [events](const std::string& id, uint64_t ticket) {
          events->prepared.emplace_back(id, ticket);
          return ticket + 100;
        },
        [events](uint64_t) {
          ++events->commits;
          return false;
        },
        [] { return true; });
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    const SidebarRowDisplay regular[] = {
        {SidebarRowKind::kSpace, "pin-continuity-space", L"Home", L"", true,
         false, false},
        {SidebarRowKind::kRegular, "pin-continuity-tab", L"Retained tab", L"",
         true, false, false, "profile-a"}};
    const SidebarRowDisplay pin[] = {
        regular[0],
        {SidebarRowKind::kPin, "pin-continuity-tab", L"Retained tab", L"", true,
         false, true, "profile-a"}};
    const auto publish = [&](bool pinned, uint64_t ticket) {
      const PinnedSidebarTarget targets[] = {{"pin-continuity-space", 1},
                                             {"pin-continuity-tab", ticket}};
      sidebar.Update(
          pinned ? std::span(pin) : std::span(regular), targets,
          [events](auto action, uint64_t ticket) {
            events->dispatched.emplace_back(action, ticket);
          },
          hwnd);
    };
    publish(false, 2);
    const auto ordinary = sidebar.last_[1];
    auto placement = ordinary;
    placement.kind = SidebarRowKind::kPin;
    placement.pinned = true;
    Check(!SidebarSpaces::SameVisual(ordinary, placement) &&
              SidebarSpaces::SameVisual(ordinary, placement, true) &&
              SidebarSpaces::SameVisual(placement, ordinary, true),
          "Native Pin reuse changed the legacy identity or one direction");
    for (auto kind : {SidebarRowKind::kFolderTab, SidebarRowKind::kEssential,
                      SidebarRowKind::kSplit}) {
      placement.kind = kind;
      Check(!SidebarSpaces::SameVisual(ordinary, placement, true) &&
                !SidebarSpaces::SameVisual(placement, ordinary, true),
            "Native Pin reuse crossed a different row structure");
    }
    const auto root = sidebar.controls_[1].root;
    const auto button = sidebar.controls_[1].button;
    const auto close = sidebar.controls_[1].close;
    Grid host;
    host.Width(240);
    host.Height(600);
    host.Children().Append(sidebar.Root());
    const auto restore = [&] {
      owner.value.Content(application_host);
      PumpUntil([&] {
        return application_host.IsLoaded() && !sidebar.Root().IsLoaded();
      });
    };
    owner.value.Content(host);
    try {
      PumpUntil([&] { return button.IsLoaded(); });
      for (bool to_pin : {true, false}) {
        const auto menu = button.ContextFlyout().as<MenuFlyout>();
        const auto item = menu.Items().GetAt(0).as<MenuFlyoutItem>();
        const auto closed = std::make_shared<unsigned>(0);
        auto closed_observer =
            menu.Closed(auto_revoke, [closed](auto&&, auto&&) { ++*closed; });
        auto publish_from_click = item.Click(auto_revoke, [&](auto&&, auto&&) {
          try {
            publish(to_pin, to_pin ? 12 : 22);
            if (to_pin) {
              const PinnedReturnDisplay returns[] = {
                  {"pin-continuity-tab", 77}};
              sidebar.UpdatePinnedReturns(
                  returns, events.get(),
                  [](void* context, const char*, uint64_t) {
                    ++static_cast<Events*>(context)->returns;
                  },
                  [] { return true; });
            }
            ++events->published_clicks;
          } catch (...) {
            events->failure = std::current_exception();
          }
        });
        bool opened = false;
        try {
          menu.ShowAt(button);
          PumpUntil([&] { return menu.IsOpen() && item.IsLoaded(); });
          opened = true;
          Check(item.Text() == (to_pin ? L"Pin" : L"Remove Pin") &&
                    events->prepared.size() == (to_pin ? 1u : 2u) &&
                    events->prepared.back() ==
                        std::pair(std::string("pin-continuity-tab"),
                                  uint64_t(to_pin ? 2 : 12)),
                "A retained tab menu did not query the exact current "
                "kind/ticket");
          const auto old_return = sidebar.controls_[1].pin_return;
          const auto peer =
              FrameworkElementAutomationPeer::CreatePeerForElement(item);
          const auto invoke =
              peer ? peer.GetPattern(PatternInterface::Invoke)
                         .try_as<winrt::Microsoft::UI::Xaml::Automation::
                                     Provider::IInvokeProvider>()
                   : nullptr;
          Check(invoke != nullptr,
                "The actual Pin menu item has no native Invoke pattern");
          invoke.Invoke();
          PumpUntil([&] {
            if (events->failure)
              std::rethrow_exception(events->failure);
            return events->published_clicks == (to_pin ? 1u : 2u);
          });
          menu.Hide();
          PumpUntil([&] {
            if (events->failure)
              std::rethrow_exception(events->failure);
            return *closed == 1;
          });
          const auto drained = std::make_shared<bool>(false);
          Check(
              host.DispatcherQueue().TryEnqueue([drained] { *drained = true; }),
              "The retained Pin menu queue refused its completion turn");
          PumpUntil([&] { return *closed == 1 && *drained; });
          if (events->failure)
            std::rethrow_exception(events->failure);
          Check(sidebar.controls_[1].root == root &&
                    sidebar.controls_[1].button == button &&
                    sidebar.controls_[1].close == close &&
                    button.ContextFlyout() != menu && events->commits == 0 &&
                    events->dispatched.empty() && events->returns == 0,
                "Placement replaced tab controls or admitted the retired menu");
          if (to_pin) {
            Check(sidebar.controls_[1].pin_return &&
                      close.Visibility() == Visibility::Collapsed,
                  "Pin refresh lost its return affordance or close capability");
          } else {
            Check(old_return && !sidebar.controls_[1].pin_return &&
                      !sidebar.IsCurrentPinnedReturnControl(
                          "pin-continuity-tab", old_return, true) &&
                      close.IsEnabled() &&
                      close.Visibility() == Visibility::Visible,
                  "Unpin retained old return authority or lost regular Close");
          }
        } catch (...) {
          try {
            const bool closing = opened || menu.IsOpen();
            menu.Hide();
            if (closing)
              PumpUntil([&] { return !menu.IsOpen() && *closed > 0; });
          } catch (...) {
            std::fputs("sidebar_component=regular_pin_menu_restore_failed\n",
                       stderr);
          }
          throw;
        }
      }
      const auto peer =
          FrameworkElementAutomationPeer::CreatePeerForElement(close);
      const auto invoke =
          peer ? peer.GetPattern(PatternInterface::Invoke)
                     .try_as<winrt::Microsoft::UI::Xaml::Automation::Provider::
                                 IInvokeProvider>()
               : nullptr;
      Check(invoke != nullptr,
            "The retained regular Close has no native Invoke pattern");
      invoke.Invoke();
      PumpUntil([&] { return !events->dispatched.empty(); });
      Check(events->dispatched ==
                std::vector<std::pair<PinnedSidebarAction, uint64_t>>{
                    {PinnedSidebarAction::kClose, 22}},
            "Retained Close dispatched an old Pin or row ticket");
      sidebar.BindPinnedDuplicateTab(
          [](const std::string&, uint64_t, PinnedDuplicateTabAction action) {
            return action == PinnedDuplicateTabAction::kAvailable;
          });
      sidebar.BindPinnedSidebarPin({}, {}, {});
      publish(true, 32);
      const auto duplicate_return = sidebar.controls_[1].pin_return;
      Check(duplicate_return && sidebar.controls_[1].duplicate_menu &&
                !sidebar.controls_[1].pin_menu &&
                !sidebar.controls_[1].rename_menu &&
                !sidebar.controls_[1].move_menu &&
                !sidebar.controls_[1].placement_menu &&
                !sidebar.controls_[1].split_menu,
            "The duplicate-only unpin fixture lacks its existing Return");
      publish(false, 42);
      const auto duplicate_menu = button.ContextFlyout().try_as<MenuFlyout>();
      Check(sidebar.controls_[1].root == root &&
                sidebar.controls_[1].button == button &&
                !sidebar.controls_[1].pin_return &&
                !sidebar.IsCurrentPinnedReturnControl("pin-continuity-tab",
                                                      duplicate_return, true) &&
                sidebar.controls_[1].pinned_menu_kind ==
                    SidebarRowKind::kRegular &&
                duplicate_menu && duplicate_menu.Items().Size() == 1 &&
                duplicate_menu.Items().GetAt(0).as<MenuFlyoutItem>().Text() ==
                    L"Duplicate" &&
                events->commits == 0 && events->returns == 0 &&
                events->dispatched.size() == 1,
            "Return teardown erased the current duplicate-only regular menu");

    } catch (...) {
      try {
        restore();
      } catch (...) {
        std::fputs("sidebar_component=regular_pin_restore_failed\n", stderr);
      }
      throw;
    }
    restore();
    std::puts("sidebar_component=regular_pin_continuity_complete");
  }

  static void LongListLiftTiming(OwnedWindow& owner,
                                 const Grid& application_host) {
    SidebarStyle style;
    style.Apply({255, 24, 24, 24}, false);
    const auto actions = std::make_shared<unsigned>(0);
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    Grid host;
    host.Width(360);
    host.Height(480);
    host.Background(Brush({255, 235, 235, 235}));
    host.Children().Append(sidebar.Root());
    owner.value.Content(host);
    const auto restore = [&] {
      owner.value.Content(application_host);
      PumpUntil(
          [&] {
            return application_host.IsLoaded() && !host.IsLoaded() &&
                   !sidebar.Root().IsLoaded();
          },
          "The long-list fixture did not detach");
    };
    std::vector<std::string> ids;
    std::vector<std::wstring> titles;
    ids.reserve(100);
    titles.reserve(100);
    std::vector<SidebarRowDisplay> rows{
        {SidebarRowKind::kSpace, "long-list-space", L"Long-list timing", L"",
         true, false, false},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false}};
    std::vector<PinnedSidebarTarget> targets{{"long-list-space", 1}};
    rows.reserve(103);
    targets.reserve(101);
    try {
      for (size_t index = 0; index < 100; ++index) {
        ids.push_back("long-list-" + std::to_string(index));
        titles.push_back(L"Timing row " + std::to_wstring(index));
        rows.push_back({SidebarRowKind::kRegular, ids.back().c_str(),
                        titles.back().c_str(), L"", index == 0, false, false,
                        "profile-a"});
        targets.push_back({ids.back().c_str(), index + 2});
      }
      sidebar.BindOrdinaryTabReorder(
          {}, [] { return true; },
          [] { return Windows::UI::Color{255, 235, 235, 235}; });
      sidebar.Update(rows, targets, [actions](auto, auto) { ++*actions; });
      PumpUntil(
          [&] {
            return sidebar.controls_.size() == 103 &&
                   sidebar.controls_.back().root.IsLoaded() &&
                   sidebar.controls_.back().root.ActualHeight() > 0;
          },
          "The long-list fixture did not load all rows");
      HWND hwnd = nullptr;
      check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
      DWORD pid = 0;
      Check(hwnd && IsWindowVisible(hwnd) &&
                GetWindowThreadProcessId(hwnd, &pid) == GetCurrentThreadId() &&
                pid == GetCurrentProcessId(),
            "The long-list fixture has no owned UI-thread window");
      LARGE_INTEGER frequency{};
      Check(QueryPerformanceFrequency(&frequency) && frequency.QuadPart > 0,
            "The long-list fixture has no counter frequency");
      for (size_t offset : {size_t{0}, size_t{50}}) {
        const size_t source_index = offset + 3;
        if (offset) {
          const double scroll =
              offset * (sidebar.controls_[source_index].root.ActualHeight() +
                        sidebar.rows_.Spacing());
          sidebar.scroll_.ChangeView(nullptr, scroll, nullptr, true);
          PumpUntil([&] { return sidebar.scroll_.VerticalOffset() == scroll; },
                    "The long-list fixture did not reach its middle row");
        }
        const auto source =
            sidebar.RowBounds(sidebar.controls_[source_index].root);
        sidebar.drag_ = SidebarSpaces::Drag{
            ids[offset], 1, {source.X, source.Y}, source, offset + 71, 1};
        sidebar.drag_->source_control =
            make_weak(sidebar.controls_[source_index].button);
        sidebar.drag_->source_kind = sidebar.last_[source_index].kind;
        sidebar.drag_->source_ticket = sidebar.last_[source_index].ticket;
        sidebar.drag_->released = true;
        LARGE_INTEGER began{}, ended{};
        Check(QueryPerformanceCounter(&began),
              "The lift counter is unavailable");
        sidebar.StartDragRow(source_index);
        Check(QueryPerformanceCounter(&ended),
              "The lift counter is unavailable");
        Check(sidebar.DragActive() && sidebar.drag_->released,
              "The long-list released lift retired during setup");
        const auto animated = std::ranges::count_if(
            sidebar.drag_->shifted,
            [](const auto& shift) { return !!shift.motion; });
        std::printf(
            "AVEN_SIDEBAR_LONG_LIST rows=100 source=%zu hwnd=%llu pid=%lu "
            "begin_qpc=%llu end_qpc=%llu frequency=%llu shifted=%zu "
            "animated=%zu scroll_offset=%.17g\n",
            offset,
            static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(hwnd)),
            static_cast<unsigned long>(pid),
            static_cast<unsigned long long>(began.QuadPart),
            static_cast<unsigned long long>(ended.QuadPart),
            static_cast<unsigned long long>(frequency.QuadPart),
            sidebar.drag_->shifted.size(), static_cast<size_t>(animated),
            sidebar.scroll_.VerticalOffset());
        std::fflush(stdout);
        const auto hold_began = GetTickCount64();
        PumpUntil([&] { return GetTickCount64() - hold_began >= 350; });
        Check(sidebar.DragActive() && sidebar.drag_->released,
              "The long-list released lift retired before cleanup");
        sidebar.EndDrag(false);
      }
      Check(*actions == 0, "The timing fixture dispatched a model action");
    } catch (...) {
      try {
        restore();
      } catch (...) {
        std::fputs("sidebar_component=long_list_restore_failed\n", stderr);
      }
      throw;
    }
    restore();
    std::puts("sidebar_component=long_list_timing_complete");
  }

  static void MountedSpringWitness(OwnedWindow& owner,
                                   const Grid& application_host) {
    SidebarStyle style;
    style.Apply({255, 24, 24, 24}, false);
    SidebarSpaces sidebar(
        style, [](auto, auto, auto) {}, [] {}, [] { return true; }, [](bool) {},
        [](const Button&) {}, true, nullptr);
    const char* first = "10000000-0000-4000-8000-000000000001";
    Grid host;
    host.Background(Brush({255, 235, 235, 235}));
    host.Width(360);
    host.Height(480);
    host.Children().Append(sidebar.Root());
    Grid reference;
    reference.Width(8);
    reference.Height(8);
    reference.HorizontalAlignment(HorizontalAlignment::Right);
    reference.VerticalAlignment(VerticalAlignment::Bottom);
    reference.Margin({0, 0, 8, 8});
    reference.Background(style.primary());
    reference.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        reference, Automation::Peers::AccessibilityView::Raw);
    host.Children().Append(reference);
    Microsoft::UI::Composition::Vector3KeyFrameAnimation reference_motion{
        nullptr};
    Windows::Foundation::Rect reference_bounds{NAN, NAN, NAN, NAN};
    bool reference_started = false;
    owner.value.Content(host);
    std::puts("sidebar_component=mounted_spring_begin");
    const char* spring_a = "20000000-0000-4000-8000-000000000001";
    const char* spring_b = "20000000-0000-4000-8000-000000000002";
    const char* spring_c = "20000000-0000-4000-8000-000000000003";
    const SidebarRowDisplay spring_rows[] = {
        {SidebarRowKind::kSpace, first, L"Spring witness", L"", true, false,
         false},
        {SidebarRowKind::kDivider, "", L"", L"", false, false, false},
        {SidebarRowKind::kNewTab, "", L"", L"", false, false, false},
        {SidebarRowKind::kRegular, spring_a, L"Spring A", L"", false, false,
         false, "profile-a"},
        {SidebarRowKind::kRegular, spring_b, L"Spring B", L"", true, false,
         false, "profile-a"},
        {SidebarRowKind::kRegular, spring_c, L"Spring C", L"", false, false,
         false, "profile-a"}};
    const PinnedSidebarTarget spring_targets[] = {
        {first, 10}, {spring_a, 11}, {spring_b, 12}, {spring_c, 13}};
    const auto unintended = std::make_shared<unsigned>(0);
    const auto publish = [&sidebar, unintended](auto rows, auto targets) {
      sidebar.Update(rows, targets,
                     [unintended](auto, auto) { ++*unintended; });
    };
    sidebar.BindOrdinaryTabReorder(
        {}, [] { return true; },
        [] { return Windows::UI::Color{255, 235, 235, 235}; });
    publish(std::span(spring_rows), std::span(spring_targets));
    PumpUntil([&] {
      return sidebar.controls_[5].root.IsLoaded() &&
             sidebar.controls_[5].root.ActualHeight() > 0;
    });
    HWND hwnd = nullptr;
    check_hresult(owner.value.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    DWORD pid = 0;
    Check(hwnd && IsWindowVisible(hwnd) &&
              GetWindowThreadProcessId(hwnd, &pid) == GetCurrentThreadId() &&
              pid == GetCurrentProcessId(),
          "The spring witness has no exact owned UI-thread window");
    LARGE_INTEGER frequency{};
    Check(QueryPerformanceFrequency(&frequency) && frequency.QuadPart > 0,
          "The witness has no performance-counter frequency");
    const auto marker = [&](unsigned phase) {
      LARGE_INTEGER now{};
      Check(QueryPerformanceCounter(&now) && now.QuadPart > 0,
            "The witness performance counter is unavailable");
      std::printf(
          "AVEN_SIDEBAR_MOUNTED phase=%u hwnd=%llu pid=%lu qpc=%llu "
          "frequency=%llu\n",
          phase,
          static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(hwnd)),
          static_cast<unsigned long>(pid),
          static_cast<unsigned long long>(now.QuadPart),
          static_cast<unsigned long long>(frequency.QuadPart));
      std::fflush(stdout);
    };
    const auto hold = [](ULONGLONG milliseconds) {
      const auto began = GetTickCount64();
      PumpUntil([&] { return GetTickCount64() - began >= milliseconds; });
    };
    marker(0);  // Existing generic WGC may start here; no handshake or input.
    hold(1200);
    const auto source = sidebar.RowBounds(sidebar.controls_[4].root);
    sidebar.drag_ =
        SidebarSpaces::Drag{spring_b, 1, {source.X, source.Y}, source, 71, 10};
    sidebar.drag_->source_control = make_weak(sidebar.controls_[4].button);
    sidebar.drag_->source_kind = sidebar.last_[4].kind;
    sidebar.drag_->source_ticket = sidebar.last_[4].ticket;
    marker(1);
    sidebar.drag_->released = true;
    sidebar.StartDragRow(4);
    const bool canceled = sidebar.drag_->canceled;
    const bool started = sidebar.drag_->started;
    const bool released = sidebar.drag_->released;
    const bool finishing = sidebar.drag_->finishing;
    uint32_t source_child_index = 0;
    uint32_t last_child_index = 0;
    const auto children = sidebar.rows_.Children();
    const bool source_child =
        children.IndexOf(sidebar.controls_[4].root, source_child_index);
    const bool last_child =
        children.IndexOf(sidebar.controls_[5].root, last_child_index);
    const auto last_bounds = sidebar.drag_->original_targets[5];
    const auto children_count = children.Size();
    const bool animations_enabled = SidebarAnimationsEnabled();
    const auto last_motion =
        std::ranges::find(sidebar.drag_->shifted, sidebar.controls_[5].root,
                          &SidebarSpaces::DragShift::element);
    std::printf(
        "AVEN_SIDEBAR_SPRING_OPERANDS found=%u shifted_count=%zu "
        "canceled=%u started=%u released=%u finishing=%u "
        "children_count=%u source_child=%u source_child_index=%u "
        "last_child=%u last_child_index=%u current_last=%u last_kind=%u "
        "source_x=%.17g source_y=%.17g source_width=%.17g "
        "source_height=%.17g last_x=%.17g last_y=%.17g "
        "last_width=%.17g last_height=%.17g animations_enabled=%u motion=%u\n",
        static_cast<unsigned>(last_motion != sidebar.drag_->shifted.end()),
        sidebar.drag_->shifted.size(), static_cast<unsigned>(canceled),
        static_cast<unsigned>(started), static_cast<unsigned>(released),
        static_cast<unsigned>(finishing), children_count,
        static_cast<unsigned>(source_child), source_child_index,
        static_cast<unsigned>(last_child), last_child_index,
        static_cast<unsigned>(sidebar.last_[5].id == spring_c),
        static_cast<unsigned>(sidebar.last_[5].kind), source.X, source.Y,
        source.Width, source.Height, last_bounds.X, last_bounds.Y,
        last_bounds.Width, last_bounds.Height,
        static_cast<unsigned>(animations_enabled),
        static_cast<unsigned>(last_motion != sidebar.drag_->shifted.end() &&
                              !!last_motion->motion));
    std::fflush(stdout);
    Check(last_motion == sidebar.drag_->shifted.end() &&
              SameVisualValue(sidebar.controls_[4].root.Opacity(), 0.35),
          "The retained source slot still starts a gap-closing lift spring");
    std::puts(last_motion != sidebar.drag_->shifted.end() && last_motion->motion
                  ? "sidebar_component=mounted_spring_animation"
                  : "sidebar_component=mounted_spring_immediate");
    if (last_motion != sidebar.drag_->shifted.end() && last_motion->motion) {
      Check(last_motion->motion.KeyFrameCount() == 31 &&
                last_motion->motion.Target() == L"Translation" &&
                last_motion->motion.DelayTime().count() == 0 &&
                last_motion->motion.Duration().count() == 4022207,
            "The ordinary lift lost its sampled translation curve metadata");
      try {
        reference_bounds = reference.TransformToVisual(host).TransformBounds(
            {0, 0, static_cast<float>(reference.ActualWidth()),
             static_cast<float>(reference.ActualHeight())});
        reference_motion =
            last_motion->motion.Compositor().CreateVector3KeyFrameAnimation();
        reference.Unloaded([weak = make_weak(reference),
                            motion = reference_motion](auto&&, auto&&) {
          try {
            if (const auto element = weak.get())
              element.StopAnimation(motion);
          } catch (const hresult_error&) {
            std::fputs("sidebar_component=reference_stop_failed\n", stderr);
          }
        });
        reference_motion.Target(L"Translation");
        reference_motion.InsertKeyFrame(0, {0, 0, 0});
        reference_motion.InsertKeyFrame(1, {0, -40, 0});
        reference_motion.Duration(std::chrono::milliseconds(300));
        reference_motion.DelayTime(std::chrono::milliseconds(0));
        reference.StartAnimation(reference_motion);
        reference_started = true;
      } catch (const hresult_error& error) {
        std::printf(
            "AVEN_SIDEBAR_SPRING_REFERENCE_START_HRESULT value=0x%08lx\n",
            static_cast<unsigned long>(error.code().value));
      } catch (...) {
        std::puts("AVEN_SIDEBAR_SPRING_REFERENCE_START_ERROR unknown=1");
      }
    }
    marker(2);
    hold(350);
    Check(sidebar.DragActive() && sidebar.drag_->released,
          "The released spring lift retired before its fixture commit");
    try {
      const auto row = sidebar.controls_[5].root;
      const auto current_bounds = sidebar.RowBounds(row);
      const auto translation = row.Translation();
      const auto shifted = std::ranges::find(
          sidebar.drag_->shifted, row, &SidebarSpaces::DragShift::element);
      const auto motion =
          shifted != sidebar.drag_->shifted.end() ? shifted->motion : nullptr;
      std::printf(
          "AVEN_SIDEBAR_SPRING_POSTHOLD_STATE original=%.17g,%.17g,%.17g,%.17g "
          "current=%.17g,%.17g,%.17g,%.17g translation=%.17g,%.17g,%.17g "
          "source_opacity=%.17g found=%u motion=%u\n",
          last_bounds.X, last_bounds.Y, last_bounds.Width, last_bounds.Height,
          current_bounds.X, current_bounds.Y, current_bounds.Width,
          current_bounds.Height, translation.x, translation.y, translation.z,
          sidebar.controls_[4].root.Opacity(),
          static_cast<unsigned>(shifted != sidebar.drag_->shifted.end()),
          static_cast<unsigned>(!!motion));
      if (motion) {
        std::printf(
            "AVEN_SIDEBAR_SPRING_POSTHOLD_KEYFRAME duration_100ns=%lld "
            "delay_100ns=%lld keyframe_count=%u target_translation=%u "
            "caller_response=%.17g caller_damping=%.17g\n",
            static_cast<long long>(motion.Duration().count()),
            static_cast<long long>(motion.DelayTime().count()),
            motion.KeyFrameCount(),
            static_cast<unsigned>(motion.Target() == L"Translation"),
            shifted->response, shifted->damping);
      }
    } catch (const hresult_error& error) {
      std::printf("AVEN_SIDEBAR_SPRING_POSTHOLD_PROBE_HRESULT value=0x%08lx\n",
                  static_cast<unsigned long>(error.code().value));
    } catch (...) {
      std::puts("AVEN_SIDEBAR_SPRING_POSTHOLD_PROBE_ERROR unknown=1");
    }
    std::fflush(stdout);
    try {
      const auto current = reference.TransformToVisual(host).TransformBounds(
          {0, 0, static_cast<float>(reference.ActualWidth()),
           static_cast<float>(reference.ActualHeight())});
      std::printf(
          "AVEN_SIDEBAR_SPRING_REFERENCE original=%.17g,%.17g,%.17g,%.17g "
          "current=%.17g,%.17g,%.17g,%.17g loaded=%u rooted=%u "
          "actual_width=%.17g actual_height=%.17g motion=%u started=%u\n",
          reference_bounds.X, reference_bounds.Y, reference_bounds.Width,
          reference_bounds.Height, current.X, current.Y, current.Width,
          current.Height, static_cast<unsigned>(reference.IsLoaded()),
          static_cast<unsigned>(!!reference.XamlRoot()),
          reference.ActualWidth(), reference.ActualHeight(),
          static_cast<unsigned>(!!reference_motion),
          static_cast<unsigned>(reference_started));
      if (reference_motion) {
        std::printf(
            "AVEN_SIDEBAR_SPRING_REFERENCE duration_100ns=%lld "
            "global_playback_rate=%.17g\n",
            static_cast<long long>(reference_motion.Duration().count()),
            reference_motion.Compositor().GlobalPlaybackRate());
      }
    } catch (const hresult_error& error) {
      std::printf("AVEN_SIDEBAR_SPRING_REFERENCE_PROBE_HRESULT value=0x%08lx\n",
                  static_cast<unsigned long>(error.code().value));
    } catch (...) {
      std::puts("AVEN_SIDEBAR_SPRING_REFERENCE_PROBE_ERROR unknown=1");
    }
    std::fflush(stdout);
    const SidebarRowDisplay placed[] = {
        spring_rows[0],
        {SidebarRowKind::kPin, spring_b, L"Spring B", L"", true, false, true,
         "profile-a"},
        spring_rows[1],
        spring_rows[2],
        spring_rows[3],
        spring_rows[5]};
    const PinnedSidebarTarget placed_targets[] = {
        {first, 10}, {spring_a, 11}, {spring_b, 14}, {spring_c, 13}};
    // This local UI batch exercises the real committing Update→EndDrag(false)
    // handoff; it grants no native pointer/placement authority or durable save.
    sidebar.drag_->finishing = true;
    sidebar.drag_->committing = true;
    marker(3);
    publish(std::span(placed), std::span(placed_targets));
    marker(4);
    Check(!sidebar.drag_, "The fixture publication did not finish its gesture");
    hold(3200);
    marker(5);
    Check(*unintended == 0,
          "The programmatic motion witness dispatched an unintended action");
    try {
      if (reference_motion)
        reference.StopAnimation(reference_motion);
    } catch (const hresult_error&) {
      std::fputs("sidebar_component=reference_stop_failed\n", stderr);
    }
    owner.value.Content(application_host);
    PumpUntil([&] {
      return application_host.IsLoaded() && !host.IsLoaded() &&
             !sidebar.Root().IsLoaded();
    });
    std::puts("sidebar_component=mounted_spring_witness_complete");
  }
};

}  // namespace aven::winui

int wmain(int argc, wchar_t** argv) {
  if (argc != 3 &&
      (argc != 4 || (std::wstring_view(argv[3]) != L"--spaces-protection" &&
                     std::wstring_view(argv[3]) != L"--about-release" &&
                     std::wstring_view(argv[3]) != L"--update-ready" &&
                     std::wstring_view(argv[3]) != L"--site-appearance" &&
                     std::wstring_view(argv[3]) != L"--chromium-tabs" &&
                     std::wstring_view(argv[3]) != L"--split-import" &&
                     std::wstring_view(argv[3]) != L"--command-preview" &&
                     std::wstring_view(argv[3]) != L"--general-settings" &&
                     std::wstring_view(argv[3]) != L"--profile-autofill" &&
                     std::wstring_view(argv[3]) != L"--firefox-import" &&
                     std::wstring_view(argv[3]) != L"--search-providers" &&
                     std::wstring_view(argv[3]) != L"--sidebar" &&
                     std::wstring_view(argv[3]) != L"--library-motion" &&
                     std::wstring_view(argv[3]) != L"--frequent-sites" &&
                     std::wstring_view(argv[3]) != L"--middle-click" &&
                     std::wstring_view(argv[3]) != L"--application-icons" &&
                     std::wstring_view(argv[3]) != L"--resize-pointer" &&
                     std::wstring_view(argv[3]) != L"--site-editor" &&
                     std::wstring_view(argv[3]) != L"--folios" &&
                     std::wstring_view(argv[3]) != L"--empty-search" &&
                     std::wstring_view(argv[3]) != L"--getting-started" &&
                     std::wstring_view(argv[3]) != L"--spaces-drag"))) {
    std::puts(
        "Pass the absolute AvenWinUI.dll path and owned fixtures directory");
    return 2;
  }
  const std::filesystem::path library(argv[1]);
  if (!library.is_absolute()) {
    std::puts("The AvenWinUI.dll path must be absolute");
    return 2;
  }
  aven::winui::SidebarSpacesTest::Fixtures fixtures;
  fixtures.about_release_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--about-release";
  fixtures.update_ready_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--update-ready";
  fixtures.chromium_tabs_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--chromium-tabs";
  fixtures.split_import_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--split-import";
  fixtures.command_preview_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--command-preview";
  fixtures.general_settings_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--general-settings";
  fixtures.profile_autofill_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--profile-autofill";
  fixtures.firefox_import_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--firefox-import";
  fixtures.search_providers_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--search-providers";
  fixtures.site_appearance_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--site-appearance";
  fixtures.sidebar_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--sidebar";
  fixtures.protection_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--spaces-protection";
  fixtures.library_motion_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--library-motion";
  fixtures.frequent_sites_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--frequent-sites";
  fixtures.middle_click_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--middle-click";
  fixtures.application_icons_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--application-icons";
  fixtures.resize_pointer_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--resize-pointer";
  fixtures.site_editor_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--site-editor";
  fixtures.folios_only = argc == 4 && std::wstring_view(argv[3]) == L"--folios";
  fixtures.empty_search_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--empty-search";
  fixtures.getting_started_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--getting-started";
  fixtures.spaces_drag_only =
      argc == 4 && std::wstring_view(argv[3]) == L"--spaces-drag";
  const std::filesystem::path root(argv[2]);
  auto read = [&](const char* name) {
    std::ifstream input(root / name, std::ios::binary);
    return std::vector<uint8_t>(std::istreambuf_iterator<char>(input),
                                std::istreambuf_iterator<char>());
  };
  fixtures.png = read("sidebar-favicon.png");
  fixtures.tiff = read("sidebar-favicon.tiff");
  fixtures.png64 = read("sidebar-favicon-64.png");
  fixtures.png192 = read("sidebar-favicon-192.png");
  fixtures.png_wide = read("sidebar-favicon-wide.png");
  fixtures.png_tall = read("sidebar-favicon-tall.png");
  if (fixtures.png.empty() || fixtures.tiff.empty() || fixtures.png64.empty() ||
      fixtures.png192.empty() || fixtures.png_wide.empty() ||
      fixtures.png_tall.empty()) {
    std::puts(
        "Pass the owned fixtures directory containing "
        "sidebar-favicon.png/.tiff and high-resolution PNG fixtures");
    return 2;
  }
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  std::puts("sidebar_component=load_begin");
  // Load the same app-local layout policy used by the Windows host.
  const auto core = library.parent_path() / L"AvenCoreDesktopBridge.dll";
  if (!LoadLibraryExW(core.c_str(), nullptr,
                      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                          LOAD_LIBRARY_SEARCH_DEFAULT_DIRS)) {
    std::printf("sidebar_component=core_load_error code=%lu\n", GetLastError());
    return 2;
  }
  const HMODULE module = LoadLibraryExW(
      library.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  if (!module) {
    std::printf("sidebar_component=load_error code=%lu\n", GetLastError());
    return 2;
  }
  std::puts("sidebar_component=get_begin");
  const auto get = reinterpret_cast<aven::GetPinnedBrowserUiApi>(
      GetProcAddress(module, aven::kGetPinnedBrowserUiApiSymbol));
  if (!get) {
    std::printf("sidebar_component=get_error code=%lu\n", GetLastError());
    return 3;
  }
  const auto* api = get();
  if (!api || !api->run)
    return 3;
  int result = 3;
  std::puts("sidebar_component=host_run_begin");
  if (!api->run(&aven::winui::SidebarSpacesTest::Run, &fixtures, &result))
    return 3;
  std::puts("sidebar_component=host_run_returned");
  return result;
}
