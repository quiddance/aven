#include <windows.h>

#include <objbase.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <array>
#include <chrono>
#include <cstdio>
#include <cwchar>
#include <future>
#include <string>
#include <thread>
#include <vector>

#include "../chromium/pinned_browser_bridge.h"
#include "../chromium/pinned_sidebar_bridge.h"
#include "../chromium/space_picker_bridge.h"
#include "../chromium/ui_bridge.h"

namespace {

#pragma comment(lib, "oleaut32.lib")

using aven::Action;
using aven::FocusEmptyPageControl;
using aven::PinnedBrowserUiApi;
using aven::PinnedSidebarAction;
using aven::PinnedSidebarTarget;
using aven::PinnedTabFocusApi;
using aven::PreTranslatePinnedBrowserMessage;
using aven::PrimaryIslandApi;
using aven::UiApi;
using aven::UiCallbacks;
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
};

struct Fixture {
  const PinnedBrowserUiApi* api;
  const PrimaryIslandApi* island;
  const UiApi* ui;
  PreTranslatePinnedBrowserMessage pretranslate;
  FocusEmptyPageControl focus_empty;
  const PinnedTabFocusApi* tab_focus;
  UpdatePinnedSidebar sidebar;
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

enum class SidebarQuery {
  kPresent,
  kMissing,
  kFocus,
  kFocused,
  kDisabled,
  kBounds,
  kFocusMenuItem,
  kIdentity,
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
  PinnedSidebarTarget targets[] = {{"space", 101},      {"essential", 102},
                                   {"pin", 103},        {"folder", 104},
                                   {"folder-pin", 105}, {"regular", 106},
                                   {"pane-a", 107},     {"pane-b", 108}};
  const auto publish = [&](const auto& rows) {
    return test.sidebar(owner.window, rows.data(), rows.size(), targets,
                        std::size(targets), &owner, dispatch);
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
  if (test.sidebar(owner.window, initial, std::size(initial), targets,
                   std::size(targets), &wrong_owner, dispatch) ||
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
  const bool sidebar = !test.sidebar || VerifyPinnedSidebar(test, primary);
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
  return !directional ? 22 : sidebar ? kSentinel : 27;
}

}  // namespace

int wmain(int argc, wchar_t** argv) {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  if (argc != 2 && !(argc == 3 && !wcscmp(argv[2], L"--sidebar")))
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
  if (argc == 3 && !sidebar) {
    FreeLibrary(library);
    return 27;
  }
  Fixture test{api,
               island,
               ui,
               pretranslate,
               focus_empty,
               tab_focus,
               argc == 3 ? sidebar : nullptr,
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
