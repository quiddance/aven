#ifndef AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_KIND_H_
#define AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_KIND_H_

namespace aven {
enum class WebPromptKind {
  kAlert,
  kConfirm,
  kText,
  kServer,
  kProxy,
  kExternal
};
}  // namespace aven

#endif  // AVEN_DESKTOP_CHROMIUM_WEB_PROMPT_KIND_H_
