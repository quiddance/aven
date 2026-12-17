// Included inside WindowsWindow. The view may outlive either the original
// WebContents or its owner. Bind both the decision and cancellation paths.
public:
struct TrustOwner {
  ShortcutRouteKey key;
  ShowAvenPrompt show = nullptr;
  EndAvenPrompt end = nullptr;
};

static TrustOwner TrustTarget(content::WebContents* page,
                              bool submitting = false) {
  if (!page || page->IsBeingDestroyed() || page->IsCrashed() ||
      page->GetVisibility() != content::Visibility::VISIBLE ||
      (!submitting && page->GetController().GetPendingEntry()))
    return {};
  auto* frame = page->GetPrimaryMainFrame();
  if (!frame || !frame->IsRenderFrameLive() || frame->IsErrorDocument() ||
      frame->GetLastCommittedOrigin().opaque())
    return {};
  const auto glance = PinnedGlanceController::ScriptPromptOwner(page);
  for (const auto& [id, instance] : LegacyCallbacks()) {
    auto* owner = instance.get();
    if (!owner || !owner->show_prompt_ || !owner->end_prompt_ ||
        owner->ApplicationQuitPending() || owner->WindowClosePending())
      continue;
    ShortcutRouteKey key{};
    if (glance.window) {
      key = glance;
    } else if (owner->pinned_quick_view_surface_ &&
               owner->pinned_quick_view_surface_->preview.get() == page &&
               !owner->pinned_quick_view_surface_->access_parked &&
               owner->OwnsPinnedQuickViewSurface(
                   owner->pinned_quick_view_surface_->key)) {
      const auto preview = owner->pinned_quick_view_surface_->key;
      key = {preview.window, preview.owner, owner->PinnedQuickViewContext(),
             preview.generation, 7};
    } else if (owner->private_hover_quick_view_ &&
               owner->private_hover_quick_view_->OwnsScriptPage(page)) {
      key = owner->private_hover_quick_view_->ApplicationQuitSource();
    } else if (owner->private_page_ &&
               owner->private_page_->BrowserShortcutPage().get() == page) {
      key = owner->PrivateApplicationQuitSource();
    } else if (page->GetDelegate() == owner && owner->active() == page &&
               owner->IsPinnedRegularOwner() && !owner->command_open_ &&
               !owner->pinned_library_ && !owner->pinned_quick_view_surface_ &&
               owner->IsWorkspacePageAccessible(page) &&
               owner->HasPinnedPageActionPane(page)) {
      key = owner->RegularApplicationQuitSource();
    }
    if (key.window && GetForegroundWindow() == key.window &&
        IsWindowVisible(key.window) && !IsIconic(key.window))
      return {key, owner->show_prompt_, owner->end_prompt_};
  }
  return {};
}

class TrustSheet {
 public:
  using Decision =
      base::OnceCallback<void(bool current, bool accept, bool extra)>;
  static bool Show(content::WebContents* page,
                   PromptKind kind,
                   const wchar_t* title,
                   const std::wstring& message,
                   const std::wstring& origin,
                   const wchar_t* accept,
                   base::RepeatingCallback<bool()> eligible,
                   Decision reply) {
    const auto owner = TrustTarget(page);
    if (!owner.show || !eligible.Run())
      return false;
    auto* sheet =
        new TrustSheet(page, owner, std::move(eligible), std::move(reply));
    if (!owner.show(owner.key, kind, title, message.data(), message.size(),
                    origin.c_str(), nullptr, 0, accept, L"Cancel", false, sheet,
                    Complete)) {
      delete sheet;
      return false;
    }
    return true;
  }

 private:
  TrustSheet(content::WebContents* page,
             TrustOwner owner,
             base::RepeatingCallback<bool()> eligible,
             Decision reply);
  ~TrustSheet();
  friend struct std::default_delete<TrustSheet>;
  bool Current() const {
    return !invalid_ && page_ &&
           document_.AsRenderFrameHostIfValid() ==
               page_->GetPrimaryMainFrame() &&
           TrustTarget(page_.get()).key == owner_.key && eligible_.Run();
  }
  void Check() {
    if (Current())
      return;
    invalid_ = true;
    watch_.Stop();
    owner_.end(this, false);
  }
  static void Complete(void* token,
                       bool accepted,
                       const wchar_t*,
                       size_t,
                       bool extra) {
    std::unique_ptr<TrustSheet> sheet(static_cast<TrustSheet*>(token));
    sheet->watch_.Stop();
    const bool current = sheet->Current();
    const bool mature =
        base::TimeTicks::Now() - sheet->shown_ >= base::Milliseconds(500);
    std::move(sheet->reply_)
        .Run(current, current && mature && accepted,
             current && mature && extra);
  }

  base::WeakPtr<content::WebContents> page_;
  content::WeakDocumentPtr document_;
  TrustOwner owner_;
  base::RepeatingCallback<bool()> eligible_;
  Decision reply_;
  base::TimeTicks shown_ = base::TimeTicks::Now();
  bool invalid_ = false;
  base::RepeatingTimer watch_;
};

static std::wstring AccountLabel(const PasswordPage& prompt) {
  std::u16string user = prompt.username();
  for (auto& ch : user) {
    if (ch < 0x20 || (ch >= 0x2028 && ch <= 0x202e) ||
        (ch >= 0x2066 && ch <= 0x2069))
      ch = u' ';
  }
  return user.empty() ? L"" : L"\nAccount: " + base::UTF16ToWide(user);
}

static void RefreshAuxiliaryTrust(base::WeakPtr<content::WebContents> page) {
  const auto* state = SitePermissionPage::Get(page.get());
  if (!state || !state->auxiliary || !TrustTarget(page.get()).show)
    return;
  if (const auto request = state->prompt; request && request->Current()) {
    auto* delegate = request->delegate();
    if (request->shown() || !delegate)
      return;
    std::wstring message;
    if (delegate->GetEmbeddingOrigin() != request->RequestingOrigin())
      message = L"Embedded in " +
                base::UTF8ToWide(
                    delegate->GetEmbeddingOrigin().GetWithEmptyPath().spec()) +
                L"\n";
    for (const auto& item : delegate->Requests())
      message += base::UTF16ToWide(item->GetMessageTextFragment()) + L"\n";
    const auto origin =
        base::UTF8ToWide(request->RequestingOrigin().GetWithEmptyPath().spec());
    if (TrustSheet::Show(page.get(),
                         request->AllowsOnce() ? PromptKind::kSitePermissionOnce
                                               : PromptKind::kSitePermission,
                         L"Site permission request", message, origin, L"Allow",
                         base::BindRepeating(
                             [](base::WeakPtr<SitePermissionPrompt> request) {
                               return request && request->Current();
                             },
                             request),
                         base::BindOnce(
                             [](base::WeakPtr<SitePermissionPrompt> request,
                                bool current, bool accept, bool extra) {
                               if (request && request->Current())
                                 request->Respond(!current ? 0
                                                  : accept ? (extra ? 2 : 1)
                                                           : (extra ? 3 : 0));
                             },
                             request)) &&
        request)
      request->Shown();
    return;
  }
  auto* login = PasswordPage::Get(page.get());
  if (!login || !login->Current() || login->shown())
    return;
  const auto prompt = login->GetWeakPtr();
  const auto token = login->token();
  const auto origin = base::UTF8ToWide(login->origin().Serialize());
  if (TrustSheet::Show(
          page.get(), PromptKind::kFormSave,
          login->update() ? L"Update password?" : L"Save password?",
          L"This login will be saved in the current Aven profile." +
              AccountLabel(*login),
          origin, login->update() ? L"Update Password" : L"Save Password",
          base::BindRepeating(
              [](base::WeakPtr<PasswordPage> prompt, uint64_t token) {
                return prompt && prompt->token() == token && prompt->Current();
              },
              prompt, token),
          base::BindOnce(
              [](base::WeakPtr<PasswordPage> prompt, uint64_t token,
                 bool current, bool accept, bool) {
                if (prompt && prompt->token() == token)
                  prompt->Respond(current && accept);
              },
              prompt, token)) &&
      prompt && prompt->token() == token)
    prompt->Shown();
}

private:
void RequestMediaAccessPermission(
    content::WebContents* page,
    const content::MediaStreamRequest& request,
    content::MediaResponseCallback callback) override {
  DeviceAccessDelegate::Request(
      page && page->GetDelegate() == this ? page : nullptr, request,
      std::move(callback));
}
bool CheckMediaAccessPermission(content::RenderFrameHost* frame,
                                const url::Origin& origin,
                                blink::mojom::MediaStreamType type) override {
  return DeviceAccessDelegate::Check(frame, origin, type);
}
