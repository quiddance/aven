// Included in desktop.cc after the existing page owners, not a new manager.
struct Desktop::ApplicationClosePreparation {
  struct Page {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    raw_ptr<content::BrowserContext> profile;
    raw_ptr<content::WebContentsDelegate> delegate;
    GURL url;
    int navigation = 0;
    std::string tab;
  };
  PreparedCloseKey key;
  std::string stamp;
  std::vector<Page> pages;
  base::OnceCallback<void(bool)> ready;
  base::OnceCallback<void(bool)> retired;
  bool prepared = false;
  bool committing = false;
  bool normal_tail_started = false;
};

bool Desktop::PrepareApplicationClose(PreparedCloseKey key,
                                      base::OnceCallback<void(bool)> ready) {
  if (!key || !ready || application_close_ || closing_ || unloading_ ||
      !tab_closes_.empty() || HasPendingSpaceProfileChange() ||
      profile_replacement_ || retiring_profile_page_ ||
      !glance_adoptions_.empty() || !pending_private_recovery_.empty() ||
      opening_encrypted_profile_ ||
      std::ranges::any_of(QuickViews(), [](const auto* preview) {
        return preview->phase_ != QuickViewSession::Phase::kLive;
      }))
    return false;
  const auto weak = weak_.GetWeakPtr();
  const auto stamp = ReadApplicationQuitStamp();
  if (!weak || !stamp)
    return false;
  auto preparation = std::make_unique<ApplicationClosePreparation>();
  preparation->key = key;
  preparation->stamp = *stamp;
  preparation->ready = std::move(ready);
  const auto capture = [&](content::WebContents* page) {
    if (!page || (page->GetDelegate() != this && !QuickViewForPage(page)) ||
        page->IsBeingDestroyed() ||
        (!page->IsCrashed() && page->GetController().GetPendingEntry()))
      return false;
    auto* frame = page->GetPrimaryMainFrame();
    if (!frame)
      return false;
    const auto* entry = page->GetController().GetLastCommittedEntry();
    const auto* state = TabState::Get(page);
    preparation->pages.push_back(
        {page->GetWeakPtr(), frame->GetWeakDocumentPtr(),
         page->GetBrowserContext(), page->GetDelegate(),
         page->GetLastCommittedURL(), entry ? entry->GetUniqueID() : 0,
         state ? state->id : std::string()});
    return true;
  };
  for (auto* preview : QuickViews())
    if (preview->owned_page_ && !capture(preview->page()))
      return false;
  for (const auto& page : tabs_)
    if (!capture(page.get()))
      return false;
  application_close_ = std::move(preparation);
  closing_ = true;
  // No page-host reconciliation, borrowed-page return, draft flush or close.
  close_checks_.clear();
  for (auto page = application_close_->pages.rbegin();
       page != application_close_->pages.rend(); ++page)
    close_checks_.push_back(page->page.get());
  CheckWindowClose();
  return true;
}

bool Desktop::ValidateApplicationClose(PreparedCloseKey key) const {
  if (!application_close_ || application_close_->key != key || !closing_ ||
      unloading_ || HasPendingSpaceProfileChange() || profile_replacement_ ||
      retiring_profile_page_ || !tab_closes_.empty() ||
      !glance_adoptions_.empty() || !pending_private_recovery_.empty() ||
      opening_encrypted_profile_)
    return false;
  const auto stamp = ReadApplicationQuitStamp();
  if (!stamp || *stamp != application_close_->stamp)
    return false;
  if (application_close_->pages.size() !=
      tabs_.size() +
          std::ranges::count_if(QuickViews(), [](const auto* preview) {
            return preview->owned_page_ != nullptr;
          }))
    return false;
  return std::ranges::all_of(
      application_close_->pages, [this](const auto& expected) {
        auto* page = expected.page.get();
        if (!page || page->GetDelegate() != expected.delegate ||
            page->IsBeingDestroyed() ||
            page->GetBrowserContext() != expected.profile ||
            page->GetPrimaryMainFrame() !=
                expected.document.AsRenderFrameHostIfValid() ||
            (!page->IsCrashed() && page->GetController().GetPendingEntry()) ||
            page->GetLastCommittedURL() != expected.url)
          return false;
        const auto* state = TabState::Get(page);
        const auto* entry = page->GetController().GetLastCommittedEntry();
        return (state ? state->id : std::string()) == expected.tab &&
               (entry ? entry->GetUniqueID() : 0) == expected.navigation &&
               (std::ranges::any_of(
                    tabs_,
                    [page](const auto& tab) { return tab.get() == page; }) ||
                QuickViewForPage(page));
      });
}

bool Desktop::CancelApplicationClose(PreparedCloseKey key) {
  if (!application_close_ || application_close_->key != key ||
      application_close_->committing || unloading_)
    return false;
  auto ready = std::move(application_close_->ready);
  application_close_.reset();
  closing_ = false;
  checking_page_ = nullptr;
  close_checks_.clear();
  const auto weak = weak_.GetWeakPtr();
  if (quick_view_)
    SetQuickViewPromptPresented(false);
  if (ready)
    std::move(ready).Run(false);
  return !!weak;
}

bool Desktop::AuthorizeApplicationCloseModel(PreparedCloseKey key,
                                             const std::string& before,
                                             const std::string& after) {
  if (!application_close_ || application_close_->key != key ||
      !application_close_->prepared || application_close_->committing ||
      application_close_->stamp != before ||
      ReadApplicationQuitStamp() != std::optional(after))
    return false;
  application_close_->stamp = after;
  return ValidateApplicationClose(key);
}

bool Desktop::CommitApplicationClose(PreparedCloseKey key,
                                     base::OnceCallback<void(bool)> retired) {
  if (!application_close_ || application_close_->key != key ||
      !application_close_->prepared || application_close_->committing ||
      !retired)
    return false;
  // The exact post-save receipt advances this ready ticket once. Validate it
  // immediately before consuming it into the existing normal close tail.
  if (!ValidateApplicationClose(key))
    return false;
  application_close_->committing = true;
  application_close_->retired = std::move(retired);
  CheckWindowClose();
  return true;
}

void Desktop::ApplicationCloseRetired(bool success) {
  if (!application_close_)
    return;
  auto ready = std::move(application_close_->ready);
  auto retired = std::move(application_close_->retired);
  application_close_.reset();
  if (ready)
    std::move(ready).Run(false);
  if (retired)
    std::move(retired).Run(success);
}
