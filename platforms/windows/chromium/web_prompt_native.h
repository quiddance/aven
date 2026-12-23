// Included in WindowsWindow. Regular tabs, including the selected split pane,
// share one native prompt slot with their owning window.
SetWebPrompt set_web_prompt_ = nullptr;
WebPromptOwner web_prompt_;
bool web_prompt_opening_ = false;
base::RepeatingTimer web_prompt_watch_;
HWND web_prompt_window_ = nullptr;
raw_ptr<void> web_prompt_context_ = nullptr;
base::WeakPtr<views::Widget> web_prompt_widget_;

bool CurrentWebPrompt(bool visible) {
  if (visible) {
    const auto window = weak_factory_.GetWeakPtr();
    if (!can_use_page_history_ || !can_use_page_history_(host_) || !window)
      return false;
  }
  auto* page = web_prompt_.page();
  if (!web_prompt_.Current() || page != active() ||
      web_prompt_window_ != host_ ||
      web_prompt_context_ != PresentationContext() ||
      PresentationWindow(FindPresentation(web_prompt_context_.get())) != this ||
      !web_prompt_widget_ || web_prompt_widget_.get() != renderer_.get() ||
      !IsPinnedRegularOwner() || !RegularWindowHasForeground() ||
      !IsWindowEnabled(host_) || !IsWorkspacePageAccessible(page) ||
      command_open_ || pinned_library_ || pinned_quick_view_surface_ ||
      page->IsShowingContextMenu() ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()->HasActiveDialog())
    return false;
  // ContentDialog intentionally hides the Chromium child HWND until the
  // operation completes. The page must stay mounted in its original widget.
  if (!visible)
    return std::ranges::any_of(panes_, [page](const auto& pane) {
      return pane.web && pane.web->web_contents() == page;
    });
  return page->GetVisibility() == content::Visibility::VISIBLE &&
         RegularPageMounted(page);
}

void CancelWebPrompt(uint64_t id) {
  auto answer = web_prompt_.Take(id);
  // A cancellation inside ShowAsync must be reported as a failed admission.
  // Chromium handles refusal itself, so a second callback would double-reply.
  if (!answer || web_prompt_opening_)
    return;
  web_prompt_watch_.Stop();
  set_web_prompt_(web_prompt_window_, web_prompt_context_.get(), id, nullptr,
                  nullptr);
  std::move(answer).Run(false, {}, {});
}

void ValidateWebPrompt() {
  const auto id = web_prompt_.id();
  if (id && !CurrentWebPrompt(false))
    CancelWebPrompt(id);
}

void WebPromptResult(uint64_t id,
                     bool accepted,
                     const wchar_t* input,
                     uint32_t input_length,
                     const wchar_t* password,
                     uint32_t password_length) {
  if (!id || id != web_prompt_.id())
    return;
  if (web_prompt_opening_) {
    web_prompt_.Take(id);
    return;
  }
  const auto window = weak_factory_.GetWeakPtr();
  const bool current = CurrentWebPrompt(true);
  if (!window || web_prompt_.id() != id)
    return;
  const auto page = current ? web_prompt_.page()->GetWeakPtr() : nullptr;
  const auto document = current
                            ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
                            : content::WeakDocumentPtr();
  auto answer = web_prompt_.Take(id);
  web_prompt_watch_.Stop();
  if (current && accepted && input && password) {
    std::move(answer).Run(
        true, base::WideToUTF16(std::wstring_view(input, input_length)),
        base::WideToUTF16(std::wstring_view(password, password_length)));
  } else {
    std::move(answer).Run(false, {}, {});
  }
  // Reply can synchronously navigate, open a new prompt or retire the owner.
  if (!window || !page || web_prompt_.id() || GetCapture() ||
      page.get() != active() || !RegularWindowHasForeground() ||
      !document.AsRenderFrameHostIfValid() ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
      !IsWorkspacePageAccessible(page.get()))
    return;
  if (split_layout_) {
    FocusPinnedSplitAfterCommand();
    return;
  }
  if (renderer_ && web_prompt_widget_.get() == renderer_.get() &&
      host_ == web_prompt_window_ &&
      web_prompt_context_ == PresentationContext()) {
    const auto viewport = views::HWNDForWidget(renderer_.get());
    auto target = CapturePinnedRendererFocusTarget(
        *page, viewport, UniquePinnedRendererFocusChild(*page, viewport));
    QueuePinnedPageFocus(*page, std::move(target), std::nullopt, std::nullopt,
                         false, IsRegularChild());
  }
}

base::OnceClosure ShowWebPrompt(content::WebContents* page,
                                content::RenderFrameHost* frame,
                                const WebPrompt& request,
                                WebPromptAnswer answer) {
  if (!set_web_prompt_ || web_prompt_opening_ || web_prompt_.id() ||
      !renderer_ || GetCapture() ||
      !PresentationWindow(FindPresentation(PresentationContext())))
    return {};
  const uint64_t id = reinterpret_cast<uintptr_t>(NextPresentationToken());
  if (!web_prompt_.Begin(id, page, frame, request.kind, std::move(answer)))
    return {};
  web_prompt_opening_ = true;
  web_prompt_window_ = host_;
  web_prompt_context_ = PresentationContext();
  web_prompt_widget_ = renderer_->GetWeakPtr();
  const auto window = weak_factory_.GetWeakPtr();
  if (!CurrentWebPrompt(true) || !window || web_prompt_.id() != id) {
    if (window) {
      web_prompt_opening_ = false;
      web_prompt_.Take(id);
    }
    return {};
  }
  const auto origin = base::UTF16ToWide(request.origin);
  const auto message = base::UTF16ToWide(request.message);
  const auto initial = base::UTF16ToWide(request.initial);
  const WebPromptDisplay display{request.kind,
                                 origin.c_str(),
                                 message.c_str(),
                                 initial.c_str(),
                                 static_cast<uint32_t>(message.size()),
                                 static_cast<uint32_t>(initial.size())};
  page_focus_handoff_.Cancel();
  const auto present = set_web_prompt_;
  const auto owner = host_;
  void* const presentation = web_prompt_context_.get();
  const bool shown = present(
      owner, presentation, id, &display,
      [](void* context, uint64_t token, bool accepted, const wchar_t* input,
         uint32_t input_length, const wchar_t* password,
         uint32_t password_length) {
        if (auto* target = PresentationWindow(FindPresentation(context)))
          target->WebPromptResult(token, accepted, input, input_length,
                                  password, password_length);
      });
  if (window)
    web_prompt_opening_ = false;
  if (!shown || !window || web_prompt_.id() != id) {
    if (window)
      web_prompt_.Take(id);
    if (shown)
      present(owner, presentation, id, nullptr, nullptr);
    return {};
  }
  web_prompt_watch_.Start(
      FROM_HERE, base::Milliseconds(100),
      base::BindRepeating(&WindowsWindow::ValidateWebPrompt, window));
  return base::BindOnce(&WindowsWindow::CancelWebPrompt, window, id);
}

content::JavaScriptDialogManager* GetJavaScriptDialogManager(
    content::WebContents* page) override {
  if (set_web_prompt_ && WebPromptPage::Get(page))
    return this;
  return javascript_dialogs::AppModalDialogManager::GetInstance();
}

void RunJavaScriptDialog(content::WebContents* page,
                         content::RenderFrameHost* frame,
                         content::JavaScriptDialogType type,
                         const std::u16string& message,
                         const std::u16string& initial,
                         DialogClosedCallback callback,
                         bool* suppressed) override {
  *suppressed = true;
  if (!frame || web_prompt_.id() || page != active())
    return;
  const auto& origin = frame->GetLastCommittedOrigin();
  WebPromptText text(message, initial);
  const WebPrompt prompt{
      type == content::JAVASCRIPT_DIALOG_TYPE_ALERT ? WebPromptKind::kAlert
      : type == content::JAVASCRIPT_DIALOG_TYPE_PROMPT
          ? WebPromptKind::kText
          : WebPromptKind::kConfirm,
      origin.opaque() ? u"This page" : base::UTF8ToUTF16(origin.Serialize()),
      std::move(text.body), std::move(text.response)};
  // Chromium resolves suppressed requests itself. Only an admitted request
  // hands off its callback to the native window.
  *suppressed = !ShowWebPrompt(
      page, frame, prompt,
      base::BindOnce(
          [](DialogClosedCallback reply, bool accepted,
             std::u16string_view response, std::u16string_view) {
            std::move(reply).Run(accepted, std::u16string(response));
          },
          std::move(callback)));
}

void RunBeforeUnloadDialog(content::WebContents* page,
                           content::RenderFrameHost* frame,
                           bool reload,
                           DialogClosedCallback callback) override {
  if (web_prompt_.id()) {
    std::move(callback).Run(false, {});
    return;
  }
  javascript_dialogs::AppModalDialogManager::GetInstance()
      ->RunBeforeUnloadDialog(page, frame, reload, std::move(callback));
}

bool HandleJavaScriptDialog(content::WebContents* page,
                            bool accept,
                            const std::u16string* value) override {
  // Keep the existing Chromium beforeunload route. Automation cannot approve
  // native credential or application requests through the JS dialog API.
  return !web_prompt_.id() &&
         javascript_dialogs::AppModalDialogManager::GetInstance()
             ->HandleJavaScriptDialog(page, accept, value);
}

void CancelDialogs(content::WebContents* page, bool reset) override {
  const auto window = weak_factory_.GetWeakPtr();
  const auto id = web_prompt_.page() == page ? web_prompt_.id() : 0;
  javascript_dialogs::AppModalDialogManager::GetInstance()->CancelDialogs(
      page, reset);
  if (window && id)
    CancelWebPrompt(id);
}
