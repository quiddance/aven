#ifndef AVEN_WINDOWS_PROTOTYPE_PRIVATE_WINDOW_H_
#define AVEN_WINDOWS_PROTOTYPE_PRIVATE_WINDOW_H_

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "../chromium/private_window_bridge.h"
#include "include/base/cef_bind.h"
#include "include/cef_client.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_dialog_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_keyboard_handler.h"
#include "include/cef_permission_handler.h"
#include "include/cef_request_context_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/wrapper/cef_closure_task.h"
#include "navigation.h"
#include "workspace.h"

namespace aven::windows {

class PrivateRequestContext final : public CefRequestContextHandler,
                                    public CefResourceRequestHandler {
 public:
  using Ready = base::OnceCallback<void(CefRefPtr<CefRequestContext>)>;

  explicit PrivateRequestContext(std::weak_ptr<Ready> ready)
      : ready_(std::move(ready)) {}

  void OnRequestContextInitialized(
      CefRefPtr<CefRequestContext> context) override {
    if (auto ready = ready_.lock(); ready && *ready)
      CefPostTask(TID_UI,
                  base::BindOnce(std::move(*ready), std::move(context)));
  }

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser>,
      CefRefPtr<CefFrame>,
      CefRefPtr<CefRequest> request,
      bool is_navigation,
      bool is_download,
      const CefString&,
      bool& disable_default_handling) override {
    CefURLParts parts;
    const auto url = request->GetURL();
    const bool parsed = CefParseURL(url, parts);
    const auto scheme = CefString(&parts.scheme).ToString();
    const bool embedded =
        parsed && !is_navigation && (scheme == "data" || scheme == "blob");
    if (is_download || (!embedded && ValidateHttpURL(url.ToString()).empty()))
      disable_default_handling = true;
    return this;
  }

  void OnProtocolExecution(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefRequest>,
                           bool& allow_os_execution) override {
    allow_os_execution = false;
  }

 private:
  std::weak_ptr<Ready> ready_;
  IMPLEMENT_REFCOUNTING(PrivateRequestContext);
};

class PrivateBrowserWindow final : public CefClient,
                                   public CefContextMenuHandler,
                                   public CefDialogHandler,
                                   public CefDisplayHandler,
                                   public CefDownloadHandler,
                                   public CefJSDialogHandler,
                                   public CefKeyboardHandler,
                                   public CefLifeSpanHandler,
                                   public CefLoadHandler,
                                   public CefPermissionHandler,
                                   public CefRequestHandler {
 public:
  using VerifyContext = base::OnceCallback<bool(CefRefPtr<CefRequestContext>)>;
  using Closed = base::OnceCallback<void(bool, const wchar_t*)>;

  PrivateBrowserWindow(const PrivateWindowApi& api,
                       desktop::PrivateWindow session,
                       VerifyContext verify,
                       Closed closed)
      : api_(api),
        session_(std::move(session)),
        verify_(std::move(verify)),
        closed_(std::move(closed)) {}

  bool Start(HWND owner) {
    bool right = false;
    for (const auto& row : session_->rows()) {
      if (row.kind == desktop::WorkspaceRowKind::kSpace && row.selected())
        space_id_ = row.id;
      if (row.kind == desktop::WorkspaceRowKind::kSidebar)
        right = (row.flags & desktop::WorkspaceRow::kRight) != 0;
    }
    if (space_id_.empty())
      return false;
    key_ = api_.open(
        owner, right,
        {{.context = this,
          .action =
              [](void* context, Action action, size_t) {
                static_cast<PrivateBrowserWindow*>(context)->Run(action);
              },
          .resolve = nullptr,
          .submit = nullptr,
          .layout =
              [](void* context, int x, int y, int width, int height,
                 bool visible) {
                auto& self = *static_cast<PrivateBrowserWindow*>(context);
                self.bounds_ = CefRect(x, y, width, height);
                self.visible_ = visible;
                self.Layout();
              },
          .closed = nullptr,
          .command_results =
              [](void* context, const wchar_t* text, int move, bool clear,
                 void* sink, CommandResults receiver) {
                static_cast<PrivateBrowserWindow*>(context)->ShowResults(
                    text, move, clear, sink, receiver);
              },
          .command_submit =
              [](void* context, size_t index, bool with_index,
                 bool provider_only) {
                return static_cast<PrivateBrowserWindow*>(context)->Submit(
                    with_index ? std::optional<size_t>(index) : std::nullopt,
                    provider_only);
              }},
         [](void* context, PrivateWindowKey key, bool focus) {
           static_cast<PrivateBrowserWindow*>(context)->NativeClosed(key,
                                                                     focus);
         },
         [](void* context, PrivateWindowKey key, uint64_t prompt, bool allow) {
           static_cast<PrivateBrowserWindow*>(context)->CompleteUnload(
               key, prompt, allow);
         }});
    if (!key_.window)
      return false;
    status_ = L"Preparing private browsing…";
    Update();
    ready_ = std::make_shared<PrivateRequestContext::Ready>(
        base::BindOnce(&PrivateBrowserWindow::ContextReady,
                       CefRefPtr<PrivateBrowserWindow>(this)));
    context_ = CefRequestContext::CreateContext(
        CefRequestContextSettings{}, new PrivateRequestContext(ready_));
    if (!context_)
      Fail();
    return true;
  }

  PrivateWindowKey key() const { return key_; }
  void Activate() const {
    if (key_.window)
      api_.activate(key_);
  }

 private:
  void ContextReady(CefRefPtr<CefRequestContext> actual) {
    ready_.reset();
    if (!key_.window || closing_)
      return;
    if (!actual || !context_ || !actual->IsSame(context_) ||
        actual->IsGlobal() || !actual->GetCachePath().empty() ||
        !std::move(verify_).Run(actual)) {
      Fail();
      return;
    }
    context_ready_ = true;
    status_.clear();
    Update();
  }

  void Fail() {
    status_ = L"Could not start private browsing.";
    failed_ = true;
    RequestClose();
  }

  void Run(Action action) {
    if (action == Action::kEndCommandSession) {
      command_.reset();
      return;
    }
    if (!key_.window || closing_ || unload_)
      return;
    switch (action) {
      case Action::kNewTab:
        if (!browser_)
          OpenCommand(false);
        break;
      case Action::kLocation:
        OpenCommand(browser_ != nullptr);
        break;
      case Action::kBack:
        if (browser_)
          browser_->GoBack();
        break;
      case Action::kForward:
        if (browser_)
          browser_->GoForward();
        break;
      case Action::kReload:
        if (browser_)
          browser_->Reload();
        break;
      case Action::kClose:
        if (command_)
          api_.command_bar(key_, nullptr);
        else
          RequestClose();
        break;
      case Action::kCloseWindow:
        RequestClose();
        break;
      case Action::kToggleSidebar:
        if (session_->Apply(desktop::WorkspaceAction::kSetSidebarVisible, {},
                            sidebar_visible_ ? "false" : "true")) {
          sidebar_visible_ = !sidebar_visible_;
          api_.sidebar(key_, sidebar_visible_);
          Focus();
        }
        break;
      case Action::kSelect:
      case Action::kDismiss:
        Focus();
        break;
      default:
        break;
    }
  }

  void OpenCommand(bool edit) {
    if (!context_ready_ || command_)
      return;
    command_ = session_->NewCommandBar(edit);
    if (command_ && *command_)
      api_.command_bar(key_, edit ? CefString(url_).ToWString().c_str() : L"");
  }

  void ShowResults(const wchar_t* query,
                   int move,
                   bool clear,
                   void* sink,
                   CommandResults receiver) {
    if (!command_ || !*command_ || closing_ || unload_) {
      receiver(sink, nullptr, 0, L"");
      return;
    }
    command_->SetQuery(CefString(query).ToString());
    if (clear)
      command_->ClearProvider();
    if (move)
      command_->MoveSelection(move);
    const auto rows = command_->rows();
    struct Text {
      std::wstring title, detail, action;
    };
    std::vector<Text> text;
    std::vector<CommandRowDisplay> display;
    text.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      using Kind = desktop::CommandBarRowKind;
      if (row.kind != Kind::kProvider && row.kind != Kind::kNavigation)
        continue;
      const auto& converted = text.emplace_back(Text{
          CefString(row.title).ToWString(), CefString(row.detail).ToWString(),
          CefString(row.action).ToWString()});
      display.push_back({row.kind == Kind::kProvider
                             ? CommandRowKind::kProvider
                             : CommandRowKind::kNavigation,
                         converted.title.c_str(), converted.detail.c_str(),
                         converted.action.c_str(), row.selected, row.enabled});
    }
    const auto provider = CefString(command_->provider_name()).ToWString();
    receiver(sink, display.data(), display.size(), provider.c_str());
  }

  CommandResult Submit(std::optional<size_t> index, bool provider_only) {
    if (!command_ || !*command_ || closing_ || unload_)
      return CommandResult::kNone;
    const auto result = command_->Submit(index, provider_only);
    using Kind = desktop::CommandBarSubmissionKind;
    if (result.kind == Kind::kProvider)
      return CommandResult::kProvider;
    if (result.kind != Kind::kNavigate || !Navigate(result.value))
      return CommandResult::kNone;
    return CommandResult::kDismiss;
  }

  bool Navigate(const std::string& address) {
    const auto url = ValidateHttpURL(address);
    if (url.empty() || !Allowed(url)) {
      status_ = L"Aven cannot open this private address.";
      Update();
      return false;
    }
    if (bounds_.IsEmpty())
      return false;
    if (!browser_) {
      CefWindowInfo info;
      info.SetAsChild(key_.window, bounds_);
      info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
      opening_ = true;
      browser_ = CefBrowserHost::CreateBrowserSync(info, this, "about:blank",
                                                   {}, nullptr, context_);
      opening_ = false;
      if (!browser_ || !Matches(browser_)) {
        Fail();
        return false;
      }
      const auto tab =
          session_->Apply(desktop::WorkspaceAction::kAddTab, space_id_, url);
      if (!tab || tab.id.empty()) {
        Fail();
        return false;
      }
      tab_id_ = tab.id;
      initially_blank_ = false;
      const auto switches = CefCommandLine::GetGlobalCommandLine();
      if (!switches->HasSwitch("disable-renderer-accessibility") &&
          switches->HasSwitch("force-renderer-accessibility"))
        browser_->GetHost()->SetAccessibilityState(STATE_ENABLED);
    }
    const auto frame = browser_->GetMainFrame();
    if (!frame)
      return false;
    status_.clear();
    Update();
    frame->LoadURL(url);
    return true;
  }

  void Update() {
    CefURLParts parts;
    const bool address = CefParseURL(url_, parts);
    const auto host =
        address ? CefString(&parts.host).ToWString() : L"Search or enter a URL";
    api_.update(key_,
                {title_.empty() ? host.c_str() : title_.c_str(), host.c_str(),
                 status_.c_str(), browser_ && browser_->CanGoBack(),
                 browser_ && browser_->CanGoForward(),
                 address && CefString(&parts.scheme) == "http",
                 browser_ != nullptr, context_ready_ && !closing_});
  }

  void Layout() {
    if (!browser_ || !key_.window)
      return;
    const auto child = browser_->GetHost()->GetWindowHandle();
    if (!child || GetParent(child) != key_.window)
      return;
    if (unload_ || closing_ || !visible_ || bounds_.IsEmpty()) {
      ShowWindow(child, SW_HIDE);
      return;
    }
    if (bounds_ != laid_out_) {
      browser_->GetHost()->NotifyMoveOrResizeStarted();
      SetWindowPos(child, HWND_TOP, bounds_.x, bounds_.y, bounds_.width,
                   bounds_.height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
      laid_out_ = bounds_;
      const int radius = MulDiv(2 * desktop::appearance::kPageCornerRadius,
                                GetDpiForWindow(key_.window), 96);
      if (auto region = CreateRoundRectRgn(
              0, 0, bounds_.width + 1, bounds_.height + 1, radius, radius)) {
        if (!SetWindowRgn(child, region, TRUE))
          DeleteObject(region);
      }
    } else if (!IsWindowVisible(child)) {
      ShowWindow(child, SW_SHOWNA);
    }
  }

  void Focus() {
    if (browser_ && visible_ && !command_ && !unload_ &&
        GetForegroundWindow() == key_.window) {
      browser_->GetHost()->SetFocus(true);
    }
  }

  bool Matches(CefRefPtr<CefBrowser> browser) const {
    if (!browser || !context_ || !browser->IsValid())
      return false;
    const auto actual = browser->GetHost()->GetRequestContext();
    return actual && actual->IsSame(context_) &&
           (opening_ || (browser_ && browser->IsSame(browser_)));
  }

  bool Allowed(const std::string& url) const {
    return session_ && session_->CheckNavigation(url, tab_id_) ==
                           desktop::NavigationProfileDecision::kAllowed;
  }

  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }
  CefRefPtr<CefDialogHandler> GetDialogHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefPermissionHandler> GetPermissionHandler() override {
    return this;
  }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) override {
    if (!Matches(browser) || !frame || !request || unload_ || closing_)
      return true;
    if (initially_blank_ && frame->IsMain() &&
        request->GetURL() == "about:blank")
      return false;
    const auto url = ValidateHttpURL(request->GetURL().ToString());
    return url.empty() || (frame->IsMain() && !Allowed(url));
  }

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame>,
                        const CefString&,
                        cef_window_open_disposition_t disposition,
                        bool) override {
    return !Matches(browser) || closing_ || unload_ ||
           disposition != CEF_WOD_CURRENT_TAB;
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

  bool OnFileDialog(CefRefPtr<CefBrowser>,
                    FileDialogMode,
                    const CefString&,
                    const CefString&,
                    const std::vector<CefString>&,
                    const std::vector<CefString>&,
                    const std::vector<CefString>&,
                    CefRefPtr<CefFileDialogCallback> callback) override {
    callback->Cancel();
    return true;
  }

  bool OnRequestMediaAccessPermission(
      CefRefPtr<CefBrowser>,
      CefRefPtr<CefFrame>,
      const CefString&,
      uint32_t,
      CefRefPtr<CefMediaAccessCallback> callback) override {
    callback->Cancel();
    return true;
  }

  bool OnShowPermissionPrompt(
      CefRefPtr<CefBrowser>,
      uint64_t,
      const CefString&,
      uint32_t,
      CefRefPtr<CefPermissionPromptCallback> callback) override {
    callback->Continue(CEF_PERMISSION_RESULT_DENY);
    return true;
  }

  bool OnSelectClientCertificate(
      CefRefPtr<CefBrowser>,
      bool,
      const CefString&,
      int,
      const X509CertificateList&,
      CefRefPtr<CefSelectClientCertificateCallback> callback) override {
    callback->Select(nullptr);
    return true;
  }

  bool OnJSDialog(CefRefPtr<CefBrowser>,
                  const CefString&,
                  JSDialogType,
                  const CefString&,
                  const CefString&,
                  CefRefPtr<CefJSDialogCallback>,
                  bool& suppress) override {
    suppress = true;
    return false;
  }

  void OnBeforeContextMenu(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefContextMenuParams>,
                           CefRefPtr<CefMenuModel> menu) override {
    menu->Clear();
  }

  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser,
                     const CefKeyEvent& event,
                     CefEventHandle,
                     bool*) override {
    if (!Matches(browser) || event.type != KEYEVENT_RAWKEYDOWN ||
        GetForegroundWindow() != key_.window)
      return false;
    const auto mods =
        event.modifiers &
        (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN | EVENTFLAG_SHIFT_DOWN);
    if (event.windows_key_code == VK_F12 ||
        (event.windows_key_code == 'I' &&
         mods == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN))) {
      return true;
    }
    if (mods == (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN) &&
        event.windows_key_code == 'N') {
      Activate();
      return true;
    }
    if (mods != EVENTFLAG_CONTROL_DOWN)
      return false;
    switch (event.windows_key_code) {
      case 'L':
        Run(Action::kLocation);
        return true;
      case 'T':
        Run(Action::kNewTab);
        return true;
      case 'W':
        Run(Action::kClose);
        return true;
      case 'R':
        Run(Action::kReload);
        return true;
      case 'S':
        Run(Action::kToggleSidebar);
        return true;
      default:
        return false;
    }
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& address) override {
    if (!Matches(browser) || !frame->IsMain() || closing_ || tab_id_.empty())
      return;
    const auto url = ValidateHttpURL(address.ToString());
    if (url.empty() || !Allowed(url))
      return;
    url_ = url;
    session_->Apply(desktop::WorkspaceAction::kUpdateTab, tab_id_, url_,
                    CefString(title_).ToString());
    Update();
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override {
    if (Matches(browser) && !closing_ && !tab_id_.empty()) {
      title_ = title.ToWString();
      session_->Apply(desktop::WorkspaceAction::kUpdateTab, tab_id_, {},
                      title.ToString());
      Update();
    }
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool,
                            bool,
                            bool) override {
    if (Matches(browser) && !closing_ && !tab_id_.empty())
      Update();
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode error,
                   const CefString&,
                   const CefString&) override {
    if (Matches(browser) && frame->IsMain() && !closing_ &&
        error != ERR_ABORTED) {
      status_ = L"This private page could not be loaded.";
      Update();
    }
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool reload,
                            CefRefPtr<CefJSDialogCallback> decision) override {
    if (!Matches(browser) || unload_) {
      decision->Continue(false, {});
      return true;
    }
    unload_ = std::move(decision);
    const auto prompt = ++prompt_;
    api_.unload(key_, prompt, reload);
    return true;
  }

  void CompleteUnload(PrivateWindowKey key, uint64_t prompt, bool allow) {
    if (key != key_ || prompt != prompt_ || !unload_)
      return;
    const auto decision = std::exchange(unload_, nullptr);
    if (!allow)
      closing_ = false;
    decision->Continue(allow, {});
    if (!closing_) {
      Layout();
      Focus();
    }
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser) || !unload_)
      return;
    unload_ = nullptr;
    closing_ = false;
    api_.unload(key_, 0, false);
    Layout();
    Focus();
  }

  void RequestClose() {
    if (closing_)
      return;
    closing_ = true;
    api_.command_bar(key_, nullptr);
    if (browser_)
      browser_->GetHost()->CloseBrowser(false);
    else
      api_.close(key_);
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!browser_ || !browser->IsSame(browser_) || !closing_)
      return false;
    CefPostTask(TID_UI,
                base::BindOnce(
                    [](CefRefPtr<PrivateBrowserWindow> self,
                       CefRefPtr<CefBrowser> current, PrivateWindowKey key) {
                      if (key != self->key_ || !self->closing_ ||
                          !self->browser_ || !current->IsValid() ||
                          !current->IsSame(self->browser_))
                        return;
                      const auto child = current->GetHost()->GetWindowHandle();
                      if (child && GetParent(child) == self->key_.window)
                        DestroyWindow(child);
                    },
                    CefRefPtr<PrivateBrowserWindow>(this), browser, key_));
    return true;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (browser_ && browser->IsSame(browser_)) {
      browser_ = nullptr;
      api_.close(key_);
    }
  }

  void NativeClosed(PrivateWindowKey key, bool focus) {
    if (key != key_)
      return;
    const auto keep_alive = CefRefPtr<PrivateBrowserWindow>(this);
    key_ = {};
    ready_.reset();
    command_.reset();
    unload_ = nullptr;
    context_ = nullptr;
    session_.reset();
    std::move(closed_).Run(
        focus, failed_ ? L"Could not start private browsing." : L"");
  }

  const PrivateWindowApi& api_;
  std::optional<desktop::PrivateWindow> session_;
  VerifyContext verify_;
  Closed closed_;
  std::shared_ptr<PrivateRequestContext::Ready> ready_;
  PrivateWindowKey key_{};
  CefRefPtr<CefRequestContext> context_;
  CefRefPtr<CefBrowser> browser_;
  CefRefPtr<CefJSDialogCallback> unload_;
  std::optional<desktop::CommandBarSession> command_;
  CefRect bounds_, laid_out_;
  std::string space_id_, tab_id_, url_;
  std::wstring title_, status_;
  uint64_t prompt_ = 0;
  bool visible_ = false;
  bool context_ready_ = false;
  bool opening_ = false;
  bool initially_blank_ = true;
  bool closing_ = false;
  bool failed_ = false;
  bool sidebar_visible_ = true;
  IMPLEMENT_REFCOUNTING(PrivateBrowserWindow);
};

}  // namespace aven::windows

#endif
