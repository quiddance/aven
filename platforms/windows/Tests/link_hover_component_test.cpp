// Runs through the existing WinUI browser host; no browser profile or engine.
#include <windows.h>
#include <microsoft.ui.xaml.window.h>
#undef GetCurrentTime

#include <cstdio>
#include <filesystem>
#include <functional>
#include <limits>
#include <memory>
#include <stdexcept>

#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.UI.Xaml.Interop.h>
#include "../WinUI/LinkHoverPreview.h"
#include "../chromium/pinned_browser_bridge.h"

namespace aven::winui {
namespace {
void Require(bool value, const char* message) {
  if (!value)
    throw std::runtime_error(message);
}
void Pump() {
  MSG message{};
  while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
    TranslateMessage(&message);
    DispatchMessageW(&message);
  }
}
void PumpUntil(const std::function<bool()>& ready) {
  const auto deadline = GetTickCount64() + 2500;
  while (!ready() && GetTickCount64() < deadline) {
    Pump();
    Sleep(1);
  }
  Require(ready(), "Fixture owner did not settle");
}
int Run(void*) {
  Window owner{nullptr};
  try {
    owner = Window();
    Grid host;
    owner.Content(host);
    HWND hwnd = nullptr;
    check_hresult(owner.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    owner.Activate();
    PumpUntil([&] { return host.IsLoaded() && host.XamlRoot(); });
    const HWND foreground = GetForegroundWindow();
    const HWND focus = GetFocus();
    POINT origin{};
    Require(ClientToScreen(hwnd, &origin),
            "Fixture owner has no screen origin");
    const auto dpi = GetDpiForWindow(hwnd);
    const RECT bounds{
        origin.x + MulDiv(8, dpi, 96), origin.y + MulDiv(8, dpi, 96),
        origin.x + MulDiv(356, dpi, 96), origin.y + MulDiv(244, dpi, 96)};
    for (const auto theme : {ElementTheme::Light, ElementTheme::Dark}) {
      LinkHoverPreview card;
      Require(card.Open({hwnd, nullptr, 1}, bounds, theme),
              "Preview failed to open");
      Require(card.Frame(.4, MulDiv(5, dpi, 96)) && card.Frame(1, 0),
              "Preview presentation frame failed");
      Require(!card.Frame(std::numeric_limits<double>::quiet_NaN(), 0) &&
                  !card.Frame(1, -1),
              "Invalid preview frame was accepted");
      const auto key = card.key();
      Require(key.owner == hwnd && key.window && key.generation == 1,
              "Preview lost its keyed owner");
      Require(!IsWindowEnabled(key.window), "Preview can receive native input");
      const auto style = GetWindowLongPtrW(key.window, GWL_EXSTYLE);
      Require((style & WS_EX_NOACTIVATE) && (style & WS_EX_TRANSPARENT),
              "Preview can activate or intercept the source pointer");
      Require(
          SendMessageW(key.window, WM_NCHITTEST, 0, 0) == HTTRANSPARENT &&
              SendMessageW(key.window, WM_MOUSEACTIVATE, 0, 0) == MA_NOACTIVATE,
          "Preview participates in native hit testing");
      RECT viewport{};
      Require(card.Update(L"Synthetic target", L"", true, &viewport),
              "Loading failed");
      Require(
          viewport.top == MulDiv(32, dpi, 96) && viewport.bottom > viewport.top,
          "Preview title or viewport geometry changed");
      const auto before = viewport;
      Require(card.Update(L"Loaded target", L"", false, &viewport) &&
                  EqualRect(&before, &viewport),
              "A loading update resized the viewport");
      Require(card.Update(L"Failed target", L"Synthetic failure", false,
                          &viewport) &&
                  EqualRect(&before, &viewport),
              "An error update resized the viewport");
      Pump();
      Require(GetForegroundWindow() == foreground && GetFocus() == focus,
              "The passive card stole source focus");
      card.Close();
      Require(!IsWindow(key.window) &&
                  !card.Update(L"Stale", L"", false, &viewport),
              "A retired card retained authority");
      card.Close();
    }
    owner.Close();
    PumpUntil([&] { return !IsWindow(hwnd); });
    std::puts("Link hover component checks passed");
    return 0;
  } catch (const hresult_error& error) {
    std::printf("WinUI error 0x%08x: %s\n",
                static_cast<unsigned>(error.code().value),
                winrt::to_string(error.message()).c_str());
  } catch (const std::exception& error) {
    std::puts(error.what());
  }
  if (owner) {
    try {
      owner.Close();
    } catch (...) {
    }
  }
  return 1;
}
}  // namespace
}  // namespace aven::winui

int wmain(int argc, wchar_t** argv) {
  if (argc != 2 || !std::filesystem::path(argv[1]).is_absolute())
    return 2;
  const HMODULE module = LoadLibraryExW(
      argv[1], nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
  if (!module)
    return 2;
  const auto get = reinterpret_cast<aven::GetPinnedBrowserUiApi>(
      GetProcAddress(module, aven::kGetPinnedBrowserUiApiSymbol));
  const auto* api = get ? get() : nullptr;
  int result = 3;
  return api && api->run && api->run(&aven::winui::Run, nullptr, &result)
             ? result
             : 3;
}
