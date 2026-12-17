#ifndef AVEN_WINDOWS_CHROMIUM_TAB_WINDOW_DRAG_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_TAB_WINDOW_DRAG_BRIDGE_H_

#include "primary_placement_bridge.h"
#include "ui_bridge.h"

namespace aven {

enum class TabWindowDragMode : uint32_t {
  kInside,
  kOutside,
  kForeignWindow,
  kRefused,
};

struct TabWindowDragDecision {
  uint64_t ticket = 0;
  TabWindowDragMode mode = TabWindowDragMode::kInside;
};

// Borrowed synchronously. Native retains source document/profile authority;
// the UI copies the pixels and never hosts or navigates the source page.
struct TabWindowDragSnapshot {
  const uint8_t* bgra;
  uint32_t width;
  uint32_t height;
  uint32_t stride;
  size_t bytes;
};

struct TabWindowDropTarget {
  // Owned UUID copy, including NUL. Empty means append; malformed output
  // refuses rather than addressing a different row or a temporary string.
  char before_tab[37]{};
  uint64_t row_ticket = 0;
  RECT screen_cue{};
};

struct TabWindowDragCallbacks {
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context;
  bool (*preview)(void*,
                  HWND source,
                  const char* tab,
                  uint64_t row_ticket,
                  uint64_t serial,
                  POINT screen,
                  HWND capture,
                  bool released,
                  TabWindowDragDecision*);
  bool (*commit)(void*, HWND source, uint64_t serial, uint64_t ticket);
  void (*cancel)(void*, HWND source, uint64_t serial);
  // Explicit menu origin: query is read-only and returns a fresh subject lease.
  // It neither borrows pointer capture nor fabricates a released drag.
  uint64_t (*query_detach)(void*,
                           HWND source,
                           const char* tab,
                           uint64_t row_ticket);
  bool (*detach)(void*,
                 HWND source,
                 const char* tab,
                 uint64_t row_ticket,
                 uint64_t ticket);
  void (*cancel_detach)(void*, HWND source, uint64_t ticket);
};

// Optional companion: all existing UI/capture/Split/factory layouts are frozen.
// Calls stay on the registered UI thread and use physical screen coordinates.
inline constexpr uint32_t kTabWindowDragApiVersion = 2;
struct TabWindowDragApi {
  uint32_t version;
  uint32_t size;
  bool (*bind)(HWND owner, void* context, TabWindowDragCallbacks);
  bool (*captured)(HWND owner,
                   void* context,
                   uint64_t serial,
                   HWND capture,
                   bool released);
  // Null pixels retain the title/globe fallback for this exact gesture.
  bool (*snapshot)(HWND owner,
                   void* context,
                   uint64_t serial,
                   const TabWindowDragSnapshot*);
  // Retire only this held UI gesture on native document/access/owner changes.
  // A previously accepted released commit has a separate Native subject lease.
  // Zero requests synchronous Escape for this window's captured sidebar drag.
  bool (*invalidate)(HWND owner, void* context, uint64_t serial);
  // Target lookup/cues never activate a window or mutate the workspace.
  bool (*target)(HWND owner, void* context, POINT screen, TabWindowDropTarget*);
  bool (*cue)(HWND target,
              void* target_context,
              HWND source,
              void* source_context,
              uint64_t serial,
              const RECT* screen_cue);
  // Reserve the normal regular handle on the genuine release stack. Native
  // retains its exact subject lease across readiness after UI EndDrag; a
  // failure closes only the newly reserved empty destination. No Core save
  // occurs before native readiness. Until the first adopted-page publication,
  // suppress blank-command/editor and placement/layout persistence. Existing
  // callback retirement still applies.
  // Serial0 is the explicit menu lease, requiring ordinary creation admission
  // and no UI gesture; nonzero serials retain genuine released-drag admission.
  RegularWindowHandle (*open_detached)(HWND source,
                                       void* source_context,
                                       uint64_t serial,
                                       UiCallbacks callbacks,
                                       bool right,
                                       bool sidebar_visible,
                                       const SpaceStyleDisplay* style,
                                       const RECT* normal_frame,
                                       PrimaryPlacementApi::Moved moved);
};

using GetTabWindowDragApi = const TabWindowDragApi* (*)();
inline constexpr char kGetTabWindowDragApiSymbol[] =
    "AvenGetPinnedTabWindowDragApi1";

}  // namespace aven

#endif
