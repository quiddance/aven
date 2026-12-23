#ifndef AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_TEXT_H_
#define AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_TEXT_H_

#include <string>

#include "ui/gfx/text_elider.h"

namespace aven {

// Match Chromium's tab-modal bounds before crossing a native UI boundary.
struct WebPromptText {
  WebPromptText(const std::u16string& message, const std::u16string& initial) {
    gfx::ElideRectangleString(message, 24, 80, false, &body);
    gfx::ElideString(initial, 2000, &response);
  }

  std::u16string body;
  std::u16string response;
};

}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_TEXT_H_
