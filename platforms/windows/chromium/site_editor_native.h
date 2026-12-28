// Included in WindowsWindow. The editor retains a document identity, never a
// live DOM or a credential. Core owns the draft, verification and persistence.
struct SiteScriptReading {
  std::string origin;
  std::wstring profile;
  std::wstring source;
  bool saved = false;
  bool enabled = false;
  bool pending_revocation = false;

  static void Copy(void* sink,
                   const char* origin,
                   const char* profile,
                   const char* source,
                   int32_t saved,
                   int32_t enabled,
                   int32_t pending_revocation) {
    auto& value = *static_cast<SiteScriptReading*>(sink);
    value.origin = origin ? origin : "";
    value.profile = base::UTF8ToWide(profile ? profile : "");
    value.source = base::UTF8ToWide(source ? source : "");
    value.saved = saved;
    value.enabled = enabled;
    value.pending_revocation = pending_revocation;
  }
};

OpenSettingsWithEditor SupportedSiteEditor() const {
  if (!pinned_settings_general_ || !open_settings_with_editor_)
    return nullptr;
  const auto core = GetSiteStylesCore();
  if (!core || !core->tint_get || !core->tint_set || !core->script_attach ||
      !core->script_bind || !core->script_read || !core->script_change ||
      !core->script_approved)
    return nullptr;
  return open_settings_with_editor_;
}

// Unlike a manual run, load completion can precede DidStopLoading. Do not
// require a settled panel at that point. Only accept the selected regular
// pane, with the same document and workspace identity at both checks.
bool ScriptPageSelected(content::WebContents* page) const {
  return page && page == active() && IsPinnedRegularOwner() &&
         SupportedSiteEditor() && !ApplicationQuitPending() &&
         !primary_ready_ && !regular_child_ready_ && !pinned_close_queued_ &&
         !pinned_retire_failed_ && !pinned_quick_view_surface_ &&
         !pinned_library_ && !(reader_ && reader_->showing) &&
         !native_space_locked_ && InActiveSpace(page) &&
         IsWorkspacePageAccessible(page) && RegularPageMounted(page) &&
         (!split_layout_ || SelectedSplitPaneMounted(page)) &&
         page->GetVisibility() != content::Visibility::HIDDEN &&
         Profile::FromBrowserContext(page->GetBrowserContext())
             ->IsRegularProfile();
}

base::OnceClosure PrepareApprovedSiteScript(content::WebContents* page) {
  if (!ScriptPageSelected(page))
    return {};
  const auto* profile = ProfileID(page);
  const auto origin = site_script::Origin(*page);
  if (!profile || origin.empty())
    return {};
  AppearanceTarget target{
      page->GetWeakPtr(), page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
      Sidebar().space_id, *profile, page->GetLastCommittedURL()};
  return base::BindOnce(&WindowsWindow::RunApprovedSiteScript,
                        weak_factory_.GetWeakPtr(), std::move(target), origin);
}

void RunApprovedSiteScript(AppearanceTarget target, std::string origin) {
  auto* page = target.page.get();
  auto* styles = SiteStyles();
  if (!ScriptPageSelected(page) || !styles || !styles->available() ||
      !ProfileID(page) || *ProfileID(page) != target.profile ||
      Sidebar().space_id != target.space ||
      target.document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame() ||
      page->GetLastCommittedURL() != target.url ||
      site_script::Origin(*page) != origin)
    return;
  const auto service = styles->service();
  SiteScriptReading script;
  if (service->core.script_approved &&
      service->core.script_approved(service->value, target.space.c_str(),
                                    target.profile.c_str(), origin.c_str(),
                                    &script, &SiteScriptReading::Copy) &&
      script.saved && script.enabled && !script.pending_revocation &&
      script.origin == origin) {
    site_script::Run(*page, target.document, origin,
                     base::WideToUTF16(script.source), /*repeatable=*/true);
  }
}

void BindSiteScript(SiteStyleDraft& draft) {
  const auto& core = draft.service->core;
  if (!draft.target || !core.script_bind || !core.script_read ||
      !core.script_change)
    return;
  const auto& target = *draft.target;
  if (!AppearanceCurrent(target))
    return;
  const auto origin = site_script::Origin(*target.page);
  if (!origin.empty() &&
      core.script_bind(draft.value, target.space.c_str(),
                       target.profile.c_str(), origin.c_str())) {
    draft.script_origin = origin;
  }
}

bool ScriptCurrent(const SiteStyleDraft& draft) const {
  return !draft.script_origin.empty() && draft.target &&
         AppearanceCurrent(*draft.target) &&
         site_script::Origin(*draft.target->page) == draft.script_origin;
}

static bool ReadSiteEditor(void* value,
                           void* sink,
                           void (*visit)(void*, const SiteEditorDisplay&)) {
  auto* d = static_cast<SiteStyleDraft*>(value);
  if (!d || !visit || !d->owner ||
      !d->owner->AdmitSiteStyleDraft(d->settings, d))
    return false;
  const auto& core = d->service->core;
  double hue = 0, strength = 0;
  if (!core.tint_get || !core.tint_set ||
      !core.tint_get(d->value, &hue, &strength))
    return false;
  SiteScriptReading script;
  const bool allowed =
      d->owner->ScriptCurrent(*d) &&
      core.script_read(d->value, &script, &SiteScriptReading::Copy) &&
      script.origin == d->script_origin;
  std::wstring profile;
  if (allowed) {
    profile =
        script.profile + L" (" + base::UTF8ToWide(d->target->profile) + L")";
  }
  const auto origin = allowed ? base::UTF8ToWide(d->script_origin) : L"";
  const auto* reason =
      allowed ? L""
              : L"Open this site in a regular, unprotected tab on a secure "
                L"HTTPS page with JavaScript allowed, then reopen the editor.";
  const bool preview =
      d->target && d->owner->AppearanceCurrent(*d->target) && core.preview &&
      core.preview(d->value, d->target->url.spec().c_str(), nullptr,
                   [](void*, const char*, int32_t) {});
  visit(sink,
        {origin.c_str(), profile.c_str(), allowed ? script.source.c_str() : L"",
         allowed && script.saved, allowed && script.enabled, reason, allowed,
         hue, strength, preview, allowed && script.pending_revocation});
  return true;
}

static bool EditSiteTint(void* value, double hue, double strength) {
  auto* d = static_cast<SiteStyleDraft*>(value);
  return d && d->owner && d->owner->AdmitSiteStyleDraft(d->settings, d) &&
         d->service->core.tint_set &&
         d->service->core.tint_set(d->value, hue, strength);
}

static SiteScriptResult ChangeSiteScript(void* value,
                                         SiteScriptAction action,
                                         const wchar_t* source,
                                         bool confirmed,
                                         void* sink,
                                         void (*report)(void*,
                                                        const wchar_t*)) {
  auto refused = [&](const wchar_t* reason) {
    if (report)
      report(sink, reason);
    return SiteScriptResult::kRefused;
  };
  auto* d = static_cast<SiteStyleDraft*>(value);
  if (!d || !d->owner || !d->owner->AdmitSiteStyleDraft(d->settings, d) ||
      !d->owner->ScriptCurrent(*d)) {
    return refused(L"The original page is no longer available.");
  }
  const auto code = base::WideToUTF8(source ? source : L"");
  if (source && base::UTF8ToWide(code) != source)
    return refused(L"The script contains invalid text.");
  const auto service = d->service;
  char* message = nullptr;
  const auto status =
      service->core.script_change(d->value, static_cast<int32_t>(action),
                                  code.c_str(), confirmed, &message);
  const std::unique_ptr<char, decltype(service->core.dispose)> error(
      message, service->core.dispose);
  if (status == 1)
    return SiteScriptResult::kNeedsConfirmation;
  if (status != 2)
    return refused(message ? base::UTF8ToWide(message).c_str()
                           : L"Could not apply this script change.");
  if (action == SiteScriptAction::kRun &&
      (!d->owner || !d->owner->AdmitSiteStyleDraft(d->settings, d) ||
       !d->owner->ScriptCurrent(*d) ||
       !site_script::Run(*d->target->page, d->target->document,
                         d->script_origin, base::UTF8ToUTF16(code),
                         /*repeatable=*/true))) {
    return refused(L"The page changed before the script could run.");
  }
  return SiteScriptResult::kAccepted;
}
