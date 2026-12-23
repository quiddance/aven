#ifndef AVEN_WINDOWS_CHROMIUM_WEB_PROMPT_BRIDGE_H_
#define AVEN_WINDOWS_CHROMIUM_WEB_PROMPT_BRIDGE_H_

#include <windows.h>
#include <cstdint>

#if __has_include("web_prompt_kind.h")
#include "web_prompt_kind.h"
#else
#include "../../desktop/chromium/web_prompt_kind.h"
#endif

namespace aven {

struct WebPromptDisplay {
  WebPromptKind kind;
  const wchar_t* origin;
  const wchar_t* message;
  const wchar_t* initial;
  uint32_t message_length;
  uint32_t initial_length;
};

// Strings are borrowed only for the duration of the call. A null display
// dismisses just the matching window, presentation and request.
// Lengths count UTF-16 code units, including any embedded NULs.
using WebPromptReply = void (*)(void* context,
                                uint64_t id,
                                bool approved,
                                const wchar_t* input,
                                uint32_t input_length,
                                const wchar_t* password,
                                uint32_t password_length);
using SetWebPrompt =
    bool (*)(HWND, void*, uint64_t, const WebPromptDisplay*, WebPromptReply);
inline constexpr char kSetWebPromptSymbol[] = "AvenSetWebPrompt1";

}  // namespace aven
#endif  // AVEN_WINDOWS_CHROMIUM_WEB_PROMPT_BRIDGE_H_
