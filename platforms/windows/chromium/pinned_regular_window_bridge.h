#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_REGULAR_WINDOW_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_REGULAR_WINDOW_BRIDGE_H_

#include "primary_placement_bridge.h"
#include "ui_bridge.h"

namespace aven {

enum class RegularWindowOpenMode : uint32_t { kNewWindow, kRestore };

// Optional full regular-owner presentation. Existing tables remain unchanged.
// All calls use the owning UI thread and the exact registered HWND/context.
// A refused lookup never selects a sibling or the primary implicitly.
struct PinnedRegularWindowUiApi {
  // New requires the source's eligible foreground. Restore is a nonactivating
  // startup-layout request from the retained initial controller, not a request
  // to focus or open a fresh Command Bar. Copy the optional normal RECT before
  // creating the HWND and fit it through the existing native monitor/DPI path.
  // Borrowed style/text is consumed during the call. Configure the existing
  // full AvenView before first paint. The returned monotonic handle uses the
  // existing regular-child update, prompt, command and retirement operations.
  RegularWindowHandle (*open)(HWND source,
                              void* source_context,
                              UiCallbacks callbacks,
                              bool right,
                              bool sidebar_visible,
                              const SpaceStyleDisplay* style,
                              const RECT* normal_frame,
                              RegularWindowOpenMode mode,
                              PrimaryPlacementApi::Moved moved);
  // focus=true is only a foreground-qualified explicit request. No function
  // activates an owner. Native FindSession retains document/query-generation
  // checks; this table additionally refuses a changed registration/context.
  bool (*show_find)(HWND owner, void* context, bool focus);
  bool (*hide_find)(HWND owner, void* context);
  bool (*find_result)(HWND owner, void* context, int total, int ordinal);
  // Every page is a unique live direct child of this registered owner. Clear
  // with count=0 is nonactivating; the existing region update remains atomic.
  bool (*present_pages)(HWND owner,
                        void* context,
                        const HWND* pages,
                        size_t count);
  // Presentation only: existing client fitting/clamping applies. Cancel does
  // not activate an owner or change the shared Split/workspace decisions.
  bool (*split_preview)(HWND owner,
                        void* context,
                        bool adding,
                        double x,
                        double y,
                        double width,
                        double height);
  // Explicit Core mode, never inferred from text. Opening requires this owner
  // in foreground; authenticated close/cancel never activates another owner.
  bool (*command)(HWND owner,
                  void* context,
                  bool open,
                  bool new_tab,
                  const wchar_t* text);
};

using GetPinnedRegularWindowUiApi = const PinnedRegularWindowUiApi* (*)();
inline constexpr char kGetPinnedRegularWindowUiApiSymbol[] =
    "AvenGetPinnedRegularWindowUiApi1";

// A live independent Glance can create a full regular destination after every
// ordinary HWND has retired. The published regular-owner table stays unchanged.
inline constexpr uint32_t kPinnedGlanceRegularFactoryVersion = 1;
struct PinnedGlanceRegularFactoryApi {
  uint32_t version;
  uint32_t size;
  // Require the exact registered Glance controller/key and owned foreground.
  // No GW_OWNER relationship is created. The caller must await native regular
  // registration/readiness before preparing a Core promotion to this handle.
  RegularWindowHandle (*open_regular)(void* controller,
                                      PinnedGlanceKey source,
                                      UiCallbacks callbacks,
                                      bool right,
                                      bool sidebar_visible,
                                      const SpaceStyleDisplay* style,
                                      PrimaryPlacementApi::Moved moved);
  // A new independent Glance uses the same exact source authentication. Core
  // has already created its new session in the source's fixed regular profile.
  PinnedGlanceKey (*open_glance)(void* controller,
                                 PinnedGlanceKey source,
                                 PinnedGlanceCallbacks callbacks,
                                 const PinnedGlanceDisplay* display,
                                 bool initial_editing,
                                 bool request_focus);
  // Re-present the retained Core primary after its previous native HWND has
  // retired. Callbacks carry a fresh native presentation identity. This does
  // not create a Core owner or reuse any previous callback context.
  // Output reports only an authenticated old seat or the newly published seat,
  // including failure. Null output refuses. Invalid source/seat reports null.
  HWND (*reopen_primary)(void* controller,
                         PinnedGlanceKey source,
                         void* retired_primary_context,
                         void** retained_primary_context,
                         UiCallbacks callbacks,
                         bool right,
                         bool sidebar_visible,
                         const SpaceStyleDisplay* style,
                         PrimaryPlacementApi::Moved moved);
};
using GetPinnedGlanceRegularFactoryApi =
    const PinnedGlanceRegularFactoryApi* (*)();
inline constexpr char kGetPinnedGlanceRegularFactoryApiSymbol[] =
    "AvenGetPinnedGlanceRegularFactoryApi1";

// OS link activation: no main-window HWND, ownership or activation dependency.
using OpenExternalGlanceUi = PinnedGlanceKey (*)(PinnedGlanceCallbacks,
                                                 const PinnedGlanceDisplay*,
                                                 bool,
                                                 void*,
                                                 bool (*)(void*),
                                                 bool (*)(void*));
inline constexpr char kOpenExternalGlanceUiSymbol[] = "AvenOpenExternalGlance1";

}  // namespace aven

#endif
