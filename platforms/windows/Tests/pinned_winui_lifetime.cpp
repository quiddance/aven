#include <windows.h>

#include <objbase.h>

#include <cstdio>
#include <cwchar>
#include <string>

#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/space_picker_bridge.h"
#include "../chromium/ui_bridge.h"

namespace {

using aven::Action;
using aven::FocusEmptyPageControl;
using aven::PinnedBrowserUiApi;
using aven::PinnedTabFocusApi;
using aven::PreTranslatePinnedBrowserMessage;
using aven::PrimaryIslandApi;
using aven::UiApi;
using aven::UiCallbacks;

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
};

struct Fixture {
  const PinnedBrowserUiApi* api;
  const PrimaryIslandApi* island;
  const UiApi* ui;
  PreTranslatePinnedBrowserMessage pretranslate;
  FocusEmptyPageControl focus_empty;
  const PinnedTabFocusApi* tab_focus;
  DWORD main_thread;
  int entries = 0;
  bool chromium_returning = false;
};

UiCallbacks Callbacks(Owner* owner) {
  return {
      .context = owner,
      .action =
          [](void* scope, Action action, size_t) {
            auto& owner = *static_cast<Owner*>(scope);
            if (action == Action::kCloseWindow)
              ++owner.close_intents;
            if (action == Action::kEndCommandSession)
              ++owner.command_ends;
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
          [](void* scope, int x, int y, int width, int height, bool) {
            auto& owner = *static_cast<Owner*>(scope);
            if (x >= 0 && y >= 0 && width > 0 && height > 0) {
              owner.viewport = {x, y, x + width, y + height};
              ++owner.layout_events;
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

bool SendOwnedKey(const Owner& owner, WORD key) {
  if (!OwnerHasKeyboard(owner))
    return false;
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
  if (!test.api->open_primary(Callbacks(&primary), &primary, Opened))
    return 3;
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
                                   false)) {
    return 16;
  }
  const auto until = GetTickCount64() + 100;
  if (!PumpUntil([&] { return GetTickCount64() >= until; }, 1500))
    return 10;
  test.chromium_returning = true;
  std::puts(
      "page_region=1 native_close_intent=1 renderer_first=1 native_closed=1 "
      "command_open_then_retire=1");
  return directional ? kSentinel : 22;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  if (argc != 2)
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
  Fixture test{api,
               island,
               ui,
               pretranslate,
               focus_empty,
               tab_focus,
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
