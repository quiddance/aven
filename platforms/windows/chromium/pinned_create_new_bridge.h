#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_CREATE_NEW_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_CREATE_NEW_BRIDGE_H_

#include <windows.h>

#if defined(AVEN_DESKTOP)
#include "aven_desktop/workspace_create.h"
#else
#include "../../desktop/chromium/workspace_create.h"
#endif

#include <cstddef>
#include <cstdint>

namespace aven {

using VisitPinnedCreateProfile = void (*)(void*,
                                          const char* id,
                                          const wchar_t* name,
                                          bool current);

// All calls are synchronous on the pinned regular owner's UI thread. A query
// returns the supported kind bits for the expected active Space. A non-null
// visitor borrows regular profile rows for that query only.
using QueryPinnedCreateNew = uint32_t (*)(void* context,
                                          const char* expected_space,
                                          void* visitor_context,
                                          VisitPinnedCreateProfile);

// A create revalidates the current Workspace and handles its durable mutation.
// Profile ID is non-null only for a new Space. The name and IDs are borrowed
// until return. New Tab uses the ordinary action and isn't sent here.
using CreatePinnedWorkspaceItem = bool (*)(void* context,
                                           PinnedCreateKind kind,
                                           const char* expected_space,
                                           const char* profile_id,
                                           const wchar_t* name);

// Pass two null callbacks to revoke an existing binding before context
// teardown.
using BindPinnedCreateNew = bool (*)(HWND owner,
                                     void* context,
                                     QueryPinnedCreateNew,
                                     CreatePinnedWorkspaceItem);
inline constexpr char kBindPinnedCreateNewSymbol[] = "AvenBindPinnedCreateNew1";

// V2 accepts an optional borrowed icon only for kProfile. A null icon
// creates the same name-only Profile and Space as V1.
using CreatePinnedWorkspaceItem2 = bool (*)(void* context,
                                            PinnedCreateKind kind,
                                            const char* expected_space,
                                            const char* profile_id,
                                            const wchar_t* name,
                                            const wchar_t* icon);

// Returns the first complete grapheme's length in UTF-16 code units, or zero
// for empty or invalid text. The text is borrowed until return.
using FirstPinnedProfileIconLength = size_t (*)(void* context,
                                                const wchar_t* text);

// Pass three null callbacks to revoke this optional V2 binding.
using BindPinnedCreateNew2 = bool (*)(HWND owner,
                                      void* context,
                                      QueryPinnedCreateNew,
                                      CreatePinnedWorkspaceItem2,
                                      FirstPinnedProfileIconLength);
inline constexpr char kBindPinnedCreateNew2Symbol[] =
    "AvenBindPinnedCreateNew2";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_CREATE_NEW_BRIDGE_H_
