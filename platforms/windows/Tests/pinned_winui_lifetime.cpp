#include <windows.h>

#include <commctrl.h>
#include <objbase.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <array>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cwchar>
#include <future>
#include <functional>
#include <map>
#include <string>
#include <thread>
#include <utility>
#include <tuple>
#include <vector>

#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/pinned_return_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "../chromium/space_picker_bridge.h"
#include "../chromium/ui_bridge.h"

namespace {

#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "comctl32.lib")

using aven::Action;
using aven::CancelPinnedSidebarReveal;
using aven::ConfigurePinnedSidebarPreferences;
using aven::FocusEmptyPageControl;
using aven::PinnedBrowserUiApi;
using aven::PinnedSidebarAction;
using aven::PinnedSidebarPreference;
using aven::PinnedSidebarTarget;
using aven::PinnedTabFocusApi;
using aven::PreTranslatePinnedBrowserMessage;
using aven::PrimaryIslandApi;
using aven::UiApi;
using aven::UiCallbacks;
using aven::UpdatePinnedReturn;
using aven::UpdatePinnedSidebar;

constexpr int kSentinel = 37;

struct Owner {
  HWND window = nullptr;
  HWND renderer = nullptr;
  int opened = 0;
  int command_ends = 0;
  unsigned native_tabs = 0;
  struct DirectionalWitness {
    unsigned count = 0;
    bool reverse = false;
    bool moved = false;
  } directional;
  int dismissed = 0;
  std::wstring query;
  int closed = 0;
  int close_intents = 0;
  int layout_events = 0;
  int translated_viewport_keys = 0;
  bool translated_tab_down = false;
  bool translated_tab_up = false;
  RECT viewport{};
  bool closed_after_native = false;
  uint64_t sidebar_ticket = 0;
  PinnedSidebarAction sidebar_action{};
  unsigned pin_returns = 0;
  std::string returned_pin;
  uint64_t return_ticket = 0;
  void (*toggle_sidebar)() = nullptr;
  void (*toggle_during_layout)() = nullptr;
  const PrimaryIslandApi* preference_island = nullptr;
  bool preference_layout_ok = true;
  bool sidebar_visible = false;
  std::map<uint64_t,
           std::tuple<std::string, aven::PinnedTabPlacement, std::string>>
      placement_intents;
  std::function<void()> placement_publish;
  bool placement_query_available = true;
  uint64_t placement_ticket = 0;
  unsigned placement_commits = 0;
  std::string placement_tab, placement_folder;
  aven::PinnedTabPlacement placement = aven::PinnedTabPlacement::kPins;
  bool sidebar_right = true;
  bool deny_sidebar_save = false;
  unsigned sidebar_saves = 0;
  double clip_left = 0;
  double clip_right = 0;
  unsigned stock_presses = 0;
  unsigned stock_releases = 0;
};

struct Fixture {
  const PinnedBrowserUiApi* api;
  const PrimaryIslandApi* island;
  const UiApi* ui;
  PreTranslatePinnedBrowserMessage pretranslate;
  FocusEmptyPageControl focus_empty;
  const PinnedTabFocusApi* tab_focus;
  UpdatePinnedSidebar sidebar;
  UpdatePinnedReturn pin_return;
  ConfigurePinnedSidebarPreferences sidebar_preferences;
  CancelPinnedSidebarReveal cancel_sidebar_reveal;
  aven::ShowPinnedToast toast;
  aven::BindPinnedSidebarPlacement placement;
  DWORD main_thread;
  int entries = 0;
  bool chromium_returning = false;
};

UiCallbacks Callbacks(Owner* owner, bool sidebar_pointer = false) {
  UiCallbacks callbacks{
      .context = owner,
      .action =
          [](void* scope, Action action, size_t) {
            auto& owner = *static_cast<Owner*>(scope);
            if (action == Action::kCloseWindow)
              ++owner.close_intents;
            if (action == Action::kEndCommandSession)
              ++owner.command_ends;
            if (action == Action::kToggleSidebar && owner.toggle_sidebar)
              owner.toggle_sidebar();
            if (action == Action::kDismiss && owner.renderer &&
                GetForegroundWindow() == owner.window) {
              ++owner.dismissed;
              SetFocus(owner.renderer);
            }
          },
      .resolve =
          [](void* scope, const wchar_t* text, bool* valid) {
            static_cast<Owner*>(scope)->query = text;
            *valid = false;
            return L"";
          },
      .submit = [](void*) {},
      .layout =
          [](void* scope, int x, int y, int width, int height, bool visible) {
            auto& owner = *static_cast<Owner*>(scope);
            if (x >= 0 && y >= 0 && width > 0 && height > 0) {
              owner.viewport = {x, y, x + width, y + height};
              ++owner.layout_events;
              if (auto toggle =
                      std::exchange(owner.toggle_during_layout, nullptr)) {
                toggle();
              }
              if (owner.preference_island && owner.renderer) {
                bool positioned = SetWindowPos(
                    owner.renderer, nullptr, x, y, width, height,
                    SWP_NOZORDER | SWP_NOACTIVATE |
                        (visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
                const double scale = GetDpiForWindow(owner.window) / 96.0;
                if (visible && (owner.clip_left || owner.clip_right)) {
                  const HRGN region = CreateRectRgn(
                      static_cast<int>(std::ceil(owner.clip_left * scale)), 0,
                      width -
                          static_cast<int>(std::ceil(owner.clip_right * scale)),
                      height);
                  if (!region || !SetWindowRgn(owner.renderer, region, TRUE)) {
                    if (region)
                      DeleteObject(region);
                    positioned = false;
                  }
                } else {
                  positioned &=
                      SetWindowRgn(owner.renderer, nullptr, TRUE) != 0;
                }
                owner.preference_layout_ok &=
                    positioned &&
                    owner.preference_island->present_pages(
                        owner.window, visible ? &owner.renderer : nullptr,
                        visible ? 1 : 0);
              }
            }
          },
      .closed =
          [](void* scope) {
            auto& owner = *static_cast<Owner*>(scope);
            ++owner.closed;
            owner.closed_after_native =
                owner.window && !IsWindow(owner.window) && !owner.renderer;
          },
  };
  if (sidebar_pointer) {
    callbacks.clip_page = [](void* scope, double left, double right) {
      auto& owner = *static_cast<Owner*>(scope);
      owner.clip_left = left;
      owner.clip_right = right;
    };
  }
  return callbacks;
}

void Opened(void* scope, HWND owner) {
  auto& state = *static_cast<Owner*>(scope);
  ++state.opened;
  state.window = owner;
}

bool PumpOnce(const Fixture* test, Owner* owner) {
  MSG msg{};
  if (!PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
    MsgWaitForMultipleObjectsEx(0, nullptr, 10, QS_ALLINPUT,
                                MWMO_INPUTAVAILABLE);
    return true;
  }
  if (msg.message == WM_QUIT)
    return false;
  if (owner && msg.message == WM_KEYDOWN && msg.wParam == VK_TAB && msg.hwnd &&
      GetAncestor(msg.hwnd, GA_ROOTOWNER) == owner->window) {
    ++owner->native_tabs;
  }
  if (test && owner &&
      test->pretranslate(owner, owner->window, owner->renderer, &msg)) {
    if (msg.message >= WM_KEYFIRST && msg.message <= WM_KEYLAST) {
      if (msg.hwnd == owner->renderer || IsChild(owner->renderer, msg.hwnd))
        ++owner->translated_viewport_keys;
      if (msg.wParam == VK_TAB && msg.message == WM_KEYDOWN)
        owner->translated_tab_down = true;
      if (msg.wParam == VK_TAB && msg.message == WM_KEYUP)
        owner->translated_tab_up = true;
    }
    return true;
  }
  TranslateMessage(&msg);
  DispatchMessageW(&msg);
  return true;
}

template <class Ready>
bool PumpUntil(Ready ready,
               ULONGLONG duration,
               const Fixture* test = nullptr,
               Owner* owner = nullptr) {
  const auto deadline = GetTickCount64() + duration;
  while (!ready()) {
    if (GetTickCount64() >= deadline || !PumpOnce(test, owner))
      return false;
  }
  return true;
}

bool SameOwner(const Owner& owner, DWORD thread) {
  DWORD process = 0;
  wchar_t name[64]{};
  return owner.window && IsWindowVisible(owner.window) &&
         GetWindowThreadProcessId(owner.window, &process) == thread &&
         process == GetCurrentProcessId() &&
         GetClassNameW(owner.window, name, 64) &&
         wcscmp(name, L"AvenPrimaryIslandWindow") == 0;
}

bool RegionExcludesPage(const Owner& owner) {
  HWND site =
      FindWindowExW(owner.window, nullptr,
                    L"Microsoft.UI.Content.DesktopChildSiteBridge", nullptr);
  if (!site)
    return false;
  POINT center{(owner.viewport.left + owner.viewport.right) / 2,
               (owner.viewport.top + owner.viewport.bottom) / 2};
  MapWindowPoints(owner.window, site, &center, 1);
  HRGN region = CreateRectRgn(0, 0, 0, 0);
  if (!region)
    return false;
  const int kind = GetWindowRgn(site, region);
  const bool excluded = kind != ERROR && kind != NULLREGION &&
                        !PtInRegion(region, center.x, center.y);
  DeleteObject(region);
  return excluded;
}

bool OwnerHasKeyboard(const Owner& owner) {
  const HWND foreground = GetForegroundWindow();
  const HWND focus = GetFocus();
  const auto belongs = [&](HWND child) {
    return child && GetAncestor(child, GA_ROOTOWNER) == owner.window &&
           GetWindowThreadProcessId(child, nullptr) == GetCurrentThreadId();
  };
  return belongs(foreground) && belongs(focus);
}

bool SendOwnedKey(const Owner& owner, WORD key, WORD modifier = 0) {
  if (!OwnerHasKeyboard(owner))
    return false;
  if (modifier) {
    if (GetAsyncKeyState(modifier) & 0x8000)
      return false;
    INPUT events[4]{};
    for (auto& event : events)
      event.type = INPUT_KEYBOARD;
    events[0].ki.wVk = events[3].ki.wVk = modifier;
    events[1].ki.wVk = events[2].ki.wVk = key;
    events[2].ki.dwFlags = events[3].ki.dwFlags = KEYEVENTF_KEYUP;
    return SendInput(4, events, sizeof(INPUT)) == 4;
  }
  INPUT events[2]{};
  events[0].type = events[1].type = INPUT_KEYBOARD;
  events[0].ki.wVk = events[1].ki.wVk = key;
  events[1].ki.dwFlags = KEYEVENTF_KEYUP;
  return SendInput(2, events, sizeof(INPUT)) == 2;
}

bool VerifyKeyboard(const Fixture& test, Owner& owner) {
  const auto wait = [&](auto condition) {
    return PumpUntil(condition, 4000, &test, &owner);
  };
  if (!wait([&] { return GetForegroundWindow() == owner.window; })) {
    std::puts("input=foreground-unavailable");
    return false;
  }
  SetFocus(owner.renderer);
  if (GetFocus() != owner.renderer || !SendOwnedKey(owner, 'N') || !wait([&] {
        wchar_t text[8]{};
        return GetWindowTextW(owner.renderer, text, 8) == 1 &&
               CompareStringOrdinal(text, -1, L"n", -1, TRUE) == CSTR_EQUAL;
      }) ||
      owner.translated_viewport_keys) {
    std::puts("input=stock-edit-failed");
    return false;
  }
  std::puts("stock_edit=pass unconsumed=1");

  // These two test HWNDs exercise ownership without targeting another app.
  const HWND popup_owners[] = {owner.window, nullptr};
  for (HWND parent : popup_owners) {
    const HWND stock =
        CreateWindowExW(0, L"EDIT", L"", WS_POPUP, 0, 0, 1, 1, parent, nullptr,
                        GetModuleHandleW(nullptr), nullptr);
    if (!stock)
      return false;
    MSG message{};
    message.hwnd = stock;
    message.message = WM_KEYDOWN;
    message.wParam = 'N';
    const bool consumed =
        test.pretranslate(&owner, owner.window, owner.renderer, &message);
    DestroyWindow(stock);
    if (consumed)
      return false;
  }
  std::puts("owned_stock_and_non_owner=declined");

  const HWND site =
      FindWindowExW(owner.window, nullptr,
                    L"Microsoft.UI.Content.DesktopChildSiteBridge", nullptr);
  if (!site || GetParent(site) != owner.window ||
      GetForegroundWindow() != owner.window) {
    return false;
  }
  // Select the WinUI side explicitly. Crossing focus domains is a separate
  // interaction from pretranslating messages for an already focused control.
  SetFocus(site);
  test.focus_empty();
  if (!wait([&] {
        return OwnerHasKeyboard(owner) && IsChild(site, GetFocus());
      }) ||
      !SendOwnedKey(owner, VK_TAB) || !wait([&] {
        return owner.translated_tab_down && owner.translated_tab_up;
      }) ||
      owner.translated_viewport_keys) {
    std::puts("input=winui-tab-not-consumed");
    return false;
  }
  std::puts("winui_tab_down_and_up=consumed");
  return true;
}

bool VerifyCommandKeyboard(const Fixture& test, Owner& owner) {
  const HWND site =
      FindWindowExW(owner.window, nullptr,
                    L"Microsoft.UI.Content.DesktopChildSiteBridge", nullptr);
  if (!site || GetFocus() == owner.renderer)
    return false;
  const auto wait = [&](auto condition) {
    return PumpUntil(condition, 4000, &test, &owner);
  };
  const auto page_text = [&] {
    wchar_t text[32]{};
    GetWindowTextW(owner.renderer, text, 32);
    return std::wstring(text);
  };
  const auto exact_inner = [&] {
    wchar_t name[64]{};
    return GetForegroundWindow() == owner.window && IsChild(site, GetFocus()) &&
           GetClassNameW(GetFocus(), name, 64) &&
           wcscmp(name, L"InputSiteWindowClass") == 0;
  };
  const auto trace = [&](const char* phase) {
    wchar_t name[96]{};
    GetClassNameW(GetFocus(), name, 96);
    std::printf(
        "focus %s hwnd=%p class=%ls owner=%p site=%p viewport=%p foreground=%p "
        "inner=%d query=%ls edit=%ls\n",
        phase, static_cast<void*>(GetFocus()), name,
        static_cast<void*>(owner.window), static_cast<void*>(site),
        static_cast<void*>(owner.renderer),
        static_cast<void*>(GetForegroundWindow()), exact_inner(),
        owner.query.c_str(), page_text().c_str());
  };

  test.ui->update(nullptr, 0, L"https://example.invalid/", false, false, false,
                  true);
  for (int presentation = 0; presentation != 2; ++presentation) {
    if (GetForegroundWindow() != owner.window)
      return false;
    SetFocus(owner.renderer);
    if (GetFocus() != owner.renderer)
      return false;
    const auto original = page_text();
    trace("before");
    test.ui->command_bar(false, L"fixture seed");
    trace("immediate");
    if (!wait(exact_inner)) {
      trace("entry missed");
      return false;
    }
    trace("entry");
    const WORD key = presentation == 0 ? 'C' : 'Q';
    const wchar_t* expected = presentation == 0 ? L"c" : L"q";
    if (!SendOwnedKey(owner, key) || !wait([&] {
          return CompareStringOrdinal(owner.query.c_str(), -1, expected, -1,
                                      TRUE) == CSTR_EQUAL;
        }) ||
        page_text() != original || !exact_inner() ||
        owner.translated_viewport_keys) {
      trace("command input missed");
      return false;
    }
    trace("text");
    if (!SendOwnedKey(owner, VK_ESCAPE) || !wait([&] {
          return owner.dismissed == presentation + 1 &&
                 owner.command_ends == presentation + 1 &&
                 GetFocus() == owner.renderer;
        }) ||
        page_text() != original) {
      trace("Escape restore missed");
      return false;
    }
    trace("restored");
  }
  if (!SendOwnedKey(owner, 'M') || !wait([&] {
        return CompareStringOrdinal(page_text().c_str(), -1, L"nm", -1, TRUE) ==
               CSTR_EQUAL;
      }) ||
      owner.translated_viewport_keys) {
    trace("restored viewport input missed");
    return false;
  }
  std::puts(
      "command_entry=2 command_text=2 escape_same_viewport=2 no_edit_leakage=1 "
      "restored_viewport_text=1");
  return true;
}

bool VerifyDirectionalKeyboard(const Fixture& test, Owner& owner) {
  const HWND site =
      FindWindowExW(owner.window, nullptr,
                    L"Microsoft.UI.Content.DesktopChildSiteBridge", nullptr);
  if (!site || GetParent(site) != owner.window || GetFocus() != owner.renderer)
    return false;
  const auto& api = *test.tab_focus;
  const auto enter = [&](bool reverse) {
    return api.enter_island(&owner, owner.window, owner.renderer, reverse);
  };
  const auto wait = [&](auto condition) {
    return PumpUntil(condition, 2500, &test, &owner);
  };
  const auto move_page = [](void* context, bool reverse) {
    auto& watched = *static_cast<Owner*>(context);
    auto& state = watched.directional;
    ++state.count;
    state.reverse = reverse;
    if (OwnerHasKeyboard(watched)) {
      SetFocus(watched.renderer);
      state.moved = GetFocus() == watched.renderer;
    }
  };
  auto& handoff = owner.directional;
  Owner unrelated;
  if (enter(false) ||
      api.bind(&unrelated, owner.window, owner.renderer, move_page) ||
      api.bind(&owner, owner.window, site, move_page) ||
      !api.bind(&owner, owner.window, owner.renderer, move_page) ||
      api.enter_island(&unrelated, owner.window, owner.renderer, false) ||
      api.enter_island(&owner, owner.window, site, false)) {
    std::puts("directional_binding=failed");
    return false;
  }
  std::puts("directional_binding=passed wrong_context_and_site=declined");

  const auto inner_xaml = [&] {
    const HWND focus = GetFocus();
    wchar_t name[64]{};
    return OwnerHasKeyboard(owner) && focus && IsChild(site, focus) &&
           GetClassNameW(focus, name, 64) &&
           wcscmp(name, L"InputSiteWindowClass") == 0;
  };
  const auto send_tab = [&](bool reverse) {
    if (!inner_xaml())
      return false;
    if (!reverse)
      return SendOwnedKey(owner, VK_TAB);
    INPUT keys[4]{};
    for (auto& key : keys)
      key.type = INPUT_KEYBOARD;
    keys[0].ki.wVk = keys[3].ki.wVk = VK_LSHIFT;
    keys[1].ki.wVk = keys[2].ki.wVk = VK_TAB;
    keys[2].ki.dwFlags = keys[3].ki.dwFlags = KEYEVENTF_KEYUP;
    return SendInput(4, keys, sizeof(INPUT)) == 4;
  };
  const auto pause_for_dispatch = [&](ULONGLONG ms) {
    const auto deadline = GetTickCount64() + ms;
    return PumpUntil([&] { return GetTickCount64() >= deadline; }, ms + 750,
                     &test, &owner);
  };

  // While a pop-up opening still leaves the stock HWND focused, entering
  // chrome through the page boundary must yield to the command field.
  const int dismissals = owner.dismissed;
  test.ui->command_bar(false, L"modal fixture");
  const bool modal_declined = GetFocus() == owner.renderer && !enter(false);
  if (!modal_declined || !wait(inner_xaml) || !SendOwnedKey(owner, VK_ESCAPE) ||
      !wait([&] {
        return owner.dismissed == dismissals + 1 &&
               GetFocus() == owner.renderer;
      })) {
    std::puts("directional_modal=failed");
    api.bind(&owner, owner.window, owner.renderer, nullptr);
    return false;
  }
  std::puts("directional_modal=declined exact_viewport_retained=1");

  bool passed = true;
  int typed = 0;
  for (const bool reverse : {false, true}) {
    if (GetForegroundWindow() != owner.window || GetFocus() != owner.renderer) {
      passed = false;
      break;
    }
    handoff = {};
    if (!enter(reverse) || !inner_xaml() || enter(reverse)) {
      std::printf("directional_enter=failed reverse=%d\n", reverse);
      passed = false;
      break;
    }

    int steps = 0;
    while (steps < 24 && handoff.count == 0) {
      const unsigned prior_tabs = owner.native_tabs;
      ++steps;
      if (!send_tab(reverse) ||
          !wait([&] { return owner.native_tabs > prior_tabs; }) ||
          !pause_for_dispatch(60) || !inner_xaml()) {
        break;
      }
    }
    const bool exactly_one_handoff =
        steps > 2 && handoff.count == 1 && handoff.moved &&
        handoff.reverse == reverse && GetFocus() == owner.renderer &&
        owner.translated_viewport_keys == 0;
    std::printf(
        "island_crossing reverse=%d steps=%d requests=%u viewport_exact=%d\n",
        reverse, steps, handoff.count, exactly_one_handoff);
    if (!exactly_one_handoff) {
      passed = false;
      break;
    }
    ++typed;
    const wchar_t* expected_text = typed == 1 ? L"nmk" : L"nmkk";
    if (!SendOwnedKey(owner, 'K') || !wait([&] {
          wchar_t text[16]{};
          GetWindowTextW(owner.renderer, text, 16);
          return CompareStringOrdinal(text, -1, expected_text, -1, TRUE) ==
                 CSTR_EQUAL;
        })) {
      passed = false;
      break;
    }
  }
  const bool unbound =
      api.bind(&owner, owner.window, owner.renderer, nullptr) && !enter(false);
  std::printf("directional_focus=%d typed_on_same_viewport=%d unbound=%d\n",
              passed, typed, unbound);
  return passed && typed == 2 && unbound;
}

enum class SidebarQuery {
  kPresent,
  kMissing,
  kFocus,
  kFocused,
  kDisabled,
  kBounds,
  kFocusMenuItem,
  kIdentity,
  kPolite,
  kHasStatus,
};

bool QuerySidebar(const Fixture& test,
                  Owner& owner,
                  const wchar_t* name,
                  SidebarQuery query,
                  RECT* bounds = nullptr,
                  std::vector<int>* identity = nullptr) {
  // A separate apartment avoids an in-process UI Automation call blocking the
  // Island dispatcher that serves it. The future can time out without joining
  // a worker still waiting on that dispatcher.
  struct Match {
    bool found = false;
    RECT bounds{};
    std::vector<int> identity;
  };
  std::packaged_task<Match()> task([name = std::wstring(name),
                                    hwnd = owner.window, query] {
    Match match;
    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)))
      return match;
    match.found = [&] {
      using Microsoft::WRL::ComPtr;
      ComPtr<IUIAutomation> uia;
      ComPtr<IUIAutomationElement> root, element;
      ComPtr<IUIAutomationCondition> name_condition, condition;
      if (FAILED(CoCreateInstance(__uuidof(CUIAutomation), nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&uia))) ||
          FAILED(uia->ElementFromHandle(hwnd, &root))) {
        return false;
      }
      VARIANT value{};
      value.vt = VT_BSTR;
      value.bstrVal = SysAllocString(name.c_str());
      const auto status = uia->CreatePropertyCondition(UIA_NamePropertyId,
                                                       value, &name_condition);
      SysFreeString(value.bstrVal);
      if (FAILED(status))
        return false;
      condition = name_condition;
      if (query == SidebarQuery::kFocusMenuItem) {
        ComPtr<IUIAutomationCondition> menu_item;
        value.vt = VT_I4;
        value.lVal = UIA_MenuItemControlTypeId;
        if (FAILED(uia->CreatePropertyCondition(UIA_ControlTypePropertyId,
                                                value, &menu_item)) ||
            FAILED(uia->CreateAndCondition(name_condition.Get(),
                                           menu_item.Get(), &condition))) {
          return false;
        }
      }
      if (FAILED(root->FindFirst(TreeScope_Descendants, condition.Get(),
                                 &element))) {
        return false;
      }
      if (!element)
        return query == SidebarQuery::kMissing;
      switch (query) {
        case SidebarQuery::kPresent:
          return true;
        case SidebarQuery::kMissing:
          return false;
        case SidebarQuery::kFocus:
        case SidebarQuery::kFocusMenuItem:
          return SUCCEEDED(element->SetFocus());
        case SidebarQuery::kFocused: {
          BOOL focused = false;
          return SUCCEEDED(element->get_CurrentHasKeyboardFocus(&focused)) &&
                 focused;
        }
        case SidebarQuery::kDisabled: {
          BOOL enabled = true;
          return SUCCEEDED(element->get_CurrentIsEnabled(&enabled)) && !enabled;
        }
        case SidebarQuery::kBounds:
          return SUCCEEDED(
                     element->get_CurrentBoundingRectangle(&match.bounds)) &&
                 !IsRectEmpty(&match.bounds);
        case SidebarQuery::kHasStatus: {
          BSTR status{};
          const bool available =
              SUCCEEDED(element->get_CurrentItemStatus(&status)) && status &&
              *status;
          SysFreeString(status);
          return available;
        }
        case SidebarQuery::kPolite: {
          VARIANT live{};
          const bool polite = SUCCEEDED(element->GetCurrentPropertyValue(
                                  UIA_LiveSettingPropertyId, &live)) &&
                              live.vt == VT_I4 && live.lVal == 1;
          VariantClear(&live);
          return polite;
        }
        case SidebarQuery::kIdentity: {
          SAFEARRAY* ids = nullptr;
          if (FAILED(element->GetRuntimeId(&ids)) || !ids)
            return false;
          LONG start = 0, end = -1;
          const bool limits = SafeArrayGetDim(ids) == 1 &&
                              SUCCEEDED(SafeArrayGetLBound(ids, 1, &start)) &&
                              SUCCEEDED(SafeArrayGetUBound(ids, 1, &end));
          for (LONG index = start; limits && index <= end; ++index) {
            int value = 0;
            if (FAILED(SafeArrayGetElement(ids, &index, &value))) {
              match.identity.clear();
              break;
            }
            match.identity.push_back(value);
          }
          SafeArrayDestroy(ids);
          return !match.identity.empty();
        }
      }
      return false;
    }();
    CoUninitialize();
    return match;
  });
  auto result = task.get_future();
  std::thread(std::move(task)).detach();
  const bool ready = PumpUntil(
      [&] {
        return result.wait_for(std::chrono::seconds(0)) ==
               std::future_status::ready;
      },
      3500, &test, &owner);
  if (!ready)
    return false;
  const auto match = result.get();
  if (bounds)
    *bounds = match.bounds;
  if (identity)
    *identity = match.identity;
  return match.found;
}

bool VerifyToast(const Fixture& test, Owner& owner) {
  const auto show = [&](const wchar_t* message) {
    return test.toast(owner.window, &owner, message,
                      aven::PinnedToastSymbol::kBackgroundTab);
  };
  const auto query = [&](const wchar_t* message, SidebarQuery kind) {
    return QuerySidebar(test, owner, message, kind);
  };
  const auto delay = [&](ULONGLONG milliseconds) {
    const auto until = GetTickCount64() + milliseconds;
    return PumpUntil([&] { return GetTickCount64() >= until; },
                     static_cast<unsigned>(milliseconds + 1500), &test, &owner);
  };
  const HWND focus = GetFocus();
  const int original_length = GetWindowTextLengthW(owner.renderer);
  RECT initial_page{};
  POINT initial_pointer{};
  if (!GetWindowRect(owner.renderer, &initial_page))
    return false;
  initial_pointer = {initial_page.left + 12, initial_page.top + 12};
  const HWND initial_hit = WindowFromPoint(initial_pointer);
  if (!initial_hit || GetAncestor(initial_hit, GA_ROOTOWNER) != owner.window ||
      GetWindowThreadProcessId(initial_hit, nullptr) != GetCurrentThreadId() ||
      !SetCursorPos(initial_pointer.x, initial_pointer.y))
    return false;
  if (GetForegroundWindow() != owner.window || focus != owner.renderer ||
      test.toast(owner.window, &test, L"Wrong context",
                 aven::PinnedToastSymbol::kCheckmark) ||
      test.toast(owner.window, &owner, L"Invalid symbol",
                 static_cast<aven::PinnedToastSymbol>(99)) ||
      show(L"") || !show(L"Typing notification") ||
      !query(L"Typing notification", SidebarQuery::kPolite) ||
      GetFocus() != focus || !SendOwnedKey(owner, 'V') ||
      !PumpUntil(
          [&] {
            return GetWindowTextLengthW(owner.renderer) == original_length + 1;
          },
          1500, &test, &owner) ||
      !SendOwnedKey(owner, VK_BACK) ||
      !PumpUntil(
          [&] {
            return GetWindowTextLengthW(owner.renderer) == original_length;
          },
          1500, &test, &owner) ||
      !show(L"First notification") || !delay(2250) ||
      !query(L"First notification", SidebarQuery::kPresent) ||
      !show(L"Replacement notification") ||
      !query(L"First notification", SidebarQuery::kMissing) || !delay(1200) ||
      !query(L"Replacement notification", SidebarQuery::kPresent) ||
      GetFocus() != focus) {
    return false;
  }
  RECT close{};
  if (!show(L"Hover notification") ||
      !QuerySidebar(test, owner, L"Dismiss notification", SidebarQuery::kBounds,
                    &close))
    return false;
  const auto move = [&](POINT point) {
    const HWND hit = WindowFromPoint(point);
    return hit && GetForegroundWindow() == owner.window &&
           GetAncestor(hit, GA_ROOTOWNER) == owner.window &&
           GetWindowThreadProcessId(hit, nullptr) == GetCurrentThreadId() &&
           SetCursorPos(point.x, point.y);
  };
  if (!move({(close.left + close.right) / 2, (close.top + close.bottom) / 2}) ||
      !delay(3500) || !query(L"Hover notification", SidebarQuery::kPresent) ||
      GetFocus() != focus)
    return false;
  RECT page{};
  if (!GetWindowRect(owner.renderer, &page) ||
      !move({page.left + 12, page.top + 12}) || !delay(1800) ||
      !query(L"Hover notification", SidebarQuery::kPresent) ||
      !PumpUntil(
          [&] {
            return query(L"Dismiss notification", SidebarQuery::kMissing);
          },
          2500, &test, &owner) ||
      GetFocus() != focus)
    return false;

  // The stock EDIT has no Chromium TakeFocus delegate. Explicitly establish a
  // known chrome starting point, then discover Dismiss using physical Tab only.
  // This arm never requests UIA focus on Dismiss.
  if (!show(L"Tab discovery") ||
      !QuerySidebar(test, owner, L"Dismiss notification", SidebarQuery::kBounds,
                    &close) ||
      !move({(close.left + close.right) / 2, (close.top + close.bottom) / 2}) ||
      GetFocus() != focus || !query(L"Aven Menu", SidebarQuery::kFocus) ||
      !PumpUntil([&] { return query(L"Aven Menu", SidebarQuery::kFocused); },
                 1500, &test, &owner)) {
    return false;
  }
  bool tab_found = false;
  for (unsigned step = 0; step < 64; ++step) {
    if (!SendOwnedKey(owner, VK_TAB) || !delay(60))
      return false;
    if (query(L"Dismiss notification", SidebarQuery::kFocused)) {
      tab_found = true;
      break;
    }
    if (!query(L"Tab discovery", SidebarQuery::kPresent))
      return false;
  }
  if (!tab_found || !SendOwnedKey(owner, VK_SPACE) ||
      !PumpUntil(
          [&] {
            return query(L"Dismiss notification", SidebarQuery::kMissing);
          },
          2000, &test, &owner) ||
      !OwnerHasKeyboard(owner) || !IsWindowVisible(GetFocus())) {
    return false;
  }

  // Separately verify AX-directed focus and the normal Space action. This is
  // accessibility action coverage, not a substitute for the Tab arm above.
  RECT frame{};
  if (!GetWindowRect(owner.window, &frame) || !show(L"AX keyboard dismissal") ||
      !SetWindowPos(owner.window, nullptr, 0, 0, frame.right - frame.left - 64,
                    frame.bottom - frame.top - 32,
                    SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE) ||
      !QuerySidebar(test, owner, L"Dismiss notification", SidebarQuery::kBounds,
                    &close) ||
      !query(L"Dismiss notification", SidebarQuery::kFocus) ||
      !SendOwnedKey(owner, VK_SPACE) ||
      !PumpUntil(
          [&] {
            return query(L"Dismiss notification", SidebarQuery::kMissing);
          },
          2000, &test, &owner) ||
      !OwnerHasKeyboard(owner) || !IsWindowVisible(GetFocus()) ||
      !SetWindowPos(owner.window, nullptr, 0, 0, frame.right - frame.left,
                    frame.bottom - frame.top,
                    SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE)) {
    return false;
  }
  std::puts(
      "toast_replacement=1 hover_restart=1 expiry_focus=1 polite_AX=1 "
      "Tab_discovery_from_chrome=1 AX_focus_Space_dismiss=1 "
      "live_owner_focus=1 resize=1");
  return true;
}

bool RestorePinnedSidebarPreferences(const Fixture& test, Owner& owner) {
  const auto save = [](void* context, HWND hwnd,
                       PinnedSidebarPreference preference, bool value) {
    auto& state = *static_cast<Owner*>(context);
    if (hwnd != state.window || GetForegroundWindow() != hwnd)
      return false;
    ++state.sidebar_saves;
    if (std::exchange(state.deny_sidebar_save, false))
      return false;
    if (preference == PinnedSidebarPreference::kVisible)
      state.sidebar_visible = value;
    else
      state.sidebar_right = value;
    return true;
  };
  Owner wrong_owner;
  const HWND original_focus = GetFocus();
  RECT client{};
  owner.toggle_sidebar = test.ui->toggle_sidebar;
  owner.toggle_during_layout = test.ui->toggle_sidebar;
  if (!GetClientRect(owner.window, &client) || owner.viewport.left <= 0 ||
      test.sidebar_preferences(owner.window, &wrong_owner, true, false, save) ||
      test.sidebar_preferences(nullptr, &owner, true, false, save) ||
      !test.sidebar_preferences(owner.window, &owner, false, true, save) ||
      owner.viewport.left != 0 ||
      std::abs(owner.viewport.right - client.right) > 1 ||
      owner.sidebar_saves != 0 || owner.toggle_during_layout ||
      GetFocus() != original_focus ||
      !QuerySidebar(test, owner, L"Show Sidebar", SidebarQuery::kPresent)) {
    std::puts("pinned_sidebar_preferences=restore_failed");
    return false;
  }
  std::puts("pinned_sidebar_preferences_restore=hidden no_focus=1 reentry=1");
  return true;
}

bool VerifyPinnedSidebarPreferences(const Fixture& test, Owner& owner) {
  const auto query = [&](const wchar_t* name, SidebarQuery operation) {
    return QuerySidebar(test, owner, name, operation);
  };
  const auto wait = [&](auto ready) {
    return PumpUntil(ready, 3500, &test, &owner);
  };
  const RECT hidden = owner.viewport;
  const auto renderer = owner.renderer;
  const auto viewport_matches = [&] {
    RECT bounds{};
    if (GetParent(renderer) != owner.window ||
        !GetWindowRect(renderer, &bounds)) {
      return false;
    }
    MapWindowPoints(nullptr, owner.window, reinterpret_cast<POINT*>(&bounds),
                    2);
    return EqualRect(&bounds, &owner.viewport) != FALSE;
  };
  const int dismissals = owner.dismissed;
  owner.preference_island = test.island;
  owner.deny_sidebar_save = true;
  if (!query(L"Show Sidebar", SidebarQuery::kFocus) ||
      !SendOwnedKey(owner, VK_SPACE) ||
      !wait([&] { return owner.sidebar_saves == 1; }) ||
      !query(L"Show Sidebar", SidebarQuery::kFocused) ||
      owner.sidebar_visible || !EqualRect(&owner.viewport, &hidden) ||
      owner.dismissed != dismissals) {
    std::puts("pinned_sidebar_preferences=refusal_failed");
    return false;
  }
  if (!SendOwnedKey(owner, 'S', VK_LCONTROL) || !wait([&] {
        return owner.sidebar_saves == 2 && owner.sidebar_visible &&
               owner.viewport.right < hidden.right && GetFocus() == renderer;
      }) ||
      !query(L"Hide Sidebar", SidebarQuery::kHasStatus) ||
      !owner.sidebar_right || owner.viewport.left != hidden.left ||
      owner.viewport.right >= hidden.right || !owner.preference_layout_ok ||
      !viewport_matches() || !RegionExcludesPage(owner)) {
    std::puts("pinned_sidebar_preferences=right_show_failed");
    return false;
  }
  if (!SendOwnedKey(owner, 'J') || !wait([&] {
        wchar_t value[16]{};
        GetWindowTextW(renderer, value, 16);
        return CompareStringOrdinal(value, -1, L"nmkkj", -1, TRUE) ==
               CSTR_EQUAL;
      })) {
    std::puts("pinned_sidebar_preferences=stock_focus_failed");
    return false;
  }
  if (!query(L"Hide Sidebar", SidebarQuery::kFocus) ||
      !SendOwnedKey(owner, VK_F10, VK_LSHIFT) || !wait([&] {
        return query(L"Move Sidebar Left", SidebarQuery::kFocusMenuItem);
      }) ||
      !SendOwnedKey(owner, VK_RETURN) ||
      !wait([&] { return owner.sidebar_saves == 3 && !owner.sidebar_right; }) ||
      owner.viewport.left <= 0 ||
      std::abs(owner.viewport.right - hidden.right) > 1 ||
      owner.dismissed != dismissals + 1 ||
      !query(L"Hide Sidebar", SidebarQuery::kFocused) ||
      !owner.preference_layout_ok || !viewport_matches() ||
      !RegionExcludesPage(owner)) {
    std::puts("pinned_sidebar_preferences=dock_failed");
    return false;
  }
  const RECT left = owner.viewport;
  if (!SendOwnedKey(owner, VK_SPACE) || !wait([&] {
        return owner.sidebar_saves == 4 && !owner.sidebar_visible &&
               EqualRect(&owner.viewport, &hidden) && !owner.clip_left &&
               !owner.clip_right && GetFocus() == renderer;
      }) ||
      !EqualRect(&owner.viewport, &hidden) ||
      !query(L"Show Sidebar", SidebarQuery::kPresent)) {
    std::puts("pinned_sidebar_preferences=title_toggle_failed");
    return false;
  }
  if (!test.sidebar_preferences(owner.window, &owner, true, true, nullptr) ||
      !EqualRect(&owner.viewport, &hidden)) {
    std::puts("pinned_sidebar_preferences=unbind_failed");
    return false;
  }
  test.ui->toggle_sidebar();
  if (!wait([&] { return EqualRect(&owner.viewport, &left); }) ||
      owner.sidebar_saves != 4 || GetFocus() != renderer ||
      !owner.preference_layout_ok || owner.renderer != renderer) {
    std::puts("pinned_sidebar_preferences=local_fallback_failed");
    return false;
  }
  owner.preference_island = nullptr;
  std::puts(
      "pinned_sidebar_preferences=pass right_hidden=1 refused=1 ctrl_s=1 "
      "same_viewport=1 dock_menu=1 title_toggle=1 local_fallback=1");
  return true;
}

bool VerifyPinnedSidebarPointer(const Fixture& test, Owner& owner) {
  const HWND page = owner.renderer;
  const HWND site =
      FindWindowExW(owner.window, nullptr,
                    L"Microsoft.UI.Content.DesktopChildSiteBridge", nullptr);
  if (!site || GetForegroundWindow() != owner.window)
    return false;
  const auto observe = [](HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam,
                          UINT_PTR, DWORD_PTR ref) -> LRESULT {
    auto& owner = *reinterpret_cast<Owner*>(ref);
    if (message == WM_LBUTTONDOWN)
      ++owner.stock_presses;
    if (message == WM_LBUTTONUP)
      ++owner.stock_releases;
    return DefSubclassProc(hwnd, message, wparam, lparam);
  };
  if (!SetWindowSubclass(page, observe, 1,
                         reinterpret_cast<DWORD_PTR>(&owner))) {
    return false;
  }
  const auto run = [&] {
    const auto wait = [&](auto ready) {
      return PumpUntil(ready, 3000, &test, &owner);
    };
    const auto belongs = [&](POINT point) {
      const HWND hit = WindowFromPoint(point);
      return GetForegroundWindow() == owner.window &&
             IsWindowEnabled(owner.window) && hit &&
             GetAncestor(hit, GA_ROOT) == owner.window &&
             GetWindowThreadProcessId(hit, nullptr) == GetCurrentThreadId();
    };
    const auto move = [&](POINT point) {
      return belongs(point) && SetCursorPos(point.x, point.y);
    };
    const auto button = [&](DWORD flags) {
      POINT point{};
      if (!GetCursorPos(&point) || !belongs(point))
        return false;
      INPUT event{};
      event.type = INPUT_MOUSE;
      event.mi.dwFlags = flags;
      return SendInput(1, &event, sizeof(INPUT)) == 1;
    };
    const auto release = [&] { return button(MOUSEEVENTF_LEFTUP); };
    const auto site_contains = [&](POINT point) {
      RECT bounds{};
      if (!GetWindowRect(site, &bounds))
        return false;
      const HRGN region = CreateRectRgn(0, 0, 0, 0);
      if (!region)
        return false;
      const bool result =
          GetWindowRgn(site, region) != ERROR &&
          PtInRegion(region, point.x - bounds.left, point.y - bounds.top);
      DeleteObject(region);
      return result;
    };
    const auto settle = [&] {
      const auto end = GetTickCount64() + 350;
      return wait([&] { return GetTickCount64() >= end; });
    };
    const unsigned saves = owner.sidebar_saves;
    wchar_t draft[96]{};
    GetWindowTextW(page, draft, std::size(draft));
    RECT original{};
    owner.preference_island = test.island;
    const RECT docked = owner.viewport;
    test.ui->toggle_sidebar();
    if (!wait([&] { return !owner.viewport.left && !owner.clip_left; }) ||
        !GetWindowRect(page, &original))
      return false;
    // The preceding preference test leaves the mock dock on the left.
    const int x = original.left;
    const int y = original.top + (original.bottom - original.top) / 3;
    const POINT hot{x + 3, y};
    const POINT covered{x + 130, y};
    const POINT away{x + (original.right - x) * 3 / 4, y};
    const auto same_page = [&] {
      RECT bounds{};
      wchar_t current[96]{};
      GetWindowTextW(page, current, std::size(current));
      return owner.renderer == page && GetParent(page) == owner.window &&
             GetWindowRect(page, &bounds) && EqualRect(&bounds, &original) &&
             !wcscmp(current, draft);
    };
    const auto exposed = [&] {
      return owner.clip_left == 0 && owner.clip_right == 0 &&
             !site_contains(covered) && WindowFromPoint(covered) == page;
    };
    const auto revealed = [&] {
      const HWND hit = WindowFromPoint(covered);
      return owner.clip_left > 0 && owner.clip_right == 0 &&
             site_contains(covered) && (hit == site || IsChild(site, hit));
    };
    if (!move(covered) || !wait(exposed) || GetAsyncKeyState(VK_LBUTTON) < 0 ||
        !button(MOUSEEVENTF_LEFTDOWN)) {
      std::puts("pinned_sidebar_pointer=initial_hit_failed");
      return false;
    }
    const bool held = wait([&] { return owner.stock_presses == 1; }) &&
                      move(hot) && settle() && exposed() && same_page();
    if (!release() || !held ||
        !wait([&] { return owner.stock_releases == 1; }) || !wait(revealed) ||
        !same_page()) {
      std::puts("pinned_sidebar_pointer=press_guard_or_reveal_failed");
      return false;
    }
    Owner wrong_owner;
    if (test.cancel_sidebar_reveal(owner.window, &wrong_owner) ||
        !move(covered) || !button(MOUSEEVENTF_LEFTDOWN)) {
      return false;
    }
    const bool kept_reveal =
        move(away) && settle() && revealed() && move(covered);
    if (!release() || !kept_reveal || !settle() || !revealed() ||
        owner.stock_presses != 1 || owner.stock_releases != 1 || !same_page() ||
        !move(away) || !wait(exposed) || !move(covered) ||
        !button(MOUSEEVENTF_LEFTDOWN) || !release() ||
        !wait([&] { return owner.stock_releases == 2; }) ||
        owner.stock_presses != 2 || !same_page()) {
      std::puts("pinned_sidebar_pointer=same_point_route_failed");
      return false;
    }
    std::puts("pinned_sidebar_pointer=stock_clicks_1_1_2 same_rect=1");
    if (!move(hot) || !wait(revealed) ||
        !test.cancel_sidebar_reveal(owner.window, &owner) || !wait(exposed) ||
        !settle() || !exposed() || !same_page() || !move(away) || !settle() ||
        !move(hot) || !wait(revealed)) {
      std::puts("pinned_sidebar_pointer=cancel_rearm_failed");
      return false;
    }
    const int dismissals = owner.dismissed;
    if (!move(away) || !revealed())
      return false;
    test.ui->command_bar(false, L"hover before command");
    if (!wait([&] {
          wchar_t name[64]{};
          const HWND focus = GetFocus();
          return owner.clip_left == 0 && owner.clip_right == 0 &&
                 GetForegroundWindow() == owner.window &&
                 IsChild(site, focus) && GetClassNameW(focus, name, 64) &&
                 !wcscmp(name, L"InputSiteWindowClass");
        })) {
      std::printf("pinned_sidebar_pointer=overlay_entry_failed clip=%g,%g\n",
                  owner.clip_left, owner.clip_right);
      return false;
    }
    if (!SendOwnedKey(owner, VK_ESCAPE) || !wait([&] {
          return owner.dismissed == dismissals + 1 && GetFocus() == page &&
                 exposed();
        }) ||
        !same_page()) {
      std::printf(
          "pinned_sidebar_pointer=overlay_restore_failed dismiss=%d "
          "expected=%d focused_page=%d exposed=%d same_page=%d\n",
          owner.dismissed, dismissals + 1, GetFocus() == page, exposed(),
          same_page());
      return false;
    }
    test.ui->toggle_sidebar();
    RECT divider{};
    const auto resize = [&](SidebarQuery query) {
      return QuerySidebar(test, owner, L"Sidebar resize divider", query);
    };
    if (!wait([&] { return EqualRect(&owner.viewport, &docked); }) ||
        !wait([&] { return resize(SidebarQuery::kHasStatus); }) ||
        !resize(SidebarQuery::kFocus) ||
        !SendOwnedKey(owner, 'S', VK_LCONTROL) ||
        !wait([&] { return !owner.viewport.left && !owner.clip_left; }) ||
        !QuerySidebar(test, owner, L"Show Sidebar", SidebarQuery::kFocused) ||
        !SendOwnedKey(owner, VK_SPACE) ||
        !wait([&] { return EqualRect(&owner.viewport, &docked); }) ||
        !wait([&] { return resize(SidebarQuery::kFocus); }) ||
        !SendOwnedKey(owner, VK_RIGHT) ||
        !wait([&] { return owner.viewport.left > docked.left; }) ||
        !SendOwnedKey(owner, VK_LEFT) ||
        !wait([&] { return EqualRect(&owner.viewport, &docked); }) ||
        !QuerySidebar(test, owner, L"Sidebar resize divider",
                      SidebarQuery::kBounds, &divider)) {
      std::puts("pinned_sidebar_pointer=divider_unavailable");
      return false;
    }
    const LONG divider_x = (divider.left + divider.right) / 2;
    const LONG before = owner.viewport.left;
    if (!move({divider_x, y}) || !settle() || !button(MOUSEEVENTF_LEFTDOWN)) {
      return false;
    }
    const bool dragged =
        settle() && move({divider_x + 32, y}) &&
        wait([&] { return owner.viewport.left > before + 16; }) &&
        move({divider_x + 90, y}) &&
        wait([&] { return owner.viewport.left > before + 60; });
    if (!release() || !dragged || !settle() || !owner.preference_layout_ok ||
        owner.renderer != page || owner.sidebar_saves != saves ||
        owner.stock_presses != 2 || !RegionExcludesPage(owner)) {
      std::puts("pinned_sidebar_pointer=divider_drag_failed");
      return false;
    }
    std::puts(
        "pinned_sidebar_pointer=pass hold=1 cancel=1 command_restore=1 "
        "divider=1 preference_writes=0");
    return true;
  };
  const bool passed = run();
  RemoveWindowSubclass(page, observe, 1);
  owner.preference_island = nullptr;
  return passed;
}

bool VerifyPinnedSidebarReturns(const Fixture& test, Owner& owner) {
  const auto dispatch = [](void* context, const char* id, uint64_t ticket) {
    auto& state = *static_cast<Owner*>(context);
    ++state.pin_returns;
    state.returned_pin = id;
    state.return_ticket = ticket;
  };
  const auto offer = [&](const char* id, uint64_t ticket) {
    const aven::PinnedReturnDisplay entry{id, ticket};
    test.pin_return(owner.window, id ? &entry : nullptr, id ? 1 : 0, &owner,
                    dispatch);
  };
  const auto query = [&](const wchar_t* name, SidebarQuery operation) {
    return QuerySidebar(test, owner, name, operation);
  };
  constexpr auto arrow = L"Back to pinned URL";
  constexpr auto menu_item = L"Return to Pinned URL";
  const auto menu = [&](const wchar_t* name) {
    return query(name, SidebarQuery::kFocus) &&
           SendOwnedKey(owner, VK_F10, VK_LSHIFT) &&
           PumpUntil(
               [&] { return query(menu_item, SidebarQuery::kFocusMenuItem); },
               2000, &test, &owner);
  };
  const auto received = [&](unsigned count, const char* id, uint64_t ticket) {
    return PumpUntil([&] { return owner.pin_returns >= count; }, 3500, &test,
                     &owner) &&
           owner.pin_returns == count && owner.returned_pin == id &&
           owner.return_ticket == ticket;
  };
  Owner foreign;
  constexpr aven::PinnedReturnDisplay foreign_offer{"pin", 500};
  test.pin_return(owner.window, &foreign_offer, 1, &foreign, dispatch);
  if (!query(arrow, SidebarQuery::kMissing)) {
    std::puts("pinned_return=foreign_offer_visible");
    return false;
  }
  offer("pin", 501);
  if (!query(arrow, SidebarQuery::kFocus) || !SendOwnedKey(owner, VK_SPACE) ||
      !received(1, "pin", 501)) {
    std::puts("pinned_return=leading_dispatch_failed");
    return false;
  }
  const auto pause = [&](ULONGLONG milliseconds) {
    const auto deadline = GetTickCount64() + milliseconds;
    return PumpUntil([&] { return GetTickCount64() >= deadline; },
                     milliseconds + 750, &test, &owner);
  };
  std::vector<int> original_arrow, fresh_arrow, original_row, fresh_row;
  const auto identity = [&](const wchar_t* name, std::vector<int>& output) {
    return QuerySidebar(test, owner, name, SidebarQuery::kIdentity, nullptr,
                        &output);
  };
  INPUT held{};
  held.type = INPUT_KEYBOARD;
  held.ki.wVk = VK_SPACE;
  if (!identity(L"Root Pin", original_row) ||
      !identity(arrow, original_arrow) || !query(arrow, SidebarQuery::kFocus) ||
      !OwnerHasKeyboard(owner) || (GetAsyncKeyState(VK_SPACE) & 0x8000) ||
      SendInput(1, &held, sizeof(INPUT)) != 1) {
    std::puts("pinned_return=stale_leading_input_failed");
    return false;
  }
  const auto sidebar_ticket = owner.sidebar_ticket;
  const bool down = pause(100) && (GetAsyncKeyState(VK_SPACE) & 0x8000) &&
                    query(arrow, SidebarQuery::kFocused);
  if (down)
    offer("pin", 502);
  held.ki.dwFlags = KEYEVENTF_KEYUP;
  const bool released = SendInput(1, &held, sizeof(INPUT)) == 1;
  if (!down || !released || !pause(150) || owner.pin_returns != 1 ||
      owner.sidebar_ticket != sidebar_ticket ||
      !query(L"Root Pin", SidebarQuery::kFocused) ||
      !identity(L"Root Pin", fresh_row) || fresh_row != original_row ||
      !identity(arrow, fresh_arrow) || fresh_arrow == original_arrow) {
    std::puts("pinned_return=stale_leading_or_focus_failed");
    return false;
  }
  if (!menu(L"Root Pin")) {
    std::puts("pinned_return=stale_menu_open_failed");
    return false;
  }
  offer("pin", 503);
  if (!query(menu_item, SidebarQuery::kFocusMenuItem) ||
      !SendOwnedKey(owner, VK_RETURN) ||
      !PumpUntil([&] { return query(menu_item, SidebarQuery::kMissing); }, 2500,
                 &test, &owner)) {
    std::puts("pinned_return=stale_menu_input_failed");
    return false;
  }
  if (!pause(150) || owner.pin_returns != 1) {
    std::puts("pinned_return=stale_dispatch");
    return false;
  }
  offer("folder-pin", 504);
  if (!menu(L"Folder Document") || !SendOwnedKey(owner, VK_RETURN) ||
      !received(2, "folder-pin", 504)) {
    std::puts("pinned_return=folder_menu_dispatch_failed");
    return false;
  }
  offer(nullptr, 0);
  if (!query(arrow, SidebarQuery::kMissing)) {
    std::puts("pinned_return=withdrawn_offer_visible");
    return false;
  }
  std::puts(
      "pinned_return=pass leading=1 menu=1 stale_leading=1 stale_menu=1 "
      "same_row_focus=1 foreign=1 clear=1");
  return true;
}

bool VerifyPinnedSidebarPlacement(const Fixture& test, Owner& owner) {
  using enum aven::SidebarRowKind;
  using aven::PinnedTabPlacement;
  const auto query_folders = +[](void* scope, HWND window, const char*,
                                 uint64_t, void* context,
                                 aven::VisitPinnedPlacementFolder visitor) {
    auto& state = *static_cast<Owner*>(scope);
    if (!visitor || window != state.window || !state.placement_query_available)
      return false;
    state.placement_intents.clear();
    visitor(context, "folder", L"Destination Folder");
    return true;
  };
  const auto prepare =
      +[](void* scope, HWND window, const char* id, uint64_t row_ticket,
          PinnedTabPlacement placement, const char* folder) -> uint64_t {
    auto& state = *static_cast<Owner*>(scope);
    if (window != state.window || !id || !folder || !row_ticket)
      return 0;
    const auto ticket = ++state.placement_ticket;
    state.placement_intents.emplace(
        ticket, std::tuple(std::string(id), placement, std::string(folder)));
    return ticket;
  };
  const auto commit = +[](void* scope, HWND window, uint64_t ticket) {
    auto& state = *static_cast<Owner*>(scope);
    const auto intent = state.placement_intents.find(ticket);
    if (window != state.window || !ticket ||
        intent == state.placement_intents.end())
      return false;
    std::tie(state.placement_tab, state.placement, state.placement_folder) =
        intent->second;
    state.placement_intents.clear();
    ++state.placement_commits;
    const auto publish = state.placement_publish;
    if (publish)
      publish();
    return true;
  };
  const aven::SidebarRowDisplay rows[] = {
      {kEssential, "essential", L"Essential Source", L"", false, false, true},
      {kSpace, "space", L"Placement Space", L"", true, false, false},
      {kPin, "pin", L"Pin Source", L"", false, false, true},
      {kFolder, "folder", L"Destination Folder", L"", false, false, false},
      {kFolderTab, "folder-pin", L"Folder Source", L"", false, false, true},
      {kRegular, "ordinary", L"Background Source", L"", false, false, false}};
  std::vector<aven::PinnedSidebarTarget> targets = {
      {"essential", 501}, {"space", 502},      {"pin", 503},
      {"folder", 504},    {"folder-pin", 505}, {"ordinary", 506}};
  const auto publish = [&] {
    return test.sidebar(owner.window, rows, std::size(rows), targets.data(),
                        targets.size(), &owner,
                        [](void*, aven::PinnedSidebarAction, uint64_t) {});
  };
  const auto query = [&](const wchar_t* name, SidebarQuery operation) {
    return QuerySidebar(test, owner, name, operation);
  };
  const auto menu = [&](const wchar_t* row, const wchar_t* action) {
    return query(row, SidebarQuery::kFocus) &&
           SendOwnedKey(owner, VK_F10, VK_LSHIFT) &&
           PumpUntil(
               [&] { return query(action, SidebarQuery::kFocusMenuItem); },
               2500, &test, &owner);
  };
  const auto choose = [&](const wchar_t* row, const wchar_t* action) {
    const auto before = owner.placement_commits;
    return menu(row, action) && SendOwnedKey(owner, VK_SPACE) &&
           PumpUntil([&] { return owner.placement_commits == before + 1; },
                     2500, &test, &owner);
  };
  Owner wrong;
  if (!publish() ||
      test.placement(owner.window, &wrong, query_folders, prepare, commit) ||
      test.placement(owner.window, &owner, query_folders, prepare, nullptr) ||
      test.placement(owner.window, &owner, query_folders, nullptr, commit) ||
      test.placement(owner.window, &owner, nullptr, prepare, commit) ||
      !test.placement(owner.window, &owner, query_folders, prepare, commit) ||
      !choose(L"Background Source", L"Pin") ||
      owner.placement_tab != "ordinary" ||
      owner.placement != PinnedTabPlacement::kPins ||
      !choose(L"Pin Source", L"Add to Essentials") ||
      owner.placement_tab != "pin" ||
      owner.placement != PinnedTabPlacement::kEssentials ||
      !choose(L"Essential Essential Source", L"Move to Pins") ||
      owner.placement_tab != "essential" ||
      owner.placement != PinnedTabPlacement::kPins ||
      !choose(L"Folder Source", L"Move to Pins") ||
      owner.placement_tab != "folder-pin" ||
      owner.placement != PinnedTabPlacement::kPins) {
    std::puts("pinned_placement=bind_or_nonselected_menu_failed");
    return false;
  }
  const auto before_folder = owner.placement_commits;
  if (!menu(L"Pin Source", L"Move to Folder") ||
      !SendOwnedKey(owner, VK_RIGHT) ||
      !PumpUntil(
          [&] {
            return query(L"Destination Folder", SidebarQuery::kFocusMenuItem);
          },
          2500, &test, &owner) ||
      !SendOwnedKey(owner, VK_SPACE) ||
      !PumpUntil([&] { return owner.placement_commits == before_folder + 1; },
                 2500, &test, &owner)) {
    std::puts("pinned_placement=folder_submenu_failed");
    return false;
  }
  if (owner.placement_tab != "pin" ||
      owner.placement != PinnedTabPlacement::kFolder ||
      owner.placement_folder != "folder")
    return false;
  // A collapsed pinned section still has destination folders in the query.
  const aven::SidebarRowDisplay collapsed[] = {
      {kEssential, "essential", L"Essential Source", L"", false, false, true},
      {kSpace, "space", L"Placement Space", L"", true, true, false},
      {kRegular, "ordinary", L"Background Source", L"", false, false, false}};
  owner.placement_publish = [&] {
    test.sidebar(owner.window, collapsed, 2, targets.data(), targets.size(),
                 &owner, [](void*, aven::PinnedSidebarAction, uint64_t) {});
  };
  if (!test.sidebar(owner.window, collapsed, std::size(collapsed),
                    targets.data(), targets.size(), &owner,
                    [](void*, aven::PinnedSidebarAction, uint64_t) {}) ||
      !menu(L"Background Source", L"Move to Folder") ||
      !SendOwnedKey(owner, VK_RIGHT) ||
      !PumpUntil(
          [&] {
            return query(L"Destination Folder", SidebarQuery::kFocusMenuItem);
          },
          2500, &test, &owner) ||
      !SendOwnedKey(owner, VK_SPACE))
    return false;
  const auto collapsed_count = before_folder + 2;
  if (!PumpUntil(
          [&] {
            return owner.placement_commits == collapsed_count &&
                   query(L"Placement Space", SidebarQuery::kFocused);
          },
          2500, &test, &owner))
    return false;
  owner.placement_publish = {};
  if (!test.sidebar(owner.window, collapsed, std::size(collapsed),
                    targets.data(), targets.size(), &owner,
                    [](void*, aven::PinnedSidebarAction, uint64_t) {}))
    return false;
  if (!PumpUntil([&] { return owner.placement_commits == collapsed_count; },
                 2500, &test, &owner) ||
      !menu(L"Essential Essential Source", L"Move to Folder") ||
      !SendOwnedKey(owner, VK_RIGHT) ||
      !PumpUntil(
          [&] {
            return query(L"Destination Folder", SidebarQuery::kFocusMenuItem);
          },
          2500, &test, &owner) ||
      !SendOwnedKey(owner, VK_SPACE) ||
      !PumpUntil([&] { return owner.placement_commits == collapsed_count + 1; },
                 2500, &test, &owner))
    return false;
  owner.placement_query_available = false;
  if (!query(L"Background Source", SidebarQuery::kFocus) ||
      !SendOwnedKey(owner, VK_F10, VK_LSHIFT))
    return false;
  const auto hidden_until = GetTickCount64() + 200;
  if (!PumpUntil([&] { return GetTickCount64() >= hidden_until; }, 1000, &test,
                 &owner) ||
      query(L"Pin", SidebarQuery::kFocusMenuItem) ||
      query(L"Add to Essentials", SidebarQuery::kFocusMenuItem) ||
      query(L"Move to Folder", SidebarQuery::kFocusMenuItem) ||
      !SendOwnedKey(owner, VK_ESCAPE))
    return false;
  owner.placement_query_available = true;
  if (!publish())
    return false;
  const auto before_stale = owner.placement_commits;
  if (!menu(L"Background Source", L"Pin"))
    return false;
  targets.back().ticket = 606;
  if (!publish() || !SendOwnedKey(owner, VK_SPACE))
    return false;
  const auto deadline = GetTickCount64() + 200;
  if (!PumpUntil([&] { return GetTickCount64() >= deadline; }, 1000, &test,
                 &owner) ||
      owner.placement_commits != before_stale ||
      !test.placement(owner.window, &owner, nullptr, nullptr, nullptr)) {
    std::puts("pinned_placement=stale_or_unbind_failed");
    return false;
  }
  std::puts(
      "pinned_placement=pass controlled_callbacks=1 nonselected=1 "
      "three_actions=1 submenu=1 collapsed_folders=1 query_failure=1 "
      "partial_capability=1 wrong_context=1 stale_row=1");
  return true;
}

bool VerifyPinnedSidebar(const Fixture& test, Owner& owner) {
  using enum aven::SidebarRowKind;
  using enum PinnedSidebarAction;
  using aven::SidebarRowDisplay;
  const auto dispatch = [](void* context, PinnedSidebarAction action,
                           uint64_t ticket) {
    auto& state = *static_cast<Owner*>(context);
    state.sidebar_action = action;
    state.sidebar_ticket = ticket;
  };
  constexpr aven::SplitPaneDisplay panes[] = {
      {"pane-a", L"Left Document", false}, {"pane-b", L"Right Document", true}};
  const SidebarRowDisplay initial[] = {
      {kEssential, "essential", L"Essential Document", L"", false, false, true},
      {kSpace, "space", L"Saved Space", L"", true, false, false},
      {kPin, "pin", L"Root Pin", L"", false, false, true},
      {kFolder, "folder", L"Reading Folder", L"", false, false, false},
      {kFolderTab, "folder-pin", L"Folder Document", L"", false, false, true},
      {kDivider, "", L"", L"", false, false, false},
      {kNewTab, "", L"", L"", false, false, false},
      {kRegular, "regular", L"Ordinary Document", L"", false, false, false},
      {kRegular, "elsewhere", L"Borrowed · In another window", L"", false,
       false, false},
      {kSplit, "split", L"", L"", true, false, false, "", "split", panes, 2}};
  std::vector<PinnedSidebarTarget> targets = {
      {"space", 101},  {"essential", 102},  {"pin", 103},
      {"folder", 104}, {"folder-pin", 105}, {"regular", 106},
      {"pane-a", 107}, {"pane-b", 108}};
  const auto publish = [&](const auto& rows) {
    return test.sidebar(owner.window, rows.data(), rows.size(), targets.data(),
                        targets.size(), &owner, dispatch);
  };
  const auto query = [&](const wchar_t* name, SidebarQuery operation) {
    return QuerySidebar(test, owner, name, operation);
  };
  const auto press = [&](const wchar_t* name, PinnedSidebarAction action,
                         uint64_t ticket) {
    owner.sidebar_ticket = 0;
    const bool handled =
        query(name, SidebarQuery::kFocus) && SendOwnedKey(owner, VK_SPACE) &&
        PumpUntil([&] { return owner.sidebar_ticket != 0; }, 4000, &test,
                  &owner) &&
        owner.sidebar_action == action && owner.sidebar_ticket == ticket;
    if (!handled)
      std::printf("pinned_sidebar_expected_ticket=%llu got=%llu\n",
                  static_cast<unsigned long long>(ticket),
                  static_cast<unsigned long long>(owner.sidebar_ticket));
    return handled;
  };

  constexpr aven::TabDisplay flat[] = {{L"Legacy Flat Tab", true}};
  test.ui->update(flat, 1, L"fixture.invalid", false, false, false, true);
  Owner wrong_owner;
  if (test.sidebar(owner.window, initial, std::size(initial), targets.data(),
                   targets.size(), &wrong_owner, dispatch) ||
      !publish(std::to_array(initial)) ||
      !query(L"Borrowed · In another window", SidebarQuery::kDisabled) ||
      !query(L"Close Root Pin", SidebarQuery::kMissing) ||
      !query(L"Create New", SidebarQuery::kMissing) ||
      !query(L"Legacy Flat Tab, selected", SidebarQuery::kMissing)) {
    std::puts("pinned_sidebar=projection_failed");
    return false;
  }
  RECT above{};
  for (const wchar_t* title :
       {L"Essential Essential Document", L"Saved Space", L"Root Pin",
        L"Reading Folder", L"Folder Document", L"New Tab", L"Ordinary Document",
        L"Split pane Left Document, pane 1 of 2"}) {
    RECT bounds{};
    if (!QuerySidebar(test, owner, title, SidebarQuery::kBounds, &bounds) ||
        (above.bottom && above.bottom > bounds.top)) {
      std::puts("pinned_sidebar=order_failed");
      return false;
    }
    above = bounds;
  }
  RECT second_pane{};
  if (!QuerySidebar(test, owner, L"Split pane Right Document, pane 2 of 2",
                    SidebarQuery::kBounds, &second_pane) ||
      second_pane.top != above.top || second_pane.left <= above.left) {
    std::puts("pinned_sidebar=pane_order_failed");
    return false;
  }
  if (!press(L"Essential Essential Document", kSelect, 102) ||
      !press(L"Root Pin", kSelect, 103) ||
      !press(L"Folder Document", kSelect, 105) ||
      !press(L"Ordinary Document", kSelect, 106) ||
      !press(L"Split pane Left Document, pane 1 of 2", kSelect, 107) ||
      !press(L"Close Ordinary Document", kClose, 106) ||
      !press(L"Close Split pane Right Document, pane 2 of 2", kClose, 108) ||
      !press(L"Reading Folder", kToggleFolder, 104)) {
    std::puts("pinned_sidebar=action_failed");
    return false;
  }
  const auto reset_pin = aven::PinnedSidebarPinCloseID("pin", false);
  const auto remove_pin = aven::PinnedSidebarPinCloseID("pin", true);
  const auto reset_folder = aven::PinnedSidebarPinCloseID("folder-pin", false);
  const auto reset_essential =
      aven::PinnedSidebarPinCloseID("essential", false);
  targets.push_back({reset_pin.c_str(), 301});
  targets.push_back({reset_folder.c_str(), 302});
  targets.push_back({reset_essential.c_str(), 303});
  if (!publish(std::to_array(initial)) ||
      !press(L"Reset Pin Root Pin", kClose, 301) ||
      !press(L"Reset Pin Folder Document", kClose, 302) ||
      !query(L"Reset Pin Essential Document", SidebarQuery::kMissing) ||
      !query(L"Close Pinned Tab Essential Document", SidebarQuery::kMissing)) {
    std::puts("pinned_sidebar=pin_reset_capability_failed");
    return false;
  }
  targets[8] = {remove_pin.c_str(), 304};
  if (!publish(std::to_array(initial)) ||
      !query(L"Reset Pin Root Pin", SidebarQuery::kMissing) ||
      !press(L"Close Pinned Tab Root Pin", kClose, 304)) {
    std::puts("pinned_sidebar=pin_remove_capability_failed");
    return false;
  }
  targets.resize(8);
  if (!publish(std::to_array(initial)) ||
      !query(L"Close Pinned Tab Root Pin", SidebarQuery::kMissing) ||
      !press(L"Reading Folder", kToggleFolder, 104)) {
    std::puts("pinned_sidebar=pin_close_capability_retirement_failed");
    return false;
  }
  auto changed = std::vector(std::begin(initial), std::end(initial));
  changed[3].collapsed = true;
  changed.erase(changed.begin() + 4);
  targets[3].ticket = 204;
  std::vector<int> original_folder, current_folder;
  if (!query(L"Reading Folder", SidebarQuery::kFocused) ||
      !QuerySidebar(test, owner, L"Reading Folder", SidebarQuery::kIdentity,
                    nullptr, &original_folder)) {
    std::puts("pinned_sidebar=original_folder_focus_failed");
    return false;
  }
  if (!publish(changed) || !query(L"Folder Document", SidebarQuery::kMissing)) {
    std::puts("pinned_sidebar=folder_rebuild_failed");
    return false;
  }
  const auto retained_folder_focus = [&] {
    return query(L"Reading Folder", SidebarQuery::kFocused) &&
           QuerySidebar(test, owner, L"Reading Folder", SidebarQuery::kIdentity,
                        nullptr, &current_folder) &&
           original_folder == current_folder;
  };
  if (!retained_folder_focus()) {
    std::puts("pinned_sidebar=folder_focus_failed");
    return false;
  }
  owner.sidebar_ticket = 0;
  if (!SendOwnedKey(owner, VK_SPACE) ||
      !PumpUntil([&] { return owner.sidebar_ticket != 0; }, 4000, &test,
                 &owner) ||
      owner.sidebar_action != kToggleFolder || owner.sidebar_ticket != 204) {
    std::puts("pinned_sidebar=rebuilt_disclosure_failed");
    return false;
  }
  targets[3].ticket = 304;
  if (!publish(std::to_array(initial)) ||
      !query(L"Folder Document", SidebarQuery::kPresent) ||
      !retained_folder_focus() || !press(L"Saved Space", kTogglePins, 101)) {
    std::puts("pinned_sidebar=reexpanded_disclosure_failed");
    return false;
  }
  std::puts("pinned_sidebar_folder_identity_focus=pass");
  if (test.pin_return && !VerifyPinnedSidebarReturns(test, owner))
    return false;
  if (!test.sidebar(owner.window, nullptr, 0, nullptr, 0, &owner, nullptr) ||
      !query(L"Legacy Flat Tab, selected", SidebarQuery::kPresent) ||
      !query(L"Saved Space", SidebarQuery::kMissing) ||
      !publish(std::to_array(initial))) {
    std::puts("pinned_sidebar=fallback_failed");
    return false;
  }
  std::puts("pinned_sidebar_fallback=pass");
  const auto menu_ready = [&](const wchar_t* name) {
    return PumpUntil([&] { return query(name, SidebarQuery::kFocusMenuItem); },
                     1600, &test, &owner);
  };
  const auto menu_step = [](bool reached, const char* name) {
    if (!reached)
      std::printf("pinned_sidebar_title_menu_failed_at=%s\n", name);
    return reached;
  };
  owner.sidebar_ticket = 0;
  if (!menu_step(query(L"Aven Menu", SidebarQuery::kFocus), "anchor_focus") ||
      !menu_step(SendOwnedKey(owner, VK_SPACE), "open_key") ||
      !menu_step(menu_ready(L"Tabs"), "tabs_submenu_focus") ||
      !menu_step(SendOwnedKey(owner, VK_RIGHT), "submenu_key") ||
      !menu_step(menu_ready(L"Ordinary Document"), "selected_item_focus") ||
      !menu_step(SendOwnedKey(owner, VK_RETURN), "select_key") ||
      !menu_step(PumpUntil([&] { return owner.sidebar_ticket != 0; }, 4000,
                           &test, &owner) &&
                     owner.sidebar_action == kSelect &&
                     owner.sidebar_ticket == 106,
                 "dispatch_after_close")) {
    return false;
  }
  std::puts("pinned_sidebar_title_menu=pass");
  SetFocus(owner.renderer);
  std::puts(
      "pinned_sidebar=pass order=1 selection=5 close=2 disclosure_focus=1 "
      "fallback=1");
  return GetFocus() == owner.renderer;
}

int RunOwnedBrowserLoop(void* scope) {
  auto& test = *static_cast<Fixture*>(scope);
  APTTYPE apartment = APTTYPE_CURRENT;
  APTTYPEQUALIFIER qualifier = APTTYPEQUALIFIER_NONE;
  if (++test.entries != 1 || GetCurrentThreadId() != test.main_thread ||
      FAILED(CoGetApartmentType(&apartment, &qualifier)) ||
      (apartment != APTTYPE_STA && apartment != APTTYPE_MAINSTA)) {
    return 1;
  }

  Owner cancelled;
  Owner primary;
  if (!test.api->open_primary(Callbacks(&cancelled), &cancelled, Opened))
    return 2;
  test.api->cancel_primary_open(&cancelled);
  if (!test.api->open_primary(Callbacks(&primary, test.cancel_sidebar_reveal),
                              &primary, Opened)) {
    return 3;
  }
  if (test.api->open_primary(Callbacks(&cancelled), &cancelled, Opened)) {
    test.api->cancel_primary_open(&cancelled);
    test.api->cancel_primary_open(&primary);
    return 4;
  }
  if (!PumpUntil([&] { return primary.opened == 1; }, 10000) ||
      !SameOwner(primary, test.main_thread) || primary.layout_events == 0 ||
      cancelled.opened || cancelled.layout_events || cancelled.closed) {
    test.api->cancel_primary_open(&primary);
    test.api->retire_primary(&primary, nullptr, false);
    return 5;
  }
  std::printf("owner_ready=1 layout_events=%d\n", primary.layout_events);

  if (test.sidebar_preferences &&
      !RestorePinnedSidebarPreferences(test, primary)) {
    test.api->retire_primary(&primary, nullptr, false);
    return 31;
  }
  const RECT& page = primary.viewport;
  primary.renderer = CreateWindowExW(
      0, L"EDIT", L"", WS_CHILD | WS_VISIBLE, page.left, page.top,
      page.right - page.left, page.bottom - page.top, primary.window, nullptr,
      GetModuleHandleW(nullptr), nullptr);
  if (!primary.renderer ||
      !test.island->present_pages(primary.window, &primary.renderer, 1) ||
      !RegionExcludesPage(primary)) {
    if (primary.renderer)
      DestroyWindow(primary.renderer);
    test.api->retire_primary(&primary, nullptr, false);
    return 6;
  }

  if (!VerifyKeyboard(test, primary) || !VerifyCommandKeyboard(test, primary)) {
    DestroyWindow(primary.renderer);
    test.api->retire_primary(&primary, nullptr, false);
    return 15;
  }
  // Even a missing boundary must leave a complete lifetime trace.
  const bool directional = VerifyDirectionalKeyboard(test, primary);
  const bool preferences =
      !test.sidebar_preferences ||
      (directional && VerifyPinnedSidebarPreferences(test, primary));
  const bool sidebar =
      preferences && (!test.sidebar || VerifyPinnedSidebar(test, primary));
  const bool placement =
      !test.placement ||
      (sidebar && VerifyPinnedSidebarPlacement(test, primary));
  const bool sidebar_pointer =
      placement && (!test.cancel_sidebar_reveal ||
                    (sidebar && VerifyPinnedSidebarPointer(test, primary)));
  const bool toast =
      !test.toast || (sidebar_pointer && VerifyToast(test, primary));
  wchar_t sdk_module[MAX_PATH]{};
  const HMODULE sdk = GetModuleHandleW(L"Microsoft.UI.Windowing.Core.dll");
  const DWORD path_length = GetModuleFileNameW(sdk, sdk_module, MAX_PATH);
  if (!sdk || !path_length || path_length == MAX_PATH ||
      !GetProcAddress(sdk, "ContentPreTranslateMessage")) {
    DestroyWindow(primary.renderer);
    test.api->retire_primary(&primary, nullptr, false);
    return 17;
  }
  std::printf("pretranslate_module=%ls\n", sdk_module);

  if (test.api->retire_primary(&cancelled, primary.window, true) ||
      !PostMessageW(primary.window, WM_CLOSE, 0, 0) ||
      !PumpUntil([&] { return primary.close_intents == 1; }, 3000) ||
      !IsWindow(primary.window) || !IsWindow(primary.renderer) ||
      primary.closed) {
    DestroyWindow(primary.renderer);
    test.api->retire_primary(&primary, nullptr, false);
    return 7;
  }

  // Retire this owner before the next popup's deferred focus can run.
  if (test.toast && !test.toast(primary.window, &primary, L"Retiring owner",
                                aven::PinnedToastSymbol::kCheckmark)) {
    DestroyWindow(primary.renderer);
    test.api->retire_primary(&primary, nullptr, false);
    return 35;
  }
  test.ui->command_bar(false, L"closing seed");
  if (!DestroyWindow(primary.renderer)) {
    test.api->retire_primary(&primary, nullptr, false);
    return 8;
  }
  primary.renderer = nullptr;
  if (!test.api->retire_primary(&primary, primary.window, true) ||
      primary.closed != 1 || !primary.closed_after_native ||
      test.api->retire_primary(&primary, primary.window, true)) {
    test.api->retire_primary(&primary, nullptr, false);
    return 9;
  }
  MSG stale{};
  stale.hwnd = primary.window;
  stale.message = WM_KEYDOWN;
  stale.wParam = 'C';
  if (test.pretranslate(&primary, primary.window, primary.window, &stale) ||
      test.tab_focus->enter_island(&primary, primary.window, primary.window,
                                   false) ||
      (test.cancel_sidebar_reveal &&
       test.cancel_sidebar_reveal(primary.window, &primary)) ||
      (test.toast && test.toast(primary.window, &primary, L"Retired owner",
                                aven::PinnedToastSymbol::kCheckmark)) ||
      (test.sidebar_preferences &&
       test.sidebar_preferences(primary.window, &primary, false, false,
                                nullptr))) {
    return 16;
  }
  const auto until = GetTickCount64() + 100;
  if (!PumpUntil([&] { return GetTickCount64() >= until; }, 1500))
    return 10;
  test.chromium_returning = true;
  std::puts(
      "page_region=1 native_close_intent=1 renderer_first=1 native_closed=1 "
      "command_open_then_retire=1");
  if (!sidebar_pointer)
    return 33;
  return !toast         ? 35
         : !directional ? 22
         : !preferences ? 32
         : sidebar      ? kSentinel
                        : 27;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  const bool check_toast = argc == 3 && !wcscmp(argv[2], L"--toast");
  const bool check_placement = argc == 3 && !wcscmp(argv[2], L"--placement");
  const bool check_pointer =
      argc == 3 && !wcscmp(argv[2], L"--sidebar-pointer");
  const bool check_preferences =
      check_pointer ||
      (argc == 3 && !wcscmp(argv[2], L"--sidebar-preferences"));
  const bool check_return =
      check_preferences || (argc == 3 && !wcscmp(argv[2], L"--sidebar-return"));
  const bool check_sidebar = check_placement || check_return ||
                             (argc == 3 && !wcscmp(argv[2], L"--sidebar"));
  if (argc != 2 && !check_sidebar && !check_toast)
    return 11;
  const HMODULE library =
      LoadLibraryExW(argv[1], nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
  if (!library) {
    std::printf("load_error=%lu\n", GetLastError());
    return 12;
  }
  const auto get_api = reinterpret_cast<aven::GetPinnedBrowserUiApi>(
      GetProcAddress(library, aven::kGetPinnedBrowserUiApiSymbol));
  const auto get_island = reinterpret_cast<aven::GetPrimaryIslandApi>(
      GetProcAddress(library, aven::kGetPrimaryIslandApiSymbol));
  const auto pretranslate = reinterpret_cast<PreTranslatePinnedBrowserMessage>(
      GetProcAddress(library, aven::kPreTranslatePinnedBrowserMessageSymbol));
  const auto get_ui = reinterpret_cast<aven::GetUiApi>(
      GetProcAddress(library, aven::kGetUiApiSymbol));
  const auto* ui = get_ui ? get_ui() : nullptr;
  const auto* api = get_api ? get_api() : nullptr;
  const auto* island = get_island ? get_island() : nullptr;
  const auto focus_empty = reinterpret_cast<FocusEmptyPageControl>(
      GetProcAddress(library, aven::kFocusEmptyPageControlSymbol));
  const auto sidebar = reinterpret_cast<UpdatePinnedSidebar>(
      GetProcAddress(library, aven::kUpdatePinnedSidebarSymbol));
  const auto pin_return = reinterpret_cast<UpdatePinnedReturn>(
      GetProcAddress(library, aven::kUpdatePinnedReturnSymbol));
  const auto sidebar_preferences =
      reinterpret_cast<ConfigurePinnedSidebarPreferences>(GetProcAddress(
          library, aven::kConfigurePinnedSidebarPreferencesSymbol));
  const auto cancel_sidebar_reveal =
      reinterpret_cast<CancelPinnedSidebarReveal>(
          GetProcAddress(library, aven::kCancelPinnedSidebarRevealSymbol));
  if (!ui || !ui->update || !ui->command_bar || !api || !island || !api->run ||
      !api->open_primary || !api->cancel_primary_open || !api->retire_primary ||
      !island->present_pages || !pretranslate || !focus_empty ||
      !GetProcAddress(library, aven::kGetUiApiSymbol) ||
      !GetProcAddress(library, "AvenRunApplication")) {
    FreeLibrary(library);
    return 13;
  }
  const auto get_tab_focus = reinterpret_cast<aven::GetPinnedTabFocusApi>(
      GetProcAddress(library, aven::kGetPinnedTabFocusApiSymbol));
  const auto* tab_focus = get_tab_focus ? get_tab_focus() : nullptr;
  if (!tab_focus || !tab_focus->bind || !tab_focus->enter_island) {
    FreeLibrary(library);
    return 23;
  }
  const auto toast = reinterpret_cast<aven::ShowPinnedToast>(
      GetProcAddress(library, aven::kShowPinnedToastSymbol));
  const auto placement = reinterpret_cast<aven::BindPinnedSidebarPlacement>(
      GetProcAddress(library, aven::kBindPinnedSidebarPlacementSymbol));
  if ((check_placement && !placement) || (check_toast && !toast) ||
      (check_sidebar && !sidebar) || (check_return && !pin_return) ||
      (check_preferences && !sidebar_preferences) ||
      (check_pointer && !cancel_sidebar_reveal)) {
    FreeLibrary(library);
    return 27;
  }
  Fixture test{api,
               island,
               ui,
               pretranslate,
               focus_empty,
               tab_focus,
               check_sidebar ? sidebar : nullptr,
               check_return ? pin_return : nullptr,
               check_preferences ? sidebar_preferences : nullptr,
               check_pointer ? cancel_sidebar_reveal : nullptr,
               check_toast ? toast : nullptr,
               check_placement ? placement : nullptr,
               GetCurrentThreadId()};
  int result = -1;
  const bool returned = api->run(RunOwnedBrowserLoop, &test, &result);
  std::printf("returned=%d callback_entries=%d result=%d\n", returned,
              test.entries, result);
  FreeLibrary(library);
  return returned && test.entries == 1 && test.chromium_returning &&
                 result == kSentinel
             ? 0
             : 14;
}
