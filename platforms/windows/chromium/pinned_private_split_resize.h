#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_RESIZE_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_RESIZE_H_

namespace aven {

inline bool PinnedPrivatePage::BindSplitResize(const SplitResizeApi* api,
                                               void* context) {
  if (!api || !context || !tabs_ || !split_ui_ || !IsOwnedWindow())
    return false;
  const auto weak = weak_.GetWeakPtr();
  const bool bound = api->bind(
      key_.window, context,
      {this,
       [](void* p, HWND owner, uint64_t generation, SplitResizeKind kind,
          uint64_t serial, POINT point, HWND capture) {
         return static_cast<PinnedPrivatePage*>(p)->BeginSplitResize(
             owner, generation, kind, serial, point, capture);
       },
       [](void* p, HWND owner, uint64_t ticket, uint64_t serial, POINT point,
          HWND capture) {
         return static_cast<PinnedPrivatePage*>(p)->MoveSplitResize(
             owner, ticket, serial, point, capture, false);
       },
       [](void* p, HWND owner, uint64_t ticket, uint64_t serial, POINT point,
          HWND capture) {
         return static_cast<PinnedPrivatePage*>(p)->EndSplitResize(
             owner, ticket, serial, point, capture);
       },
       [](void* p, HWND owner, uint64_t ticket, uint64_t serial) {
         auto& self = *static_cast<PinnedPrivatePage*>(p);
         if (owner == self.key_.window && self.split_resize_ &&
             self.split_resize_->ticket == ticket)
           self.CancelSplitResize(serial);
       },
       [](void* p, HWND owner, uint64_t generation, SplitResizeKind kind,
          SplitResizeAdjustment action, double value) {
         return static_cast<PinnedPrivatePage*>(p)->AdjustSplitResize(
             owner, generation, kind, action, value);
       }});
  if (!weak || !bound)
    return false;
  split_resize_ui_ = api;
  split_resize_context_ = context;
  return PublishSplitResize();
}

inline std::optional<PinnedPrivateSplit> PinnedPrivatePage::ReadResizeGroup(
    uint64_t* revision) {
  if (!SplitAvailable(true) || split_gesture_ || !widget_ ||
      widget_->IsClosed() || !split_board_ || split_board_->rearranging() ||
      !tabs_->selected_id())
    return std::nullopt;
  const auto weak = weak_.GetWeakPtr();
  const auto groups = tabs_->splits();
  if (!weak || !groups)
    return std::nullopt;
  const auto selected = *tabs_->selected_id();
  const auto group = std::ranges::find_if(*groups, [&](const auto& value) {
    return std::ranges::find(value.panes, selected) != value.panes.end();
  });
  if (group == groups->end())
    return std::nullopt;
  for (const auto& id : group->panes) {
    auto* page = tabs_->Page(id);
    if (!page || !page->GetPrimaryMainFrame() || !tabs_->OwnsPage(page) ||
        split_board_->Frame(page).IsEmpty())
      return std::nullopt;
  }
  PrivateSplitRequest request;
  request.target = group->id;
  request.sizing = group->sizing;
  if (!tabs_->PrepareResizeSplit(request) || !weak)
    return std::nullopt;
  *revision = request.revision;
  return *group;
}

inline bool PinnedPrivatePage::OwnsSplitResizeCapture(uint64_t serial,
                                                      HWND capture,
                                                      bool released) {
  if (!split_resize_ui_ || !serial ||
      (capture &&
       (GetWindowThreadProcessId(capture, nullptr) != GetCurrentThreadId() ||
        (capture != key_.window && !IsChild(key_.window, capture) &&
         GetAncestor(capture, GA_ROOTOWNER) != key_.window))))
    return false;
  return split_resize_ui_->captured(key_.window, split_resize_context_, serial,
                                    capture, released);
}

inline bool PinnedPrivatePage::MatchesResizePublication(
    const PinnedPrivateSplit& group,
    uint64_t revision,
    bool sizing_refresh) const {
  if (!widget_ || widget_->IsClosed() || !split_board_ || !tabs_ ||
      split_resize_panes_.size() != group.panes.size())
    return false;
  for (size_t i = 0; i < group.panes.size(); ++i) {
    const auto& saved = split_resize_panes_[i];
    auto* page = tabs_->Page(group.panes[i]);
    auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
    if (!frame || saved.page.get() != page ||
        saved.document.AsRenderFrameHostIfValid() != frame)
      return false;
  }
  const HWND viewport = views::HWNDForWidget(widget_.get());
  return split_resize_group_ &&
         (group.sizing == split_resize_group_->sizing
              ? split_resize_revision_ == revision
              : sizing_refresh) &&
         group.id == split_resize_group_->id &&
         group.layout == split_resize_group_->layout &&
         group.panes == split_resize_group_->panes &&
         tabs_->selected_id() == split_resize_selected_ &&
         split_board_->GetLocalBounds() == split_resize_bounds_ &&
         split_resize_dpi_ &&
         GetDpiForWindow(key_.window) == split_resize_dpi_ &&
         GetDpiForWindow(viewport) == split_resize_dpi_ &&
         GetParent(viewport) == key_.window;
}

inline bool PinnedPrivatePage::CurrentSplitResize() {
  if (!split_resize_ || !IsOwnedWindow())
    return false;
  const auto saved = *split_resize_;
  RECT client{}, frame{};
  if (!saved.widget || saved.widget->IsClosed() ||
      saved.widget.get() != widget_.get() || !split_board_ ||
      saved.bounds != split_board_->GetLocalBounds() ||
      GetDpiForWindow(key_.window) != saved.dpi ||
      GetDpiForWindow(views::HWNDForWidget(widget_.get())) != saved.dpi ||
      GetParent(views::HWNDForWidget(widget_.get())) != key_.window ||
      !GetClientRect(key_.window, &client) ||
      !EqualRect(&client, &saved.client) ||
      !GetWindowRect(views::HWNDForWidget(widget_.get()), &frame) ||
      !EqualRect(&frame, &saved.viewport_frame))
    return false;
  const auto weak = weak_.GetWeakPtr();
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak || !group || !split_resize_ ||
      split_resize_->ticket != saved.ticket || group->id != saved.group.id ||
      group->layout != saved.group.layout ||
      group->panes != saved.group.panes || group->sizing != saved.group.sizing)
    return false;
  const bool current = tabs_->ResizeSplit(saved.ticket, saved.draft.sizing);
  return weak && current && split_resize_ &&
         split_resize_->ticket == saved.ticket;
}

inline void PinnedPrivatePage::RestoreSplitResize(const PrivateResize& saved) {
  if (!tabs_ || !split_board_ || !IsOwnedWindow() || !saved.widget ||
      saved.widget->IsClosed() || saved.widget.get() != widget_.get())
    return;
  const auto weak = weak_.GetWeakPtr();
  const auto groups = tabs_->splits();
  if (!weak || !groups || split_resize_ || !split_board_ || !saved.widget ||
      saved.widget->IsClosed() || saved.widget.get() != widget_.get())
    return;
  const auto group =
      std::ranges::find(*groups, saved.group.id, &PinnedPrivateSplit::id);
  if (group != groups->end() && group->layout == saved.group.layout &&
      group->panes == saved.group.panes && tabs_->selected_id() &&
      std::ranges::find(group->panes, *tabs_->selected_id()) !=
          group->panes.end())
    split_board_->SetSizing(group->sizing);
}

inline void PinnedPrivatePage::CancelSplitResize(uint64_t serial,
                                                 bool restore) {
  if (!split_resize_ || (serial && split_resize_->serial != serial))
    return;
  const auto saved = std::exchange(split_resize_, std::nullopt);
  const auto weak = weak_.GetWeakPtr();
  if (tabs_)
    tabs_->CancelResizeSplit(saved->ticket);
  split_resize_ui_->invalidate(key_.window, split_resize_context_,
                               saved->serial);
  if (weak && restore && !split_resize_) {
    RestoreSplitResize(*saved);
    if (weak && !split_resize_)
      PublishSplitResize();
  }
}

inline bool PinnedPrivatePage::ObserveSplitResize(const MSG& message) {
  if (!split_resize_)
    return false;
  const auto weak = weak_.GetWeakPtr();
  if (!CurrentSplitResize()) {
    if (weak)
      CancelSplitResize();
    return false;
  }
  if (!weak ||
      (message.hwnd != key_.window && !IsChild(key_.window, message.hwnd) &&
       GetAncestor(message.hwnd, GA_ROOTOWNER) != key_.window))
    return false;
  if (message.message == WM_KEYDOWN && message.wParam == VK_ESCAPE) {
    CancelSplitResize();
    return true;
  }
  if ((message.message == WM_ACTIVATE &&
       LOWORD(message.wParam) == WA_INACTIVE) ||
      message.message == WM_CANCELMODE || message.message == WM_SIZE ||
      message.message == WM_DPICHANGED) {
    CancelSplitResize();
  } else if (message.message == WM_CAPTURECHANGED) {
    const auto serial = split_resize_->serial;
    const HWND capture = GetCapture();
    const bool held = OwnsSplitResizeCapture(serial, capture, false);
    if (!weak || !split_resize_)
      return false;
    const bool released =
        !held && OwnsSplitResizeCapture(serial, capture, true);
    if (weak && !held && !released)
      CancelSplitResize(serial);
  }
  return false;
}

inline bool PinnedPrivatePage::PublishSplitResize() {
  if (!split_resize_ui_)
    return true;
  const auto weak = weak_.GetWeakPtr();
  if (split_resize_ && !CurrentSplitResize()) {
    if (!weak)
      return false;
    CancelSplitResize();
    if (!weak)
      return false;
  }
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak)
    return false;
  if (!group) {
    split_resize_group_.reset();
    split_resize_panes_.clear();
    return split_resize_ui_->update(key_.window, split_resize_context_,
                                    split_resize_generation_, nullptr, 0);
  }
  const auto bounds = split_board_->GetLocalBounds();
  const UINT dpi = GetDpiForWindow(key_.window);
  const HWND viewport = views::HWNDForWidget(widget_.get());
  RECT viewport_bounds{};
  if (!dpi || GetDpiForWindow(viewport) != dpi ||
      GetParent(viewport) != key_.window ||
      !GetClientRect(viewport, &viewport_bounds))
    return false;
  if (!MatchesResizePublication(*group, revision, !split_resize_)) {
    if (split_resize_generation_ == std::numeric_limits<uint64_t>::max())
      return false;
    std::vector<ResizePane> panes;
    for (const auto& id : group->panes) {
      auto* page = tabs_->Page(id);
      auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
      if (!frame)
        return false;
      panes.push_back({page->GetWeakPtr(), frame->GetWeakDocumentPtr()});
    }
    ++split_resize_generation_;
    split_resize_panes_ = std::move(panes);
    split_resize_selected_ = *tabs_->selected_id();
    split_resize_bounds_ = bounds;
    split_resize_dpi_ = dpi;
  }
  // The current revision and size still gate every new drag or adjustment.
  split_resize_group_ = group;
  split_resize_revision_ = revision;
  const auto sizing =
      split_resize_ ? split_resize_->draft.sizing : group->sizing;
  const auto generation = split_resize_generation_;
  split_board_->SetSizing(sizing);
  if (!weak || generation != split_resize_generation_ ||
      !MatchesResizePublication(*group, revision))
    return false;
  const auto dividers = SplitDividers(bounds, group->layout, sizing);
  std::vector<SplitResizeDisplay> display;
  for (const auto& divider : dividers) {
    const auto rect = PhysicalSplitGap(
        divider.frame, dpi, viewport_bounds.right, viewport_bounds.bottom);
    POINT a{rect.x(), rect.y()};
    POINT b{rect.right(), rect.bottom()};
    if (!ClientToScreen(viewport, &a) || !ClientToScreen(viewport, &b) ||
        !ScreenToClient(key_.window, &a) || !ScreenToClient(key_.window, &b))
      return false;
    display.push_back({static_cast<SplitResizeKind>(divider.id),
                       {a.x, a.y, b.x, b.y},
                       divider.horizontal,
                       sizing.*divider.fraction,
                       divider.minimum,
                       divider.maximum});
  }
  return split_resize_ui_->update(key_.window, split_resize_context_,
                                  split_resize_generation_, display.data(),
                                  display.size());
}

inline uint64_t PinnedPrivatePage::BeginSplitResize(HWND owner,
                                                    uint64_t generation,
                                                    SplitResizeKind kind,
                                                    uint64_t serial,
                                                    POINT point,
                                                    HWND capture) {
  if (owner != key_.window || split_resize_ || !split_resize_group_ ||
      generation != split_resize_generation_ ||
      !MatchesResizePublication(*split_resize_group_, split_resize_revision_))
    return 0;
  const auto weak = weak_.GetWeakPtr();
  const bool captured = OwnsSplitResizeCapture(serial, capture, false);
  if (!weak || !captured || split_resize_)
    return 0;
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak || !group || generation != split_resize_generation_ ||
      !MatchesResizePublication(*group, revision))
    return 0;
  const auto bounds = split_board_->GetLocalBounds();
  const auto dividers = SplitDividers(bounds, group->layout, group->sizing);
  const auto divider = std::ranges::find(
      dividers, static_cast<SplitDivider::ID>(kind), &SplitDivider::id);
  const HWND viewport = views::HWNDForWidget(widget_.get());
  const UINT dpi = GetDpiForWindow(key_.window);
  POINT client_point = point;
  RECT client{}, frame{}, viewport_bounds{};
  if (divider == dividers.end() || divider->length <= 0 || !dpi ||
      GetDpiForWindow(viewport) != dpi || GetParent(viewport) != owner ||
      !ScreenToClient(viewport, &client_point) ||
      !GetClientRect(viewport, &viewport_bounds) ||
      !PhysicalSplitGap(divider->frame, dpi, viewport_bounds.right,
                        viewport_bounds.bottom)
           .Contains(gfx::Point(client_point.x, client_point.y)) ||
      !GetClientRect(owner, &client) || !GetWindowRect(viewport, &frame))
    return 0;
  PrivateSplitRequest request;
  request.target = group->id;
  request.sizing = group->sizing;
  request.revision = revision;
  const auto ticket = tabs_->PrepareSplit(request);
  if (!weak || !ticket)
    return 0;
  if (split_resize_ || generation != split_resize_generation_ ||
      !MatchesResizePublication(*group, revision)) {
    tabs_->CancelResizeSplit(ticket);
    return 0;
  }
  split_resize_.emplace(
      PrivateResize{ticket, serial, *group,
                    SplitResize(group->layout, *divider, group->sizing), bounds,
                    client, frame, dpi, point, widget_->GetWeakPtr()});
  return ticket;
}

inline SplitResizeResult PinnedPrivatePage::MoveSplitResize(HWND owner,
                                                            uint64_t ticket,
                                                            uint64_t serial,
                                                            POINT point,
                                                            HWND capture,
                                                            bool released) {
  if (owner != key_.window || !split_resize_ ||
      split_resize_->ticket != ticket || split_resize_->serial != serial)
    return {};
  const auto weak = weak_.GetWeakPtr();
  const bool captured = OwnsSplitResizeCapture(serial, capture, released);
  if (!weak)
    return {};
  if (!captured || !CurrentSplitResize()) {
    if (weak)
      CancelSplitResize(serial);
    return {};
  }
  auto& resize = *split_resize_;
  const double translation =
      (resize.draft.divider.horizontal
           ? static_cast<double>(point.x) - resize.origin.x
           : static_cast<double>(point.y) - resize.origin.y) *
      96 / resize.dpi;
  const bool snapped = resize.draft.Update(translation);
  const auto sizing = resize.draft.sizing;
  const bool updated = tabs_->ResizeSplit(ticket, sizing);
  if (!weak)
    return {};
  if (!updated || !split_resize_ || split_resize_->ticket != ticket) {
    if (weak)
      CancelSplitResize(serial);
    return {};
  }
  split_board_->SetSizing(sizing);
  if (weak)
    PublishSplitResize();
  return {weak && split_resize_ && split_resize_->ticket == ticket, snapped};
}

inline bool PinnedPrivatePage::EndSplitResize(HWND owner,
                                              uint64_t ticket,
                                              uint64_t serial,
                                              POINT point,
                                              HWND capture) {
  const auto weak = weak_.GetWeakPtr();
  if (!MoveSplitResize(owner, ticket, serial, point, capture, true).accepted ||
      !weak || !split_resize_)
    return false;
  const auto saved = std::exchange(split_resize_, std::nullopt);
  auto sizing = saved->draft.sizing;
  sizing.Normalize(saved->group.layout);
  const bool current = tabs_->ResizeSplit(ticket, sizing);
  if (!weak)
    return false;
  if (!current) {
    tabs_->CancelResizeSplit(ticket);
    RestoreSplitResize(*saved);
    if (weak)
      PublishSplitResize();
    return false;
  }
  const auto page = CurrentPage() ? CurrentPage()->GetWeakPtr() : nullptr;
  const auto document = page && page->GetPrimaryMainFrame()
                            ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
                            : content::WeakDocumentPtr();
  const auto input = split_resize_input_;
  const bool committed = tabs_->CommitSplit(ticket);
  if (!weak)
    return committed;
  if (!committed) {
    tabs_->CancelResizeSplit(ticket);
    RestoreSplitResize(*saved);
  }
  if (weak)
    PublishSplitResize();
  if (weak && committed && split_resize_input_ == input &&
      (GetFocus() == key_.window || IsPrivateDialogSite(GetFocus())))
    FocusAfterRecentTabs(page, document);
  return committed;
}

inline bool PinnedPrivatePage::AdjustSplitResize(HWND owner,
                                                 uint64_t generation,
                                                 SplitResizeKind kind,
                                                 SplitResizeAdjustment action,
                                                 double value) {
  if (owner != key_.window || split_resize_ || GetCapture() ||
      generation != split_resize_generation_ || !std::isfinite(value) ||
      !split_resize_group_ ||
      !MatchesResizePublication(*split_resize_group_, split_resize_revision_))
    return false;
  const auto weak = weak_.GetWeakPtr();
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak || !group || split_resize_ ||
      generation != split_resize_generation_ ||
      !MatchesResizePublication(*group, revision))
    return false;
  const auto bounds = split_board_->GetLocalBounds();
  const auto dividers = SplitDividers(bounds, group->layout, group->sizing);
  const auto divider = std::ranges::find(
      dividers, static_cast<SplitDivider::ID>(kind), &SplitDivider::id);
  if (divider == dividers.end())
    return false;
  const auto sizing =
      AdjustSplitDivider(group->layout, *divider, group->sizing, action, value);
  if (!sizing)
    return false;
  PrivateSplitRequest request;
  request.target = group->id;
  request.sizing = *sizing;
  request.revision = revision;
  const auto ticket = tabs_->PrepareSplit(request);
  if (!weak || !ticket)
    return false;
  if (split_resize_ || generation != split_resize_generation_ ||
      !MatchesResizePublication(*group, revision)) {
    tabs_->CancelResizeSplit(ticket);
    return false;
  }
  const auto page = CurrentPage() ? CurrentPage()->GetWeakPtr() : nullptr;
  const auto document = page && page->GetPrimaryMainFrame()
                            ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
                            : content::WeakDocumentPtr();
  const auto input = split_resize_input_;
  const bool committed = tabs_->CommitSplit(ticket);
  if (weak && !committed)
    tabs_->CancelResizeSplit(ticket);
  if (weak && committed && split_resize_input_ == input) {
    const auto remaining = SplitDividers(bounds, group->layout, *sizing);
    if (std::ranges::find(remaining, divider->id, &SplitDivider::id) ==
        remaining.end())
      FocusAfterRecentTabs(page, document);
  }
  return committed;
}

}  // namespace aven
#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_RESIZE_H_
