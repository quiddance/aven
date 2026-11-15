#ifndef AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_

#include <stdint.h>
#include <windows.h>

namespace aven {

enum class InlineTabRenameResult : uint32_t { kDone, kStale, kRetry };

struct InlineTabRenameCallbacks {
  void* context;
  uint64_t (*begin)(void*, const char* tab, const wchar_t* displayed_title);
  // A null title cancels the edit. Only a retry keeps the token alive.
  InlineTabRenameResult (*finish)(void*, uint64_t token, const wchar_t* title);
};

using BindInlineTabRename = void (*)(HWND, InlineTabRenameCallbacks);
inline constexpr char kBindInlineTabRenameSymbol[] = "AvenBindInlineTabRename1";

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_INLINE_TAB_RENAME_BRIDGE_H_
