#include "../chromium/ui_bridge.h"

#include <cstdio>

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
  HMODULE module = LoadLibraryW(L"AvenWinUI.dll");
  if (!module) {
    std::printf("LoadLibrary error %lu\n", GetLastError());
    return 1;
  }
  auto get = reinterpret_cast<aven::GetUiApi>(
      GetProcAddress(module, aven::kGetUiApiSymbol));
  if (!get)
    return 2;
  const auto* api = get();
  bool closed = false;
  HWND window = api->open({
      &closed,
      [](void*, aven::Action, size_t) {},
      [](void*, const wchar_t*, bool* valid) -> const wchar_t* {
        *valid = true;
        return L"Open URL";
      },
      [](void*) {},
      [](void*, int, int, int, int, bool) {},
      [](void* state) { *static_cast<bool*>(state) = true; },
  });
  if (!window || !IsWindowVisible(window)) {
    std::printf("open error 0x%08lx\n", GetLastError());
    return 3;
  }
  std::puts("Opened window");
  MSG message;
  for (int i = 0; i < 60; ++i) {
    if (i == 5) {
      const aven::TabDisplay tabs[] = {{L"Fixture page", true},
                                       {L"Second page", false}};
      api->update(tabs, 2, L"localhost", true, false, false, true);
      api->command_bar(false, L"http://localhost/");
      std::puts("Updated tabs and opened the command bar");
    }
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&message);
      DispatchMessageW(&message);
    }
    Sleep(20);
  }
  api->close();
  std::puts("Closed window");
  api->destroy();
  if (!closed || IsWindow(window))
    return 4;
  std::puts(
      "WinUI shell opened, presented two tabs and command bar, and closed");
}
