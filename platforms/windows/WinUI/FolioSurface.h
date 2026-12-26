#ifndef AVEN_WINDOWS_WINUI_FOLIO_SURFACE_H_
#define AVEN_WINDOWS_WINUI_FOLIO_SURFACE_H_

#include <windows.h>

#include "../../desktop/prototype/folio_core_bridge.h"

namespace aven::winui {

// The pane and its dedicated child HWND outlive this binding. The UI thread
// destroys it before WM_NCDESTROY, workspace deactivation or pane close.
class FolioSurface {
 public:
  FolioSurface(AvenCoreFolio pane, HWND window)
      : pane_(pane), window_(window) {}
  ~FolioSurface() { aven_core_folio_detach(pane_); }
  FolioSurface(const FolioSurface&) = delete;
  FolioSurface& operator=(const FolioSurface&) = delete;

  bool Paint() {
    scale_ = 0;
    RECT bounds{};
    if (!window_ ||
        GetWindowThreadProcessId(window_, nullptr) != GetCurrentThreadId() ||
        !(GetWindowLongPtrW(window_, GWL_STYLE) & WS_CHILD) ||
        !GetClientRect(window_, &bounds) || bounds.right < 2 ||
        bounds.bottom < 2 || bounds.right > UINT16_MAX ||
        bounds.bottom > UINT16_MAX) {
      aven_core_folio_detach(pane_);
      return false;
    }
    const auto instance =
        reinterpret_cast<HINSTANCE>(GetWindowLongPtrW(window_, GWLP_HINSTANCE));
    const double scale = GetDpiForWindow(window_) / 96.0;
    if (!instance || !scale ||
        aven_core_folio_paint_windows(
            pane_, instance, window_, static_cast<uint16_t>(bounds.right),
            static_cast<uint16_t>(bounds.bottom), scale) != 1) {
      aven_core_folio_detach(pane_);
      return false;
    }
    scale_ = scale;
    return true;
  }

  // Physical client coordinates use the same scale as the last paint.
  uint32_t Pointer(FolioEvent event, double x, double y, double factor = 1) {
    if (!scale_ || GetDpiForWindow(window_) / 96.0 != scale_)
      return 0;
    return aven_core_folio_edit(pane_, event, x / scale_, y / scale_, factor,
                                nullptr, 0);
  }

 private:
  const AvenCoreFolio pane_;
  const HWND window_;
  double scale_ = 0;
};

}  // namespace aven::winui
#endif
