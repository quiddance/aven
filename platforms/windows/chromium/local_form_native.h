// Included inside WindowsWindow. Only a regular, foreground document can
// present a local save offer. The ordinary permission owner stays unchanged.
EndAvenPrompt end_prompt_ = nullptr;

std::wstring FormProfileName(const std::string& id) const {
  const auto core = GetProfileSettingsCore();
  const auto model = core ? ReadCoreProfileSettings(*core, id) : std::nullopt;
  if (!model || model->selected != id)
    return {};
  const auto row =
      std::ranges::find(model->profiles, id, &CoreSettingsProfile::id);
  if (row == model->profiles.end() || !row->accessible ||
      !IsWorkspaceProfileAccessible(id))
    return {};
  return base::UTF8ToWide(row->name);
}

// Chromium can ask for an offer while a submitted page is committing.
// Permit one matching same-origin submission before presentation. Once the
// sheet opens, only its captured document and navigation entry can answer.
class LocalFormSession final : public content::WebContentsObserver {
 public:
  LocalFormSession(WindowsWindow& owner,
                   content::WebContents* page,
                   content::RenderFrameHost* source,
                   LocalFormType type,
                   const std::string& profile,
                   std::u16string summary,
                   LocalFormReply reply,
                   LocalFormPending pending);
  ~LocalFormSession() override;

  static bool IsPresenting(const WindowsWindow& owner) {
    return std::ranges::any_of(Sessions(), [&owner](const auto& item) {
      const auto& session = item.second;
      return session->owner_.get() == &owner && session->target_.has_value();
    });
  }

  static void Start(std::shared_ptr<LocalFormSession> session) {
    void* token = NextPresentationToken();
    if (!token || !session->Current(true)) {
      std::move(session->reply_).Run(LocalFormDecision::kIgnore);
      return;
    }
    Sessions().emplace(token, session);
    session->watch_.Start(FROM_HERE, base::Milliseconds(100),
                          base::BindRepeating(&LocalFormSession::Tick, token));
  }

 private:
  using Registry = std::map<void*, std::shared_ptr<LocalFormSession>>;
  static Registry& Sessions() {
    static base::NoDestructor<Registry> sessions;
    return *sessions;
  }

  void OnVisibilityChanged(content::Visibility visibility) override;

  void DidStartNavigation(content::NavigationHandle* navigation) override;

  bool MatchingForm(content::NavigationHandle* navigation) const {
    // An embedded form can stay on its own document. Never promote its
    // pending consent to a new primary document.
    return top_level_ && navigation->IsFormSubmission() &&
           navigation->GetInitiatorOrigin() == origin_ &&
           navigation->GetInitiatorFrameToken() == initiator_ &&
           origin_.IsSameOriginWith(navigation->GetURL()) &&
           std::ranges::all_of(navigation->GetRedirectChain(),
                               [this](const GURL& url) {
                                 return origin_.IsSameOriginWith(url);
                               });
  }

  void DidFinishNavigation(content::NavigationHandle* navigation) override;

  bool Current(bool unobstructed) const {
    if (invalid_ || !owner_ || !widget_ || space_.empty() ||
        (unobstructed && (!owner_->can_use_page_history_ ||
                          !owner_->can_use_page_history_(key_.window))))
      return false;
    auto* page = web_contents();
    auto* source = source_.AsRenderFrameHostIfValid();
    if (invalid_ || !owner_ || (pending_ && !pending_.Run()) || !page ||
        !source || !source->IsActive() ||
        page->GetVisibility() == content::Visibility::HIDDEN ||
        !source->IsRenderFrameLive() || source->IsErrorDocument() ||
        source->GetLastCommittedOrigin() != origin_ ||
        source->GetMainFrame() != page->GetPrimaryMainFrame() ||
        document_.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
        !widget_ || owner_->renderer_.get() != widget_.get() ||
        owner_->RegularApplicationQuitSource() != key_ ||
        GetForegroundWindow() != key_.window || !IsWindowEnabled(key_.window) ||
        owner_->active() != page || !owner_->RegularPageMounted(page) ||
        (owner_->split_layout_ && !owner_->SelectedSplitPaneMounted(page)) ||
        owner_->pinned_library_ || owner_->pinned_quick_view_surface_ ||
        owner_->pinned_permission_ || owner_->pinned_password_ ||
        owner_->pinned_page_action_target_ || owner_->web_prompt_.id() ||
        owner_->command_open_ || owner_->ApplicationQuitPending() ||
        page->IsShowingContextMenu() || !owner_->InActiveSpace(page) ||
        !owner_->IsWorkspacePageAccessible(page) ||
        !PasswordPage::AllowsCredentials(page, origin_))
      return false;
    const auto* profile = owner_->ProfileID(page);
    if (!profile || *profile != profile_ ||
        owner_->Sidebar().space_id != space_)
      return false;
    const auto* prefs =
        Profile::FromBrowserContext(page->GetBrowserContext())->GetPrefs();
    return type_ == LocalFormType::kCard
               ? autofill::prefs::IsAutofillPaymentMethodsEnabled(prefs)
               : autofill::prefs::IsAutofillProfileEnabled(prefs);
  }

  bool SameDocument(bool unobstructed) const {
    if (!target_ || !Current(unobstructed))
      return false;
    const auto current = owner_->CurrentPinnedPanelTarget();
    return current && SamePinnedPageActionTarget(*target_, *current) &&
           owner_->FormProfileName(profile_) == name_;
  }

  static void Complete(void* token, bool accept, const wchar_t*, size_t, bool) {
    auto item = Sessions().extract(token);
    if (item.empty())
      return;
    const auto session = std::move(item.mapped());
    session->watch_.Stop();
    const bool current = session->SameDocument(true);
    // The provider callback is consumed here. Later focus checks still
    // require the same owner, page, frame and profile.
    session->pending_.Reset();
    std::move(session->reply_)
        .Run(!current ? LocalFormDecision::kIgnore
             : accept ? LocalFormDecision::kAccept
                      : LocalFormDecision::kDecline);
    // Chromium can synchronously retire the owner or switch documents.
    if (!current || !session->SameDocument(true))
      return;
    const auto owner = session->owner_;
    if (owner->show_pinned_toast_) {
      owner->show_pinned_toast_(
          owner->host_, owner->PresentationContext(),
          accept ? L"Save approved" : L"Save cancelled",
          accept ? PinnedToastSymbol::kCheckmark : PinnedToastSymbol::kPage);
    }
    if (!GetCapture() && session->SameDocument(true))
      session->owner_->RestorePageToolFocus(*session->target_,
                                            std::move(session->focus_));
  }

  static void Tick(void* token) {
    auto found = Sessions().find(token);
    if (found == Sessions().end())
      return;
    const auto session = found->second;
    if (session->target_) {
      if (!session->SameDocument(false)) {
        session->invalid_ = true;
        session->watch_.Stop();
        session->end_(token, false);
      }
      return;
    }
    if (!session->Current(true) ||
        base::TimeTicks::Now() - session->started_ >= base::Seconds(5)) {
      Complete(token, false, nullptr, 0, false);
      return;
    }
    auto* page = session->web_contents();
    if (base::TimeTicks::Now() - session->started_ < base::Milliseconds(350) ||
        page->GetController().GetPendingEntry() || page->IsLoading())
      return;
    if (!session->Show(token)) {
      session->invalid_ = true;
      Complete(token, false, nullptr, 0, false);
    }
  }

  bool Show(void* token) {
    block_pip_ = std::make_unique<ScopedDisallowPictureInPicture>();
    if (!Current(true) || GetCapture())
      return false;
    target_ = owner_->CurrentPinnedPanelTarget();
    name_ = owner_->FormProfileName(profile_);
    if (!target_ || target_->page.get() != web_contents() || name_.empty())
      return false;
    const bool card = type_ == LocalFormType::kCard;
    const bool update = type_ == LocalFormType::kAddressUpdate;
    const auto message =
        L"Aven profile — " + name_ + L"\n\n" + base::UTF16ToWide(summary_);
    summary_.clear();
    focus_ = owner_->CapturePinnedRendererFocusTarget(
        *target_->page, target_->viewport,
        owner_->UniquePinnedRendererFocusChild(*target_->page,
                                               target_->viewport));
    owner_->page_focus_handoff_.Cancel();
    return owner_->show_prompt_(
        key_, PromptKind::kFormSave,
        card     ? L"Save payment card?"
        : update ? L"Update address?"
                 : L"Save address?",
        message.data(), message.size(),
        base::UTF8ToWide(origin_.Serialize()).c_str(), nullptr, 0,
        card     ? L"Save Card"
        : update ? L"Update Address"
                 : L"Save Address",
        L"Cancel", false, token, &LocalFormSession::Complete);
  }

  base::WeakPtr<WindowsWindow> owner_;
  const ShortcutRouteKey key_;
  base::WeakPtr<views::Widget> widget_;
  content::WeakDocumentPtr document_;
  content::WeakDocumentPtr source_;
  const blink::LocalFrameToken initiator_;
  const bool top_level_;
  const url::Origin origin_;
  const LocalFormType type_;
  const std::string profile_;
  const std::string space_;
  std::wstring name_;
  std::u16string summary_;
  LocalFormReply reply_;
  LocalFormPending pending_;
  const EndAvenPrompt end_;
  const base::TimeTicks started_;
  int64_t navigation_ = 0;
  bool committed_ = false;
  bool invalid_ = false;
  std::unique_ptr<ScopedDisallowPictureInPicture> block_pip_;
  std::optional<PinnedPageActionTarget> target_;
  std::optional<PinnedRendererFocusTarget> focus_;
  base::RepeatingTimer watch_;
};

public:
static void BeginLocalForm(content::WebContents* page,
                           LocalFormType type,
                           std::u16string summary,
                           LocalFormReply reply,
                           LocalFormPending pending) {
  for (const auto& [key, window] : LegacyCallbacks()) {
    if (!window || !window->show_prompt_ || !window->end_prompt_ ||
        !window->prompt_key_ || window->active() != page ||
        !window->RegularPageMounted(page))
      continue;
    auto* source = page->GetFocusedFrame();
    if (!source)
      source = page->GetPrimaryMainFrame();
    const auto* profile = window->ProfileID(page);
    if (!profile || profile->empty() || summary.empty() ||
        (type == LocalFormType::kCard && !pending) ||
        summary.find(u'\0') != std::u16string::npos || !source ||
        !PasswordPage::AllowsCredentials(page,
                                         source->GetLastCommittedOrigin()))
      break;
    LocalFormSession::Start(std::make_shared<LocalFormSession>(
        *window, page, source, type, *profile, std::move(summary),
        std::move(reply), std::move(pending)));
    return;
  }
  std::move(reply).Run(LocalFormDecision::kIgnore);
}

private:
