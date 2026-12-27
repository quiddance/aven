#ifndef AVEN_WINDOWS_CHROMIUM_SHORTCUT_PAGE_ACTIONS_H_
#define AVEN_WINDOWS_CHROMIUM_SHORTCUT_PAGE_ACTIONS_H_

#include <string_view>
#include "aven_desktop/aven_pdf.h"
#include "aven_desktop/pinned_save_page.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "private_devtools.h"
#include "chrome/browser/devtools/devtools_toggle_action.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/printing/print_preview_dialog_controller.h"
#include "chrome/browser/printing/print_view_manager.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/ui/select_file_policy/chrome_select_file_policy.h"
#include "chrome/browser/ui/tab_contents/core_tab_helper.h"
#include "chrome/common/content_restriction.h"
#include "chrome/common/pref_names.h"
#include "components/policy/core/common/policy_pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/web_modal/web_contents_modal_dialog_manager.h"
#include "content/public/common/url_utils.h"
#include "chrome/browser/profiles/profile.h"
#include "components/zoom/page_zoom.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/page_zoom.h"

namespace aven::windows {
// These embedded WebContents do not have a BrowserWindowInterface for
// chrome::CanSavePage/CanPrint. Respect the same policy and document gates.
inline bool IsCurrentOutputDocument(content::WebContents& page) {
  auto* frame = page.GetPrimaryMainFrame();
  return frame && !frame->IsErrorDocument() &&
         !page.GetController().GetPendingEntry() &&
         page.GetVisibleURL() == page.GetLastCommittedURL();
}

inline bool CanExportPage(content::WebContents& page, bool print) {
  if (!IsCurrentOutputDocument(page))
    return false;
  auto* profile = Profile::FromBrowserContext(page.GetBrowserContext());
  auto* prefs_service = profile ? profile->GetPrefs() : nullptr;
  auto* tab = CoreTabHelper::FromWebContents(&page);
  auto* modal =
      web_modal::WebContentsModalDialogManager::FromWebContents(&page);
  if (!prefs_service || (modal && modal->IsDialogActive()) ||
      (tab && (tab->content_restrictions() &
               (print ? CONTENT_RESTRICTION_PRINT : CONTENT_RESTRICTION_SAVE))))
    return false;
  if (print)
    return prefs_service->GetBoolean(prefs::kPrintingEnabled) &&
           printing::PrintPreviewDialogController::GetInstance();
  auto* local = g_browser_process ? g_browser_process->local_state() : nullptr;
  return (page.IsSavable() || ActivePdf(&page)) && local &&
         ChromeSelectFilePolicy(&page).CanOpenSelectFileDialog() &&
         (!profile->IsOffTheRecord() || IsPinnedPrivateDownloads(profile)) &&
         prefs_service->GetInteger(
             policy::policy_prefs::kDownloadRestrictions) !=
             static_cast<int>(policy::DownloadRestriction::ALL_FILES) &&
         content::IsSavableURL(page.GetLastCommittedURL());
}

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
    if (!IsCurrentOutputDocument(page) || !navigation.CanViewSource() ||
        !page.GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
        page.GetBrowserContext()->IsOffTheRecord() ||
        !DevToolsWindow::AllowDevToolsFor(
            Profile::FromBrowserContext(page.GetBrowserContext()), &page))
      return false;
    page.GetPrimaryMainFrame()->ViewSource();
  } else if (command == "savePage") {
    if (auto* viewer = ActivePdf(&page))
      return CanExportPage(page, false) && viewer->Send("download");
    return PinnedSavePage::Start(page, [](content::WebContents& current) {
      return CanExportPage(current, false);
    });
  } else if (command == "printPage") {
    if (!CanExportPage(page, true))
      return false;
    if (!printing::PrintViewManager::FromWebContents(&page))
      printing::InitializePrintingForWebContents(&page);
    if (ActivePdf(&page)) {
      // Let Chromium select the PDF plugin frame, not its embedding page.
      printing::StartBasicPrint(&page);
      return true;
    }
    auto* const manager = printing::PrintViewManager::FromWebContents(&page);
    return manager && manager->BasicPrint(page.GetPrimaryMainFrame());
  } else if (command == "zoomIn" || command == "zoomOut" ||
             command == "resetZoom") {
    if (auto* viewer = ActivePdf(&page)) {
      if (!IsCurrentOutputDocument(page))
        return false;
      if (command == "resetZoom")
        return viewer->Send("zoom", 100);
      return viewer->Send(command == "zoomIn" ? "in" : "out");
    }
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
