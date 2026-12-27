#ifndef AVEN_WINDOWS_CHROMIUM_AVEN_PDF_H_
#define AVEN_WINDOWS_CHROMIUM_AVEN_PDF_H_

#include <memory>
#include <string>
#include <utility>

#include "aven_desktop/pdf_bridge.h"
#include "aven_desktop/pdf_commands.h"
#include "base/functional/callback.h"
#include "base/supports_user_data.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "content/public/browser/web_contents_observer.h"

namespace aven::windows {

// Only regular Aven tabs with a native toolbar opt in. A transfer rebinds
// the weak owner without replacing the renderer or losing its viewport.
class PdfDocument final : public base::SupportsUserData::Data,
                          private content::WebContentsObserver {
 public:
  static PdfDocument* Get(content::WebContents* page) {
    return page ? static_cast<PdfDocument*>(page->GetUserData(&key_)) : nullptr;
  }

  static void Attach(content::WebContents* page,
                     base::RepeatingClosure changed) {
    if (!Get(page))
      page->SetUserData(&key_, std::make_unique<PdfDocument>(page));
    Get(page)->changed_ = std::move(changed);
  }

  explicit PdfDocument(content::WebContents* page)
      : WebContentsObserver(page) {}

  bool Available() const {
    if (!changed_ || changed_.IsCancelled() || !web_contents() ||
        web_contents()->IsBeingDestroyed())
      return false;
    auto* profile =
        Profile::FromBrowserContext(web_contents()->GetBrowserContext());
    return profile && profile->IsRegularProfile() &&
           !profile->IsOffTheRecord() &&
           !profile->GetPrefs()->GetBoolean(
               prefs::kPluginsAlwaysOpenPdfExternally) &&
           pdf_viewer::Available(profile);
  }

  void Update(const std::string& stream,
              int page,
              int count,
              int zoom,
              bool sidebar) {
    if (stream.empty() || page <= 0 || page > count || zoom <= 0)
      return;
    // Browser UI thread only. A menu opened for one stream must not act on
    // its replacement, even after a same-URL reload.
    static uint64_t next = 0;
    if (stream_ != stream) {
      stream_ = stream;
      display_.document = ++next;
    }
    display_.page = page;
    display_.count = count;
    display_.zoom = zoom;
    display_.sidebar = sidebar;
    changed_.Run();
  }

  const PdfDisplay& display() const { return display_; }

  bool Send(const std::string& command, int value = 0) const {
    return Available() && display_.document &&
           pdf_viewer::Send(*web_contents(), stream_, command, value);
  }

 private:
  void PrimaryPageChanged(content::Page&) override { Clear(); }

  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override {
    Clear();
  }

  void Clear() {
    if (!display_.document)
      return;
    stream_.clear();
    display_ = {};
    changed_.Run();
  }

  inline static int key_ = 0;
  base::RepeatingClosure changed_;
  std::string stream_;
  PdfDisplay display_;
};

inline PdfDocument* ActivePdf(content::WebContents* page) {
  auto* viewer = PdfDocument::Get(page);
  return viewer && viewer->display().document ? viewer : nullptr;
}

}  // namespace aven::windows

// Shared viewer patch hooks. The original request and extension stream are
// owned by Chromium. A browsing tab never supplies a local preview filename.
inline bool AvenUsePDFViewer(content::WebContents* page) {
  auto* viewer = aven::windows::PdfDocument::Get(page);
  return viewer && viewer->Available();
}

inline std::string AvenPDFDownloadName(content::WebContents*) {
  return {};
}

inline void AvenUpdatePDFController(content::WebContents* page,
                                    const std::string& stream,
                                    int current,
                                    int count,
                                    int zoom,
                                    bool sidebar,
                                    const std::string&) {
  if (auto* viewer = aven::windows::PdfDocument::Get(page))
    viewer->Update(stream, current, count, zoom, sidebar);
}

#endif
