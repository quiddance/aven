#ifndef AVEN_LINUX_PROTOTYPE_AVEN_VIEW_H_
#define AVEN_LINUX_PROTOTYPE_AVEN_VIEW_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <string>

#include "appearance.h"
#include "browser_background.h"
#include "space_icon.h"
#include "include/views/cef_browser_view.h"
#include "include/views/cef_fill_layout.h"
#include "include/views/cef_label_button.h"
#include "include/views/cef_overlay_controller.h"
#include "include/views/cef_panel.h"
#include "include/views/cef_panel_delegate.h"
#include "include/views/cef_textfield.h"
#include "include/views/cef_window.h"

namespace aven::linux_ui {

namespace appearance = desktop::appearance;

inline constexpr char kSearchOrEnterURL[] = "Search or Enter URL…";
inline constexpr char kAddTabToSplitPrompt[] = "Add a Tab to Split View…";

inline void StyleButton(CefRefPtr<CefLabelButton> button,
                        cef_color_t background,
                        cef_color_t foreground,
                        cef_color_t disabled) {
  button->SetBackgroundColor(background);
  button->SetEnabledTextColors(foreground);
  button->SetTextColor(CEF_BUTTON_STATE_DISABLED, disabled);
}

// Owns mounting and visibility. Selection never transfers or recreates a
// Chromium page.
class PageHost {
 public:
  void Mount(CefRefPtr<CefPanel> container,
             CefRefPtr<CefPanelDelegate> layout_delegate,
             int pages_id) {
    view_ = CefPanel::CreatePanel(nullptr);
    view_->SetToFillLayout();
    pages_ = CefPanel::CreatePanel(layout_delegate);
    pages_->SetID(pages_id);
    view_->AddChildView(pages_);
    for (auto& edge : outline_) {
      edge = CefPanel::CreatePanel(nullptr);
      edge->SetVisible(false);
      pages_->AddChildView(edge);
    }
    container->AddChildView(view_);
  }

  CefRefPtr<CefPanel> view() const { return view_; }

  CefSize size() const { return pages_->GetSize(); }

  void SetBackgroundColor(cef_color_t color) {
    view_->SetBackgroundColor(color);
    pages_->SetBackgroundColor(color);
  }

  CefRect InsetPane(CefRect bounds, bool selected, cef_color_t color) {
    constexpr int kStroke = 2;
    const bool show = bounds.width > 2 * kStroke && bounds.height > 2 * kStroke;
    const std::array<CefRect, 4> edges = {
        CefRect(bounds.x, bounds.y, bounds.width, kStroke),
        CefRect(bounds.x, bounds.y + bounds.height - kStroke, bounds.width,
                kStroke),
        CefRect(bounds.x, bounds.y + kStroke, kStroke,
                bounds.height - 2 * kStroke),
        CefRect(bounds.x + bounds.width - kStroke, bounds.y + kStroke, kStroke,
                bounds.height - 2 * kStroke),
    };
    for (size_t index = 0; index < outline_.size(); ++index) {
      auto& edge = outline_[index];
      if (show && selected) {
        edge->SetVisible(true);
        edge->SetBackgroundColor(color);
        edge->SetBounds(edges[index]);
      }
    }
    if (show) {
      bounds.x += kStroke;
      bounds.y += kStroke;
      bounds.width -= 2 * kStroke;
      bounds.height -= 2 * kStroke;
    }
    return bounds;
  }

  void HideOutline() {
    for (auto& edge : outline_)
      edge->SetVisible(false);
  }

  void Add(CefRefPtr<CefBrowserView> page) { pages_->AddChildView(page); }

  bool Contains(CefRefPtr<CefBrowserView> page) const {
    const auto parent = page->GetParentView();
    return parent && pages_ && parent->IsSame(pages_);
  }

  void AddPlaceholder(CefRefPtr<CefLabelButton> placeholder) {
    pages_->AddChildView(placeholder);
  }

  void Remove(CefRefPtr<CefBrowserView> page) {
    if (page && page->IsAttached())
      pages_->RemoveChildView(page);
  }

 private:
  CefRefPtr<CefPanel> view_;
  CefRefPtr<CefPanel> pages_;
  std::array<CefRefPtr<CefPanel>, 4> outline_;
};

struct CommandBar {
  CefRefPtr<CefPanel> scrim;
  CefRefPtr<CefPanel> panel;
  CefRefPtr<CefLabelButton> dismiss;
  CefRefPtr<CefTextfield> input;
  CefRefPtr<CefLabelButton> result;
  CefRefPtr<CefOverlayController> scrim_overlay;
  CefRefPtr<CefOverlayController> overlay;

  void Layout(int width, int height, size_t row_count = 1) {
    const int panel_width = std::lround(appearance::CommandBarWidth(width));
    const int results =
        std::lround(appearance::CommandBarResultsHeight(height, row_count));
    scrim_overlay->SetBounds({0, 0, width, height});
    overlay->SetBounds(
        {(width - panel_width) / 2,
         static_cast<int>(std::lround(appearance::CommandBarTopInset(height))),
         panel_width, appearance::kCommandBarInputHeight + results});
    LayoutContents(panel_width);
  }

  void LayoutContents(int width) {
    input->SetBounds({13, 12, std::max(0, width - 26), 40});
    result->SetBounds({8, appearance::kCommandBarInputHeight + 8,
                       std::max(0, width - 16),
                       appearance::kCommandBarRowHeight});
  }

  void Present(bool show) {
    scrim_overlay->SetVisible(show);
    overlay->SetVisible(show);
  }

  void Apply(const BrowserBackground& background) {
    const auto shade = CefColorSetARGB(
        std::lround(255 * appearance::kCommandBarScrimOpacity), 0, 0, 0);
    scrim->SetBackgroundColor(0);
    dismiss->SetBackgroundColor(shade);
    panel->SetBackgroundColor(background.command_bar);
    StyleButton(result,
                Blend(background.command_bar, background.foreground, 0.11),
                background.foreground, background.secondary);
  }
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_AVEN_VIEW_H_
