#ifndef AVEN_WINDOWS_WINUI_APP_ICON_H_
#define AVEN_WINDOWS_WINUI_APP_ICON_H_

#include <algorithm>
#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

#include <windows.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Windows.Foundation.Metadata.h>

namespace aven::winui {

inline bool IsApplicationIcon(std::string_view name) {
  return name == "ivory" || name == "cobalt" || name == "midnight" ||
         name == "ember";
}
inline std::filesystem::path ApplicationIconPath(std::string_view name,
                                                 bool preview = false) {
  if (!IsApplicationIcon(name))
    return {};
  wchar_t executable[MAX_PATH];
  const auto length = GetModuleFileNameW(nullptr, executable, MAX_PATH);
  if (!length || length == MAX_PATH)
    return {};
  const std::wstring filename(name.begin(), name.end());
  return std::filesystem::path(executable).parent_path() / L"AvenIcons" /
         (filename + (preview ? L".png" : L".ico"));
}
inline bool ValidateApplicationIcon(std::string_view name) {
  try {
    const auto path = ApplicationIconPath(name);
    if (path.empty() || !std::filesystem::is_regular_file(path))
      return false;
    // Validation owns this temporary handle. AppWindow's path overload manages
    // the runtime icons; no borrowed window/class HICON is ever destroyed here.
    struct Probe {
      HICON value;
      ~Probe() {
        if (value)
          DestroyIcon(value);
      }
    } probe{static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON, 32,
                                          32, LR_LOADFROMFILE))};
    return probe.value != nullptr;
  } catch (...) {
    return false;
  }
}
using ApplicationArtwork = std::function<void(std::string_view)>;
struct ApplicationIconWindows {
  std::vector<std::weak_ptr<ApplicationArtwork>> artwork;
  std::map<uint64_t, winrt::Microsoft::UI::Windowing::AppWindow> windows;
  std::string selected = "ivory";
  DWORD thread = 0;
};
inline ApplicationIconWindows& ApplicationIcons() {
  static ApplicationIconWindows value;
  return value;
}
// XAML owns the artwork subscriptions. An open About or What's New surface
// follows successful applies without keeping a retired image or window alive.
inline std::shared_ptr<ApplicationArtwork> ObserveApplicationIcon(
    ApplicationArtwork refresh) {
  auto listener = std::make_shared<ApplicationArtwork>(std::move(refresh));
  auto& artwork = ApplicationIcons().artwork;
  std::erase_if(artwork, [](const auto& item) { return item.expired(); });
  artwork.emplace_back(listener);
  return listener;
}
inline void ApplyWindowIcon(
    const winrt::Microsoft::UI::Windowing::AppWindow& window,
    const std::filesystem::path& path) {
  window.SetIcon(path.c_str());
  if (winrt::Windows::Foundation::Metadata::ApiInformation::IsMethodPresent(
          L"Microsoft.UI.Windowing.AppWindow", L"SetTaskbarIcon"))
    window.SetTaskbarIcon(path.c_str());
}
inline bool ApplyApplicationIcon(std::string_view name) {
  auto& state = ApplicationIcons();
  if (!IsApplicationIcon(name) ||
      (state.thread && state.thread != GetCurrentThreadId()) ||
      !ValidateApplicationIcon(name))
    return false;
  const auto path = ApplicationIconPath(name);
  auto previous = ApplicationIconPath(state.selected);
  if (!std::filesystem::is_regular_file(previous))
    previous = path.parent_path().parent_path() / L"Aven.ico";
  std::vector<winrt::Microsoft::UI::Windowing::AppWindow> windows;
  for (const auto& item : state.windows)
    windows.push_back(item.second);
  const auto artwork = state.artwork;
  std::vector<winrt::Microsoft::UI::Windowing::AppWindow> applied;
  try {
    for (const auto& window : windows) {
      const auto current = state.windows.find(window.Id().Value);
      if (current == state.windows.end() || current->second != window)
        continue;
      applied.push_back(window);
      ApplyWindowIcon(window, path);
    }
    state.selected = name;
  } catch (...) {
    // Keep the prior choice if a platform setter refuses. The already-updated
    // owned windows are restored while their AppWindow references remain live.
    for (const auto& window : applied) {
      try {
        ApplyWindowIcon(window, previous);
      } catch (...) {
      }
    }
    return false;
  }
  for (const auto& listener : artwork) {
    if (const auto refresh = listener.lock()) {
      try {
        (*refresh)(name);
      } catch (...) {
        // A closing view must not invalidate a completed window icon change.
      }
    }
  }
  return true;
}
inline void SetAppIcon(
    const winrt::Microsoft::UI::Windowing::AppWindow& window) {
  try {
    if (!window)
      return;
    auto& state = ApplicationIcons();
    if (state.thread && state.thread != GetCurrentThreadId())
      return;
    state.thread = GetCurrentThreadId();
    const auto id = window.Id().Value;
    if (!state.windows.contains(id)) {
      window.Destroying(
          [id](auto&&, auto&&) { ApplicationIcons().windows.erase(id); });
      state.windows.emplace(id, window);
    }
    auto path = ApplicationIconPath(state.selected);
    if (!std::filesystem::is_regular_file(path))
      path = path.parent_path().parent_path() / L"Aven.ico";
    ApplyWindowIcon(window, path);
  } catch (...) {
    // Missing artwork or an unavailable icon API must not prevent browsing.
  }
}

}  // namespace aven::winui
#endif  // AVEN_WINDOWS_WINUI_APP_ICON_H_
