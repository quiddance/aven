#ifndef AVEN_WINDOWS_CHROMIUM_PAGE_LOADING_BADGE_H_
#define AVEN_WINDOWS_CHROMIUM_PAGE_LOADING_BADGE_H_

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>

#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/i18n/number_formatting.h"
#include "base/scoped_observation.h"
#include "base/timer/timer.h"
#include "cc/paint/paint_canvas.h"
#include "cc/paint/paint_flags.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/compositor/layer.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/canvas.h"
#include "ui/gfx/font_list.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/view_class_properties.h"
#include "ui/views/view_observer.h"

namespace aven {

// Times are milliseconds relative to the current visible load. An estimate of
// one can precede DidStopLoading, so it still needs an indeterminate ring.
struct LoadingArc {
  std::optional<double> fraction;
  double from = 0;
  double start = 0;

  double Sweep(double now) const {
    if (!fraction)
      return 0.28;
    const double remaining = 1 - std::clamp((now - start) / 160, 0.0, 1.0);
    return *fraction + (from - *fraction) * remaining * remaining;
  }

  void Update(double value, double now, bool motion) {
    if (!(value > 0 && value < 1)) {
      fraction.reset();
      return;
    }
    if (motion && fraction == value)
      return;
    from = motion && fraction ? Sweep(now) : value;
    start = now;
    fraction = value;
  }

  double Angle(double now, bool motion) const {
    return -90 +
           (!fraction && motion ? std::fmod(now, 1100.0) * 360 / 1100 : 0);
  }

  bool Moving(double now, bool motion) const {
    return motion && (!fraction || (from != *fraction && now - start < 160));
  }
};

// The view belongs to the pane, not the tab. WebView can detach and replace
// its contents during a split change, a preview promotion or a tab switch.
class PageLoadingBadge final : public views::View,
                               private views::ViewObserver,
                               private content::WebContentsObserver {
  METADATA_HEADER(PageLoadingBadge, views::View)

 public:
  static void Install(views::WebView& web, bool pane = false);

  PageLoadingBadge();
  ~PageLoadingBadge() override;

 private:
  void Attach(views::WebView* web);

  void Detach(views::WebView*);

  void OnViewIsDeleting(views::View*) override;
  void OnViewBoundsChanged(views::View*) override;
  void OnViewVisibilityChanged(views::View*, views::View*, bool) override;

  void WebContentsDestroyed() override;
  void DidStartLoading() override;
  void DidStopLoading() override;
  void LoadProgressChanged(double) override;
  void OnVisibilityChanged(content::Visibility) override;
  void DidStartNavigation(content::NavigationHandle* navigation) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override;

  void Hide();

  double Elapsed() const;

  void Refresh();

  void Tick();

  void OnThemeChanged() override;

  void OnPaint(gfx::Canvas* canvas) override;

  base::ScopedObservation<views::WebView, views::ViewObserver> host_{this};
  base::CallbackListSubscription attached_, detached_;
  base::RepeatingTimer tick_;
  base::TimeTicks started_;
  LoadingArc arc_;
  int64_t navigating_ = 0;
  bool motion_ = false;
  bool pane_ = false;
  std::u16string message_;
};

}  // namespace aven

#endif  // AVEN_WINDOWS_CHROMIUM_PAGE_LOADING_BADGE_H_
