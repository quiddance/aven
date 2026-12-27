#ifndef AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_H_
#define AVEN_WINDOWS_CHROMIUM_PINNED_PRIVATE_SPLIT_H_

#include <array>

#include "base/numerics/safe_conversions.h"

namespace aven {

inline bool PinnedPrivatePage::SplitAvailable(bool resize) const {
  return !website_fullscreen_.active() && split_ui_ && tabs_ &&
         !tabs_->busy() &&
         (resize ? CanAcceptTabCommandInput() : CanAcceptTabInput()) &&
         !command_open_ && !tab_command_ && !recent_presented_ &&
         !page_library_ && (!split_board_ || !split_board_->blocked());
}

// A split has multiple visible renderer HWNDs. Only the live frame can name
// the native keyboard endpoint for this particular mounted WebContents.
inline HWND PinnedPrivatePage::MountedPrivateRenderer(
    content::WebContents* page) const {
  if (!page || !tabs_ || !tabs_->OwnsPage(page) || !split_board_ ||
      split_board_->blocked() || !page_visible_ || page_library_ ||
      !library_page_fade_.ready() || split_board_->WebFrame(page).IsEmpty() ||
      !widget_ || widget_->IsClosed() || page->IsBeingDestroyed() ||
      page->IsCrashed() ||
      page->GetVisibility() != content::Visibility::VISIBLE ||
      page->GetController().GetPendingEntry())
    return nullptr;
  // The live Media panel can leave WinUI search focused next to one page.
  // A single-page click never selects a background or retained tab.
  if (!split_board_->split() &&
      (page != CurrentPage() || !web_ || web_->web_contents() != page ||
       split_board_->selected_view() != web_.get()))
    return nullptr;
  auto* frame = page->GetPrimaryMainFrame();
  auto* view = page->GetRenderWidgetHostView();
  auto* root = widget_->GetNativeWindow();
  if (!frame || !frame->IsRenderFrameLive() || !view ||
      frame->GetView() != view || !view->IsShowing() || !root ||
      !view->GetNativeView() || !root->Contains(view->GetNativeView()))
    return nullptr;
  const HWND viewport = views::HWNDForWidget(widget_.get());
  const HWND endpoint = static_cast<content::RenderWidgetHostViewBase*>(view)
                            ->AccessibilityGetAcceleratedWidget();
  return IsOwnWindowClass(viewport, L"Chrome_WidgetWin_1") &&
                 GetParent(viewport) == key_.window &&
                 IsWindowVisible(viewport) && IsWindowEnabled(viewport) &&
                 IsOwnWindowClass(endpoint, L"Chrome_RenderWidgetHostHWND") &&
                 GetParent(endpoint) == viewport && IsWindowVisible(endpoint) &&
                 IsWindowEnabled(endpoint)
             ? endpoint
             : nullptr;
}

inline void PinnedPrivatePage::ContentsMouseEvent(content::WebContents* source,
                                                  const ui::Event& event) {
  if (event.type() != ui::EventType::kMousePressed || event.IsSynthesized() ||
      !event.HasNativeEvent() ||
      event.AsMouseEvent()->changed_button_flags() !=
          ui::EF_LEFT_MOUSE_BUTTON ||
      !SplitAvailable() || split_resize_ || split_gesture_ || !split_board_ ||
      split_board_->rearranging())
    return;
  const HWND endpoint = MountedPrivateRenderer(source);
  const HWND origin = GetFocus();
  if (!endpoint || !origin || origin == endpoint)
    return;
  const HWND viewport = views::HWNDForWidget(widget_.get());
  const HWND capture = GetCapture();
  const auto& message = event.native_event();
  if (message.message != WM_LBUTTONDOWN || (capture && capture != viewport) ||
      (message.hwnd != endpoint && message.hwnd != viewport))
    return;
  POINT point{GET_X_LPARAM(message.lParam), GET_Y_LPARAM(message.lParam)};
  if (!ClientToScreen(message.hwnd, &point))
    return;
  const auto row = std::ranges::find_if(tabs_->rows(), [&](const auto& tab) {
    return tabs_->Page(tab.id) == source;
  });
  if (row == tabs_->rows().end())
    return;
  const auto id = row->id;
  const auto weak = weak_.GetWeakPtr();
  const auto page = source->GetWeakPtr();
  const auto widget = widget_->GetWeakPtr();
  const auto document = source->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const auto input = split_resize_input_;
  const bool split = split_board_->split();
  const auto valid = [&] {
    if (!weak || !page || !widget || widget.get() != widget_.get() ||
        !SplitAvailable() || split_resize_ || split_gesture_ || !split_board_ ||
        split_board_->rearranging() || split_board_->split() != split ||
        split_resize_input_ != input || tabs_->Page(id) != page.get() ||
        !document.AsRenderFrameHostIfValid() ||
        document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
        MountedPrivateRenderer(page.get()) != endpoint ||
        GetCapture() != capture || WindowFromPoint(point) != endpoint ||
        !PrivateRowCanTransferFocus())
      return false;
    const HWND focus = GetFocus();
    if (focus == viewport || focus == endpoint)
      return true;
    if (focus != origin)
      return false;
    return origin == key_.window || IsPrivateRowSite(origin) ||
           std::ranges::any_of(tabs_->rows(), [&](const auto& tab) {
             return MountedPrivateRenderer(tabs_->Page(tab.id)) == origin;
           });
  };
  if (!valid() ||
      (CurrentPage() != source && (!split || !tabs_->Select(key_, id))))
    return;
  const auto selected = [&] {
    return valid() && CurrentPage() == page.get() && web_ &&
           split_board_->selected_view() == web_.get() &&
           web_->web_contents() == page.get();
  };
  if (!selected())
    return;
  // Aura and the DOM can report focus while keys still go to the WinUI
  // island. Preserve Chromium's capture and dispatch the press normally.
  page->Focus();
  if (!selected() || GetFocus() == endpoint)
    return;
  auto* client = aura::client::GetFocusClient(widget->GetNativeWindow());
  if (client && client->GetFocusedWindow() ==
                    page->GetRenderWidgetHostView()->GetNativeView())
    ::SetFocus(endpoint);
}

inline bool PinnedPrivatePage::SplitRow(const base::Uuid& id,
                                        uint64_t ticket) const {
  const auto row = split_rows_.find(id);
  return id.is_valid() && row != split_rows_.end() &&
         (!ticket || row->second == ticket);
}

inline bool PinnedPrivatePage::BindSplit(const PinnedSplitDropApi* api,
                                         void* context) {
  if (!api || !api->private_bind || !api->private_update ||
      !api->private_hover || !api->private_captured || !context || !tabs_ ||
      !tabs_->splits() || !IsOwnedWindow())
    return false;
  PrivateSplitCallbacks callbacks{
      .context = this,
      .owner_context = context,
      .query =
          [](void* p, HWND owner, const char* id, uint64_t row,
             PinnedSplitAction action, const char* value) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window &&
                   self.PrepareSplitAction(id, row, action, value, true) != 0;
          },
      .prepare =
          [](void* p, HWND owner, const char* id, uint64_t row,
             PinnedSplitAction action, const char* value) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window
                       ? self.PrepareSplitAction(id, row, action, value)
                       : 0;
          },
      .commit =
          [](void* p, HWND owner, uint64_t token) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window && self.CommitSplitAction(token);
          },
      .preview =
          [](void* p, HWND owner, const char* id, uint64_t row, uint64_t serial,
             POINT point, bool released) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window
                       ? self.PreviewSplit(id, row, serial, point, released)
                       : 0;
          },
      .drop =
          [](void* p, HWND owner, uint64_t serial, uint64_t token) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window &&
                   self.CommitSplitDrop(serial, token);
          },
      .cancel =
          [](void* p, HWND owner, uint64_t serial) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            if (owner == self.key_.window)
              self.CancelSplit(serial);
          },
      .source =
          [](void* p, HWND owner, const char* id, uint64_t serial, void* sink,
             VisitPinnedSplitDragSource visitor) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window &&
                   self.ReadSplitSource(id, serial, sink, visitor);
          },
      .sidebar =
          [](void* p, HWND owner, const char* id, uint64_t serial,
             int32_t placement, const char* anchor, uint64_t row,
             bool released) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window
                       ? self.PrepareSplitSidebar(id, serial, placement, anchor,
                                                  row, released)
                       : 0;
          },
      .placement =
          [](void* p, HWND owner, const char* id, uint64_t row,
             int32_t placement, const char* anchor) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            return owner == self.key_.window ? self.PreparePrivatePlacement(
                                                   id, row, placement, anchor)
                                             : 0;
          },
      .row =
          [](void* p, HWND owner, const char*, uint64_t ticket, bool close) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            if (owner != self.key_.window || !self.SplitAvailable() ||
                GetCapture())
              return;
            const auto found =
                std::ranges::find(self.split_rows_, ticket,
                                  [](const auto& item) { return item.second; });
            if (found == self.split_rows_.end())
              return;
            const auto id = found->first.AsLowercaseString();
            self.HandleTabAction(self.key_,
                                 close ? Action::kClose : Action::kSelect,
                                 id.c_str());
          },
      .blocked =
          [](void* p, HWND owner, bool blocked) {
            auto& self = *static_cast<PinnedPrivatePage*>(p);
            if (owner == self.key_.window && self.IsOwnedWindow() &&
                self.split_board_) {
              if (blocked && self.split_gesture_)
                self.CancelSplit(0);
              self.split_board_->Block(blocked);
            }
          }};
  const auto weak = weak_.GetWeakPtr();
  if (!api->private_bind(key_.window, key_.generation, callbacks) || !weak)
    return false;
  split_ui_ = api;
  split_ui_context_ = context;
  return PublishSplit();
}

// Views uses enclosing whole DIPs. Clip the projected outer edges to the
// actual child viewport before applying its offset in the owner window.
inline bool FitPrivatePane(POINT origin,
                           POINT& end,
                           const RECT& viewport,
                           UINT dpi) {
  const auto fit = [dpi](LONG edge, LONG extent) {
    if (edge <= extent)
      return edge;
    const auto dips = (static_cast<int64_t>(extent) * 96 + dpi - 1) / dpi;
    return edge == MulDiv(static_cast<int>(dips), dpi, 96) ? extent : edge;
  };
  end.x = fit(end.x, viewport.right);
  end.y = fit(end.y, viewport.bottom);
  return origin.x >= 0 && origin.y >= 0 && end.x <= viewport.right &&
         end.y <= viewport.bottom && end.x > origin.x && end.y > origin.y;
}

inline bool PinnedPrivatePage::PublishSplit() {
  if (!split_ui_ || !tabs_ || !IsOwnedWindow())
    return false;
  const auto groups = tabs_->splits();
  if (!groups)
    return false;
  const auto& tabs = tabs_->rows();
  std::erase_if(split_rows_, [&](const auto& item) {
    return std::ranges::find(tabs, item.first, &PinnedPrivateTab::id) ==
           tabs.end();
  });
  for (const auto& tab : tabs) {
    if (!split_rows_.contains(tab.id)) {
      if (split_row_serial_ >= (uint64_t{1} << 62) - 1)
        return false;
      split_rows_.emplace(tab.id, ++split_row_serial_);
    }
  }
  struct GroupDisplay {
    std::string id, anchor;
    std::vector<SplitPaneDisplay> panes;
  };
  std::vector<std::string> ids;
  std::vector<std::wstring> titles;
  std::vector<PinnedSidebarTarget> targets;
  ids.reserve(tabs.size());
  titles.reserve(tabs.size());
  targets.reserve(tabs.size());
  for (const auto& tab : tabs) {
    ids.push_back(tab.id.AsLowercaseString());
    titles.push_back(base::UTF16ToWide(tab.title));
    targets.push_back({ids.back().c_str(), split_rows_.at(tab.id)});
  }
  std::vector<GroupDisplay> stored;
  stored.reserve(groups->size());
  for (const auto& group : *groups) {
    auto& display = stored.emplace_back(GroupDisplay{
        group.id.AsLowercaseString(), group.anchor.AsLowercaseString(), {}});
    for (const auto& member : group.panes) {
      const auto tab = std::ranges::find(tabs, member, &PinnedPrivateTab::id);
      if (tab == tabs.end())
        return false;
      const auto index = static_cast<size_t>(tab - tabs.begin());
      display.panes.push_back(
          {ids[index].c_str(), titles[index].c_str(), tab->selected});
    }
  }
  const auto scope =
      "private-generation:" + base::NumberToString(key_.generation);
  std::vector<SidebarRowDisplay> rows;
  rows.push_back(
      {SidebarRowKind::kNewTab, "", L"New Tab", L"", false, false, false});
  for (size_t index = 0; index < tabs.size(); ++index) {
    const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
      return std::ranges::find(item.panes, tabs[index].id) != item.panes.end();
    });
    if (group != groups->end()) {
      if (group->anchor != tabs[index].id)
        continue;
      const auto& display = stored[group - groups->begin()];
      rows.push_back({SidebarRowKind::kSplit, display.anchor.c_str(),
                      L"Split View", L"", false, false, false, scope.c_str(),
                      display.id.c_str(), display.panes.data(),
                      display.panes.size()});
    } else {
      rows.push_back({SidebarRowKind::kRegular, ids[index].c_str(),
                      titles[index].c_str(), L"", tabs[index].selected, false,
                      false, scope.c_str(), nullptr, nullptr, 0, true});
    }
  }
  std::vector<PinnedSplitPaneDisplay> panes;
  if (!website_fullscreen_.active() && split_board_ &&
      !split_board_->rearranging() && widget_ && !widget_->IsClosed()) {
    const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
      return tabs_->selected_id() &&
             std::ranges::find(item.panes, *tabs_->selected_id()) !=
                 item.panes.end();
    });
    if (group != groups->end()) {
      const HWND viewport = views::HWNDForWidget(widget_.get());
      const auto dpi = GetDpiForWindow(key_.window);
      RECT bounds{};
      if (!dpi || GetDpiForWindow(viewport) != dpi ||
          !GetClientRect(viewport, &bounds))
        return false;
      for (const auto& member : group->panes) {
        const auto frame = split_board_->Frame(tabs_->Page(member));
        if (frame.IsEmpty())
          continue;  // Initial layout publishes after the viewport has real
                     // bounds.
        POINT a{MulDiv(frame.x(), dpi, 96), MulDiv(frame.y(), dpi, 96)};
        POINT b{MulDiv(frame.right(), dpi, 96),
                MulDiv(frame.bottom(), dpi, 96)};
        if (!FitPrivatePane(a, b, bounds, dpi))
          continue;
        if (!ClientToScreen(viewport, &a) || !ClientToScreen(viewport, &b) ||
            !ScreenToClient(key_.window, &a) ||
            !ScreenToClient(key_.window, &b))
          return false;
        const auto index =
            std::ranges::find(tabs, member, &PinnedPrivateTab::id) -
            tabs.begin();
        panes.push_back({ids[index].c_str(),
                         {a.x, a.y, b.x, b.y},
                         tabs_->selected_id() == member});
      }
      if (!panes.empty() && panes.size() != group->panes.size())
        panes.clear();
    }
  }
  const auto weak = weak_.GetWeakPtr();
  const bool updated = split_ui_->private_update(
      key_.window, key_.generation, split_ui_context_, rows.data(), rows.size(),
      targets.data(), targets.size(), panes.data(), panes.size());
  if (weak && updated)
    PublishSplitResize();
  return updated;
}

inline uint64_t PinnedPrivatePage::PrepareSplitAction(const char* text,
                                                      uint64_t row,
                                                      PinnedSplitAction action,
                                                      const char* value,
                                                      bool query) {
  if (!text || !value || !SplitAvailable() || GetCapture())
    return 0;
  const auto id = base::Uuid::ParseCaseInsensitive(text);
  if (!SplitRow(id, row))
    return 0;
  PrivateSplitRequest request;
  request.target = id;
  if (action == PinnedSplitAction::kCloseGroup ||
      action == PinnedSplitAction::kClosePane ||
      action == PinnedSplitAction::kDuplicatePane) {
    const auto groups = tabs_->splits();
    if (!groups || *value)
      return 0;
    const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
      return std::ranges::find(item.panes, id) != item.panes.end();
    });
    if (group == groups->end())
      return 0;
    if (action == PinnedSplitAction::kCloseGroup) {
      request.operation = PrivateSplitRequest::kCloseGroup;
      request.target = group->id;
      request.order = group->panes;
    } else if (action == PinnedSplitAction::kClosePane) {
      request.operation = PrivateSplitRequest::kClosePane;
      request.order = group->panes;
    } else {
      request.operation = PrivateSplitRequest::kDuplicatePane;
    }
  } else if (action == PinnedSplitAction::kAddPane) {
    const auto groups = tabs_->splits();
    if (!groups || !tabs_->selected_id())
      return 0;
    const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
      return std::ranges::find(item.panes, id) != item.panes.end();
    });
    if (group == groups->end() && tabs_->selected_id() != id)
      return 0;
    // The user has not selected a destination yet. Validate only the
    // existing panes. Submission will check the actual URL or tab.
    request.operation = 14;
  } else {
    request.operation = static_cast<int32_t>(action);
    if (request.operation < 0 || request.operation > 8)
      return 0;
    if (action != PinnedSplitAction::kOpen &&
        action != PinnedSplitAction::kDetach) {
      const auto groups = tabs_->splits();
      if (!groups)
        return 0;
      const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
        return std::ranges::find(item.panes, id) != item.panes.end();
      });
      if (group == groups->end())
        return 0;
      request.target = group->id;
    }
    request.value = value;
  }
  const auto token = tabs_->PrepareSplit(std::move(request), query);
  return token && action == PinnedSplitAction::kAddPane
             ? token | (uint64_t{1} << 62)
             : token;
}

inline bool PinnedPrivatePage::CommitSplitAction(uint64_t token) {
  if (!SplitAvailable() || GetCapture() || !token)
    return false;
  if (token & (uint64_t{1} << 62)) {
    if (!tabs_->UseSplitOrigin(token & ~(uint64_t{1} << 62)))
      return false;
    split_command_ = true;
    HandleTabbedWindowAction(Action::kNewTab);
    if (!command_open_) {
      split_command_ = false;
      tabs_->CancelSplit();
      return false;
    }
    if (split_board_)
      split_board_->PreviewAdd();
    return true;
  }
  const auto weak = weak_.GetWeakPtr();
  const bool saved = tabs_->CommitSplit(token);
  if (weak && saved && !tabs_->busy())
    Focus();
  return saved;
}

inline bool PinnedPrivatePage::BeginSplitGesture(const base::Uuid& id,
                                                 uint64_t row,
                                                 uint64_t serial,
                                                 bool released) {
  if (!serial || !SplitAvailable() || !widget_ || !split_board_ ||
      !SplitRow(id, row) ||
      !split_ui_->private_captured(key_.window, key_.generation,
                                   split_ui_context_, serial, GetCapture(),
                                   released))
    return false;
  if (split_gesture_)
    return split_gesture_->source == id && MatchSplitGesture(serial, released);
  if (released || !GetCapture() || !tabs_->CaptureSplitOrigin(id))
    return false;
  auto* page = tabs_->Page(id);
  if (!page || page->IsCrashed() || !page->GetPrimaryMainFrame() ||
      page->GetController().GetPendingEntry())
    return false;
  split_gesture_ =
      SplitGesture{serial,
                   0,
                   id,
                   page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                   page->GetWeakPtr(),
                   tabs_->selected_id().value_or(base::Uuid()),
                   split_board_->GetLocalBounds(),
                   false};
  return true;
}

inline bool PinnedPrivatePage::MatchSplitGesture(uint64_t serial,
                                                 bool released) const {
  if (!split_gesture_ || split_gesture_->serial != serial ||
      split_gesture_->released || !SplitAvailable() || !split_board_ ||
      split_gesture_->bounds != split_board_->GetLocalBounds() ||
      split_gesture_->selected != tabs_->selected_id().value_or(base::Uuid()))
    return false;
  auto* page = split_gesture_->page.get();
  const auto* document = split_gesture_->document.AsRenderFrameHostIfValid();
  return page && tabs_->Page(split_gesture_->source) == page && document &&
         page->GetPrimaryMainFrame() == document &&
         !page->GetController().GetPendingEntry() &&
         split_ui_->private_captured(key_.window, key_.generation,
                                     split_ui_context_, serial, GetCapture(),
                                     released);
}

inline uint64_t PinnedPrivatePage::PreviewSplit(const char* text,
                                                uint64_t row,
                                                uint64_t serial,
                                                POINT screen,
                                                bool released) {
  const auto refuse = [&] {
    CancelSplit(serial);
    return uint64_t{0};
  };
  const auto id = text ? base::Uuid::ParseCaseInsensitive(text) : base::Uuid();
  if (!BeginSplitGesture(id, row, serial, released))
    return refuse();
  const auto groups = tabs_->splits();
  if (!groups)
    return refuse();
  const auto group = std::ranges::find_if(*groups, [&](const auto& item) {
    return tabs_->selected_id() &&
           std::ranges::find(item.panes, *tabs_->selected_id()) !=
               item.panes.end();
  });
  const auto source_group =
      std::ranges::find_if(*groups, [&](const auto& item) {
        return std::ranges::find(item.panes, id) != item.panes.end();
      });
  if (source_group != groups->end() && source_group != group)
    return refuse();
  std::vector<std::string> ids;
  if (group != groups->end())
    for (const auto& pane : group->panes)
      ids.push_back(pane.AsLowercaseString());
  else if (tabs_->selected_id())
    ids.push_back(tabs_->selected_id()->AsLowercaseString());
  const auto viewport = views::HWNDForWidget(widget_.get());
  const auto dpi = GetDpiForWindow(key_.window);
  RECT client{};
  if (!dpi || GetDpiForWindow(viewport) != dpi ||
      GetParent(viewport) != key_.window || !IsWindowVisible(viewport) ||
      !GetClientRect(viewport, &client) || !ScreenToClient(viewport, &screen))
    return refuse();
  std::optional<SplitDropPlan> plan;
  if (PtInRect(&client, screen)) {
    const double scale = dpi / 96.0;
    const gfx::Point point(base::ClampFloor(screen.x / scale),
                           base::ClampFloor(screen.y / scale));
    plan = PreviewSplitDrop(
        id.AsLowercaseString(), point, split_board_->GetLocalBounds(), ids,
        group == groups->end() ? std::nullopt : std::optional(group->layout),
        group == groups->end() ? std::nullopt : std::optional(group->sizing));
  }
  if (!plan) {
    // Keep a grip's affinity while the same captured Sidebar loop resolves its
    // row destination.
    split_gesture_->ticket = 0;
    tabs_->RestoreSplit();
    return 0;
  }
  const auto name = SplitLayoutName(plan->layout);
  if (name.empty())
    return refuse();
  PrivateSplitRequest request;
  request.operation = 9;
  request.target = id;
  request.value = name;
  for (const auto& pane : plan->panes)
    request.order.push_back(base::Uuid::ParseCaseInsensitive(pane));
  const auto token = tabs_->PrepareSplit(request);
  if (!token || !tabs_->PreviewSplit(request))
    return refuse();
  split_gesture_->ticket = token;
  split_gesture_->released = released;
  return token;
}

inline bool PinnedPrivatePage::CommitSplitDrop(uint64_t serial,
                                               uint64_t ticket) {
  if (!split_gesture_ || !split_gesture_->released ||
      split_gesture_->serial != serial || split_gesture_->ticket != ticket ||
      GetCapture() || !SplitAvailable())
    return false;
  split_gesture_.reset();
  const bool saved = CommitSplitAction(ticket);
  if (!saved && tabs_)
    tabs_->RestoreSplit();
  return saved;
}

inline void PinnedPrivatePage::CancelSplit(uint64_t serial) {
  if (split_gesture_ && serial && split_gesture_->serial != serial)
    return;
  const bool preview = split_gesture_.has_value();
  split_gesture_.reset();
  if (tabs_ && IsOwnedWindow()) {
    tabs_->CancelSplit();
    if (preview)
      tabs_->RestoreSplit();
  }
}

inline bool PinnedPrivatePage::ReadSplitSource(
    const char* text,
    uint64_t serial,
    void* context,
    VisitPinnedSplitDragSource visitor) {
  const auto id = text ? base::Uuid::ParseCaseInsensitive(text) : base::Uuid();
  if (!visitor || !BeginSplitGesture(id, 0, serial, false))
    return false;
  const auto key = id.AsLowercaseString();
  const auto scope =
      "private-generation:" + base::NumberToString(key_.generation);
  const PinnedSplitDragSourceDisplay display{key.c_str(), scope.c_str(),
                                             split_rows_.at(id)};
  visitor(context, &display);
  return true;
}

inline uint64_t PinnedPrivatePage::PreparePrivatePlacement(const char* text,
                                                           uint64_t row,
                                                           int32_t placement,
                                                           const char* anchor) {
  if (!text || !anchor || !SplitAvailable())
    return 0;
  const auto id = base::Uuid::ParseCaseInsensitive(text);
  if (!SplitRow(id, row))
    return 0;
  const auto kind = static_cast<PinnedTabPlacement>(placement);
  if (kind == PinnedTabPlacement::kBefore && text == std::string_view(anchor))
    return tabs_->CaptureSplitOrigin(id) ? row
                                         : 0;  // Source qualification only.
  if (kind != PinnedTabPlacement::kTabs &&
      kind != PinnedTabPlacement::kBefore && kind != PinnedTabPlacement::kAfter)
    return 0;
  PrivateSplitRequest request;
  request.target = id;
  request.operation = kind == PinnedTabPlacement::kBefore ? 10 : 11;
  if (*anchor) {
    const auto target = base::Uuid::ParseCaseInsensitive(anchor);
    if (!SplitRow(target, 0))
      return 0;
    request.order = {target};
  }
  return tabs_->PrepareSplit(std::move(request));
}

inline uint64_t PinnedPrivatePage::PrepareSplitSidebar(const char* text,
                                                       uint64_t serial,
                                                       int32_t placement,
                                                       const char* anchor,
                                                       uint64_t row,
                                                       bool released) {
  if (!text || !anchor || !split_gesture_ ||
      !MatchSplitGesture(serial, released) ||
      split_gesture_->source != base::Uuid::ParseCaseInsensitive(text) ||
      (*anchor && !SplitRow(base::Uuid::ParseCaseInsensitive(anchor), row)))
    return 0;
  const auto token = PreparePrivatePlacement(
      text, split_rows_.at(split_gesture_->source), placement, anchor);
  if (token) {
    split_gesture_->ticket = token;
    split_gesture_->released = released;
  }
  return token;
}

inline constexpr std::array<PinnedSplitAction, 7> kSplitShortcutActions{
    PinnedSplitAction::kAddPane,   PinnedSplitAction::kMoveLeft,
    PinnedSplitAction::kMoveRight, PinnedSplitAction::kMoveUp,
    PinnedSplitAction::kMoveDown,  PinnedSplitAction::kRotate,
    PinnedSplitAction::kDetach};

inline bool PinnedPrivatePage::RunSplitShortcut(int32_t action) {
  if (!SplitAvailable() || GetCapture() || !tabs_->selected_id() ||
      action < 0 ||
      static_cast<size_t>(action) >= kSplitShortcutActions.size() ||
      RecentTabsComposition())
    return false;
  const auto id = tabs_->selected_id()->AsLowercaseString();
  const auto token =
      PrepareSplitAction(id.c_str(), 0, kSplitShortcutActions[action], "");
  return token && CommitSplitAction(token);
}

inline bool PinnedPrivatePage::ObserveSplit(const MSG& message) {
  const auto resize_weak = weak_.GetWeakPtr();
  const bool resized = ObserveSplitResize(message);
  // An owned slider popup can be foreground throughout capture. The
  // ordinary pane cancellation path must not discard its sizing intent.
  if (!resize_weak || resized || split_resize_)
    return resized;
  if (!SplitAvailable()) {
    CancelSplit(0);
    return false;
  }
  if (message.message == WM_KEYDOWN && message.wParam == VK_ESCAPE)
    CancelSplit(0);
  if (message.message != WM_MOUSEMOVE && message.message != WM_NCMOUSEMOVE)
    return false;
  if (split_gesture_ || !split_board_ || split_board_->rearranging())
    return false;
  POINT screen = message.pt;
  if (!widget_ || !ScreenToClient(views::HWNDForWidget(widget_.get()), &screen))
    return false;
  const auto dpi = GetDpiForWindow(key_.window);
  if (!dpi)
    return false;
  const gfx::Point point(MulDiv(screen.x, 96, dpi), MulDiv(screen.y, 96, dpi));
  std::string hovered;
  const auto groups = tabs_->splits();
  if (!groups)
    return false;
  for (const auto& group : *groups) {
    if (!tabs_->selected_id() ||
        std::ranges::find(group.panes, *tabs_->selected_id()) ==
            group.panes.end())
      continue;
    for (const auto& id : group.panes)
      if (split_board_->Frame(tabs_->Page(id)).Contains(point))
        hovered = id.AsLowercaseString();
  }
  if (!PublishSplit() || !resize_weak || !split_board_ ||
      split_board_->rearranging() || !SplitAvailable())
    return false;
  split_ui_->private_hover(key_.window, key_.generation, split_ui_context_,
                           hovered.c_str());
  return false;
}

}  // namespace aven
#endif
