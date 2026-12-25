// Included inside WindowsWindow. The dock follows its inspected page.
// A click can leave Win32 focus on the shell even when Chromium has
// already focused the editor. During mouse capture the WebView focus
// callback is too early, and a second click need not fire it at all.
bool QueueDockPointerFocus(const MSG& message, HWND viewport) {
  const HWND hit = std::exchange(dock_pointer_down_, nullptr);
  if (!hit || GetForegroundWindow() != host_ ||
      !IsRendererFocusChild(hit, viewport) ||
      WindowFromPoint(message.pt) != hit ||
      (message.hwnd != hit &&
       (message.hwnd != viewport || GetCapture() != viewport)))
    return false;

  for (size_t index = 0; index < panes_.size(); ++index) {
    auto& pane = panes_[index];
    if (!pane.tools->IsDrawn() || !pane.tools->web_contents() ||
        !pane.web->web_contents())
      continue;
    for (bool tools : {false, true}) {
      auto* web = tools ? pane.tools.get() : pane.web.get();
      auto* target = web->web_contents();
      auto* view = target->GetRenderWidgetHostView();
      if (!web->IsDrawn() || !view ||
          static_cast<content::RenderWidgetHostViewBase*>(view)
                  ->AccessibilityGetAcceleratedWidget() != hit)
        continue;
      auto focus = CapturePinnedRendererFocusTarget(*target, viewport, hit);
      if (!focus)
        return false;
      // Use the cancellable page handoff so newer input wins. Recheck the
      // exact document and endpoint after Chromium releases capture.
      page_focus_handoff_.Reset(base::BindOnce(
          [](base::WeakPtr<WindowsWindow> window, size_t index, bool tools,
             base::WeakPtr<content::WebContents> inspected,
             base::WeakPtr<content::WebContents> target,
             PinnedRendererFocusTarget focus, HWND viewport, POINT point) {
            if (!window || !inspected || !target ||
                WindowFromPoint(point) != focus.hwnd ||
                !window->MatchesPinnedRendererFocusTarget(focus, *target,
                                                          viewport) ||
                !window->panes_[index].tools->GetVisible() ||
                !window->DeveloperActionsAvailable() ||
                window->panes_[index].web->web_contents() != inspected.get() ||
                !window->IsWorkspacePageAccessible(inspected.get()))
              return;
            if (window->split_layout_ && window->active() != inspected.get())
              window->SelectFocusedPane(inspected.get());
            if (window && inspected && target)
              window->FocusDockRenderer(index, tools, inspected, target);
          },
          weak_factory_.GetWeakPtr(), index, tools,
          pane.web->web_contents()->GetWeakPtr(), target->GetWeakPtr(),
          std::move(*focus), viewport, message.pt));
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, page_focus_handoff_.callback());
      return true;
    }
  }
  return false;
}

// The renderer HWND owns input even while pane selection is catching up
// or a competing surface prevents an action. Only std::nullopt permits
// dispatch to fall through to ordinary page commands.
std::optional<DevToolsWindow*> FocusedDockedTools() const {
  const HWND focus = GetFocus();
  if (!focus)
    return std::nullopt;
  for (const auto& pane : panes_) {
    if (!pane.tools)
      continue;
    auto* frontend = pane.tools->web_contents();
    auto* view = frontend ? frontend->GetRenderWidgetHostView() : nullptr;
    if (!view || static_cast<content::RenderWidgetHostViewBase*>(view)
                         ->AccessibilityGetAcceleratedWidget() != focus)
      continue;
    auto* page = pane.web->web_contents();
    if (!page || page != active() || !renderer_ || !host_ ||
        !pane.tools->IsDrawn() || !DeveloperActionsAvailable() ||
        !IsRendererFocusChild(focus, views::HWNDForWidget(renderer_.get())) ||
        !IsWorkspacePageAccessible(page) || !CanInspectPinnedPage(page) ||
        frontend->GetBrowserContext() != page->GetBrowserContext())
      return nullptr;
    auto* tools = DevToolsWindow::GetInstanceForInspectedWebContents(page);
    if (!tools || !tools->IsDocked() ||
        tools->GetDevToolsWebContents() != frontend)
      return nullptr;
    return tools;
  }
  return std::nullopt;
}

void CloseDockedTools(DevToolsWindow* tools) {
  static_cast<DevToolsUIBindings::Delegate*>(tools)->CloseWindow();
}

// Views focus and native keyboard focus can diverge when a WinUI control
// opened the inspector. Resolve the live renderer HWND after layout, never
// by scanning children (a dock or split has several renderers).
void QueueDockFocus(size_t index, bool tools) {
  auto& pane = panes_[index];
  auto* page = pane.web->web_contents();
  auto* target = tools ? pane.tools->web_contents() : page;
  if (!page || !target || active() != page || GetForegroundWindow() != host_)
    return;
  page_focus_handoff_.Reset(base::BindOnce(
      &WindowsWindow::FocusDockRenderer, weak_factory_.GetWeakPtr(), index,
      tools, page->GetWeakPtr(), target->GetWeakPtr()));
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, page_focus_handoff_.callback());
}

void FocusDockRenderer(size_t index,
                       bool tools,
                       base::WeakPtr<content::WebContents> page,
                       base::WeakPtr<content::WebContents> target) {
  const auto window = weak_factory_.GetWeakPtr();
  auto& pane = panes_[index];
  auto* web = tools ? pane.tools.get() : pane.web.get();
  const auto current = [&] {
    return window && host_ && renderer_ && !renderer_->IsClosed() && page &&
           target && page.get() == active() &&
           pane.web->web_contents() == page.get() &&
           web->web_contents() == target.get() && web->IsDrawn() &&
           DeveloperActionsAvailable() && IsWorkspacePageAccessible(page.get());
  };
  if (!current())
    return;
  auto* view = target->GetRenderWidgetHostView();
  if (!view || !view->IsShowing())
    return;
  HWND viewport = views::HWNDForWidget(renderer_.get());
  HWND endpoint = static_cast<content::RenderWidgetHostViewBase*>(view)
                      ->AccessibilityGetAcceleratedWidget();
  const HWND origin = GetFocus();
  if ((!tools && !pane.tools->GetVisible() &&
       (origin != viewport && !IsChild(viewport, origin))) ||
      !origin || (origin != host_ && !IsChild(host_, origin)) ||
      GetParent(viewport) != host_ || !IsWindowEnabled(viewport) ||
      !IsRendererFocusChild(endpoint, viewport) || origin == endpoint)
    return;
  web->RequestFocus();
  if (!current())
    return;
  target->Focus();
  if (current() && target->GetRenderWidgetHostView() == view &&
      IsRendererFocusChild(endpoint, viewport) &&
      (GetFocus() == origin || GetFocus() == viewport))
    SetFocus(endpoint);
}

bool UpdateDockedTools(content::WebContents* inspected, bool focus) {
  if (website_fullscreen_.active())
    return false;
  if (!board_ || !renderer_ || !host_ || pinned_close_queued_)
    return false;
  for (size_t index = 0; index < panes_.size(); ++index) {
    auto& pane = panes_[index];
    if (pane.web->web_contents() != inspected || !pane.frame->GetVisible())
      continue;
    const auto window = weak_factory_.GetWeakPtr();
    LayoutPaneContents(index);
    if (!window || !pane.frame->IsDrawn() || active() != inspected ||
        pane.web->web_contents() != inspected || command_open_ ||
        !DeveloperActionsAvailable() || !IsWorkspacePageAccessible(inspected))
      return false;
    if (focus)
      QueueDockFocus(index, true);
    return true;
  }
  return false;
}

void LayoutPaneContents(size_t index) {
  if (website_fullscreen_.active())
    return;
  auto& pane = panes_[index];
  const auto window = weak_factory_.GetWeakPtr();
  auto* page = pane.web->web_contents();
  DevToolsContentsResizingStrategy strategy;
  auto* tools = page && pane.frame->GetVisible()
                    ? DevToolsWindow::GetInTabWebContents(page, &strategy)
                    : nullptr;
  if (tools && (tools->GetBrowserContext() != page->GetBrowserContext() ||
                !IsWorkspacePageAccessible(page)))
    tools = nullptr;
  const auto frame = pane.frame->GetLocalBounds();
  auto bounds = frame;
  bounds.Inset(gfx::Insets::TLBR(LayoutDeveloperStrip(index), 0, 0, 0));
  auto page_bounds = bounds;
  auto tools_bounds = bounds;
  if (tools)
    ApplyDevToolsContentsResizingStrategy(strategy, bounds, &tools_bounds,
                                          &page_bounds);
  // The frontend may already have lost Views focus or detached by the
  // time Chromium reports closure. Its native focus falls back to the
  // renderer widget, so use the actual dock visibility transition.
  const bool restore_focus = !tools && page && pane.tools->GetVisible() &&
                             pane.frame->IsDrawn() && page == active() &&
                             !command_open_;
  if (pane.tools->web_contents() != tools)
    pane.tools->SetWebContents(tools);
  if (!window)
    return;
  pane.tools->SetVisible(tools != nullptr);
  if (!window)
    return;
  if (tools)
    pane.tools->SetBoundsRect(tools_bounds);
  if (!window)
    return;
  pane.web->SetBoundsRect(page_bounds);
  if (!window)
    return;
  pane.web->SetVisible(page && pane.frame->GetVisible() &&
                       !(tools && strategy.hide_inspected_contents()));
  if (!window)
    return;
  pane.selection->SetBoundsRect(frame);
  if (restore_focus && window && renderer_ &&
      pane.web->web_contents() == page) {
    const HWND viewport = views::HWNDForWidget(renderer_.get());
    if (GetFocus() == viewport || IsChild(viewport, GetFocus()))
      QueueDockFocus(index, false);
  }
}

void DetachPaneTools(size_t index) {
  auto& pane = panes_[index];
  const auto lifetime = weak_factory_.GetWeakPtr();
  pane.tools->SetVisible(false);
  if (lifetime)
    pane.tools->SetWebContents(nullptr);
}
void UpdatePaneTools(size_t index,
                     base::WeakPtr<content::WebContents> retained) {
  const auto lifetime = weak_factory_.GetWeakPtr();
  if (retained && !retained->GetBrowserContext()->IsOffTheRecord()) {
    DevToolsDock::Bind(
        *retained,
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> window,
               base::WeakPtr<content::WebContents> inspected, bool focus) {
              return window && inspected &&
                     window->UpdateDockedTools(inspected.get(), focus);
            },
            lifetime, retained));
  } else {
    DetachPaneTools(index);
    if (!lifetime)
      return;
  }
  RefreshDeveloperStrip(index);
}
