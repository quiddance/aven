#ifndef AVEN_WINDOWS_CHROMIUM_DEBUGGING_CONNECTION_H_
#define AVEN_WINDOWS_CHROMIUM_DEBUGGING_CONNECTION_H_

#include "content/public/browser/devtools_manager_delegate.h"

namespace aven {

bool IsRegularDebuggingPage(content::WebContents* page);
void RequestDebuggingConnection(
    content::DevToolsManagerDelegate::AcceptCallback callback);
void DebuggingClientsChanged(size_t count);

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_DEBUGGING_CONNECTION_H_
