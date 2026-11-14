#ifndef AVEN_WINDOWS_PROTOTYPE_GLANCE_WINDOW_H_
#define AVEN_WINDOWS_PROTOTYPE_GLANCE_WINDOW_H_

#include <utility>

#include "../chromium/glance_bridge.h"
#include "include/base/cef_bind.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_keyboard_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/wrapper/cef_closure_task.h"
#include "navigation.h"
#include "profile_contexts.h"
#include "workspace.h"

namespace aven::windows {

class GlanceBrowser final : public CefClient,
                            public CefContextMenuHandler,
                            public CefDisplayHandler,
                            public CefDownloadHandler,
                            public CefJSDialogHandler,
                            public CefKeyboardHandler,
                            public CefLifeSpanHandler,
                            public CefLoadHandler,
                            public CefRequestHandler,
                            public CefResourceRequestHandler {
 public:
  using Closed = base::OnceCallback<void(bool)>;

  GlanceBrowser(const GlanceApi& api,
                desktop::Glance session,
                const desktop::ProfileContexts& profiles,
                Closed closed)
      : api_(api),
        session_(std::move(session)),
        profiles_(profiles),
        context_(profiles.Find(session_.profile())),
        closed_(std::move(closed)) {}

  bool Open(HWND owner, const wchar_t* profile) {
    if (!context_)
      return false;
    key_ = api_.open(
        owner, profile,
        {this,
         [](void* opaque, GlanceKey key, Action action) {
           auto& self = *static_cast<GlanceBrowser*>(opaque);
           if (self.key_ == key)
             self.Run(action);
         },
         [](void* opaque, GlanceKey key, const wchar_t* text) {
           auto& self = *static_cast<GlanceBrowser*>(opaque);
           return self.key_ == key && self.Navigate(text);
         },
         [](void* opaque, GlanceKey key, int x, int y, int w, int h,
            bool shown) {
           auto& self = *static_cast<GlanceBrowser*>(opaque);
           if (self.key_ && self.key_ != key)
             return;
           self.bounds_ = CefRect(x, y, w, h);
           self.visible_ = shown;
           self.Layout();
         },
         [](void* opaque, GlanceKey key, bool focus) {
           static_cast<GlanceBrowser*>(opaque)->NativeClosed(key, focus);
         },
         [](void* opaque, GlanceKey key, uint64_t prompt, bool allow) {
           static_cast<GlanceBrowser*>(opaque)->UnloadResult(key, prompt,
                                                             allow);
         }});
    return key_.window != nullptr;
  }

  void Activate() const { api_.activate(key_); }
  void FailedCreation() { session_.Discard(); }

 private:
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  bool Matches(CefRefPtr<CefBrowser> browser) const {
    if (!browser || !browser->IsValid() ||
        (browser_ ? !browser->IsSame(browser_) : !opening_))
      return false;
    const auto actual = browser->GetHost()->GetRequestContext();
    return actual && actual->IsSame(context_);
  }

  bool Navigate(const wchar_t* text) {
    const auto registered = profiles_.Find(session_.profile());
    if (!close_token_.empty() || unload_ || !registered ||
        !registered->IsSame(context_))
      return false;
    const auto url = ValidateHttpURL(
        session_.Resolve(CefString(text).ToString(), session_.profile()));
    if (url.empty()) {
      Status(L"This address cannot open in Glance for this profile.");
      return false;
    }
    if (!browser_) {
      CefWindowInfo info;
      info.SetAsChild(key_.window, bounds_);
      info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
      opening_ = true;
      browser_ = CefBrowserHost::CreateBrowserSync(info, this, "about:blank",
                                                   {}, nullptr, context_);
      opening_ = false;
      if (!Matches(browser_)) {
        Status(L"Could not open the page in Glance.");
        if (browser_)
          browser_->GetHost()->CloseBrowser(true);
        return false;
      }
      const auto flags = CefCommandLine::GetGlobalCommandLine();
      if (!flags->HasSwitch("disable-renderer-accessibility") &&
          flags->HasSwitch("force-renderer-accessibility")) {
        browser_->GetHost()->SetAccessibilityState(STATE_ENABLED);
      }
    }
    if (!Matches(browser_) || !browser_->GetMainFrame())
      return false;
    const auto actual =
        profiles_.ProfileFor(browser_->GetHost()->GetRequestContext());
    if (!actual || session_.Check(url, *actual) !=
                       desktop::NavigationProfileDecision::kAllowed) {
      Status(L"This address cannot open in Glance for this profile.");
      return false;
    }
    Status(L"");
    browser_->GetMainFrame()->LoadURL(url);
    return true;
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) override {
    if (!Matches(browser) || !frame || !request || !close_token_.empty())
      return true;
    if (!frame->IsMain())
      return false;
    if (opening_ && request->GetURL() == "about:blank")
      return false;
    const auto actual =
        profiles_.ProfileFor(browser->GetHost()->GetRequestContext());
    const auto url = ValidateHttpURL(request->GetURL().ToString());
    if (actual && !url.empty() &&
        session_.Check(url, *actual) ==
            desktop::NavigationProfileDecision::kAllowed)
      return false;
    Status(L"This address cannot open in Glance for this profile.");
    return true;
  }

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser>,
      CefRefPtr<CefFrame>,
      CefRefPtr<CefRequest>,
      bool,
      bool is_download,
      const CefString&,
      bool& disable) override {
    if (is_download)
      disable = true;
    return this;
  }

  void OnProtocolExecution(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefRequest>,
                           bool& allow) override {
    allow = false;
  }

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>,
                        CefRefPtr<CefFrame>,
                        const CefString&,
                        cef_window_open_disposition_t disposition,
                        bool) override {
    return disposition != CEF_WOD_CURRENT_TAB;
  }

  bool OnBeforePopup(CefRefPtr<CefBrowser>,
                     CefRefPtr<CefFrame>,
                     int,
                     const CefString&,
                     const CefString&,
                     cef_window_open_disposition_t,
                     bool,
                     const CefPopupFeatures&,
                     CefWindowInfo&,
                     CefRefPtr<CefClient>&,
                     CefBrowserSettings&,
                     CefRefPtr<CefDictionaryValue>&,
                     bool*) override {
    return true;
  }

  bool CanDownload(CefRefPtr<CefBrowser>,
                   const CefString&,
                   const CefString&) override {
    return false;
  }

  bool OnBeforeDownload(CefRefPtr<CefBrowser>,
                        CefRefPtr<CefDownloadItem>,
                        const CefString&,
                        CefRefPtr<CefBeforeDownloadCallback>) override {
    return true;
  }

  void OnBeforeContextMenu(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefContextMenuParams>,
                           CefRefPtr<CefMenuModel> menu) override {
    menu->Clear();
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override {
    if (!Matches(browser) || !frame->IsMain())
      return;
    CefURLParts parts;
    if (!ValidateHttpURL(url.ToString()).empty() && CefParseURL(url, parts)) {
      address_ = CefString(&parts.host).ToWString();
      auto port = CefString(&parts.port).ToWString();
      if (!port.empty())
        address_ += L":" + port;
      insecure_ = CefString(&parts.scheme) == "http";
    }
    Update(browser);
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool,
                            bool,
                            bool) override {
    if (Matches(browser))
      Update(browser);
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode error,
                   const CefString&,
                   const CefString&) override {
    if (Matches(browser) && frame->IsMain() && error != ERR_ABORTED)
      Status(L"Could not load the page in Glance.");
  }

  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser,
                     const CefKeyEvent& event,
                     CefEventHandle,
                     bool*) override {
    if (!Matches(browser) || event.type != KEYEVENT_RAWKEYDOWN)
      return false;
    if ((event.modifiers & (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN |
                            EVENTFLAG_SHIFT_DOWN)) != EVENTFLAG_CONTROL_DOWN)
      return false;
    if (event.windows_key_code == 'W')
      Run(Action::kCloseWindow);
    else if (event.windows_key_code == 'R')
      Run(Action::kReload);
    else if (event.windows_key_code == 'L')
      api_.edit(key_);
    else
      return false;
    return true;
  }

  void Status(const wchar_t* text) {
    status_ = text;
    Update(browser_);
  }

  void Update(const CefRefPtr<CefBrowser>& browser) {
    if (key_.window)
      api_.update(key_,
                  {address_.c_str(), committed_.c_str(), status_.c_str(),
                   insecure_, browser && browser->CanGoBack(),
                   browser && browser->CanGoForward(), browser != nullptr});
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int code) override {
    if (Matches(browser) && frame->IsMain() && code < 400 &&
        !ValidateHttpURL(frame->GetURL().ToString()).empty()) {
      committed_ = frame->GetURL().ToWString();
      Update(browser);
    }
  }

  void Layout() {
    if (!browser_ || !key_.window)
      return;
    const auto child = browser_->GetHost()->GetWindowHandle();
    if (!child || GetParent(child) != key_.window)
      return;
    if (!visible_ || bounds_.width <= 0 || bounds_.height <= 0) {
      ShowWindow(child, SW_HIDE);
      return;
    }
    SetWindowPos(child, HWND_TOP, bounds_.x, bounds_.y, bounds_.width,
                 bounds_.height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
  }

  void Focus() {
    if (browser_ && visible_ && GetForegroundWindow() == key_.window)
      browser_->GetHost()->SetFocus(true);
  }

  void Run(Action action) {
    if (action == Action::kCloseWindow) {
      RequestClose();
      return;
    }
    if (!browser_ || !close_token_.empty() || unload_)
      return;
    if (action == Action::kBack)
      browser_->GoBack();
    else if (action == Action::kForward)
      browser_->GoForward();
    else if (action == Action::kReload)
      browser_->Reload();
    else if (action == Action::kDismiss)
      Focus();
  }

  void RequestClose() {
    if (!close_token_.empty() || unload_)
      return;
    close_token_ = session_.RequestClose();
    if (close_token_.empty())
      return;
    if (browser_)
      browser_->GetHost()->CloseBrowser(false);
    else
      api_.close(key_);
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool reload,
                            CefRefPtr<CefJSDialogCallback> callback) override {
    if (!Matches(browser) || unload_) {
      callback->Continue(false, {});
      return true;
    }
    unload_ = std::move(callback);
    api_.unload(key_, ++prompt_, reload);
    return true;
  }

  void UnloadResult(GlanceKey key, uint64_t prompt, bool allow) {
    if (key != key_ || prompt != prompt_ || !unload_)
      return;
    const auto callback = std::exchange(unload_, nullptr);
    if (!allow)
      CancelClose();
    callback->Continue(allow, {});
    if (!allow)
      Focus();
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
    if (Matches(browser) && unload_) {
      unload_ = nullptr;
      CancelClose();
      api_.unload(key_, 0, false);
    }
  }

  void CancelClose() {
    if (!close_token_.empty() && session_.FinishClose(close_token_, false))
      close_token_.clear();
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!browser_ || !browser->IsSame(browser_))
      return false;
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<GlanceBrowser> self, GlanceKey key,
                               CefRefPtr<CefBrowser> browser) {
                              if (self->key_ != key || !self->browser_ ||
                                  !browser->IsValid() ||
                                  !browser->IsSame(self->browser_))
                                return;
                              const auto child =
                                  browser->GetHost()->GetWindowHandle();
                              if (child && GetParent(child) == key.window)
                                DestroyWindow(child);
                            },
                            CefRefPtr<GlanceBrowser>(this), key_, browser));
    return true;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (browser_ && browser->IsSame(browser_)) {
      browser_ = nullptr;
      api_.close(key_);
    }
  }

  void NativeClosed(GlanceKey key, bool focus) {
    if (key != key_)
      return;
    const auto keep_alive = CefRefPtr<GlanceBrowser>(this);
    key_ = {};
    const bool settled = close_token_.empty()
                             ? session_.Discard()
                             : session_.FinishClose(close_token_, true);
    if (!settled)
      OutputDebugStringW(L"Could not settle closed Glance.");
    std::move(closed_).Run(focus);
  }

  const GlanceApi& api_;
  desktop::Glance session_;
  const desktop::ProfileContexts& profiles_;
  CefRefPtr<CefRequestContext> context_;
  Closed closed_;
  GlanceKey key_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefJSDialogCallback> unload_;
  std::wstring address_, committed_, status_ = L"Search or enter a URL.";
  std::string close_token_;
  CefRect bounds_;
  uint64_t prompt_ = 0;
  bool insecure_ = false;
  bool visible_ = false;
  bool opening_ = false;
  IMPLEMENT_REFCOUNTING(GlanceBrowser);
};

}  // namespace aven::windows

#endif
