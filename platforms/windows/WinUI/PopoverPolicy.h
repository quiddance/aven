#ifndef AVEN_WINDOWS_WINUI_POPOVER_POLICY_H_
#define AVEN_WINDOWS_WINUI_POPOVER_POLICY_H_

#include <windows.h>
#include <cstdint>
#include <optional>

#include "SidebarStyle.h"

namespace aven::winui {

// No DLL search or loading. The pinned browser owns the Core bridge for the
// lifetime of this shell. Older builds cannot authorize a new presentation.
enum class PopoverKind : int32_t { kNone, kHover, kClick, kPriority };
enum class PopoverEdge : int32_t { kLeading, kTrailing, kTop, kBottom };

struct PopoverPolicy {
  bool takes_precedence;
  bool consumes_outside;
  bool handles_escape;
};

inline PopoverPolicy ResolvePopover(PopoverKind next,
                                    PopoverKind current = PopoverKind::kNone,
                                    bool composing = false) {
  using Resolve = int32_t (*)(int32_t, int32_t, int32_t);
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  const auto resolve = core ? reinterpret_cast<Resolve>(GetProcAddress(
                                  core, "aven_core_popover_policy"))
                            : nullptr;
  if (!resolve)
    return {false, false, !composing};
  const auto mask = resolve(static_cast<int32_t>(next),
                            static_cast<int32_t>(current), composing);
  return {(mask & 1) != 0, (mask & 2) != 0, (mask & 4) != 0};
}

struct PopoverFrame {
  double x, y, width, height;
};

// Native Chromium anchors have no XAML Button. Both paths are in root DIPs.
inline std::optional<PopoverFrame> FitPopover(PopoverEdge edge,
                                              PopoverFrame anchor,
                                              double width,
                                              double height,
                                              double panel_width,
                                              double panel_height) {
  using Fit = int32_t (*)(int32_t, double*, int32_t);
  const auto core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  const auto fit = core ? reinterpret_cast<Fit>(
                              GetProcAddress(core, "aven_core_popover_frame"))
                        : nullptr;
  double args[] = {width,        height,        anchor.x,    anchor.y,
                   anchor.width, anchor.height, panel_width, panel_height};
  if (!fit || !fit(static_cast<int32_t>(edge), args, 8))
    return std::nullopt;
  return PopoverFrame{args[0], args[1], args[2], args[3]};
}

inline std::optional<PopoverFrame> FitPopover(PopoverEdge edge,
                                              const Button& anchor,
                                              const XamlRoot& root,
                                              double width,
                                              double height,
                                              double panel_width,
                                              double panel_height) {
  if (!anchor || !root || !root.Content() || anchor.XamlRoot() != root ||
      !anchor.IsLoaded() || !anchor.IsEnabled() ||
      anchor.Visibility() != Visibility::Visible)
    return std::nullopt;
  const auto bounds =
      anchor.TransformToVisual(root.Content().as<UIElement>())
          .TransformBounds({0, 0, static_cast<float>(anchor.ActualWidth()),
                            static_cast<float>(anchor.ActualHeight())});
  return FitPopover(edge, {bounds.X, bounds.Y, bounds.Width, bounds.Height},
                    width, height, panel_width, panel_height);
}

}  // namespace aven::winui
#endif
