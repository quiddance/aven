#ifndef AVEN_LINUX_PROTOTYPE_GLANCE_WINDOW_H_
#define AVEN_LINUX_PROTOTYPE_GLANCE_WINDOW_H_

#include <algorithm>
#include <iostream>
#include <string>
#include <utility>

#include "aven_view.h"
#include "include/base/cef_bind.h"
#include "include/base/cef_callback.h"
#include "include/cef_client.h"
#include "include/cef_context_menu_handler.h"
#include "include/cef_download_handler.h"
#include "include/cef_jsdialog_handler.h"
#include "include/cef_life_span_handler.h"
#include "include/cef_load_handler.h"
#include "include/cef_request_handler.h"
#include "include/cef_resource_request_handler.h"
#include "include/views/cef_box_layout.h"
#include "include/views/cef_browser_view_delegate.h"
#include "include/views/cef_textfield_delegate.h"
#include "include/views/cef_window_delegate.h"
#include "include/wrapper/cef_closure_task.h"
#include "navigation.h"
#include "workspace.h"

namespace aven::linux_ui {

class GlanceWindow final : public CefWindowDelegate,
                           public CefTextfieldDelegate,
                           public CefButtonDelegate,
                           public CefClient,
                           public CefBrowserViewDelegate,
                           public CefDisplayHandler,
                           public CefDownloadHandler,
                           public CefContextMenuHandler,
                           public CefJSDialogHandler,
                           public CefLifeSpanHandler,
                           public CefLoadHandler,
                           public CefRequestHandler,
                           public CefResourceRequestHandler {
 public:
  using Context =
      base::RepeatingCallback<CefRefPtr<CefRequestContext>(const std::string&)>;
  using ReadyContext = base::OnceCallback<void(CefRefPtr<CefRequestContext>)>;
  using PrepareContext =
      base::RepeatingCallback<void(const std::string&, ReadyContext)>;
  using Closed = base::OnceCallback<void(bool)>;

  GlanceWindow(desktop::Glance session,
               std::string profile_name,
               Context context,
               PrepareContext prepare,
               Closed closed)
      : session_(std::move(session)),
        profile_name_(std::move(profile_name)),
        lookup_context_(std::move(context)),
        prepare_context_(std::move(prepare)),
        closed_(std::move(closed)) {}

  bool Show() {
    if (!window_)
      return CefWindow::CreateTopLevelWindow(this) != nullptr;
    const bool minimized = window_->IsMinimized();
    if (minimized)
      window_->Restore();
    window_->Show();
    window_->BringToTop();
    window_->Activate();
    if (minimized) {
      CefPostTask(TID_UI, base::BindOnce(
                              [](CefRefPtr<GlanceWindow> self) {
                                if (self->window_ && !self->terminal_) {
                                  self->window_->BringToTop();
                                  self->window_->Activate();
                                  if (self->editing_ && !self->unload_)
                                    self->address_->RequestFocus();
                                }
                              },
                              CefRefPtr<GlanceWindow>(this)));
    }
    return true;
  }

  void FailedCreation() { session_.Discard(); }

 private:
  enum Control {
    kBack = 1,
    kForward,
    kReload,
    kLocation,
    kClose,
    kMinimize,
    kMaximize,
    kEscape,
    kStay,
    kLeave,
    kHeaderView,
    kPromptView,
  };

  static constexpr int kHeaderHeight = 40;
  static constexpr int kCaptionButtonWidth = 28;
  static constexpr int kCaptionWidth = 3 * kCaptionButtonWidth;

  cef_runtime_style_t GetWindowRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }

  cef_runtime_style_t GetBrowserRuntimeStyle() override {
    return CEF_RUNTIME_STYLE_ALLOY;
  }

  bool IsFrameless(CefRefPtr<CefWindow>) override { return true; }

  CefSize GetPreferredSize(CefRefPtr<CefView> view) override {
    if (view->GetID() == kHeaderView)
      return {1, kHeaderHeight};
    return view->GetID() == 0 ? CefSize(860, 620) : CefSize();
  }
  CefSize GetMinimumSize(CefRefPtr<CefView> view) override {
    if (view->GetID() == kHeaderView)
      return {1, kHeaderHeight};
    return view->GetID() == 0 ? CefSize(480, 360) : CefSize();
  }

  bool GetLinuxWindowProperties(CefRefPtr<CefWindow>,
                                CefLinuxWindowProperties& properties) override {
    CefString(&properties.wayland_app_id) = "aven-prototype";
    CefString(&properties.wm_class_class) = "Aven";
    return true;
  }

  void OnWindowCreated(CefRefPtr<CefWindow> window) override {
    window_ = window;
    window_->SetTitle("Glance — Aven");
    CefBoxLayoutSettings vertical;
    vertical.cross_axis_alignment = CEF_AXIS_ALIGNMENT_STRETCH;
    auto layout = window_->SetToBoxLayout(vertical);
    header_ = CefPanel::CreatePanel(this);
    header_->SetID(kHeaderView);
    window_->AddChildView(header_);
    content_ = CefPanel::CreatePanel(nullptr);
    content_->SetToFillLayout();
    window_->AddChildView(content_);
    layout->SetFlexForView(content_, 1);

    minimize_ = Button(header_, kMinimize, "−", "Minimize Glance");
    maximize_ = Button(header_, kMaximize, "□", "Maximize Glance");
    close_ = Button(header_, kClose, "×", "Close Glance");
    for (const auto& control : {minimize_, maximize_, close_})
      control->SetFontList("Sans, 16px");
    profile_ = Label(header_, profile_name_, "Profile: " + profile_name_);
    back_ = Button(header_, kBack, "←", "Back");
    forward_ = Button(header_, kForward, "→", "Forward");
    reload_ = Button(header_, kReload, "↻", "Reload");
    location_ = Button(header_, kLocation, "", "Address bar");
    location_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_LEFT);
    location_->SetInsets({0, 10, 0, 10});
    address_ = CefTextfield::CreateTextfield(this);
    address_->SetAccessibleName("Glance address");
    address_->SetPlaceholderText(kSearchOrEnterURL);
    header_->AddChildView(address_);

    auto status_panel = CefPanel::CreatePanel(nullptr);
    status_panel->SetToFillLayout();
    status_ =
        Label(status_panel, "Search or enter a URL.", "Search or enter a URL.");
    status_->SetFontList("Sans, Medium 16px");
    status_overlay_ =
        window_->AddOverlayView(status_panel, CEF_DOCKING_MODE_CUSTOM, false);
    status_overlay_->SetVisible(true);
    BuildPrompt();
    window_->SetAccelerator(kLocation, 'L', false, true, false, true);
    window_->SetAccelerator(kClose, 'W', false, true, false, true);
    window_->SetAccelerator(kReload, 'R', false, true, false, true);
    window_->SetAccelerator(kEscape, 27, false, false, false, true);
    window_->Show();
    window_->Layout();
    RefreshPaint();
    EditAddress();
    back_->SetEnabled(false);
    forward_->SetEnabled(false);
    reload_->SetEnabled(false);
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<GlanceWindow> self) {
                              if (self->window_) {
                                self->RefreshPaint();
                                if (self->editing_)
                                  self->address_->RequestFocus();
                              }
                            },
                            CefRefPtr<GlanceWindow>(this)));
  }

  CefRefPtr<CefLabelButton> Button(CefRefPtr<CefPanel> container,
                                   int id,
                                   const std::string& title,
                                   const std::string& name) {
    auto button = CefLabelButton::CreateLabelButton(this, title);
    button->SetID(id);
    button->SetAccessibleName(name);
    button->SetTooltipText(name);
    button->SetFontList("Sans, 13px");
    button->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_CENTER);
    button->SetInsets({});
    SetSharedControlText(button, title, background_.foreground);
    container->AddChildView(button);
    return button;
  }

  CefRefPtr<CefLabelButton> Label(CefRefPtr<CefPanel> container,
                                  const std::string& title,
                                  const std::string& name) {
    auto label = Button(container, 0, title, name);
    label->SetFocusable(false);
    label->SetInkDropEnabled(false);
    return label;
  }

  void BuildPrompt() {
    shade_ = CefPanel::CreatePanel(nullptr);
    shade_->SetToFillLayout();
    blocker_ = Label(shade_, "", "");
    shade_overlay_ =
        window_->AddOverlayView(shade_, CEF_DOCKING_MODE_CUSTOM, true);
    prompt_ = CefPanel::CreatePanel(this);
    prompt_->SetID(kPromptView);
    prompt_text_ = Label(prompt_, "", "");
    prompt_text_->SetHorizontalAlignment(CEF_HORIZONTAL_ALIGNMENT_LEFT);
    stay_ = Button(prompt_, kStay, "Stay on Page", "Stay on Page");
    leave_ = Button(prompt_, kLeave, "Leave Page", "Leave Page");
    prompt_overlay_ =
        window_->AddOverlayView(prompt_, CEF_DOCKING_MODE_CUSTOM, true);
    shade_overlay_->SetVisible(false);
    prompt_overlay_->SetVisible(false);
  }

  void OnWindowBoundsChanged(CefRefPtr<CefWindow>, const CefRect&) override {
    if (address_ && prompt_overlay_)
      Layout();
  }

  void OnLayoutChanged(CefRefPtr<CefView> view, const CefRect&) override {
    if (view->GetID() == kHeaderView && prompt_overlay_)
      Layout();
    if (view->GetID() == kPromptView && prompt_overlay_)
      LayoutPrompt(view->GetSize().width);
  }

  void OnThemeChanged(CefRefPtr<CefView> view) override {
    if (window_ && prompt_overlay_ && window_->IsSame(view))
      RefreshPaint();
  }

  void RefreshPaint() {
    background_ = BrowserBackground::From(window_);
    window_->SetBackgroundColor(background_.window);
    header_->SetBackgroundColor(background_.sidebar);
    content_->SetBackgroundColor(background_.window);
    const auto paint = [&](CefRefPtr<CefLabelButton> button, cef_color_t fill) {
      StyleButton(button, fill, background_.foreground, background_.secondary);
    };
    for (const auto& button :
         {minimize_, maximize_, close_, back_, forward_, reload_})
      paint(button, background_.sidebar);
    SetSharedControlIcon(back_, "arrow.left", background_.foreground);
    SetSharedControlIcon(forward_, "arrow.right", background_.foreground);
    SetSharedControlIcon(reload_, "arrow.clockwise", background_.foreground);
    SetSharedControlIcon(close_, "xmark", background_.foreground);
    for (const auto& button : {profile_, location_})
      paint(button, background_.address);
    paint(status_, background_.window);
    address_->SetBackgroundColor(
        window_->GetThemeColor(CEF_ColorTextfieldBackground));
    PaintPrompt();
    Layout();
  }

  void PaintPrompt() {
    shade_->SetBackgroundColor(0);
    blocker_->SetBackgroundColor(CefColorSetARGB(84, 0, 0, 0));
    prompt_->SetBackgroundColor(background_.command_bar);
    StyleButton(prompt_text_, background_.command_bar, background_.foreground,
                background_.secondary);
    for (const auto& button : {stay_, leave_})
      StyleButton(button, background_.address, background_.foreground,
                  background_.secondary);
  }

  void Layout() {
    const auto window = window_->GetSize();
    const int width = header_->GetSize().width;
    constexpr int kInset = 8;
    constexpr int kProfileWidth = 84;
    constexpr int kNavigationWidth = 30;
    int caption_x = kInset;
    for (const auto& control : {minimize_, maximize_, close_}) {
      control->SetBounds({caption_x, 5, kCaptionButtonWidth, 30});
      caption_x += kCaptionButtonWidth;
    }
    const bool maximized = window_->IsMaximized();
    const auto* maximize_label =
        maximized ? "Restore Glance" : "Maximize Glance";
    maximize_->SetText(maximized ? "❐" : "□");
    maximize_->SetAccessibleName(maximize_label);
    maximize_->SetTooltipText(maximize_label);
    constexpr int kDragWidth = 24;
    const int profile_x = kInset + kCaptionWidth + kDragWidth;
    profile_->SetBounds({profile_x, 5, kProfileWidth, 30});
    const int nav = profile_x + kProfileWidth + 5;
    back_->SetBounds({nav, 5, kNavigationWidth, 30});
    forward_->SetBounds({nav + kNavigationWidth, 5, kNavigationWidth, 30});
    reload_->SetBounds(
        {width - kInset - kNavigationWidth, 5, kNavigationWidth, 30});
    const int x = nav + 2 * kNavigationWidth + 4;
    const int address_width =
        std::max(0, width - kInset - kNavigationWidth - x - 4);
    location_->SetBounds({x, 5, address_width, 30});
    address_->SetBounds({x, 5, address_width, 30});
    const int prompt_width = std::min(width, 440);
    const int status_width = std::min(width, 400);
    status_overlay_->SetBounds({(width - status_width) / 2,
                                page_ ? kHeaderHeight + 8 : window.height / 2,
                                status_width, 38});
    const auto viewport = content_->GetBounds();
    shade_overlay_->SetBounds(
        {0, 0, std::max(window.width, viewport.width),
         std::max(window.height, viewport.y + viewport.height)});
    prompt_overlay_->SetBounds({(width - prompt_width) / 2,
                                (window.height - 112) / 2, prompt_width, 112});
    LayoutPrompt(prompt_width);
    if (unload_ || !close_token_.empty()) {
      window_->SetDraggableRegions({});
    } else {
      window_->SetDraggableRegions(
          {{CefRect(kInset + kCaptionWidth, 0, kDragWidth, kHeaderHeight),
            true}});
    }
  }

  void LayoutPrompt(int width) {
    prompt_text_->SetBounds({12, 10, std::max(0, width - 24), 40});
    stay_->SetBounds({std::max(0, width - 232), 61, 108, 36});
    leave_->SetBounds({std::max(0, width - 120), 61, 108, 36});
  }

  void EditAddress() {
    if (unload_ || !close_token_.empty() || editing_)
      return;
    editing_ = true;
    if (!committed_url_.empty())
      address_->SetText(committed_url_);
    location_->SetVisible(false);
    address_->SetVisible(true);
    address_->RequestFocus();
    address_->SelectAll(false);
  }

  void FocusPage() {
    if (!window_)
      return;
    if (auto browser = page_ ? page_->GetBrowser() : nullptr) {
      page_->RequestFocus();
      browser->GetHost()->SetFocus(true);
    } else if (address_) {
      address_->RequestFocus();
    }
  }

  void EndEditing() {
    if (!page_)
      return;
    editing_ = false;
    address_->SetVisible(false);
    location_->SetVisible(true);
    FocusPage();
  }

  void Status(const std::string& message) {
    status_->SetText(message);
    status_->SetAccessibleName(message);
    status_overlay_->SetVisible(!message.empty());
    Layout();
  }

  void Submit(const std::string& input) {
    if (!window_ || !editing_ || unload_ || !close_token_.empty() ||
        input != address_->GetText().ToString()) {
      return;
    }
    const auto parsed = ValidateHttpURL(input);
    if (!parsed.empty() &&
        session_.Check(parsed, session_.profile()) ==
            desktop::NavigationProfileDecision::kProfileMismatch) {
      Status("This address requires a different profile.");
      return;
    }
    const auto url =
        ValidateHttpURL(session_.Resolve(input, session_.profile()));
    if (url.empty()) {
      Status("Enter a valid address for this profile.");
      return;
    }
    const auto context = lookup_context_.Run(session_.profile());
    if (!context) {
      if (!waiting_context_) {
        waiting_context_ = true;
        Status("Preparing this profile…");
        prepare_context_.Run(
            session_.profile(),
            base::BindOnce(&GlanceWindow::OnPreparedContext,
                           CefRefPtr<GlanceWindow>(this), input));
      }
      return;
    }
    if (page_) {
      const auto browser = page_->GetBrowser();
      if (!Matches(browser)) {
        Status("This profile is unavailable.");
        return;
      }
      EndEditing();
      browser->GetMainFrame()->LoadURL(url);
      return;
    }

    context_ = context;
    auto page = CefBrowserView::CreateBrowserView(this, "about:blank", {},
                                                  nullptr, context_, this);
    if (!page) {
      context_ = nullptr;
      Status("Could not open Glance.");
      return;
    }
    Status("Loading…");
    initial_target_ = url;
    page_ = std::move(page);
    content_->AddChildViewAt(page_, 0);
    content_->Layout();
    Layout();
    EndEditing();
  }

  void OnPreparedContext(const std::string& input,
                         CefRefPtr<CefRequestContext> ready) {
    waiting_context_ = false;
    if (!window_ || terminal_)
      return;
    const auto current = lookup_context_.Run(session_.profile());
    if (!ready || !current || !current->IsSame(ready)) {
      Status("This profile is unavailable.");
      return;
    }
    Submit(input);
  }

  bool OnKeyEvent(CefRefPtr<CefTextfield>, const CefKeyEvent& event) override {
    if (event.type != KEYEVENT_RAWKEYDOWN || event.windows_key_code != 13)
      return false;
    CefPostTask(TID_UI, base::BindOnce(&GlanceWindow::Submit,
                                       CefRefPtr<GlanceWindow>(this),
                                       address_->GetText().ToString()));
    return true;
  }

  bool OnAccelerator(CefRefPtr<CefWindow>, int action) override {
    if (action == kEscape && !unload_ && (!editing_ || !page_))
      return false;
    Run(action);
    return true;
  }

  void OnButtonPressed(CefRefPtr<CefButton> button) override {
    Run(button->GetID());
  }

  void Run(int action) {
    if (!window_)
      return;
    if (unload_) {
      if (action == kStay || action == kEscape)
        SettlePrompt(false);
      else if (action == kLeave)
        SettlePrompt(true);
      return;
    }
    if (!close_token_.empty() || detaching_)
      return;
    auto browser = page_ ? page_->GetBrowser() : nullptr;
    switch (action) {
      case kLocation:
        EditAddress();
        break;
      case kClose:
        window_->Close();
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
      case kEscape:
        Status({});
        EndEditing();
        break;
      case kBack:
        if (Matches(browser))
          browser->GoBack();
        break;
      case kForward:
        if (Matches(browser))
          browser->GoForward();
        break;
      case kReload:
        if (Matches(browser))
          browser->Reload();
        break;
    }
  }

  bool Matches(CefRefPtr<CefBrowser> browser) const {
    if (!browser || !context_ || !lookup_context_ ||
        !context_->IsSame(browser->GetHost()->GetRequestContext())) {
      return false;
    }
    if (browser_id_)
      return browser_id_ == browser->GetIdentifier();
    const auto view = CefBrowserView::GetForBrowser(browser);
    return page_ && view && page_->IsSame(view);
  }

  CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
  CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
  CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override {
    return this;
  }
  CefRefPtr<CefJSDialogHandler> GetJSDialogHandler() override { return this; }
  CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
  CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
  CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

  void OnBrowserCreated(CefRefPtr<CefBrowserView> view,
                        CefRefPtr<CefBrowser> browser) override {
    if (Matches(browser) && page_->IsSame(view)) {
      browser_id_ = browser->GetIdentifier();
      if (!editing_)
        FocusPage();
      return;
    }
    browser->GetHost()->CloseBrowser(true);
  }

  bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser,
                      CefRefPtr<CefFrame> frame,
                      CefRefPtr<CefRequest> request,
                      bool,
                      bool) override {
    if (!Matches(browser) || !frame || !request || !close_token_.empty() ||
        detaching_)
      return true;
    if (!frame->IsMain())
      return false;
    if (!initial_target_.empty() && request->GetURL() == "about:blank")
      return false;
    const auto current = lookup_context_.Run(session_.profile());
    const auto url = ValidateHttpURL(request->GetURL().ToString());
    if (!current || !current->IsSame(context_) || url.empty())
      return true;
    const auto decision = session_.Check(url, session_.profile());
    if (decision == desktop::NavigationProfileDecision::kAllowed)
      return false;
    Status(decision == desktop::NavigationProfileDecision::kProfileMismatch
               ? "This address requires a different profile."
               : "This address cannot open in Glance.");
    return true;
  }

  CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(
      CefRefPtr<CefBrowser>,
      CefRefPtr<CefFrame>,
      CefRefPtr<CefRequest>,
      bool,
      bool is_download,
      const CefString&,
      bool& disable_default_handling) override {
    if (is_download)
      disable_default_handling = true;
    return this;
  }

  void OnProtocolExecution(CefRefPtr<CefBrowser>,
                           CefRefPtr<CefFrame>,
                           CefRefPtr<CefRequest>,
                           bool& allow_os_execution) override {
    allow_os_execution = false;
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
                           CefRefPtr<CefMenuModel> model) override {
    model->Clear();
  }

  void OnLoadingStateChange(CefRefPtr<CefBrowser> browser,
                            bool loading,
                            bool back,
                            bool forward) override {
    if (!Matches(browser) || detaching_)
      return;
    back_->SetEnabled(back && navigation_entries_ > 1);
    forward_->SetEnabled(forward);
    reload_->SetEnabled(true);
    if (loading)
      Status("Loading…");
  }

  void OnAddressChange(CefRefPtr<CefBrowser> browser,
                       CefRefPtr<CefFrame> frame,
                       const CefString& url) override {
    if (!Matches(browser) || !frame->IsMain() || detaching_)
      return;
    const auto committed = ValidateHttpURL(url.ToString());
    if (committed.empty())
      return;
    if (committed != committed_url_)
      ++navigation_entries_;
    committed_url_ = committed;
    CefURLParts parts;
    if (!CefParseURL(committed_url_, parts))
      return;
    const auto host = CefString(&parts.host).ToString();
    const auto scheme = CefString(&parts.scheme).ToString();
    const auto caption = scheme == "http" ? "Not secure, " + host : host;
    location_->SetText(caption);
    location_->SetAccessibleName("Address bar: " + caption);
    location_->SetTooltipText(committed_url_);
  }

  void OnLoadEnd(CefRefPtr<CefBrowser> browser,
                 CefRefPtr<CefFrame> frame,
                 int) override {
    if (!Matches(browser) || !frame->IsMain() || detaching_)
      return;
    if (!initial_target_.empty() && frame->GetURL() == "about:blank") {
      CefPostTask(TID_UI, base::BindOnce(&GlanceWindow::LoadInitialTarget,
                                         CefRefPtr<GlanceWindow>(this)));
      return;
    }
    Status({});
  }

  void LoadInitialTarget() {
    const auto browser = page_ ? page_->GetBrowser() : nullptr;
    if (initial_target_.empty() || !Matches(browser) || !close_token_.empty() ||
        detaching_ || terminal_) {
      return;
    }
    const auto target = std::exchange(initial_target_, {});
    const auto current = lookup_context_.Run(session_.profile());
    if (!current || !current->IsSame(context_) ||
        session_.Check(target, session_.profile()) !=
            desktop::NavigationProfileDecision::kAllowed) {
      Status("This address cannot open in Glance.");
      return;
    }
    browser->GetMainFrame()->LoadURL(target);
  }

  void OnLoadError(CefRefPtr<CefBrowser> browser,
                   CefRefPtr<CefFrame> frame,
                   ErrorCode code,
                   const CefString&,
                   const CefString&) override {
    if (Matches(browser) && frame->IsMain() && code != ERR_ABORTED &&
        !detaching_)
      Status("Could not load the page in Glance.");
  }

  bool CanClose(CefRefPtr<CefWindow>) override {
    if (terminal_)
      return true;
    if (!close_token_.empty() || unload_)
      return false;
    close_token_ = session_.RequestClose();
    if (close_token_.empty())
      return false;
    Layout();
    if (!page_ && !browser_id_) {
      return true;
    }
    CefPostTask(TID_UI, base::BindOnce(&GlanceWindow::RequestPageClose,
                                       CefRefPtr<GlanceWindow>(this)));
    return false;
  }

  void RequestPageClose() {
    const auto browser = page_ ? page_->GetBrowser() : nullptr;
    if (Matches(browser)) {
      browser->GetHost()->CloseBrowser(false);
    } else {
      FinishVeto();
    }
  }

  void FinishVeto() {
    if (!close_token_.empty() && session_.FinishClose(close_token_, false)) {
      close_token_.clear();
      if (window_)
        Layout();
    }
  }

  bool OnBeforeUnloadDialog(CefRefPtr<CefBrowser> browser,
                            const CefString&,
                            bool reload,
                            CefRefPtr<CefJSDialogCallback> callback) override {
    if (!Matches(browser) || detaching_ || unload_) {
      callback->Continue(false, {});
      return true;
    }
    unload_ = callback;
    CefURLParts parts;
    const std::string host = CefParseURL(committed_url_, parts)
                                 ? CefString(&parts.host).ToString()
                                 : "This page";
    const auto message = host + " may have unsaved changes.";
    prompt_text_->SetText(message);
    prompt_text_->SetAccessibleName(message);
    leave_->SetText(reload ? "Reload" : "Leave Page");
    leave_->SetAccessibleName(reload ? "Reload" : "Leave Page");
    header_->SetEnabled(false);
    content_->SetEnabled(false);
    shade_overlay_->SetVisible(true);
    prompt_overlay_->SetVisible(true);
    PaintPrompt();
    Layout();
    stay_->RequestFocus();
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<GlanceWindow> self) {
                              if (self->window_ && self->unload_)
                                self->PaintPrompt();
                            },
                            CefRefPtr<GlanceWindow>(this)));
    return true;
  }

  void HidePrompt(bool allowed) {
    if (!allowed)
      FinishVeto();
    if (!window_)
      return;
    header_->SetEnabled(true);
    content_->SetEnabled(true);
    prompt_overlay_->SetVisible(false);
    shade_overlay_->SetVisible(false);
    Layout();
    if (!allowed || close_token_.empty())
      FocusPage();
  }

  void SettlePrompt(bool allowed) {
    auto callback = std::move(unload_);
    HidePrompt(allowed);
    if (callback)
      callback->Continue(allowed, {});
  }

  void OnResetDialogState(CefRefPtr<CefBrowser> browser) override {
    if (Matches(browser) && unload_) {
      unload_ = nullptr;
      HidePrompt(false);
    }
  }

  bool DoClose(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser))
      return false;
    if (!detaching_) {
      detaching_ = true;
      CefPostTask(TID_UI, base::BindOnce(&GlanceWindow::DetachPage,
                                         CefRefPtr<GlanceWindow>(this)));
    }
    return true;
  }

  void DetachPage() {
    const auto retained = std::move(page_);
    if (content_ && retained && retained->IsAttached())
      content_->RemoveChildView(retained);
  }

  void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
    if (!Matches(browser))
      return;
    terminal_ = close_token_.empty() ? session_.Discard()
                                     : session_.FinishClose(close_token_, true);
    if (!terminal_)
      std::cerr << "Could not settle closed Glance " << session_.id() << '\n';
    browser_id_ = 0;
    CefPostTask(TID_UI, base::BindOnce(
                            [](CefRefPtr<GlanceWindow> self) {
                              self->DetachPage();
                              self->context_ = nullptr;
                              if (self->window_ && self->terminal_)
                                self->window_->Close();
                              else if (!self->window_)
                                self->Finish();
                            },
                            CefRefPtr<GlanceWindow>(this)));
  }

  void OnWindowClosing(CefRefPtr<CefWindow> window) override {
    return_focus_ = window->IsActive();
  }

  void OnWindowDestroyed(CefRefPtr<CefWindow>) override {
    window_ = nullptr;
    header_ = content_ = shade_ = prompt_ = nullptr;
    profile_ = back_ = forward_ = reload_ = location_ = status_ = nullptr;
    minimize_ = maximize_ = close_ = nullptr;
    blocker_ = prompt_text_ = stay_ = leave_ = nullptr;
    address_ = nullptr;
    shade_overlay_ = prompt_overlay_ = status_overlay_ = nullptr;
    unload_ = nullptr;
    if (!browser_id_) {
      CefPostTask(TID_UI, base::BindOnce(&GlanceWindow::Finish,
                                         CefRefPtr<GlanceWindow>(this)));
    }
  }

  void Finish() {
    if (!terminal_) {
      terminal_ = close_token_.empty()
                      ? session_.Discard()
                      : session_.FinishClose(close_token_, true);
    }
    if (!terminal_)
      std::cerr << "Could not settle terminal Glance " << session_.id() << '\n';
    if (terminal_ && closed_)
      std::move(closed_).Run(return_focus_);
  }

  desktop::Glance session_;
  const std::string profile_name_;
  Context lookup_context_;
  PrepareContext prepare_context_;
  Closed closed_;
  CefRefPtr<CefWindow> window_;
  CefRefPtr<CefRequestContext> context_;
  CefRefPtr<CefBrowserView> page_;
  CefRefPtr<CefPanel> header_, content_, shade_, prompt_;
  CefRefPtr<CefLabelButton> profile_, back_, forward_, reload_, location_,
      status_;
  CefRefPtr<CefLabelButton> minimize_, maximize_, close_;
  CefRefPtr<CefLabelButton> blocker_, prompt_text_, stay_, leave_;
  CefRefPtr<CefTextfield> address_;
  CefRefPtr<CefOverlayController> shade_overlay_, prompt_overlay_,
      status_overlay_;
  CefRefPtr<CefJSDialogCallback> unload_;
  BrowserBackground background_{};
  std::string close_token_, committed_url_, initial_target_;
  int browser_id_ = 0;
  bool editing_ = false;
  bool detaching_ = false;
  bool terminal_ = false;
  bool return_focus_ = false;
  bool waiting_context_ = false;
  int navigation_entries_ = 0;
  IMPLEMENT_REFCOUNTING(GlanceWindow);
};

}  // namespace aven::linux_ui

#endif  // AVEN_LINUX_PROTOTYPE_GLANCE_WINDOW_H_
