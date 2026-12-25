#ifndef AVEN_DESKTOP_CHROMIUM_PAGE_SCREENSHOT_H_
#define AVEN_DESKTOP_CHROMIUM_PAGE_SCREENSHOT_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <string>
#include <utility>

#include "base/functional/bind.h"
#include "base/strings/stringprintf.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/bind_post_task.h"
#include "base/time/time.h"
#include "base/values.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "chrome/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "ui/gfx/geometry/rect_conversions.h"
#include "ui/gfx/geometry/rect_f.h"
#include "ui/gfx/geometry/size.h"

namespace aven::screenshot {

inline bool Allowed(content::WebContents& page) {
  const auto disabled = [](const PrefService* service) {
    return service && service->FindPreference(prefs::kDisableScreenshots) &&
           service->GetBoolean(prefs::kDisableScreenshots);
  };
  if (!g_browser_process || page.IsBeingDestroyed() || page.IsCrashed())
    return false;
  auto* profile = Profile::FromBrowserContext(page.GetBrowserContext());
  return profile && !disabled(g_browser_process->local_state()) &&
         !disabled(profile->GetPrefs());
}

// Bound the compositor request before allocating pixels, including when
// fractional display scaling would otherwise round up beyond the limit.
inline gfx::Size OutputSize(gfx::Size source, float scale, bool preview) {
  if (source.IsEmpty() || !std::isfinite(scale) || scale <= 0)
    return {};
  const gfx::Size limit = preview ? gfx::Size(480, 320) : gfx::Size(4096, 4096);
  scale = std::min({scale, float(limit.width()) / source.width(),
                    float(limit.height()) / source.height()});
  auto output = gfx::ScaleToCeiledSize(source, scale);
  output.SetToMin(limit);
  return output;
}

using Element = std::array<double, 4>;

// Preserve the double-precision origin until after projection. Rounding a
// normalized coordinate to float first can add a pixel at integral edges.
inline gfx::RectF ProjectRegion(Element region, gfx::Size viewport) {
  const auto [x, y, width, height] = region;
  if (!(x >= 0 && y >= 0 && width > 0 && height > 0 && x + width <= 1 &&
        y + height <= 1))
    return {};
  return gfx::RectF(x * viewport.width(), y * viewport.height(),
                    width * viewport.width(), height * viewport.height());
}

inline void CopySurface(content::WebContents& page,
                        Element region,
                        bool preview,
                        base::OnceCallback<void(SkBitmap)> done) {
  auto* view = page.GetRenderWidgetHostView();
  auto* frame = page.GetPrimaryMainFrame();
  if (!Allowed(page) || !frame || !view || !view->IsSurfaceAvailableForCopy())
    return std::move(done).Run(SkBitmap());
  const auto viewport = view->GetViewBounds().size();
  auto source = gfx::ToEnclosingRect(ProjectRegion(region, viewport));
  source.Intersect(gfx::Rect(viewport));
  const auto size =
      OutputSize(source.size(), view->GetDeviceScaleFactor(), preview);
  if (size.IsEmpty())
    return std::move(done).Run(SkBitmap());
  view->CopyFromSurface(
      source, size, base::Seconds(3),
      base::BindPostTaskToCurrentDefault(base::BindOnce(
          [](base::WeakPtr<content::WebContents> page,
             content::WeakDocumentPtr document, gfx::Size size,
             base::OnceCallback<void(SkBitmap)> done,
             const content::CopyFromSurfaceResult& result) {
            auto* frame = document.AsRenderFrameHostIfValid();
            if (!page || !frame || frame != page->GetPrimaryMainFrame() ||
                !Allowed(*page) || !result || result->bitmap.drawsNothing() ||
                result->bitmap.width() != size.width() ||
                result->bitmap.height() != size.height())
              return std::move(done).Run(SkBitmap());
            std::move(done).Run(result->bitmap);
          },
          page.GetWeakPtr(), frame->GetWeakDocumentPtr(), size,
          std::move(done))));
}

// Query only the primary document in an isolated world. Return the visible
// portion of an element in the same unit coordinates as CopySurface.
inline void ProbeElement(content::WebContents& page,
                         double x,
                         double y,
                         base::OnceCallback<void(Element)> done) {
  auto* frame = page.GetPrimaryMainFrame();
  if (!frame || !Allowed(page) ||
      !page.GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      !(x >= 0 && x <= 1 && y >= 0 && y <= 1))
    return std::move(done).Run(Element{});
  const auto script = base::StringPrintf(R"JS(
    (() => {
      const w = innerWidth, h = innerHeight;
      const node = document.elementFromPoint(%.9f * w, %.9f * h);
      if (!node || node === document.body || node === document.documentElement)
        return null;
      const r = node.getBoundingClientRect();
      return [Math.max(0, r.left) / w, Math.max(0, r.top) / h,
              Math.min(w, r.right) / w, Math.min(h, r.bottom) / h];
    })()
    )JS",
                                         x, y);
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script),
      base::BindOnce(
          [](base::WeakPtr<content::WebContents> page,
             content::WeakDocumentPtr document,
             base::OnceCallback<void(Element)> done, base::Value value) {
            auto* frame = document.AsRenderFrameHostIfValid();
            const auto* rect = value.GetIfList();
            if (!page || !frame || frame != page->GetPrimaryMainFrame() ||
                !Allowed(*page) || !rect || rect->size() != 4 ||
                !std::ranges::all_of(*rect, [](const base::Value& component) {
                  const auto number = component.GetIfDouble();
                  return number && *number >= 0 && *number <= 1;
                }))
              return std::move(done).Run(Element{});
            const double left = (*rect)[0].GetDouble(),
                         top = (*rect)[1].GetDouble();
            const double width = (*rect)[2].GetDouble() - left;
            const double height = (*rect)[3].GetDouble() - top;
            std::move(done).Run(width > 0 && height > 0
                                    ? Element{left, top, width, height}
                                    : Element{});
          },
          page.GetWeakPtr(), frame->GetWeakDocumentPtr(), std::move(done)),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

// Return only a bounded structural selector. The browser validates it again
// before preview or storage. Never activate or edit the underlying element.
inline void ProbeSiteElement(content::WebContents& page,
                             double x,
                             double y,
                             base::OnceCallback<void(std::string)> done) {
  auto* frame = page.GetPrimaryMainFrame();
  if (!frame || !Allowed(page) ||
      !page.GetLastCommittedURL().SchemeIsHTTPOrHTTPS() ||
      !(x >= 0 && x <= 1 && y >= 0 && y <= 1))
    return std::move(done).Run(std::string());
  const auto script = base::StringPrintf(R"JS(
    (() => {
      const at = document.elementFromPoint(%.9f * innerWidth, %.9f * innerHeight);
      if (!at || !document.body || at === document.body) return null;
      const parts = [];
      for (let node = at; node !== document.body; node = node.parentElement) {
        const parent = node.parentElement, tag = node.localName;
        if (!parent || parts.length >= 20 || !/^[a-z][a-z0-9-]{0,39}$/.test(tag))
          return null;
        const siblings = parent.children;
        if (siblings.length > 99999) return null;
        const index = Array.prototype.indexOf.call(siblings, node);
        parts.unshift(tag + ':nth-child(' + (index + 1) +
                      '):nth-last-child(' + (siblings.length - index) + ')');
      }
      const selector = 'body>' + parts.join('>');
      return selector.length <= 1024 && document.querySelector(selector) === at
          ? selector : null;
    })()
    )JS",
                                         x, y);
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script),
      base::BindOnce(
          [](content::WeakDocumentPtr document,
             base::OnceCallback<void(std::string)> done, base::Value value) {
            auto* frame = document.AsRenderFrameHostIfValid();
            const auto* path = value.GetIfString();
            std::move(done).Run(frame && frame->IsActive() && path &&
                                        path->size() <= 1024
                                    ? *path
                                    : std::string());
          },
          frame->GetWeakDocumentPtr(), std::move(done)),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

}  // namespace aven::screenshot
#endif
