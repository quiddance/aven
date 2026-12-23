// Included in WindowsWindow: one clicked regular group, not an app quit route.
struct PinnedSplitClose {
  PinnedSplitRequest source;
  size_t next = 0;
  bool waiting = false, cancelled = false;
  base::ScopedClosureRunner reservation;
  std::vector<content::WebContents::ScopedIgnoreInputEvents> input;
};
std::shared_ptr<PinnedSplitClose> pinned_split_close_;

// All members are reserved, but only the current document may own a
// beforeunload dialog. A background pane has no visible native parent.
bool IsPendingSplitClosePrompt(content::WebContents* page) const {
  const auto& request = pinned_split_close_;
  if (!page || !request || !request->waiting || request->cancelled ||
      request->next >= request->source.close_group.size() ||
      !request->source.widget ||
      request->source.widget.get() != renderer_.get())
    return false;
  const auto& target = request->source.close_group[request->next];
  auto* frame = target.document.AsRenderFrameHostIfValid();
  return target.page.get() == page && page->GetDelegate() == this && frame &&
         page->GetPrimaryMainFrame() == frame &&
         !page->GetController().GetPendingEntry();
}

bool CanTraversePinnedSplitClose(const PinnedSplitClose* request) const {
  if (!request || pinned_split_close_.get() != request || request->cancelled)
    return false;
  std::vector<base::WeakPtr<content::WebContents>> pages;
  for (const auto& target : request->source.close_group) {
    if (target.saved_id.empty())
      pages.push_back(target.page);
  }
  return CanTraversePreparedSidebarClose(pages);
}

bool SamePinnedSplitClose(const PinnedSplitRequest& source) {
  if (WindowClosePending() || !source.widget ||
      source.widget.get() != renderer_.get())
    return false;
  const auto fresh = ReadPinnedSplitRequest(
      host_, source.ui_id.c_str(), source.row_ticket,
      PinnedSplitAction::kCloseGroup, "", pinned_split_close_.get());
  if (!fresh || fresh->space != source.space ||
      fresh->selected != source.selected || !source.intent || !fresh->intent ||
      fresh->intent->target != source.intent->target ||
      fresh->intent->workspace_revision != source.intent->workspace_revision ||
      fresh->intent->rows_revision != source.intent->rows_revision ||
      fresh->close_group.size() != source.close_group.size())
    return false;
  for (size_t i = 0; i < source.close_group.size(); ++i) {
    const auto& expected = source.close_group[i];
    const auto& current = fresh->close_group[i];
    if (expected.saved_id != current.saved_id ||
        expected.page.get() != current.page.get() ||
        expected.profile != current.profile || expected.url != current.url ||
        expected.document.AsRenderFrameHostIfValid() !=
            current.document.AsRenderFrameHostIfValid())
      return false;
  }
  return true;
}
void CancelPinnedSplitClose(std::u16string error = {}) {
  const auto request = pinned_split_close_;
  if (!request)
    return;
  if (request->waiting && request->next < request->source.close_group.size() &&
      request->source.close_group[request->next].page) {
    request->cancelled = true;
    request->input.clear();
  } else
    pinned_split_close_.reset();
  if (!error.empty())
    ShowRegularWindowWarning(u"Close Split View", std::move(error));
}
void AdvancePinnedSplitClose(std::shared_ptr<PinnedSplitClose> request) {
  if (pinned_split_close_ != request || request->waiting || request->cancelled)
    return;
  if (!SamePinnedSplitClose(request->source)) {
    CancelPinnedSplitClose(u"The Split View changed. Its tabs were kept open.");
    return;
  }
  while (request->next < request->source.close_group.size()) {
    const auto& target = request->source.close_group[request->next];
    if (!target.saved_id.empty()) {
      ++request->next;
      continue;
    }
    auto* page = target.page.get();
    if (page->NeedToFireBeforeUnload() ||
        DevToolsWindow::NeedsToInterceptBeforeUnload(page)) {
      request->waiting = true;
      if (!DevToolsWindow::InterceptPageBeforeUnload(page))
        page->DispatchBeforeUnload(false);
      return;
    }
    ++request->next;
  }
  // Every page consented and the complete group still matches before any save.
  pinned_split_close_.reset();
  std::vector<base::WeakPtr<content::WebContents>> pages;
  for (const auto& target : request->source.close_group) {
    if (target.saved_id.empty())
      pages.push_back(target.page);
  }
  const auto lifetime = weak_factory_.GetWeakPtr();
  if (!CommitSidebarSplitClose(*request->source.intent, pages) && lifetime)
    ShowRegularWindowWarning(u"Close Split View",
                             u"The tabs could not close. They were kept open.");
}
bool BeginPinnedSplitClose(PinnedSplitRequest source) {
  if (pinned_split_close_ || source.close_group.size() < 2 ||
      !SamePinnedSplitClose(source))
    return false;
  auto request = std::make_shared<PinnedSplitClose>();
  request->source = std::move(source);
  std::vector<base::WeakPtr<content::WebContents>> pages;
  for (const auto& target : request->source.close_group) {
    if (target.saved_id.empty())
      pages.push_back(target.page);
  }
  request->reservation = PrepareSidebarCloseChecks(std::move(pages));
  if (!request->reservation)
    return false;
  for (const auto& target : request->source.close_group) {
    if (target.saved_id.empty())
      request->input.push_back(target.page->IgnoreInputEvents(std::nullopt));
  }
  pinned_split_close_ = request;
  AdvancePinnedSplitClose(request);
  return true;
}
bool PinnedSplitBeforeUnload(content::WebContents* page,
                             bool proceed,
                             bool* fire_unload) {
  const auto request = pinned_split_close_;
  if (!request || !request->waiting ||
      request->next >= request->source.close_group.size() ||
      request->source.close_group[request->next].page.get() != page)
    return false;
  *fire_unload = false;
  request->waiting = false;
  DevToolsWindow::OnPageCloseCanceled(page);
  if (request->cancelled) {
    CancelPinnedSplitClose();
    return true;
  }
  if (!proceed) {
    CancelPinnedSplitClose();
    return true;
  }
  ++request->next;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&WindowsWindow::AdvancePinnedSplitClose,
                                weak_factory_.GetWeakPtr(), request));
  return true;
}
