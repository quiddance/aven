#ifndef AVEN_LINUX_PROTOTYPE_PRIVATE_WINDOW_H_
#define AVEN_LINUX_PROTOTYPE_PRIVATE_WINDOW_H_

#include <algorithm>
#include <array>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "aven_view.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/cef_client.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_request_context_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/views/cef_browser_view_delegate.h"
#include "include/views/cef_textfield_delegate.h"
#include "include/views/cef_window_delegate.h"
#include "include/wrapper/cef_closure_task.h"
#include "navigation.h"
#include "workspace.h"

namespace aven::linux_ui {

// This handler belongs to the private Chromium context alone. It also applies
// to resource requests with no browser identity, such as a service worker.
class PrivateRequestContext final : public CefRequestContextHandler,
                                    public CefResourceRequestHandler {
 public:
  using Ready = base::OnceCallback<void(CefRefPtr<CefRequestContext>)>;

  explicit PrivateRequestContext(std::weak_ptr<Ready> ready)
      : ready_(std::move(ready)) {}

 private:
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
    // Data/blob documents are blocked at navigation, while sites can still use
    // them for embedded media. External protocols never get an OS handoff.
    CefURLParts parts;
    const bool parsed = CefParseURL(request->GetURL(), parts);
    const auto scheme = CefString(&parts.scheme).ToString();
    const bool web = parsed && (scheme == "http" || scheme == "https");
    const bool embedded =
        parsed && !is_navigation && (scheme == "data" || scheme == "blob");
    if (is_download || (!web && !embedded))
      disable_default_handling = true;
    return this;
  }

  void OnProtocolExecution(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefRequest>,
                           bool& allow_os_execution) override {
    allow_os_execution = false;
  }

  std::weak_ptr<Ready> ready_;
  IMPLEMENT_REFCOUNTING(PrivateRequestContext);
};

// A single-window, single-page native client. The regular client does not see
// its browser IDs, events, storage or command results.
class PrivateBrowserWindow final : public CefWindowDelegate,
                                   public CefButtonDelegate,
                                   public CefTextfieldDelegate,
                                   public CefClient,
                                   public CefRequestHandler,
                                   public CefLifeSpanHandler,
                                   public CefJSDialogHandler,
                                   public CefDisplayHandler,
                                   public CefLoadHandler,
                                   public CefDownloadHandler,
                                   public CefContextMenuHandler,
                                   public CefBrowserViewDelegate {
 public:
  using VerifyContext = base::OnceCallback<bool(CefRefPtr<CefRequestContext>)>;
  using Closed = base::OnceCallback<void(std::string)>;

  PrivateBrowserWindow(desktop::PrivateWindow session,
                       VerifyContext verify,
                       Closed closed)
      : session_(std::move(session)),
        verify_(std::move(verify)),
        closed_(std::move(closed)) {}

  void Start() {
    ready_ = std::make_shared<PrivateRequestContext::Ready>(
        base::BindOnce(&PrivateBrowserWindow::ContextReady,
                       CefRefPtr<PrivateBrowserWindow>(this)));
    context_ = CefRequestContext::CreateContext(
        CefRequestContextSettings{}, new PrivateRequestContext(ready_));
    if (!context_)
      Finish("Could not create the private browser context.");
  }

  void Activate() {
    if (!window_)
      return;
    window_->Show();
    window_->BringToTop();
    window_->Activate();
  }

 private:
  enum Control {
    kNew = 1,
    kLocation,
    kBack,
    kForward,
    kReload,
    kMinimize,
    kMaximize,
    kClose,
    kCloseCaption,
    kDismiss,
    kStay,
    kLeave,
    kReopen,
    kSidebar,
    kCommandRow,
    kContents
  };

  struct Prompt {
    CefRefPtr<CefPanel> scrim;
    CefRefPtr<CefLabelButton> blocker;
    CefRefPtr<CefPanel> panel;
    CefRefPtr<CefLabelButton> message;
    CefRefPtr<CefLabelButton> stay;
    CefRefPtr<CefLabelButton> leave;
    CefRefPtr<CefOverlayController> shade;
    CefRefPtr<CefOverlayController> overlay;
  };

  void ContextReady(CefRefPtr<CefRequestContext> context) {
    ready_.reset();
    if (!context_ || !context || !context_->IsSame(context) ||
        context->IsGlobal() || !context->GetCachePath().empty() || !verify_ ||
        !std::move(verify_).Run(context)) {
      Finish("Could not verify separate private browser storage.");
      return;
    }
    for (const auto& row : session_->rows()) {
      if (row.kind == desktop::WorkspaceRowKind::kSpace && row.selected())
        space_id_ = row.id;
      if (row.kind == desktop::WorkspaceRowKind::kSidebar)
        right_ = (row.flags & desktop::WorkspaceRow::kRight) != 0;
    }
    if (space_id_.empty() || !CefWindow::CreateTopLevelWindow(this))
      Finish("Could not open the private window.");
  }

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }
  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }
  bool IsFrameless(CefRefPtr<CefWindow>) override { return true; }
  CefSize GetPreferredSize(CefRefPtr<CefView>) override {
    return {appearance::kInitialWindowWidth, appearance::kInitialWindowHeight};
  }
  CefSize GetMinimumSize(CefRefPtr<CefView>) override {
    return {appearance::kMinimumWindowWidth, appearance::kMinimumWindowHeight};
  }
  bool GetLinuxWindowProperties(CefRefPtr<CefWindow>,
                                CefLinuxWindowProperties& properties) override {
    CefString(&properties.wayland_app_id) = "aven-prototype";
    CefString(&properties.wm_class_class) = "Aven";
    return true;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window_ = window;
    window_->SetTitle("Aven — Private Browsing");
    window_->SetToFillLayout();
    background_ = BrowserBackground::From(window_, true);
    background_.window = ToColor(appearance::kPrivateBackground);
    background_.sidebar = Blend(background_.window, 0xff000000,
                                appearance::kSidebarBackgroundOpacity);
    background_.address = Blend(background_.sidebar, background_.foreground,
                                appearance::kAddressBackgroundOpacity);
    background_.selection = Blend(background_.sidebar, background_.foreground,
                                  appearance::kTabRowSelectedOpacity);
    background_.command_bar =
        Blend(background_.window, background_.foreground, 0.08);
    contents_ = CefPanel::CreatePanel(this);
    contents_->SetID(kContents);
    window_->AddChildView(contents_);
    contents_->SetBackgroundColor(background_.window);
    sidebar_ = CefPanel::CreatePanel(nullptr);
    sidebar_->SetBackgroundColor(background_.sidebar);
    pages_ = CefPanel::CreatePanel(nullptr);
    pages_->SetToFillLayout();
    pages_->SetBackgroundColor(background_.window);
    contents_->AddChildView(pages_);
    contents_->AddChildView(sidebar_);
    caption_ = {Button(sidebar_, kMinimize, "−", "Minimize"),
                Button(sidebar_, kMaximize, "□", "Maximize"),
                Button(sidebar_, kCloseCaption, "×", "Close Private Window")};
    navigation_ = {Button(sidebar_, kBack, "←", "Back"),
                   Button(sidebar_, kForward, "→", "Forward"),
                   Button(sidebar_, kReload, "↻", "Reload")};
    address_ = Button(sidebar_, kLocation, kSearchOrEnterURL, "Open Location",
                      background_.address);
    header_ = Label(sidebar_, "Private Browsing", background_.sidebar);
    header_->SetFontList("Sans, Medium 13px");
    tab_ = Button(sidebar_, kReopen, "", "", background_.selection);
    sidebar_status_ = Label(sidebar_, "", background_.sidebar);
    empty_ = CefPanel::CreatePanel(nullptr);
    empty_->SetBackgroundColor(background_.window);
    empty_title_ = Label(empty_, "Private Browsing", background_.window);
    empty_title_->SetFontList("Sans, Medium 17px");
    empty_hint_ = Label(
        empty_,
        "Cookies and browsing activity are cleared when this window closes.",
        background_.window);
    empty_hint_->SetFontList("Sans, 12px");
    empty_action_ = Button(empty_, kNew, "Search or enter a URL  ·  Ctrl+T",
                           "New Private Tab", background_.address);
    for (const auto& label : {empty_title_, empty_hint_, empty_action_})
      label->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    contents_->AddChildView(empty_);

    BuildCommand();
    BuildPrompt();
    window_->SetAccelerator(kNew, 'T', false, true, false, true);
    window_->SetAccelerator(kLocation, 'L', false, true, false, true);
    window_->SetAccelerator(kClose, 'W', false, true, false, true);
    window_->SetAccelerator(kReload, 'R', false, true, false, true);
    window_->SetAccelerator(kSidebar, 'S', false, true, false, true);
    window_->SetAccelerator(kReopen, 'N', true, true, false, true);
    window_->SetAccelerator(kDismiss, 27, false, false, false, true);
    UpdatePageControls();
    Layout();
    Activate();
    empty_action_->RequestFocus();
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<PrivateBrowserWindow> self) {
                              if (self->window_) {
                                self->RefreshPaint();
                                self->Layout();
                              }
                            },
                            CefRefPtr<PrivateBrowserWindow>(this)));
  }

  CefRefPtr<CefLabelButton> Button(CefRefPtr<CefPanel> panel,
                                   int id,
                                   const std::string& text,
                                   const std::string& name,
                                   cef_color_t color = 0) {
    auto button = CefLabelButton::CreateLabelButton(this, text);
    button->SetID(id);
    button->SetAccessibleName(name);
    button->SetTooltipText(name);
    button->SetFontList("Sans, 14px");
    button->SetInsets({});
    StyleButton(button, color ? color : background_.sidebar,
                background_.foreground, background_.secondary);
    SetSharedControlText(button, text, background_.foreground);
    panel->AddChildView(button);
    return button;
  }

  CefRefPtr<CefLabelButton> Label(CefRefPtr<CefPanel> panel,
                                  const std::string& text,
                                  cef_color_t color) {
    auto label = Button(panel, 0, text, text, color);
    label->SetFocusable(false);
    label->SetInkDropEnabled(false);
    return label;
  }

  void BuildCommand() {
    command_.scrim = CefPanel::CreatePanel(nullptr);
    command_.scrim->SetToFillLayout();
    command_.dismiss =
        Button(command_.scrim, kDismiss, "", "Dismiss command bar");
    command_.dismiss->SetFocusable(false);
    command_.dismiss->SetInkDropEnabled(false);
    command_.scrim_overlay =
        window_->AddOverlayView(command_.scrim, CEF_DOCKING_MODE_CUSTOM, true);
    command_.panel = CefPanel::CreatePanel(nullptr);
    command_.input = CefTextfield::CreateTextfield(this);
    command_.input->SetAccessibleName("Search or Enter URL");
    command_.input->SetPlaceholderText(kSearchOrEnterURL);
    command_.input->SetFontList("Sans, 17px");
    command_.input->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorTextfieldBackground));
    command_.panel->AddChildView(command_.input);
    command_.result = Label(command_.panel, "Search or enter a URL.",
                            background_.command_bar);
    command_.overlay =
        window_->AddOverlayView(command_.panel, CEF_DOCKING_MODE_CUSTOM, true);
    command_.Apply(background_);
    command_.Present(false);
  }

  void BuildPrompt() {
    prompt_.scrim = CefPanel::CreatePanel(nullptr);
    prompt_.scrim->SetToFillLayout();
    prompt_.blocker = Button(prompt_.scrim, 0, "", "");
    prompt_.blocker->SetFocusable(false);
    prompt_.blocker->SetInkDropEnabled(false);
    prompt_.shade =
        window_->AddOverlayView(prompt_.scrim, CEF_DOCKING_MODE_CUSTOM, true);
    prompt_.panel = CefPanel::CreatePanel(nullptr);
    prompt_.panel->SetBackgroundColor(background_.command_bar);
    prompt_.message = Label(prompt_.panel, "", background_.command_bar);
    prompt_.stay = Button(prompt_.panel, kStay, "Stay on Page", "Stay on Page",
                          background_.address);
    prompt_.leave = Button(prompt_.panel, kLeave, "Leave Page", "Leave Page",
                           background_.selection);
    prompt_.overlay =
        window_->AddOverlayView(prompt_.panel, CEF_DOCKING_MODE_CUSTOM, true);
    prompt_.shade->SetVisible(false);
    prompt_.overlay->SetVisible(false);
  }

  void OnWindowBoundsChanged(CefRefPtr<CefWindow>, const CefRect&) override {
    if (prompt_.overlay)
      Layout();
  }

  void OnLayoutChanged(CefRefPtr<CefView> view, const CefRect&) override {
    if (view->GetID() == kContents && prompt_.overlay)
      Layout();
  }

  void OnThemeChanged(CefRefPtr<CefView> view) override {
    if (window_ && view->IsSame(window_) && prompt_.overlay)
      RefreshPaint();
  }

  void RefreshPaint() {
    window_->SetBackgroundColor(background_.window);
    contents_->SetBackgroundColor(background_.window);
    sidebar_->SetBackgroundColor(background_.sidebar);
    pages_->SetBackgroundColor(background_.window);
    empty_->SetBackgroundColor(background_.window);
    const auto paint = [&](CefRefPtr<CefLabelButton> button,
                           cef_color_t color) {
      StyleButton(button, color, background_.foreground, background_.secondary);
    };
    for (const auto& button : caption_)
      paint(button, background_.sidebar);
    for (const auto& button : navigation_)
      paint(button, background_.sidebar);
    SetSharedControlIcon(navigation_[0], "arrow.left", background_.foreground);
    SetSharedControlIcon(navigation_[1], "arrow.right", background_.foreground);
    SetSharedControlIcon(navigation_[2], "arrow.clockwise", background_.foreground);
    paint(header_, background_.sidebar);
    paint(sidebar_status_, background_.sidebar);
    paint(address_, background_.address);
    paint(tab_, background_.selection);
    paint(empty_title_, background_.window);
    paint(empty_hint_, background_.window);
    paint(empty_action_, background_.address);
    command_.Apply(background_);
    command_.input->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorTextfieldBackground));
    PaintPrompt();
  }

  void PaintPrompt() {
    const auto paint = [&](CefRefPtr<CefLabelButton> button,
                           cef_color_t color) {
      StyleButton(button, color, background_.foreground, background_.secondary);
    };
    prompt_.scrim->SetBackgroundColor(0);
    prompt_.blocker->SetBackgroundColor(CefColorSetARGB(84, 0, 0, 0));
    prompt_.panel->SetBackgroundColor(background_.command_bar);
    paint(prompt_.message, background_.command_bar);
    paint(prompt_.stay, background_.address);
    paint(prompt_.leave, background_.selection);
  }

  void Layout() {
    const auto size = contents_->GetSize();
    if (size.width <= 0 || size.height <= 0)
      return;
    const int dock = sidebar_visible_
                         ? std::min(appearance::kSidebarWidth, size.width / 2)
                         : 0;
    const int separator = dock ? appearance::kSidebarDividerWidth : 0;
    const int x = right_ ? 0 : dock + separator;
    const int w = std::max(0, size.width - dock - separator);
    sidebar_->SetVisible(sidebar_visible_);
    sidebar_->SetBounds({right_ ? size.width - dock : 0, 0, dock, size.height});
    pages_->SetBounds({x, 0, w, size.height});
    pages_->Layout();
    empty_->SetBounds({x, 0, w, size.height});
    const int center = (size.height - 107) / 2;
    empty_title_->SetBounds({0, center, w, 30});
    empty_hint_->SetBounds({0, center + 29, w, 30});
    const int action_width = std::min(230, w);
    empty_action_->SetBounds(
        {(w - action_width) / 2, center + 67, action_width, 36});
    const int inset = 6;
    const int target = appearance::kSidebarHeaderButtonSize;
    for (size_t i = 0; i < caption_.size(); ++i) {
      const int offset = static_cast<int>(i) * target;
      caption_[i]->SetBounds({inset + offset, 10, target, target});
      navigation_[i]->SetBounds(
          {dock - inset - 3 * target + offset, 10, target, target});
    }
    const int dock_content = std::max(0, dock - 2 * inset);
    address_->SetBounds({inset, 47, dock_content, appearance::kAddressHeight});
    header_->SetBounds({inset, 102, dock_content, 28});
    tab_->SetBounds({inset, 138, dock_content, appearance::kTabRowHeight});
    sidebar_status_->SetBounds(
        {inset, 181, dock_content, appearance::kTabRowHeight});
    command_.Layout(size.width, size.height, command_rows_.size());
    const int command_width = command_.overlay->GetBounds().width;
    for (size_t i = 0; i < row_buttons_.size(); ++i) {
      row_buttons_[i]->SetBounds(
          {8,
           appearance::kCommandBarInputHeight + 8 +
               static_cast<int>(i) * (appearance::kCommandBarRowHeight +
                                      appearance::kCommandBarRowSpacing),
           command_width - 16, appearance::kCommandBarRowHeight});
    }
    const int prompt_width = std::min(440, size.width);
    prompt_.shade->SetBounds({0, 0, size.width, size.height});
    prompt_.overlay->SetBounds({(size.width - prompt_width) / 2,
                                (size.height - 112) / 2, prompt_width, 112});
    prompt_.message->SetBounds({10, 12, prompt_width - 20, 36});
    prompt_.stay->SetBounds({prompt_width - 234, 61, 110, 36});
    prompt_.leave->SetBounds({prompt_width - 116, 61, 106, 36});
    if (dock) {
      std::vector<CefDraggableRegion> regions;
      const int sx = right_ ? size.width - dock : 0;
      const int drag_width = dock - 2 * (inset + 3 * target);
      if (drag_width > 0)
        regions.emplace_back(cef_draggable_region_t{
            {sx + inset + 3 * target, 0, drag_width, 44}, true});
      window_->SetDraggableRegions(regions);
    } else {
      window_->SetDraggableRegions({});
    }
  }

  void OnButtonPressed(CefRefPtr<CefButton> button) override {
    if (button->GetID() == kCommandRow) {
      for (size_t index = 0; index < row_buttons_.size(); ++index) {
        if (row_buttons_[index]->IsSame(button)) {
          CefPostTask(TID_UI,
                      base::BindOnce(&PrivateBrowserWindow::SubmitChoice,
                                     CefRefPtr<PrivateBrowserWindow>(this),
                                     index, command_revision_));
          return;
        }
      }
      return;
    }
    Run(button->GetID());
  }

  bool OnAccelerator(CefRefPtr<CefWindow>, int action) override {
    if (action == kDismiss && !command_session_ && !unload_)
      return false;
    Run(action);
    return true;
  }

  bool OnKeyEvent(CefRefPtr<CefTextfield>, const CefKeyEvent& event) override {
    if (!command_session_ || event.type != KEYEVENT_RAWKEYDOWN)
      return false;
    switch (event.windows_key_code) {
      case 13:
        Submit();
        return true;
      case 27:
        DismissCommand();
        return true;
      case 38:
      case 40:
        command_session_->MoveSelection(event.windows_key_code == 38 ? -1 : 1);
        RenderCommandRows();
        return true;
      case 9:
        return Submit({}, true);
      default:
        return false;
    }
  }

  void OnAfterUserAction(CefRefPtr<CefTextfield>) override {
    if (!command_session_)
      return;
    command_session_->SetQuery(command_.input->GetText().ToString());
    RenderCommandRows();
  }

  void Run(int action) {
    if (!window_)
      return;
    if (unload_) {
      if (action == kStay || action == kDismiss || action == kClose)
        FinishUnload(false);
      else if (action == kLeave)
        FinishUnload(true);
      else if (action == kReopen)
        Activate();
      return;
    }
    if (close_requested_ || detaching_)
      return;
    const auto browser = page_ ? page_->GetBrowser() : nullptr;
    switch (action) {
      case kNew:
        if (!page_)
          ShowCommand(false);
        break;
      case kLocation:
        ShowCommand(!!page_);
        break;
      case kBack:
        if (browser)
          browser->GoBack();
        break;
      case kForward:
        if (browser)
          browser->GoForward();
        break;
      case kReload:
        if (browser)
          browser->Reload();
        break;
      case kMinimize:
        window_->Minimize();
        break;
      case kMaximize:
        if (window_->IsMaximized())
          window_->Restore();
        else
          window_->Maximize();
        break;
      case kClose:
        if (command_session_)
          DismissCommand();
        else
          window_->Close();
        break;
      case kCloseCaption:
        window_->Close();
        break;
      case kDismiss:
        DismissCommand();
        break;
      case kReopen:
        if (!page_)
          Activate();
        else
          FocusPage();
        break;
      case kSidebar:
        if (session_->Apply(desktop::WorkspaceAction::kSetSidebarVisible, {},
                            sidebar_visible_ ? "false" : "true")) {
          sidebar_visible_ = !sidebar_visible_;
          Layout();
          FocusPage();
        }
        break;
    }
  }

  void ShowCommand(bool edit) {
    if (command_session_)
      return;
    auto command = session_->NewCommandBar(edit);
    if (!command)
      return;
    command_session_ = std::move(command);
    command_.result->SetText("Search or enter a URL.");
    command_.result->SetAccessibleName("Search or enter a URL.");
    command_.input->SetText(edit ? committed_url_ : "");
    command_session_->SetQuery(command_.input->GetText().ToString());
    pages_->SetEnabled(false);
    sidebar_->SetEnabled(false);
    empty_->SetEnabled(false);
    RenderCommandRows();
    command_.Present(true);
    command_.Apply(background_);
    command_.input->RequestFocus();
    command_.input->SelectAll(false);
  }

  void RenderCommandRows() {
    command_query_ = command_.input->GetText().ToString();
    ++command_revision_;
    for (const auto& button : row_buttons_)
      command_.panel->RemoveChildView(button);
    row_buttons_.clear();
    command_rows_ = command_session_->rows();
    command_.result->SetVisible(command_rows_.empty());
    for (const auto& row : command_rows_) {
      auto button = Button(
          command_.panel, kCommandRow, row.title, row.title,
          row.selected ? background_.selection : background_.command_bar);
      button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_LEFT);
      button->SetInsets({0, 12, 0, 12});
      button->SetEnabled(row.enabled);
      row_buttons_.push_back(std::move(button));
    }
    Layout();
  }

  void SubmitChoice(size_t index, size_t revision) {
    if (revision == command_revision_)
      Submit(index);
  }

  bool Submit(std::optional<size_t> index = {}, bool provider_only = false) {
    if (!command_session_)
      return false;
    const auto query = command_.input->GetText().ToString();
    if (query != command_query_) {
      command_session_->SetQuery(query);
      if (index) {
        RenderCommandRows();
        return true;
      }
      command_session_->rows();
    }
    const auto result = command_session_->Submit(index, provider_only);
    switch (result.kind) {
      case desktop::CommandBarSubmissionKind::kProvider:
        command_.input->SetText("");
        command_.input->SetPlaceholderText("Search " + result.value);
        RenderCommandRows();
        return true;
      case desktop::CommandBarSubmissionKind::kSelectTab:
        if (!provider_only && result.value == tab_id_)
          DismissCommand();
        return !provider_only;
      case desktop::CommandBarSubmissionKind::kNavigateNewTab:
      case desktop::CommandBarSubmissionKind::kNavigate: {
        if (provider_only)
          return false;
        const auto url = ValidateHttpURL(result.value);
        if (url.empty() || !OpenPage(url))
          ShowStatus("Could not open this address privately.");
        else
          DismissCommand();
        return true;
      }
      case desktop::CommandBarSubmissionKind::kNone:
        if (!provider_only)
          RenderCommandRows();
        return false;
    }
    return false;
  }

  void DismissCommand() {
    if (!command_session_)
      return;
    command_session_.reset();
    command_rows_.clear();
    command_.Present(false);
    command_.input->SetPlaceholderText(kSearchOrEnterURL);
    pages_->SetEnabled(true);
    sidebar_->SetEnabled(true);
    empty_->SetEnabled(true);
    FocusPage();
  }

  void FocusPage() {
    if (page_) {
      page_->RequestFocus();
      if (auto browser = page_->GetBrowser())
        browser->GetHost()->SetFocus(true);
    } else {
      empty_action_->RequestFocus();
    }
  }

  void ShowStatus(const std::string& message) {
    sidebar_status_->SetText(message);
    sidebar_status_->SetAccessibleName(message);
    if (command_session_) {
      command_.result->SetText(message);
      command_.result->SetAccessibleName(message);
      command_.result->SetVisible(true);
    }
  }

  bool OpenPage(const std::string& url) {
    if (session_->CheckNavigation(url, tab_id_) !=
        desktop::NavigationProfileDecision::kAllowed) {
      return false;
    }
    if (page_) {
      const auto browser = page_->GetBrowser();
      if (!Matches(browser))
        return false;
      browser->GetMainFrame()->LoadURL(url);
      return true;
    }
    auto page = CefBrowserView::CreateBrowserView(this, url, {}, nullptr,
                                                  context_, this);
    if (!page)
      return false;
    const auto tab =
        session_->Apply(desktop::WorkspaceAction::kAddTab, space_id_, url);
    if (!tab || tab.id.empty())
      return false;
    tab_id_ = tab.id;
    page_ = std::move(page);
    pages_->AddChildView(page_);
    UpdatePageControls();
    return true;
  }

  bool Matches(CefRefPtr<CefBrowser> browser) const {
    if (!browser || !context_ || !browser->GetHost()->GetRequestContext() ||
        !context_->IsSame(browser->GetHost()->GetRequestContext())) {
      return false;
    }
    if (browser_id_)
      return browser_id_ == browser->GetIdentifier();
    const auto view = CefBrowserView::GetForBrowser(browser);
    return page_ && view && page_->IsSame(view);
  }

  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }

  void OnBrowserCreated(CefRefPtr<CefBrowserView> view,
                        CefRefPtr<CefBrowser> browser) override {
    if (Matches(browser) && page_->IsSame(view))
      browser_id_ = browser->GetIdentifier();
    else
      browser->GetHost()->CloseBrowser(true);
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) override {
    if (!session_ || !Matches(browser) || !frame || !request || detaching_ ||
        close_requested_)
      return true;
    const auto url = ValidateHttpURL(request->GetURL().ToString());
    if (!frame->IsMain())
      return url.empty();
    return url.empty() || session_->CheckNavigation(url, tab_id_) !=
                              desktop::NavigationProfileDecision::kAllowed;
  }

  bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser,
                        CefRefPtr<CefFrame> frame,
                        const CefString& target,
                        cef_window_open_disposition_t disposition,
                        bool) override {
    const auto url = ValidateHttpURL(target.ToString());
    return !session_ || !Matches(browser) || !frame || !frame->IsMain() ||
           detaching_ || close_requested_ ||
           disposition != CEF_WOD_CURRENT_TAB || url.empty() ||
           session_->CheckNavigation(url, tab_id_) !=
               desktop::NavigationProfileDecision::kAllowed;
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
                           CefRefPtr<CefMenuModel> model) override {
    model->Clear();
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override {
    if (!Matches(browser) || !frame->IsMain() || detaching_)
      return;
    auto committed = ValidateHttpURL(url.ToString());
    if (committed.empty() ||
        !session_->Apply(desktop::WorkspaceAction::kUpdateTab, tab_id_,
                         committed, title_)) {
      return;
    }
    committed_url_ = std::move(committed);
    UpdatePageControls();
    RefreshCommandForPageChange();
  }

  void OnTitleChange(CefRefPtr<CefBrowser> browser,
                     const CefString& title) override {
    if (!Matches(browser) || detaching_)
      return;
    title_ = title.ToString();
    if (session_->Apply(desktop::WorkspaceAction::kUpdateTab, tab_id_, {},
                        title_)) {
      UpdatePageControls();
      RefreshCommandForPageChange();
    }
  }

  void RefreshCommandForPageChange() {
    if (command_session_)
      CefPostTask(TID_UI, base::BindOnce(
                              [](CefRefPtr<PrivateBrowserWindow> self) {
                                if (self->command_session_ && self->window_)
                                  self->RenderCommandRows();
                              },
                              CefRefPtr<PrivateBrowserWindow>(this)));
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool,
                            bool back,
                            bool forward) override {
    if (!Matches(browser) || detaching_)
      return;
    navigation_[0]->SetEnabled(back);
    navigation_[1]->SetEnabled(forward);
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode code,
                   const CefString&,
                   const CefString&) override {
    if (Matches(browser) && frame->IsMain() && code != ERR_ABORTED &&
        !detaching_)
      ShowStatus("Could not load this page.");
  }

  void UpdatePageControls() {
    const auto title = title_.empty() ? committed_url_ : title_;
    tab_->SetVisible(!!page_);
    tab_->SetText(title.empty() ? "Private Tab" : title);
    tab_->SetAccessibleName(title.empty() ? "Private Tab, selected"
                                          : title + ", selected");
    tab_->SetTooltipText(title);
    CefURLParts parts;
    const auto host = CefParseURL(committed_url_, parts)
                          ? CefString(&parts.host).ToString()
                          : std::string();
    address_->SetText(host.empty() ? kSearchOrEnterURL : host);
    address_->SetAccessibleName(host.empty() ? "Open Location"
                                             : "Open Location: " + host);
    navigation_[0]->SetEnabled(page_ && page_->GetBrowser() &&
                               page_->GetBrowser()->CanGoBack());
    navigation_[1]->SetEnabled(page_ && page_->GetBrowser() &&
                               page_->GetBrowser()->CanGoForward());
    navigation_[2]->SetEnabled(!!page_);
    empty_->SetVisible(!page_);
    Layout();
  }

  bool CanClose(CefRefPtr<CefWindow>) override {
    if (!page_ && !browser_id_)
      return true;
    if (!close_requested_ && !unload_ && !detaching_) {
      close_requested_ = true;
      CefPostTask(TID_UI,
                  base::BindOnce(&PrivateBrowserWindow::RequestClose,
                                 CefRefPtr<PrivateBrowserWindow>(this)));
    }
    return false;
  }

  void RequestClose() {
    if (!close_requested_ || !window_)
      return;
    if (auto browser = page_ ? page_->GetBrowser() : nullptr; Matches(browser))
      browser->GetHost()->CloseBrowser(false);
    else
      close_requested_ = false;
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool is_reload,
                            CefRefPtr<CefJSDialogCallback> callback) override {
    if (!Matches(browser) || detaching_ || unload_) {
      callback->Continue(false, {});
      return true;
    }
    DismissCommand();
    unload_ = callback;
    CefURLParts parts;
    const auto host = CefParseURL(committed_url_, parts)
                          ? CefString(&parts.host).ToString()
                          : std::string();
    const auto message =
        (host.empty() ? "This page" : host) + " may have unsaved changes.";
    prompt_.message->SetText(message);
    prompt_.message->SetAccessibleName(message);
    const auto* confirm = is_reload ? "Reload" : "Leave Page";
    prompt_.leave->SetText(confirm);
    prompt_.leave->SetAccessibleName(confirm);
    sidebar_->SetEnabled(false);
    pages_->SetEnabled(false);
    prompt_.shade->SetVisible(true);
    prompt_.overlay->SetVisible(true);
    PaintPrompt();
    Layout();
    prompt_.stay->RequestFocus();
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<PrivateBrowserWindow> self) {
                              if (self->window_ && self->unload_)
                                self->PaintPrompt();
                            },
                            CefRefPtr<PrivateBrowserWindow>(this)));
    return true;
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
    if (Matches(browser) && unload_)
      ResetUnload(false);
  }

  void FinishUnload(bool allowed) {
    const auto callback = std::move(unload_);
    ResetUnload(allowed);
    if (callback)
      callback->Continue(allowed, {});
  }

  void ResetUnload(bool allowed) {
    unload_ = nullptr;
    if (!allowed)
      close_requested_ = false;
    sidebar_->SetEnabled(true);
    pages_->SetEnabled(true);
    prompt_.overlay->SetVisible(false);
    prompt_.shade->SetVisible(false);
    if (!allowed || !close_requested_)
      FocusPage();
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser))
      return false;
    if (detaching_)
      return true;
    detaching_ = true;
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<PrivateBrowserWindow> self) {
                              const auto page = std::move(self->page_);
                              if (self->pages_ && page && page->IsAttached())
                                self->pages_->RemoveChildView(page);
                            },
                            CefRefPtr<PrivateBrowserWindow>(this)));
    return true;
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser))
      return;
    browser_id_ = 0;
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<PrivateBrowserWindow> self) {
                              if (self->pages_ && self->page_ &&
                                  self->page_->IsAttached())
                                self->pages_->RemoveChildView(self->page_);
                              self->page_ = nullptr;
                              if (self->window_)
                                self->window_->Close();
                              else
                                self->Finish({});
                            },
                            CefRefPtr<PrivateBrowserWindow>(this)));
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow>) override {
    window_ = nullptr;
    contents_ = pages_ = sidebar_ = empty_ = nullptr;
    for (auto& button : caption_)
      button = nullptr;
    for (auto& button : navigation_)
      button = nullptr;
    header_ = address_ = tab_ = sidebar_status_ = empty_title_ = empty_hint_ =
        empty_action_ = nullptr;
    command_ = {};
    row_buttons_.clear();
    prompt_ = {};
    unload_ = nullptr;
    if (!browser_id_) {
      CefPostTask(TID_UI, base::BindOnce(&PrivateBrowserWindow::Finish,
                                         CefRefPtr<PrivateBrowserWindow>(this),
                                         std::string()));
    }
  }

  void Finish(std::string failure) {
    ready_.reset();
    verify_.Reset();
    command_session_.reset();
    context_ = nullptr;
    session_.reset();
    if (closed_)
      std::move(closed_).Run(std::move(failure));
  }

  std::optional<desktop::PrivateWindow> session_;
  VerifyContext verify_;
  Closed closed_;
  std::shared_ptr<PrivateRequestContext::Ready> ready_;
  CefRefPtr<CefRequestContext> context_;
  CefRefPtr<CefWindow> window_;
  CefRefPtr<CefPanel> contents_, pages_, sidebar_, empty_;
  CefRefPtr<CefBrowserView> page_;
  std::array<CefRefPtr<CefLabelButton>, 3> caption_;
  std::array<CefRefPtr<CefLabelButton>, 3> navigation_;
  CefRefPtr<CefLabelButton> header_, address_, tab_, sidebar_status_;
  CefRefPtr<CefLabelButton> empty_title_, empty_hint_, empty_action_;
  CefRefPtr<CefJSDialogCallback> unload_;
  BrowserBackground background_{};
  CommandBar command_;
  Prompt prompt_;
  std::optional<desktop::CommandBarSession> command_session_;
  std::vector<desktop::CommandBarRow> command_rows_;
  std::vector<CefRefPtr<CefLabelButton>> row_buttons_;
  std::string space_id_, tab_id_, committed_url_, title_, command_query_;
  size_t command_revision_ = 0;
  int browser_id_ = 0;
  bool right_ = false;
  bool sidebar_visible_ = true;
  bool close_requested_ = false;
  bool detaching_ = false;
  IMPLEMENT_REFCOUNTING(PrivateBrowserWindow);
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_PRIVATE_WINDOW_H_
