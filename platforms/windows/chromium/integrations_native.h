// Included inside WindowsWindow. The page reader has no window, download,
// dialog, credential or cross-profile fallback of its own.
SmartPageDelegate smart_delegate_;
std::unique_ptr<content::WebContents> smart_reader_;
base::WeakPtr<content::WebContents> smart_page_;
base::RepeatingTimer smart_poll_;
base::OneShotTimer smart_timeout_;
std::string smart_ticket_;
std::string smart_profile_;
bool smart_evaluating_ = false;
int smart_empty_reads_ = 0;
bool smart_loading_profile_ = false;
bool smart_bound_ = false;

void StopSmartRead() {
  smart_ticket_.clear();
  smart_empty_reads_ = 0;
  smart_loading_profile_ = false;
  smart_profile_.clear();
  smart_timeout_.Stop();
  smart_page_.reset();
  smart_evaluating_ = false;
  smart_reader_.reset();
}

void BindIntegrations() {
  if (smart_bound_ || !IsPinnedRegularOwner() ||
      !pinned_settings_shortcut_icon_ ||
      !pinned_settings_shortcut_icon_->bind_integrations ||
      !IntegrationRequest(R"({"op":"available"})"))
    return;
  smart_bound_ = pinned_settings_shortcut_icon_->bind_integrations(
      host_, PinnedSettingsContext(),
      [](void* context, const char* query, void* sink,
         ShortcutCatalogSnapshot visit) {
        auto* owner = CallbackWindow<WindowsWindow>(context);
        if (!owner || !owner->IsPinnedRegularOwner() || !query || !visit ||
            !sink || owner->PinnedSettingsContext() != context)
          return false;
        const auto command =
            base::JSONReader::ReadDict(query, base::JSON_PARSE_RFC);
        const auto* action = command ? command->FindString("op") : nullptr;
        auto result = action && *action == "sharedEssentials"
                          ? owner->SharedEssentialsRequest(query)
                          : owner->IntegrationRequest(query);
        if (!result)
          return false;
        owner->SmartEffects(*result);
        if (action &&
            (*action == "preview" || *action == "retry" ||
             *action == "refresh") &&
            !owner->IsRegularChild() && owner->smart_ticket_.empty()) {
          base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
              FROM_HERE, base::BindOnce(&WindowsWindow::PollIntegrations,
                                        owner->weak_factory_.GetWeakPtr()));
        }
        visit(sink, result->c_str());
        return true;
      });
  if (smart_bound_ && !IsRegularChild()) {
    smart_poll_.Start(FROM_HERE, base::Seconds(1),
                      base::BindRepeating(&WindowsWindow::PollIntegrations,
                                          weak_factory_.GetWeakPtr()));
  }
}

void SmartEffects(const std::string& response) {
  auto value = base::JSONReader::ReadDict(response, base::JSON_PARSE_RFC);
  if (!value)
    return;
  const auto* url = value->FindString("open");
  if (!value->FindBool("changed").value_or(false) && !url)
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, GURL address,
             std::string profile) {
            if (!owner || !owner->IsPinnedRegularOwner())
              return;
            if (address.is_valid() && address.SchemeIs("https") &&
                owner->PinnedLibraryProfileID() == profile &&
                owner->IsWorkspaceProfileAccessible(profile))
              owner->Submit(address, true);
            if (owner) {
              owner->NotifyOtherWindowOfWorkspaceChange();
              if (owner)
                owner->Update();
            }
          },
          weak_factory_.GetWeakPtr(), url ? GURL(*url) : GURL(),
          value->FindString("profile") ? *value->FindString("profile")
                                       : std::string()));
}

// Keep retention separate from discovery. A UUID alone cannot authorize a
// page read, and another window's URLs and profiles stay out of the request.
base::ListValue OpenIntegrationTabs() const {
  base::ListValue open;
  for (const auto& id : MountedWorkspaceTabIDs())
    open.Append(id.AsLowercaseString());
  return open;
}

void FinishSmartRead(std::string ticket, std::string snapshot) {
  if (ticket.empty() || smart_ticket_ != ticket)
    return;
  base::DictValue request;
  request.Set("op", "result");
  request.Set("ticket", ticket);
  if (smart_page_ && !smart_page_->IsBeingDestroyed() &&
      IsWorkspaceProfileAccessible(smart_profile_) &&
      PinnedLibraryProfile(smart_profile_) ==
          smart_page_->GetBrowserContext() &&
      (smart_reader_ || IsWorkspacePageAccessible(smart_page_.get()))) {
    auto value = base::JSONReader::ReadDict(snapshot, base::JSON_PARSE_RFC);
    if (value && value->FindString("url") &&
        GURL(*value->FindString("url")) == smart_page_->GetLastCommittedURL()) {
      // An authenticated application can fill in its rows after load finishes.
      // Reuse this exact page for a bounded wait without another navigation.
      const auto* items = value->FindList("items");
      if (smart_reader_ && items && items->empty() &&
          !value->FindBool("signedOut").value_or(false) &&
          smart_empty_reads_++ < 3) {
        smart_evaluating_ = false;
        return;
      }
      const auto* account = value->FindString("account");
      if (account && !account->empty() && account->size() <= 512) {
        auto digest = ::crypto::hash::Sha256(*account);
        value->Set("account", base::HexEncodeLower(digest));
      } else {
        value->Remove("account");
      }
      request.Set("snapshot", std::move(*value));
    }
  }
  VLOG(2) << "Aven service read ended, snapshot="
          << request.contains("snapshot");
  StopSmartRead();
  // A tab can open in another window while the reader waits for the site.
  request.Set("open", OpenIntegrationTabs());
  if (const auto json = base::WriteJson(request)) {
    if (const auto reply = IntegrationRequest(*json))
      SmartEffects(*reply);
  }
}

void ReadSmartDocument() {
  auto* page = smart_page_.get();
  if (!page || !IsWorkspaceProfileAccessible(smart_profile_) ||
      (!smart_reader_ && !IsWorkspacePageAccessible(page)) ||
      PinnedLibraryProfile(smart_profile_) != page->GetBrowserContext())
    return FinishSmartRead(smart_ticket_, {});
  if (smart_evaluating_ || page->IsLoading())
    return;
  auto* frame = page->GetPrimaryMainFrame();
  auto* entry = page->GetController().GetLastCommittedEntry();
  if (!frame || !frame->IsRenderFrameLive() || !frame->IsActive() ||
      page->GetController().NeedsReload() || !entry ||
      entry->GetPageType() != content::PAGE_TYPE_NORMAL ||
      !page->GetLastCommittedURL().SchemeIs("https"))
    return FinishSmartRead(smart_ticket_, {});
  static constexpr char script[] =
#include "aven_desktop/aven_essential_preview_script.inc"
      ;
  smart_evaluating_ = true;
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(std::string_view(script)),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> self, std::string ticket,
             content::WeakDocumentPtr document, base::Value result) {
            if (!self || ticket != self->smart_ticket_)
              return;
            auto* current = document.AsRenderFrameHostIfValid();
            const auto* text = result.GetIfString();
            // Dispose of a hidden page after returning from the renderer
            // callback.
            const bool valid =
                current && self->smart_page_ &&
                self->smart_page_->GetPrimaryMainFrame() == current && text &&
                text->size() <= 131072;
            base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                FROM_HERE,
                base::BindOnce(&WindowsWindow::FinishSmartRead, self, ticket,
                               valid ? *text : std::string()));
          },
          weak_factory_.GetWeakPtr(), smart_ticket_,
          frame->GetWeakDocumentPtr()),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}

void PollIntegrations() {
  if (!IsPinnedRegularOwner()) {
    StopSmartRead();
    return;
  }
  if (smart_loading_profile_)
    return;
  if (!smart_ticket_.empty())
    return ReadSmartDocument();
  base::DictValue request;
  base::ListValue pages;
  for (const auto& item : tabs()) {
    auto* page = item.get();
    if (!page || !IsWorkspacePageAccessible(page))
      continue;
    const auto* profile = ProfileID(page);
    const auto tab = SidebarPageTabID(page);
    if (!profile || tab.empty())
      continue;
    base::DictValue row;
    row.Set("id", tab);
    row.Set("profile", *profile);
    const auto* committed = page->GetController().GetLastCommittedEntry();
    // A restored navigation entry may have a URL long before its renderer
    // exists. Never wake a discarded player just to collect a preview.
    auto* frame = page->GetPrimaryMainFrame();
    if (committed && committed->GetPageType() == content::PAGE_TYPE_NORMAL &&
        frame && frame->IsRenderFrameLive() && frame->IsActive() &&
        !page->GetController().NeedsReload() && !page->IsLoading() &&
        page->GetLastCommittedURL().SchemeIs("https"))
      row.Set("url", page->GetLastCommittedURL().spec());
    pages.Append(std::move(row));
  }
  request.Set("op", "poll");
  request.Set("pages", std::move(pages));
  request.Set("open", OpenIntegrationTabs());
  const auto encoded = base::WriteJson(request);
  if (!encoded)
    return;
  const auto reply = IntegrationRequest(*encoded);
  if (!reply)
    return;
  SmartEffects(*reply);
  auto job = base::JSONReader::ReadDict(*reply, base::JSON_PARSE_RFC);
  if (!job || !job->FindString("ticket") || !job->FindString("profile"))
    return;
  VLOG(2) << "Aven service read queued, existing=" << job->contains("existing");
  smart_ticket_ = *job->FindString("ticket");
  smart_profile_ = *job->FindString("profile");
  smart_timeout_.Start(
      FROM_HERE,
      job->contains("existing") ? base::Seconds(2) : base::Seconds(25),
      base::BindOnce(&WindowsWindow::FinishSmartRead,
                     weak_factory_.GetWeakPtr(), smart_ticket_, std::string()));
  if (!IsWorkspaceProfileAccessible(smart_profile_))
    return FinishSmartRead(smart_ticket_, {});
  if (PinnedLibraryProfile(smart_profile_))
    return StartSmartRead(std::move(*job));
  smart_loading_profile_ = true;
  EnsurePinnedLibraryProfile(
      smart_profile_,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, std::string ticket,
             base::DictValue job, std::u16string error) {
            if (!owner || owner->smart_ticket_ != ticket)
              return;
            owner->smart_loading_profile_ = false;
            if (!error.empty())
              return owner->FinishSmartRead(ticket, {});
            owner->StartSmartRead(std::move(job));
          },
          weak_factory_.GetWeakPtr(), smart_ticket_, std::move(*job)));
}

void StartSmartRead(base::DictValue job) {
  auto* profile = PinnedLibraryProfile(smart_profile_);
  if (!IsPinnedRegularOwner() || !profile ||
      !IsWorkspaceProfileAccessible(smart_profile_))
    return FinishSmartRead(smart_ticket_, {});
  if (auto* tab = job.FindString("existing")) {
    for (const auto& item : tabs()) {
      if (SidebarPageTabID(item.get()) == *tab &&
          item->GetBrowserContext() == profile &&
          IsWorkspacePageAccessible(item.get())) {
        smart_page_ = item->GetWeakPtr();
        return ReadSmartDocument();
      }
    }
    return FinishSmartRead(smart_ticket_, {});
  }
  const GURL url(job.FindString("url") ? *job.FindString("url") : "");
  if (!url.is_valid() || !url.SchemeIs("https") || url.has_username() ||
      url.has_password())
    return FinishSmartRead(smart_ticket_, {});
  VLOG(2) << "Aven service reader opening a hidden page";
  content::WebContents::CreateParams params(profile);
  params.initially_hidden = true;
  smart_reader_ = content::WebContents::Create(params);
  smart_page_ = smart_reader_->GetWeakPtr();
  smart_reader_->SetDelegate(&smart_delegate_);
  smart_reader_->SetAudioMuted(true);
  smart_reader_->GetController().LoadURL(url, content::Referrer(),
                                         ui::PAGE_TRANSITION_AUTO_TOPLEVEL, {});
}
