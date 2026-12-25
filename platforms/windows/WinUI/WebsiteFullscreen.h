#ifndef AVEN_WINDOWS_WINUI_WEBSITE_FULLSCREEN_H_
#define AVEN_WINDOWS_WINUI_WEBSITE_FULLSCREEN_H_

#include <limits>
#include <memory>
#include <utility>
#include <winrt/Microsoft.UI.Input.h>
#include <winrt/Microsoft.UI.Windowing.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>

#include "../chromium/website_fullscreen_bridge.h"
#include "SidebarStyle.h"

namespace aven::winui {

// A presenter change can synchronously resize the site, deactivate it or
// release the original page. Publish ownership before changing the window and
// invalidate callbacks before touching the presenter on the way out.
class WebsitePresentation {
  using Event = WebsiteFullscreenEvent;
  using AppWindow = Microsoft::UI::Windowing::AppWindow;
  using Kind = Microsoft::UI::Windowing::AppWindowPresenterKind;
  using Popup = Controls::Primitives::Popup;

  struct Session {
    ShortcutRouteKey key;
    uint64_t serial;
    decltype(WebsiteFullscreenDisplay::exit) exit;
    AppWindow window{nullptr};
    Microsoft::UI::Windowing::AppWindowPresenter previous{nullptr};
    Popup popup{nullptr};
    Button button{nullptr};
    TextBlock text{nullptr};
    Grid chrome{nullptr};
    bool changing = true;

    bool Visible() const {
      return popup && popup.IsOpen() && !popup.IsConstrainedToRootBounds();
    }

    void RequestExit() {
      if (auto action = std::exchange(exit, nullptr))
        action(key, serial);
    }

    bool Refresh(const wchar_t* origin = nullptr) {
      if (!exit || !window || !IsWindow(key.window) || IsIconic(key.window) ||
          !IsWindowVisible(key.window) ||
          window.Presenter().Kind() != Kind::FullScreen)
        return false;
      auto root = chrome.XamlRoot();
      if (!root || root.Size().Width < 180 || root.Size().Height < 70)
        return false;
      if (origin) {
        if (!*origin)
          return false;
        const auto cue = hstring(origin) + L"   ·   Exit Full Screen (Esc)";
        text.Text(cue);
        Name(button, cue);
        Automation::AutomationProperties::SetAcceleratorKey(button, L"Esc");
      }
      // Keep the entire security origin visible, including long host names.
      const float width = root.Size().Width - 24;
      button.MaxWidth(width);
      button.Measure({width, std::numeric_limits<float>::infinity()});
      const auto size = button.DesiredSize();
      if (size.Height + 24 > root.Size().Height || size.Width <= 0)
        return false;
      popup.HorizontalOffset(
          std::max(0.f, (root.Size().Width - size.Width) / 2));
      popup.VerticalOffset(12);
      return exit != nullptr;
    }

    void Restore() noexcept {
      exit = nullptr;
      try {
        if (popup)
          popup.IsOpen(false);
      } catch (...) {
      }
      try {
        // An existing F11 presenter belongs to the browser. Do not toggle it.
        if (previous && IsWindow(key.window) && window &&
            window.Presenter().Kind() == Kind::FullScreen)
          window.SetPresenter(previous);
      } catch (...) {
        try {
          window.SetPresenter(Kind::Overlapped);
        } catch (...) {
        }
      }
      try {
        if (chrome)
          chrome.Visibility(Visibility::Visible);
      } catch (...) {
      }
    }
  };

 public:
  explicit operator bool() const { return !!current_; }

  bool OwnsPopup(const UIElement& child) const {
    return current_ && child && current_->button == child;
  }

  void Exit() {
    if (auto state = current_)
      state->RequestExit();
  }

  void Resize() {
    auto state = current_;
    if (!state || state->changing)
      return;
    try {
      if (state->Refresh() && state->Visible())
        return;
    } catch (...) {
    }
    state->RequestExit();
  }

  bool Show(ShortcutRouteKey key,
            const WebsiteFullscreenDisplay& data,
            const AppWindow& app,
            const Grid& chrome,
            bool eligible) {
    auto state = current_;
    if (data.event == Event::kExit || data.event == Event::kUpdate) {
      if (!state || state->key != key || !data.serial ||
          state->serial != data.serial)
        return false;
      if (data.event == Event::kUpdate)
        return data.origin && state->exit == data.exit &&
               state->Refresh(data.origin) && state->Visible();
      current_.reset();
      state->Restore();
      return true;
    }
    if (state || !eligible || !app || !chrome || !chrome.IsLoaded() ||
        !chrome.XamlRoot() || chrome.Visibility() != Visibility::Visible ||
        !key.window || key.window != GetForegroundWindow() ||
        !IsWindowEnabled(key.window) || IsIconic(key.window) ||
        !IsWindowVisible(key.window) || GetCapture())
      return false;
    const auto presenter = app.Presenter();
    if (!presenter || (presenter.Kind() != Kind::Overlapped &&
                       presenter.Kind() != Kind::FullScreen))
      return false;
    if (data.event == Event::kCheck)
      return !data.serial && !data.exit && !data.origin;
    if (data.event != Event::kEnter || !data.origin || !*data.origin ||
        !data.exit || !data.serial)
      return false;
    state = std::make_shared<Session>();
    state->key = key;
    state->serial = data.serial;
    state->exit = data.exit;
    state->window = app;
    state->chrome = chrome;
    state->popup = Popup();
    state->popup.XamlRoot(chrome.XamlRoot());
    state->popup.ShouldConstrainToRootBounds(false);
    state->popup.IsLightDismissEnabled(false);
    state->button = Button();
    state->button.RequestedTheme(chrome.ActualTheme());
    state->text = TextBlock();
    state->text.TextWrapping(TextWrapping::Wrap);
    state->text.FlowDirection(FlowDirection::LeftToRight);
    state->button.Content(state->text);
    state->button.HorizontalContentAlignment(HorizontalAlignment::Center);
    state->button.Padding({16, 8, 16, 8});
    state->button.CornerRadius({16, 16, 16, 16});
    state->button.Click([weak = std::weak_ptr(state)](auto&&, auto&&) {
      if (auto session = weak.lock())
        session->RequestExit();
    });
    state->popup.Child(state->button);
    state->popup.Closed([weak = std::weak_ptr(state)](auto&&, auto&&) {
      if (auto session = weak.lock())
        session->RequestExit();
    });
    current_ = state;
    chrome.Visibility(Visibility::Collapsed);
    if (!state->exit)
      return false;
    if (presenter.Kind() != Kind::FullScreen) {
      state->previous = presenter;
      app.SetPresenter(Kind::FullScreen);
    }
    if (!state->exit || !state->Refresh(data.origin))
      return false;
    state->popup.IsOpen(true);
    state->changing = false;
    return state->exit && state->Visible();
  }

  template <class Source, class Caption, class Regions>
  bool ClearTitle(const Source& source,
                  Caption& caption,
                  Regions& regions) const {
    if (!current_)
      return false;
    if (caption.Width || !regions.empty()) {
      using Microsoft::UI::Input::NonClientRegionKind;
      caption = {};
      regions.clear();
      source.ClearRegionRects(NonClientRegionKind::Caption);
      source.ClearRegionRects(NonClientRegionKind::Passthrough);
    }
    return true;
  }

 private:
  std::shared_ptr<Session> current_;
};

}  // namespace aven::winui
#endif
