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
  if (!SplitAvailable() || split_gesture_ || !widget_ || widget_->IsClosed() ||
      !split_board_ || !tabs_->selected_id())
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
    if (!page || !tabs_->OwnsPage(page) || split_board_->Frame(page).IsEmpty())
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

inline bool PinnedPrivatePage::CurrentSplitResize() {
  if (!split_resize_ || !IsOwnedWindow())
    return false;
  const auto saved = *split_resize_;
  RECT client{}, frame{};
  if (!saved.widget || saved.widget->IsClosed() ||
      saved.widget.get() != widget_.get() || !split_board_ ||
      saved.bounds != split_board_->GetLocalBounds() ||
      GetDpiForWindow(key_.window) != saved.dpi ||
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
    return split_resize_ui_->update(key_.window, split_resize_context_,
                                    split_resize_generation_, nullptr, 0);
  }
  const auto bounds = split_board_->GetLocalBounds();
  const UINT dpi = GetDpiForWindow(key_.window);
  const HWND viewport = views::HWNDForWidget(widget_.get());
  if (!dpi || GetDpiForWindow(viewport) != dpi ||
      GetParent(viewport) != key_.window)
    return false;
  if (!split_resize_group_ || split_resize_group_->id != group->id ||
      split_resize_group_->layout != group->layout ||
      split_resize_group_->panes != group->panes ||
      split_resize_group_->sizing != group->sizing ||
      split_resize_revision_ != revision ||
      split_resize_selected_ != *tabs_->selected_id() ||
      split_resize_bounds_ != bounds || split_resize_dpi_ != dpi) {
    if (split_resize_generation_ == std::numeric_limits<uint64_t>::max())
      return false;
    ++split_resize_generation_;
    split_resize_group_ = group;
    split_resize_revision_ = revision;
    split_resize_selected_ = *tabs_->selected_id();
    split_resize_bounds_ = bounds;
    split_resize_dpi_ = dpi;
  }
  const auto sizing =
      split_resize_ ? split_resize_->draft.sizing : group->sizing;
  split_board_->SetSizing(sizing);
  if (!weak)
    return false;
  const auto dividers = SplitDividers(bounds, group->layout, sizing);
  std::vector<SplitResizeDisplay> display;
  for (const auto& divider : dividers) {
    POINT a{MulDiv(divider.frame.x(), dpi, 96),
            MulDiv(divider.frame.y(), dpi, 96)};
    POINT b{MulDiv(divider.frame.right(), dpi, 96),
            MulDiv(divider.frame.bottom(), dpi, 96)};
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
      generation != split_resize_generation_)
    return 0;
  const auto weak = weak_.GetWeakPtr();
  const bool captured = OwnsSplitResizeCapture(serial, capture, false);
  if (!weak || !captured || split_resize_)
    return 0;
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak || !group || generation != split_resize_generation_ ||
      revision != split_resize_revision_ || !split_resize_group_ ||
      group->id != split_resize_group_->id ||
      group->layout != split_resize_group_->layout ||
      group->panes != split_resize_group_->panes ||
      group->sizing != split_resize_group_->sizing ||
      tabs_->selected_id() != split_resize_selected_)
    return 0;
  const auto bounds = split_board_->GetLocalBounds();
  const auto dividers = SplitDividers(bounds, group->layout, group->sizing);
  const auto divider = std::ranges::find(
      dividers, static_cast<SplitDivider::ID>(kind), &SplitDivider::id);
  const HWND viewport = views::HWNDForWidget(widget_.get());
  const UINT dpi = GetDpiForWindow(key_.window);
  POINT client_point = point;
  RECT client{}, frame{};
  if (divider == dividers.end() || divider->length <= 0 || !dpi ||
      GetDpiForWindow(viewport) != dpi || GetParent(viewport) != owner ||
      !ScreenToClient(viewport, &client_point) ||
      !divider->frame.Contains(gfx::Point(
          static_cast<int>(std::floor(client_point.x * 96.0 / dpi)),
          static_cast<int>(std::floor(client_point.y * 96.0 / dpi)))) ||
      !GetClientRect(owner, &client) || !GetWindowRect(viewport, &frame))
    return 0;
  PrivateSplitRequest request;
  request.target = group->id;
  request.sizing = group->sizing;
  request.revision = revision;
  const auto ticket = tabs_->PrepareSplit(request);
  if (!weak || !ticket)
    return 0;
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
  if (!committed)
    RestoreSplitResize(*saved);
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
      generation != split_resize_generation_ || !std::isfinite(value))
    return false;
  const auto weak = weak_.GetWeakPtr();
  uint64_t revision = 0;
  const auto group = ReadResizeGroup(&revision);
  if (!weak || !group || revision != split_resize_revision_)
    return false;
  const auto bounds = split_board_->GetLocalBounds();
  const auto dividers = SplitDividers(bounds, group->layout, group->sizing);
  const auto divider = std::ranges::find(
      dividers, static_cast<SplitDivider::ID>(kind), &SplitDivider::id);
  if (divider == dividers.end() || divider->length <= 0)
    return false;
  double translation;
  if (action == SplitResizeAdjustment::kIncrement)
    translation = 20;
  else if (action == SplitResizeAdjustment::kDecrement)
    translation = -20;
  else if (action == SplitResizeAdjustment::kSetValue && value > 0 &&
           value < 1 &&
           value >=
               std::min(divider->minimum, group->sizing.*divider->fraction) &&
           value <=
               std::max(divider->maximum, group->sizing.*divider->fraction))
    translation = (value - group->sizing.*divider->fraction) * divider->length;
  else
    return false;
  SplitResize resize(group->layout, *divider, group->sizing);
  resize.Update(translation);
  resize.sizing.Normalize(group->layout);
  PrivateSplitRequest request;
  request.target = group->id;
  request.sizing = resize.sizing;
  request.revision = revision;
  const auto ticket = tabs_->PrepareSplit(request);
  if (!weak || !ticket)
    return false;
  const auto page = CurrentPage() ? CurrentPage()->GetWeakPtr() : nullptr;
  const auto document = page && page->GetPrimaryMainFrame()
                            ? page->GetPrimaryMainFrame()->GetWeakDocumentPtr()
                            : content::WeakDocumentPtr();
  const auto input = split_resize_input_;
  const bool committed = tabs_->CommitSplit(ticket);
  if (weak && committed && split_resize_input_ == input) {
    const auto remaining = SplitDividers(bounds, group->layout, resize.sizing);
    if (std::ranges::find(remaining, divider->id, &SplitDivider::id) ==
        remaining.end())
      FocusAfterRecentTabs(page, document);
  }
  return committed;
}

}  // namespace aven
#endif  // AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_RESIZE_H_
