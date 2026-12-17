#ifndef AVEN_WINDOWS_CHROMIUM_SHORTCUT_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_CHROMIUM_SHORTCUT_PAGE_ACTIONS_H_

#include <string_view>
#include "private_devtools.h"
#include "chrome/browser/devtools/devtools_toggle_action.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/printing/print_view_manager.h"
#include "chrome/browser/profiles/profile.h"
#include "components/zoom/page_zoom.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/page_zoom.h"

namespace aven::windows {
// Admission, exact selected-page/document identity, scope and actual focus are
// checked by the owning window/controller immediately before this call.
inline bool PerformShortcutPageAction(content::WebContents& page,
                                      std::string_view command) {
  if (page.IsBeingDestroyed() || page.IsCrashed() ||
      !page.GetPrimaryMainFrame() ||
      !page.GetPrimaryMainFrame()->IsRenderFrameLive())
    return false;
  auto& navigation = page.GetController();
  if (command == "back") {
    if (navigation.CanGoBack())
      navigation.GoBack();
  } else if (command == "forward") {
    if (navigation.CanGoForward())
      navigation.GoForward();
  } else if (command == "reload")
    navigation.Reload(content::ReloadType::NORMAL, true);
  else if (command == "forceReload")
    navigation.Reload(content::ReloadType::BYPASSING_CACHE, true);
  else if (command == "stop")
    page.Stop();
  else if (command == "undo")
    page.Undo();
  else if (command == "redo")
    page.Redo();
  else if (command == "cut")
    page.Cut();
  else if (command == "copy")
    page.Copy();
  else if (command == "paste")
    page.Paste();
  else if (command == "pasteMatchingStyle")
    page.PasteAndMatchStyle();
  else if (command == "selectAll")
    page.SelectAll();
  else if (command == "viewSource") {
    if (!navigation.CanViewSource() ||
        !DevToolsWindow::AllowDevToolsFor(
            Profile::FromBrowserContext(page.GetBrowserContext()), &page))
      return false;
    page.GetPrimaryMainFrame()->ViewSource();
  } else if (command == "savePage")
    page.OnSavePage();
  else if (command == "printPage") {
    auto* const manager = printing::PrintViewManager::FromWebContents(&page);
    return manager && manager->BasicPrint(page.GetPrimaryMainFrame());
  } else if (command == "zoomIn" || command == "zoomOut" ||
             command == "resetZoom") {
    auto* controller = zoom::ZoomController::FromWebContents(&page);
    if (!controller) {
      controller = zoom::ZoomController::CreateForWebContents(&page);
      controller->SetShowsNotificationBubble(false);
    }
    if (controller->zoom_mode() != zoom::ZoomController::ZOOM_MODE_DEFAULT &&
        controller->zoom_mode() != zoom::ZoomController::ZOOM_MODE_ISOLATED)
      return false;
    zoom::PageZoom::Zoom(&page, command == "zoomIn" ? content::PAGE_ZOOM_IN
                                : command == "zoomOut"
                                    ? content::PAGE_ZOOM_OUT
                                    : content::PAGE_ZOOM_RESET);
  } else if (command == "developerTools" || command == "console" ||
             command == "inspectElements") {
    if (!DevToolsWindow::AllowDevToolsFor(
            Profile::FromBrowserContext(page.GetBrowserContext()), &page))
      return false;
    const auto action =
        command == "console" ? DevToolsToggleAction::ShowConsolePanel()
        : command == "inspectElements" ? DevToolsToggleAction::Inspect()
                                       : DevToolsToggleAction::Show();
    if (Profile::FromBrowserContext(page.GetBrowserContext())->IsOffTheRecord())
      return OpenPrivateDevTools(page, action);
    DevToolsWindow::OpenDevToolsWindow(
        &page, action, DevToolsOpenedByAction::kMainMenuOrMainShortcut);
  } else
    return false;
  return true;
}
}  // namespace aven::windows
#endif
