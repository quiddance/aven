#ifndef AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_

#include <windows.h>
#include <cstdint>

namespace aven {

struct SpaceEditorAutosaveApi {
  bool (*enable)(HWND owner);
  bool (*finish)(HWND owner);
};

using GetSpaceEditorAutosave = const SpaceEditorAutosaveApi* (*)();
inline constexpr char kGetSpaceEditorAutosaveSymbol[] =
    "AvenGetSpaceEditorAutosave1";

using CanEditPinnedSpace = bool (*)(void* context, HWND, const char* space);
using BindPinnedSpaceEditor = bool (*)(HWND, void* context, CanEditPinnedSpace);
inline constexpr char kBindPinnedSpaceEditorSymbol[] =
    "AvenBindPinnedSpaceEditor1";

struct SpaceStyleDisplay;

// Optional full regular-child Space editor presentation. Existing autosave
// and child-backdrop tables keep their layouts and semantics. All strings are
// borrowed only during publish. Never activates an owner or selects a Space.
struct PinnedRegularSpaceEditorApi {
  // Requires this registered HWND/context's current editor binding and its
  // selected Space ID. Stale, unbound, closing or restore-busy owners refuse.
  bool (*publish)(HWND owner, void* context, const SpaceStyleDisplay& style);
};

using GetPinnedRegularSpaceEditorApi = const PinnedRegularSpaceEditorApi* (*)();
inline constexpr char kGetPinnedRegularSpaceEditorApiSymbol[] =
    "AvenGetPinnedRegularSpaceEditor1";

using VisitPinnedSpaceProfile = void (*)(void* visitor_context,
                                         const char* profile,
                                         const wchar_t* name,
                                         bool selected);
using QueryPinnedSpaceProfiles = uint64_t (*)(void* context,
                                              HWND owner,
                                              const char* space,
                                              void* visitor_context,
                                              VisitPinnedSpaceProfile);
using AssignPinnedSpaceProfile = bool (*)(void* context,
                                          HWND owner,
                                          uint64_t menu_ticket,
                                          const char* profile);
using CreateAssignedPinnedProfile = bool (*)(void* context,
                                             HWND owner,
                                             uint64_t menu_ticket,
                                             const wchar_t* name,
                                             const wchar_t* icon);

// Additive keyed Space menu capability. A query returns a nonreused one-use
// native ticket for the exact owner, selected Space and Core revision. Menu
// strings are borrowed only for the visitor call. Assignment and creation run
// after the menu/dialog closes, retaining native unload/save authority.
struct PinnedSpaceProfilesApi {
  bool (*bind)(HWND owner,
               void* context,
               QueryPinnedSpaceProfiles,
               AssignPinnedSpaceProfile,
               CreateAssignedPinnedProfile);
};

using GetPinnedSpaceProfilesApi = const PinnedSpaceProfilesApi* (*)();
inline constexpr char kGetPinnedSpaceProfilesApiSymbol[] =
    "AvenGetPinnedSpaceProfilesApi1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_SPACE_EDITOR_BRIDGE_H_
