#ifndef AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_

#include <stdint.h>
#include <windows.h>

#if defined(AVEN_DESKTOP)
#include "base/memory/raw_ptr_exclusion.h"
#endif

namespace aven {

enum class InlineTabRenameResult : uint32_t { kDone, kStale, kRetry };

struct InlineTabRenameCallbacks {
  // Borrowed callback context in the fixed WinUI DLL ABI.
#if defined(AVEN_DESKTOP)
  RAW_PTR_EXCLUSION
#endif
  void* context;
  uint64_t (*begin)(void*, const char* tab, const wchar_t* displayed_title);
  // A null title cancels the edit. Only a retry keeps the token alive.
  InlineTabRenameResult (*finish)(void*, uint64_t token, const wchar_t* title);
};

using BindInlineTabRename = void (*)(HWND, InlineTabRenameCallbacks);
inline constexpr char kBindInlineTabRenameSymbol[] = "AvenBindInlineTabRename1";

// The pinned host captures begin() during menu opening and verifies the token
// when the menu closes and while the editor is mounted.
using ValidatePinnedInlineTabRename = bool (*)(void*,
                                               uint64_t token,
                                               uint64_t row_ticket);
using BindPinnedInlineTabRename = bool (*)(HWND,
                                           InlineTabRenameCallbacks,
                                           ValidatePinnedInlineTabRename);
inline constexpr char kBindPinnedInlineTabRenameSymbol[] =
    "AvenBindPinnedInlineTabRename1";

// Borrowed UTF-16; copy synchronously before any further rename callback.
using PinnedInlineRenameText = const wchar_t* (*)(void*, uint64_t token);
using BindPinnedInlineTabRenameText = bool (*)(HWND,
                                               InlineTabRenameCallbacks,
                                               ValidatePinnedInlineTabRename,
                                               PinnedInlineRenameText);
inline constexpr char kBindPinnedInlineTabRenameTextSymbol[] =
    "AvenBindPinnedInlineTabRename2";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_
