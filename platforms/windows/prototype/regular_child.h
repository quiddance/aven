#ifndef AVEN_WINDOWS_PROTOTYPE_REGULAR_CHILD_H_
#define AVEN_WINDOWS_PROTOTYPE_REGULAR_CHILD_H_

#include <algorithm>
#include <memory>
#include <optional>
#include <string_view>
#include <string>
#include <utility>
#include <vector>

#include "../chromium/page_actions_bridge.h"
#include "../chromium/regular_child_bridge.h"
#include "include/base/cef_bind.h"
#include "include/cef_client.h"
#include "include/cef_command_line.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_keyboard_handler.h"
#include "include/cef_parser.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/wrapper/cef_closure_task.h"
#include "navigation.h"
#include "profile_contexts.h"
#include "workspace.h"

namespace aven::windows {

class RegularChild final : public CefClient,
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
  using Closed = base::OnceCallback<void()>;

  RegularChild(const RegularChildApi& ui,
               const RegularChildIslandApi* island,
               CanUsePageHistory can_use_page_history,
               desktop::RegularWindow session,
               const desktop::ProfileContexts& profiles,
               bool show_full_url,
               base::RepeatingClosure workspace_changed,
               Closed closed)
      : ui_(ui),
        island_(island),
        can_use_page_history_(can_use_page_history),
        session_(std::move(session)),
        profiles_(profiles),
        show_full_url_(show_full_url),
        workspace_changed_(std::move(workspace_changed)),
        closed_(std::move(closed)) {}

  bool Open(HWND parent, bool show_command = true) {
    const auto rows = session_.rows();
    const auto space = std::ranges::find_if(rows, [](const auto& item) {
      return item.kind == desktop::WorkspaceRowKind::kSpace && item.selected();
    });
    if (space == rows.end())
      return false;
    context_ = profiles_.Find(space->profile_id);
    if (!context_)
      return false;
    space_ = space->id;
    profile_ = space->profile_id;
    bool right = false, sidebar_visible = true;
    for (const auto& row : rows) {
      if (row.kind == desktop::WorkspaceRowKind::kSidebar) {
        right = row.flags & desktop::WorkspaceRow::kRight;
        sidebar_visible = row.flags & desktop::WorkspaceRow::kVisible;
        break;
      }
    }
    const UiCallbacks callbacks{
        .context = this,
        .action =
            [](void* opaque, Action action, size_t index) {
              static_cast<RegularChild*>(opaque)->Run(action, index);
            },
        .resolve =
            [](void*, const wchar_t*, bool* valid) {
              *valid = false;
              return static_cast<const wchar_t*>(L"");
            },
        .submit = [](void*) {},
        .layout =
            [](void* opaque, int x, int y, int width, int height,
               bool visible) {
              auto& self = *static_cast<RegularChild*>(opaque);
              self.bounds_ = CefRect(x, y, width, height);
              self.visible_ = visible;
              self.Layout();
            },
        .closed =
            [](void* opaque) {
              static_cast<RegularChild*>(opaque)->NativeClosed();
            },
        .command_results =
            [](void* opaque, const wchar_t* query, int move, bool clear,
               void* sink, CommandResults receiver) {
              static_cast<RegularChild*>(opaque)->Results(query, move, clear,
                                                          sink, receiver);
            },
        .command_submit =
            [](void* opaque, size_t index, bool with_index,
               bool provider_only) {
              return static_cast<RegularChild*>(opaque)->Submit(
                  with_index ? std::optional(index) : std::nullopt,
                  provider_only);
            }};
    if (island_) {
      handle_ = island_->open(parent, callbacks, right, sidebar_visible);
      if (!handle_)
        island_ = nullptr;
    }
    if (!island_)
      handle_ = ui_.open(parent, callbacks, right, sidebar_visible);
    if (!handle_)
      return false;
    Update();
    if (show_command)
      OpenCommand();
    return true;
  }

  bool OwnsTab(std::string_view tab) const {
    return !tab_id_.empty() && tab_id_ == tab;
  }

  bool OwnsBorrowedBrowser(const CefRefPtr<CefBrowser>& browser) const {
    // CEF still calls the original client, including after a native HWND dies.
    return borrowed_parent_ && browser_ && browser && browser_->IsSame(browser);
  }

  bool AttachExisting(HWND source,
                      CefRefPtr<CefBrowser> browser,
                      std::string tab,
                      const std::string& profile,
                      std::string url,
                      std::string title) {
    const HWND destination = ui_.hwnd(handle_);
    if (!destination || bounds_.IsEmpty() || browser_ || closing_ || command_ ||
        profile != profile_ || !IsAttachedTo(browser, source) ||
        !Allows(url, tab)) {
      return false;
    }
    const auto actual = browser->GetHost()->GetRequestContext();
    const auto before = browser->GetMainFrame();
    if (!actual || !context_->IsSame(actual) || !before)
      return false;
    const auto frame = before->GetIdentifier();

    browser_ = browser;
    tab_id_ = tab;
    url_ = url;
    title_ = std::move(title);
    borrowed_parent_ = source;
    moving_browser_ = true;
    const bool moved = MoveBrowser(browser, source, destination);
    const auto after =
        moved && browser->IsValid() ? browser->GetMainFrame() : nullptr;
    if (after && after->GetIdentifier() == frame &&
        after->GetURL().ToString() == url && OwnsBorrowedBrowser(browser) &&
        !browser->IsLoading() && !browser->GetHost()->IsReadyToBeClosed() &&
        Allows(url, tab) && PrepareIslandPage(destination, browser) &&
        session_.Select(desktop::WorkspaceAction::kSelectTab, tab)) {
      borrowed_selected_ = true;
      moving_browser_ = false;
      if (!island_)
        SetWindowRgn(browser->GetHost()->GetWindowHandle(), nullptr, FALSE);
      Update();
      Focus();
      return true;
    }

    if (OwnsBorrowedBrowser(browser)) {
      if (IsAttachedTo(browser, destination))
        MoveBrowser(browser, destination, source);
      if (IsAttachedTo(browser, source))
        ClearBorrowedBrowser();
    }
    moving_browser_ = false;
    Layout();
    if (browser_) {
      // A failed reversal must leave the remaining native page alive.
      Update();
      Status(
          L"Could not complete the move. Close this window to try returning "
          L"the page.");
    }
    return false;
  }

  void CloseEmpty() {
    if (handle_ && !browser_)
      Close();
  }

  bool CanFocusBorrowedBrowser() const {
    const HWND parent = handle_ ? ui_.hwnd(handle_) : nullptr;
    return CanUsePage() && visible_ && !command_ &&
           IsAttachedTo(browser_, parent) &&
           IsWindowVisible(browser_->GetHost()->GetWindowHandle()) &&
           GetForegroundWindow() == parent;
  }

  void Activate() { ui_.activate(handle_); }
  void SetShowFullURL(bool show) {
    show_full_url_ = show;
    Update();
  }

 private:
  using ResultKind = desktop::CommandBarSubmissionKind;
  using ProfileDecision = desktop::NavigationProfileDecision;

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

  bool Matches(const CefRefPtr<CefBrowser>& browser) const {
    return browser_ && browser && browser->IsValid() &&
           browser->IsSame(browser_);
  }

  static bool IsAttachedTo(const CefRefPtr<CefBrowser>& browser, HWND parent) {
    const HWND page = browser && browser->IsValid()
                          ? browser->GetHost()->GetWindowHandle()
                          : nullptr;
    return parent && page && IsWindow(parent) &&
           (GetWindowLongPtrW(page, GWL_STYLE) & WS_CHILD) &&
           GetParent(page) == parent;
  }

  static bool MoveBrowser(const CefRefPtr<CefBrowser>& browser,
                          HWND from,
                          HWND to) {
    if (!IsAttachedTo(browser, from) || !to || to == from)
      return false;
    const HWND page = browser->GetHost()->GetWindowHandle();
    const auto awareness = GetWindowDpiAwarenessContext(page);
    for (HWND window : {page, from, to}) {
      DWORD process = 0;
      if (GetWindowThreadProcessId(window, &process) != GetCurrentThreadId() ||
          process != GetCurrentProcessId() ||
          !AreDpiAwarenessContextsEqual(awareness,
                                        GetWindowDpiAwarenessContext(window))) {
        return false;
      }
    }
    ShowWindow(page, SW_HIDE);
    if (!IsAttachedTo(browser, from) ||
        browser->GetHost()->GetWindowHandle() != page)
      return false;
    const HWND previous = SetParent(page, to);
    return previous == from && IsAttachedTo(browser, to) &&
           browser->GetHost()->GetWindowHandle() == page;
  }

  void ClearBorrowedBrowser() {
    borrowed_parent_ = nullptr;
    borrowed_selected_ = false;
    browser_ = nullptr;
    tab_id_.clear();
    url_.clear();
    title_.clear();
  }

  bool CanUsePage() const {
    return !moving_browser_ && !closing_ && !unload_ &&
           (!borrowed_parent_ || borrowed_selected_);
  }

  bool Allows(const std::string& url, std::string_view tab = {}) const {
    const auto current = profiles_.Find(profile_);
    return !url.empty() && context_ && current && current->IsSame(context_) &&
           session_.CheckNavigationProfile(url, profile_, tab) ==
               ProfileDecision::kAllowed;
  }

  void OpenCommand() {
    if (!handle_ || !CanUsePage())
      return;
    command_ = session_.NewCommandBar(!tab_id_.empty());
    if (!*command_) {
      command_.reset();
      Status(L"Search is unavailable in this window.");
      return;
    }
    Status(L"");
    ui_.command(handle_, true, CefString(url_).ToWString().c_str());
  }

  void Results(const wchar_t* query,
               int move,
               bool clear,
               void* sink,
               CommandResults receiver) {
    if (!command_ || closing_) {
      receiver(sink, nullptr, 0, L"");
      return;
    }
    command_->SetQuery(CefString(query).ToString());
    if (clear)
      command_->ClearProvider();
    if (move) {
      command_->rows();
      command_->MoveSelection(move);
    }
    const auto rows = command_->rows();
    struct Text {
      std::wstring title, detail, action;
    };
    std::vector<Text> text;
    std::vector<CommandRowDisplay> display;
    text.reserve(rows.size());
    display.reserve(rows.size());
    for (const auto& row : rows) {
      using Row = desktop::CommandBarRowKind;
      const auto& labels = text.emplace_back(Text{
          CefString(row.title).ToWString(), CefString(row.detail).ToWString(),
          CefString(row.action).ToWString()});
      const bool supported = row.kind != Row::kOpenTab || OwnsTab(row.id);
      const auto action =
          supported ? labels.action.c_str() : L"In another window";
      const auto kind =
          row.kind == Row::kProvider    ? CommandRowKind::kProvider
          : row.kind == Row::kOpenTab   ? CommandRowKind::kOpenTab
          : row.kind == Row::kClosedTab ? CommandRowKind::kClosedTab
          : row.kind == Row::kHistory   ? CommandRowKind::kHistory
                                        : CommandRowKind::kNavigation;
      display.push_back({kind, labels.title.c_str(), labels.detail.c_str(),
                         action, row.selected, row.enabled && supported});
    }
    const auto provider = CefString(command_->provider_name()).ToWString();
    receiver(sink, display.data(), display.size(), provider.c_str());
  }

  CommandResult Submit(std::optional<size_t> index, bool provider_only) {
    if (!command_ || closing_ || unload_)
      return CommandResult::kNone;
    const auto result = command_->Submit(index, provider_only);
    if (result.kind == ResultKind::kProvider)
      return CommandResult::kProvider;
    if (result.kind == ResultKind::kSelectTab) {
      if (OwnsTab(result.value))
        return CommandResult::kDismiss;
      Status(L"Open that tab from its current window.");
      return CommandResult::kNone;
    }
    if (result.kind == ResultKind::kNavigateNewTab) {
      Status(L"Open a new tab from the main window to keep this Essential.");
      return CommandResult::kNone;
    }
    if (result.kind != ResultKind::kNavigate)
      return CommandResult::kNone;
    return Navigate(ValidateHttpURL(result.value)) ? CommandResult::kDismiss
                                                   : CommandResult::kNone;
  }

  bool Navigate(const std::string& url) {
    if (!CanUsePage() || discarding_browser_)
      return false;
    if (!Allows(url, tab_id_)) {
      Status(L"This address cannot open in this window’s profile.");
      return false;
    }
    if (!browser_) {
      const auto hwnd = ui_.hwnd(handle_);
      if (!hwnd || bounds_.IsEmpty()) {
        Status(L"Could not open the page.");
        return false;
      }
      CefWindowInfo info;
      info.SetAsChild(hwnd, bounds_);
      info.runtime_style = CEF_RUNTIME_STYLE_ALLOY;
      opening_ = true;
      browser_ = CefBrowserHost::CreateBrowserSync(info, this, "about:blank",
                                                   {}, nullptr, context_);
      opening_ = false;
      if (!browser_) {
        Status(L"Could not open the page.");
        return false;
      }
      const auto actual = browser_->GetHost()->GetRequestContext();
      if (!actual || !actual->IsSame(context_) || !browser_->GetMainFrame()) {
        DiscardUnregisteredBrowser();
        Status(L"Could not prepare this window’s profile.");
        return false;
      }
      const auto added = session_.ApplyNavigation(
          desktop::WorkspaceAction::kAddTab, space_, url, "", profile_);
      if (!added || added.id.empty()) {
        DiscardUnregisteredBrowser();
        Status(L"Could not save the new tab.");
        return false;
      }
      tab_id_ = added.id;
      url_ = url;
      workspace_changed_.Run();
      const auto flags = CefCommandLine::GetGlobalCommandLine();
      if (!flags->HasSwitch("disable-renderer-accessibility") &&
          flags->HasSwitch("force-renderer-accessibility")) {
        browser_->GetHost()->SetAccessibilityState(STATE_ENABLED);
      }
    }
    const auto frame = browser_->GetMainFrame();
    if (!frame)
      return false;
    Status(L"");
    Update();
    frame->LoadURL(url);
    return true;
  }

  void DiscardUnregisteredBrowser() {
    discarding_browser_ = true;
    browser_->GetHost()->CloseBrowser(true);
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) override {
    if (!browser || !frame || !request)
      return true;
    const auto actual = browser->GetHost()->GetRequestContext();
    if (!actual || !actual->IsSame(context_))
      return true;
    if (opening_ && request->GetURL() == "about:blank")
      return false;
    if (!Matches(browser) || !CanUsePage() || discarding_browser_)
      return true;
    if (!frame->IsMain())
      return false;
    if (request->GetURL() == "about:blank" && tab_id_.empty())
      return false;
    if (Allows(ValidateHttpURL(request->GetURL().ToString()), tab_id_))
      return false;
    Status(L"This address cannot open in this window’s profile.");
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

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser>,
                        CefRefPtr<CefFrame>,
                        const CefString&,
                        cef_window_open_disposition_t mode,
                        bool) override {
    return mode != CEF_WOD_CURRENT_TAB;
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
    const auto validated = ValidateHttpURL(url.ToString());
    if (!validated.empty()) {
      url_ = validated;
      SavePage();
      Update();
    }
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override {
    if (!Matches(browser) || tab_id_.empty())
      return;
    title_ = title.ToString();
    SavePage();
    Update();
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool,
                            bool,
                            bool) override {
    if (Matches(browser))
      Update();
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode error,
                   const CefString&,
                   const CefString&) override {
    if (Matches(browser) && frame->IsMain() && error != ERR_ABORTED)
      Status(L"Could not load the page.");
  }

  void SavePage() {
    if (!CanUsePage() || tab_id_.empty() || !Allows(url_, tab_id_))
      return;
    const auto result = session_.ApplyNavigation(
        desktop::WorkspaceAction::kUpdateTab, tab_id_, url_, title_, profile_);
    if (!result)
      Status(L"Could not save this tab.");
  }

  std::wstring Address() const {
    CefURLParts parts;
    if (url_.empty() || !CefParseURL(url_, parts))
      return L"Search or Enter URL…";
    const bool insecure = CefString(&parts.scheme) == "http";
    std::wstring text = insecure ? L"Not secure  ·  " : L"";
    if (show_full_url_)
      return text + CefString(url_).ToWString();
    text += CefString(&parts.host).ToWString();
    const auto port = CefString(&parts.port).ToWString();
    if (!port.empty())
      text += L":" + port;
    return text;
  }

  bool PresentPage(HWND child) {
    return SetWindowPos(child, HWND_TOP, bounds_.x, bounds_.y, bounds_.width,
                        bounds_.height, SWP_NOACTIVATE | SWP_SHOWWINDOW) &&
           (!island_ || island_->present_page(handle_, child));
  }

  bool PrepareIslandPage(HWND parent, const CefRefPtr<CefBrowser>& browser) {
    if (!island_)
      return true;
    if (!IsAttachedTo(browser, parent) || bounds_.IsEmpty())
      return false;
    const HWND child = browser->GetHost()->GetWindowHandle();
    // The source mask is in its old viewport coordinates. Verify the new
    // viewport before Swift selects the borrowed tab in this window.
    return SetWindowRgn(child, nullptr, FALSE) && PresentPage(child) &&
           IsAttachedTo(browser, parent);
  }

  void Layout() {
    if (!handle_ || moving_browser_)
      return;
    const auto parent = ui_.hwnd(handle_);
    const auto child = IsAttachedTo(browser_, parent)
                           ? browser_->GetHost()->GetWindowHandle()
                           : nullptr;
    if (child) {
      if (!tab_id_.empty() && visible_ && !unload_ && !command_ &&
          !bounds_.IsEmpty() && PresentPage(child)) {
        return;
      }
      ShowWindow(child, SW_HIDE);
    }
    if (island_)
      island_->present_page(handle_, nullptr);
  }

  void Focus() {
    const auto parent = handle_ ? ui_.hwnd(handle_) : nullptr;
    if (IsAttachedTo(browser_, parent) && visible_ && !moving_browser_ &&
        !closing_ && !unload_ && !command_ &&
        IsWindowVisible(browser_->GetHost()->GetWindowHandle()) &&
        GetForegroundWindow() == parent) {
      browser_->GetHost()->SetFocus(true);
    }
  }

  void Update() {
    if (!handle_)
      return;
    const auto address = Address();
    const auto title = title_.empty()
                           ? (url_.empty() ? std::wstring(L"New Tab") : address)
                           : CefString(title_).ToWString();
    const TabDisplay tab{title.c_str(), true, 1};
    const bool has_page = browser_ && !tab_id_.empty();
    ui_.update(handle_, has_page ? &tab : nullptr, has_page ? 1 : 0,
               address.c_str(), has_page && browser_->CanGoBack(),
               has_page && browser_->CanGoForward(),
               has_page && browser_->IsLoading(), has_page);
    Layout();
  }

  void Status(const wchar_t* text) { ui_.status(handle_, text); }

  bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser,
                     const CefKeyEvent& event,
                     CefEventHandle,
                     bool*) override {
    if (!Matches(browser) || event.type != KEYEVENT_RAWKEYDOWN)
      return false;
    const auto modifiers =
        event.modifiers &
        (EVENTFLAG_CONTROL_DOWN | EVENTFLAG_SHIFT_DOWN | EVENTFLAG_ALT_DOWN |
         EVENTFLAG_COMMAND_DOWN | EVENTFLAG_ALTGR_DOWN);
    if (modifiers == EVENTFLAG_ALT_DOWN &&
        (event.windows_key_code == VK_LEFT ||
         event.windows_key_code == VK_RIGHT)) {
      const HWND owner = handle_ ? ui_.hwnd(handle_) : nullptr;
      const HWND page = browser->GetHost()->GetWindowHandle();
      const HWND focus = GetFocus();
      const bool back = event.windows_key_code == VK_LEFT;
      if ((event.modifiers & EVENTFLAG_IS_REPEAT) || !CanUsePage() ||
          !visible_ || command_ || !IsAttachedTo(browser, owner) ||
          GetForegroundWindow() != owner || !IsWindowEnabled(owner) ||
          !IsWindowVisible(page) || !IsWindowEnabled(page) || !focus ||
          (focus != page && !IsChild(page, focus)) ||
          (can_use_page_history_ && !can_use_page_history_(owner)) ||
          !(back ? browser->CanGoBack() : browser->CanGoForward())) {
        return false;
      }
      Run(back ? Action::kBack : Action::kForward, 0);
      return true;
    }
    if (modifiers != EVENTFLAG_CONTROL_DOWN)
      return false;
    switch (event.windows_key_code) {
      case 'L':
        Run(Action::kLocation, 0);
        return true;
      case 'R':
        Run(Action::kReload, 0);
        return true;
      default:
        return false;
    }
  }

  void Run(Action action, size_t index) {
    if (action == Action::kEndCommandSession) {
      command_.reset();
      return;
    }
    if (action == Action::kCloseWindow) {
      Close();
      return;
    }
    if (!CanUsePage())
      return;
    switch (action) {
      case Action::kNewTab:
      case Action::kLocation:
        OpenCommand();
        break;
      case Action::kDismiss:
        Layout();
        if (!index)
          Focus();
        break;
      case Action::kSelect:
        Focus();
        break;
      case Action::kBack:
        if (browser_ && browser_->CanGoBack())
          browser_->GoBack();
        break;
      case Action::kForward:
        if (browser_ && browser_->CanGoForward())
          browser_->GoForward();
        break;
      case Action::kReload:
        if (browser_) {
          if (browser_->IsLoading())
            browser_->StopLoad();
          else
            browser_->Reload();
        }
        break;
      default:
        break;
    }
  }

  void Close() {
    if (closing_ || moving_browser_ || unload_)
      return;
    closing_ = true;
    ui_.command(handle_, false, L"");
    if (borrowed_parent_) {
      const auto browser = browser_;
      if (!browser || !browser->IsValid() ||
          browser->GetHost()->IsReadyToBeClosed()) {
        closing_ = false;
        return;
      }
      const HWND child = ui_.hwnd(handle_);
      const HWND source = borrowed_parent_;
      moving_browser_ = true;
      const bool returned = MoveBrowser(browser, child, source);
      moving_browser_ = false;
      if (!OwnsBorrowedBrowser(browser))
        return;
      if (!returned && !IsAttachedTo(browser, source)) {
        closing_ = false;
        Update();
        Status(L"Could not return this page. Try closing the window again.");
        Focus();
        return;
      }
      ClearBorrowedBrowser();
      Layout();
      workspace_changed_.Run();
      RequestNativeClose();
    } else if (browser_ && !discarding_browser_) {
      browser_->GetHost()->CloseBrowser(false);
    } else if (!browser_) {
      RequestNativeClose();
    }
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool reload,
                            CefRefPtr<CefJSDialogCallback> callback) override {
    const HWND parent = handle_ ? ui_.hwnd(handle_) : nullptr;
    if (!Matches(browser) || moving_browser_ || unload_ ||
        !IsAttachedTo(browser, parent)) {
      callback->Continue(false, {});
      return true;
    }
    unload_ = std::move(callback);
    const auto prompt = ++prompt_;
    Layout();
    const auto context =
        new Prompt{CefRefPtr<RegularChild>(this), prompt, browser, parent};
    ui_.prompt(handle_, reload, context, [](void* opaque, bool approved) {
      const std::unique_ptr<Prompt> request(static_cast<Prompt*>(opaque));
      auto& self = *request->owner;
      if (self.prompt_ != request->id || !self.unload_)
        return;
      auto reply = std::exchange(self.unload_, nullptr);
      approved = approved && self.Matches(request->browser) &&
                 self.ui_.hwnd(self.handle_) == request->parent &&
                 IsAttachedTo(request->browser, request->parent);
      if (!approved)
        self.closing_ = false;
      reply->Continue(approved, {});
      if (!self.closing_) {
        self.Layout();
        self.Focus();
      }
    });
    return true;
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser) || !unload_)
      return;
    unload_ = nullptr;
    closing_ = false;
    ui_.cancel_prompt(handle_);
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser))
      return false;
    CefPostTask(TID_UI,
                base::BindOnce(
                    [](CefRefPtr<RegularChild> self, RegularWindowHandle handle,
                       CefRefPtr<CefBrowser> browser) {
                      if (self->handle_ != handle || !self->Matches(browser))
                        return;
                      const auto parent = self->ui_.hwnd(handle);
                      const auto child = browser->GetHost()->GetWindowHandle();
                      if (parent && child && GetParent(child) == parent)
                        DestroyWindow(child);
                    },
                    CefRefPtr<RegularChild>(this), handle_, browser));
    return true;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (!browser_ || !browser->IsSame(browser_))
      return;
    const bool borrowed = OwnsBorrowedBrowser(browser);
    if (borrowed) {
      ClearBorrowedBrowser();
      closing_ = true;
      if (!handle_) {
        std::move(closed_).Run();
        return;
      }
    } else {
      browser_ = nullptr;
    }
    discarding_browser_ = false;
    if (closing_)
      RequestNativeClose();
    else
      Update();
  }

  void RequestNativeClose() {
    if (!ui_.request_close(handle_)) {
      closing_ = false;
      Status(L"Could not close this window.");
    }
  }

  void NativeClosed() {
    CefPostTask(
        TID_UI,
        base::BindOnce(
            [](CefRefPtr<RegularChild> self, RegularWindowHandle handle) {
              if (self->handle_ != handle || !self->ui_.retire(handle)) {
                return;
              }
              self->handle_ = 0;
              self->command_.reset();
              if (!self->borrowed_parent_)
                std::move(self->closed_).Run();
            },
            CefRefPtr<RegularChild>(this), handle_));
  }

  struct Prompt {
    CefRefPtr<RegularChild> owner;
    uint64_t id;
    CefRefPtr<CefBrowser> browser;
    HWND parent;
  };

  const RegularChildApi& ui_;
  const RegularChildIslandApi* island_;
  const CanUsePageHistory can_use_page_history_;
  desktop::RegularWindow session_;
  const desktop::ProfileContexts& profiles_;
  bool show_full_url_;
  base::RepeatingClosure workspace_changed_;
  Closed closed_;
  CefRefPtr<CefRequestContext> context_;
  CefRefPtr<CefBrowser> browser_;
  HWND borrowed_parent_ = nullptr;
  std::optional<desktop::CommandBarSession> command_;
  CefRefPtr<CefJSDialogCallback> unload_;
  RegularWindowHandle handle_ = 0;
  uint64_t prompt_ = 0;
  CefRect bounds_;
  std::string space_, profile_, tab_id_, url_, title_;
  bool visible_ = false;
  bool opening_ = false;
  bool closing_ = false;
  bool discarding_browser_ = false;
  bool moving_browser_ = false;
  bool borrowed_selected_ = false;
  IMPLEMENT_REFCOUNTING(RegularChild);
};

}  // namespace aven::windows

#endif
