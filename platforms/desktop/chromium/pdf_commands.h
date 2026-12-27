#ifndef AVEN_DESKTOP_CHROMIUM_PDF_COMMANDS_H_
#define AVEN_DESKTOP_CHROMIUM_PDF_COMMANDS_H_

#include <memory>
#include <string>
#include <utility>

#include "chrome/browser/profiles/profile.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/event_router.h"
#include "extensions/browser/extension_event_histogram_value.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/common/constants.h"

namespace aven::pdf_viewer {

inline bool Available(Profile* profile) {
  auto* registry =
      profile ? extensions::ExtensionRegistry::Get(profile) : nullptr;
  return registry && registry->enabled_extensions().Contains(
                         extension_misc::kPdfExtensionId);
}

// The extension is profile-wide. Its listener checks the browser-issued
// stream URL, including for save, before acting on a viewer command.
inline bool Send(content::WebContents& page,
                 const std::string& stream,
                 const std::string& command,
                 int value) {
  auto* context = page.GetBrowserContext();
  auto* router = extensions::EventRouter::Get(context);
  if (!router || stream.empty() || page.IsBeingDestroyed() || page.IsCrashed())
    return false;
  const bool save = command == "download";
  auto args = base::MakeRefCounted<extensions::EventArgs>();
  args->data.Append(stream);
  if (!save) {
    args->data.Append("");
    args->data.Append(command);
    args->data.Append(value);
  }
  auto event = std::make_unique<extensions::Event>(
      save ? extensions::events::PDF_VIEWER_PRIVATE_ON_SAVE
           : extensions::events::PDF_VIEWER_PRIVATE_ON_SHOULD_UPDATE_VIEWPORT,
      save ? "pdfViewerPrivate.onSave"
           : "pdfViewerPrivate.onShouldUpdateViewport",
      std::move(args), context);
  if (save)
    event->user_gesture = extensions::EventRouter::UserGestureState::kEnabled;
  router->DispatchEventToExtension(extension_misc::kPdfExtensionId,
                                   std::move(event));
  return true;
}

}  // namespace aven::pdf_viewer

#endif
