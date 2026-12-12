#include "../chromium/ui_bridge.h"

#include <UIAutomation.h>
#include <wrl/client.h>

#include <chrono>
#include <cstdio>
#include <future>
#include <initializer_list>

namespace {
using aven::RegularWindowApi;
using aven::RegularWindowHandle;
using Microsoft::WRL::ComPtr;

struct Window {
  const RegularWindowApi* api;
  RegularWindowHandle handle = 0;
  HWND hwnd = nullptr;
  int requests = 0;
  int closed = 0;
  int layouts = 0;
  bool approve = false;
  bool callback_valid = true;

  bool Open() {
    handle = api->create({
        this,
        [](void* context, aven::Action action, size_t) {
          auto& self = *static_cast<Window*>(context);
          if (action != aven::Action::kCloseWindow)
            return;
          ++self.requests;
          if (self.approve && !self.api->request_close(self.handle))
            self.callback_valid = false;
        },
        [](void*, const wchar_t*, bool* valid) -> const wchar_t* {
          *valid = false;
          return L"";
        },
        [](void*) {},
        [](void* context, int, int, int, int, bool) {
          ++static_cast<Window*>(context)->layouts;
        },
        [](void* context) {
          auto& self = *static_cast<Window*>(context);
          ++self.closed;
          if (self.api->get_hwnd(self.handle) || self.api->retire(self.handle))
            self.callback_valid = false;
        },
    });
    hwnd = api->get_hwnd(handle);
    if (!hwnd || !IsWindowVisible(hwnd))
      return false;
    DWORD pid = 0;
    return GetWindowThreadProcessId(hwnd, &pid) == GetCurrentThreadId() &&
           pid == GetCurrentProcessId();
  }

  bool Update(const wchar_t* name, const wchar_t* address) const {
    const aven::TabDisplay tabs[] = {{name, true, 1}};
    return api->update(handle, tabs, 1, address, false, false, false, true);
  }

  bool NativeClose() const { return PostMessageW(hwnd, WM_CLOSE, 0, 0); }
};

bool HasElement(IUIAutomation& automation, HWND window, const wchar_t* name) {
  ComPtr<IUIAutomationElement> root;
  if (FAILED(automation.ElementFromHandle(window, &root)))
    return false;
  VARIANT value{};
  value.vt = VT_BSTR;
  value.bstrVal = SysAllocString(name);
  if (!value.bstrVal)
    return false;
  ComPtr<IUIAutomationCondition> condition;
  const HRESULT created =
      automation.CreatePropertyCondition(UIA_NamePropertyId, value, &condition);
  VariantClear(&value);
  if (FAILED(created))
    return false;
  ComPtr<IUIAutomationElement> element;
  return SUCCEEDED(root->FindFirst(TreeScope_Descendants, condition.Get(),
                                   &element)) &&
         element;
}

struct ViewExpectation {
  HWND hwnd;
  const wchar_t* selected;
  const wchar_t* address;
  const wchar_t* absent;
};

bool CheckViews(std::initializer_list<ViewExpectation> views) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)))
    return false;
  bool visible = false;
  {
    ComPtr<IUIAutomation> automation;
    if (SUCCEEDED(CoCreateInstance(CLSID_CUIAutomation, nullptr,
                                   CLSCTX_INPROC_SERVER,
                                   IID_PPV_ARGS(&automation)))) {
      for (int attempt = 0; attempt < 60 && !visible; ++attempt) {
        visible = true;
        for (const auto& view : views) {
          visible &= HasElement(*automation.Get(), view.hwnd, view.selected) &&
                     HasElement(*automation.Get(), view.hwnd, view.address) &&
                     !HasElement(*automation.Get(), view.hwnd, view.absent);
        }
        if (!visible)
          Sleep(50);
      }
    }
  }
  CoUninitialize();
  return visible;
}

enum class Phase { kInitial, kVeto, kCloseFirst, kRemaining, kCloseRest };

struct Smoke {
  explicit Smoke(const RegularWindowApi* api)
      : api(api), first{api}, second{api}, third{api} {}

  const RegularWindowApi* api;
  Window first, second, third;
  UINT_PTR timer = 0;
  ULONGLONG deadline = 0;
  Phase phase = Phase::kInitial;
  std::future<bool> views;
  bool failed = false;
  bool complete = false;

  void Finish(bool success) {
    for (auto* instance : {&first, &second, &third}) {
      if (instance->handle && api->get_hwnd(instance->handle)) {
        api->request_close(instance->handle);
        return;
      }
      if (instance->handle && !instance->closed)
        return;
      if (instance->handle)
        api->retire(instance->handle);
    }
    KillTimer(nullptr, timer);
    complete = api->quit_if_idle() && success;
    if (!complete)
      PostQuitMessage(1);
  }

  void Fail(const char* check) {
    if (!failed)
      std::printf("Failed: %s\n", check);
    failed = true;
    if (!timer) {
      PostQuitMessage(1);
      return;
    }
    Finish(false);
  }

  void Step() {
    if (GetTickCount64() >= deadline) {
      KillTimer(nullptr, timer);
      PostQuitMessage(1);
      std::puts("Timed out waiting for regular windows to retire.");
      return;
    }
    if (failed) {
      Fail("timed interaction or callback");
      return;
    }
    switch (phase) {
      case Phase::kInitial:
        if (views.wait_for(std::chrono::milliseconds(0)) !=
            std::future_status::ready)
          return;
        if (!views.get() || first.layouts == 0 || second.layouts == 0 ||
            api->retire(first.handle) || api->quit_if_idle() ||
            !first.NativeClose()) {
          Fail("two independent WinUI views, layout, or native close");
          return;
        }
        std::puts(
            "Two visible WinUI windows had independent accessible rows and "
            "addresses.");
        phase = Phase::kVeto;
        break;
      case Phase::kVeto:
        if (!first.requests)
          return;
        if (first.requests != 1 || first.closed || second.requests ||
            second.closed || api->get_hwnd(first.handle) != first.hwnd) {
          Fail("first native close remained vetoed with isolated callbacks");
          return;
        }
        first.approve = true;
        if (!first.NativeClose()) {
          Fail("native close retry");
          return;
        }
        phase = Phase::kCloseFirst;
        break;
      case Phase::kCloseFirst:
        if (!first.closed)
          return;
        if (first.requests != 2 || first.closed != 1 || !first.callback_valid ||
            IsWindow(first.hwnd) || !api->retire(first.handle) ||
            api->get_hwnd(first.handle) || api->request_close(first.handle) ||
            api->retire(first.handle) || second.closed ||
            !second.Update(L"Sibling updated", L"sibling-update.test") ||
            !third.Open() || first.handle == third.handle ||
            second.handle == third.handle || second.hwnd == third.hwnd ||
            !third.Update(L"Later fixture", L"later.test")) {
          Fail("retired window isolated from surviving and later views");
          return;
        }
        std::puts(
            "Native close requested the exact host. Veto kept it open; "
            "approval retired only that handle.");
        views = std::async(std::launch::async, [this] {
          return CheckViews(
              {{second.hwnd, L"Sibling updated, selected",
                L"sibling-update.test", L"Later fixture, selected"},
               {third.hwnd, L"Later fixture, selected", L"later.test",
                L"Sibling updated, selected"}});
        });
        phase = Phase::kRemaining;
        break;
      case Phase::kRemaining:
        if (views.wait_for(std::chrono::milliseconds(0)) !=
            std::future_status::ready)
          return;
        if (!views.get() || api->quit_if_idle() ||
            !api->request_close(second.handle) ||
            !api->request_close(second.handle) ||
            !api->request_close(third.handle)) {
          Fail("remaining and newly opened window, or explicit approved close");
          return;
        }
        std::puts(
            "The sibling continued updating and a third instance opened after "
            "retirement.");
        phase = Phase::kCloseRest;
        break;
      case Phase::kCloseRest:
        if (!second.closed || !third.closed)
          return;
        if (second.closed != 1 || third.closed != 1 || !second.callback_valid ||
            !third.callback_valid || IsWindow(second.hwnd) ||
            IsWindow(third.hwnd) || api->quit_if_idle()) {
          Fail("one asynchronous callback each or last retirement gate");
          return;
        }
        Finish(true);
        break;
    }
  }

  static void Start(void* context);
};

Smoke* smoke = nullptr;

void Smoke::Start(void* context) {
  smoke = static_cast<Smoke*>(context);
  auto& state = *smoke;
  state.deadline = GetTickCount64() + 12000;
  state.timer = SetTimer(nullptr, 0, 30,
                         [](HWND, UINT, UINT_PTR, DWORD) { smoke->Step(); });
  if (!state.timer || !state.first.Open() || !state.second.Open() ||
      state.first.handle == state.second.handle ||
      state.first.hwnd == state.second.hwnd ||
      !state.first.Update(L"First fixture", L"first.test") ||
      !state.second.Update(L"Sibling fixture", L"sibling.test") ||
      !state.first.Update(L"First updated", L"first-update.test")) {
    state.Fail("creating and interleaving two Windows");
    return;
  }
  state.views = std::async(std::launch::async, [&state] {
    if (state.api->get_hwnd(state.first.handle) ||
        state.api->request_close(state.second.handle) ||
        state.api->retire(state.first.handle) || state.api->quit_if_idle()) {
      return false;
    }
    return CheckViews({{state.first.hwnd, L"First updated, selected",
                        L"first-update.test", L"Sibling fixture, selected"},
                       {state.second.hwnd, L"Sibling fixture, selected",
                        L"sibling.test", L"First updated, selected"}});
  });
}
}  // namespace

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  const auto module = LoadLibraryW(L"AvenWinUI.dll");
  if (!module)
    return 1;
  using RunApplication = int (*)(void (*)(void*), void*);
  const auto run = reinterpret_cast<RunApplication>(
      GetProcAddress(module, "AvenRunApplication"));
  const auto get = reinterpret_cast<aven::GetRegularWindowApi>(
      GetProcAddress(module, aven::kGetRegularWindowApiSymbol));
  if (!run || !get)
    return 2;
  Smoke state(get());
  if (!state.api || state.api->create({}) || state.api->quit_if_idle())
    return 3;
  const int result = run(Smoke::Start, &state);
  if (result || !state.complete)
    return 4;
  std::puts("WinUI regular-window smoke passed. No browser engine was loaded.");
}
