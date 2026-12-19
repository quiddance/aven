#ifndef AVEN_WINDOWS_CHROMIUM_AVEN_PROMPT_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_AVEN_PROMPT_BRIDGE_H_

#include "application_quit_bridge.h"

namespace aven {

// Strings are borrowed for the call. A successful presentation owns exactly
// one completion. Null input omits the field, empty input still requests one.
enum class PromptKind : int32_t {
  kNormal,
  kDestructive,
  kPermission,
  kSitePermission,
  kSitePermissionOnce,
  kFormSave,
  kExtensionConsent
};
using PromptReply = void (*)(void*, bool, const wchar_t*, size_t, bool);
using ShowAvenPrompt = bool (*)(ShortcutRouteKey,
                                PromptKind,
                                const wchar_t*,
                                const wchar_t*,
                                size_t,
                                const wchar_t*,
                                const wchar_t*,
                                size_t,
                                const wchar_t*,
                                const wchar_t*,
                                bool,
                                void*,
                                PromptReply);
using EndAvenPrompt = void (*)(void*, bool);
using AvenPromptKey = bool (*)(HWND, unsigned);
}  // namespace aven
#endif
