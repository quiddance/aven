// Included inside WindowsWindow. Keep the live page in its original slot.
// Fullscreen is only a presentation override, never a workspace mutation.
WebsiteFullscreen website_fullscreen_;

ShortcutRouteKey WebsiteRoute() {
  return {host_, nullptr, PresentationContext(), 0, 0};
}

content::WebContents* WebsitePage() {
  auto* page = active();
  if (!page || !shortcut_regular_bound_ || !DeveloperActionsAvailable() ||
      !RegularPageMounted(page) || !IsWorkspacePageAccessible(page) ||
      !InActiveSpace(page) || pinned_split_preview_ || parked_ ||
      sidebar_clip_left_ || sidebar_clip_right_ ||
      !library_page_fade_.ready() || WindowClosePending() ||
      ApplicationQuitPending() ||
      (split_layout_ && !SelectedSplitPaneMounted(page)) ||
      !ShortcutPageHasFocus(WebsiteRoute(), *page))
    return nullptr;
  return page;
}

bool CanEnterFullscreenModeForTab(content::RenderFrameHost* frame) override {
  return website_fullscreen_.CanEnter(frame, this, WebsitePage(),
                                      WebsiteRoute());
}

void EnterFullscreenModeForTab(
    content::RenderFrameHost* frame,
    const blink::mojom::FullscreenOptions&) override {
  website_fullscreen_.Enter(
      frame, this, WebsitePage(), WebsiteRoute(),
      base::BindRepeating(&WindowsWindow::RefreshWebsiteLayout,
                          weak_factory_.GetWeakPtr()));
}

void ExitFullscreenModeForTab(content::WebContents* page) override {
  website_fullscreen_.End(page);
}

bool IsFullscreenForTabOrPending(const content::WebContents* page) override {
  return website_fullscreen_.Owns(page);
}

void RefreshWebsiteLayout() {
  if (!board_ || !renderer_ || renderer_->IsClosed() || !IsPinnedRegularOwner())
    return;
  const auto lifetime = weak_factory_.GetWeakPtr();
  if (!website_fullscreen_.active()) {
    // Recompute membership before revealing siblings. A lock or a switch
    // may have caused exit, including while the presenter was changing.
    const auto group = GetActiveSplit();
    if (!lifetime)
      return;
    UpdatePanes(group ? &*group : nullptr);
    if (!lifetime || website_fullscreen_.active())
      return;
    for (auto& pane : panes_) {
      pane.website_ax.reset();
      if (!lifetime || website_fullscreen_.active())
        return;
      pane.website_tools_ax.reset();
      if (!lifetime || website_fullscreen_.active())
        return;
      pane.frame->layer()->SetRoundedCornerRadius(
          gfx::RoundedCornersF(appearance::kPageCornerRadius));
      if (pane.developer.root)
        pane.developer.root->SetVisible(pane.developer.enabled);
      if (!lifetime || website_fullscreen_.active())
        return;
    }
  }
  LayoutPanes();
  if (lifetime && website_fullscreen_.active()) {
    PublishPinnedSplitControls();
    if (lifetime && website_fullscreen_.active())
      PublishPinnedSplitResize();
  }
}

// The selected page stays attached. Its neighbors keep their slots, but
// cannot paint, receive input or expose their accessibility trees.
void LayoutWebsite() {
  const auto window = weak_factory_.GetWeakPtr();
  auto* mounted = website_fullscreen_.page();
  if (!mounted || !website_fullscreen_.Owns(mounted))
    return;
  const auto page = mounted->GetWeakPtr();
  const auto current = [&] {
    return window && page && website_fullscreen_.Owns(page.get());
  };
  for (auto& pane : panes_) {
    const bool selected = pane.web->web_contents() == page.get();
    // A hidden renderer can still be reached through the WebView's AX
    // child tree. Disconnect only until the current split is remounted.
    if (!selected && pane.web->web_contents() && !pane.website_ax) {
      auto hold = pane.web->DisconnectWebContentsAccessibility();
      if (!current())
        return;
      if (!pane.website_ax)
        pane.website_ax = std::move(hold);
    }
    if (pane.tools->web_contents() && !pane.website_tools_ax) {
      auto hold = pane.tools->DisconnectWebContentsAccessibility();
      if (!current())
        return;
      if (!pane.website_tools_ax)
        pane.website_tools_ax = std::move(hold);
    }
    pane.frame->SetVisible(selected);
    if (!current())
      return;
    if (!selected)
      continue;
    pane.frame->SetBoundsRect(board_->GetLocalBounds());
    if (!current())
      return;
    pane.selection->SetVisible(false);
    if (!current())
      return;
    if (pane.developer.root)
      pane.developer.root->SetVisible(false);
    if (!current())
      return;
    pane.tools->SetVisible(false);
    if (!current())
      return;
    pane.frame->layer()->SetRoundedCornerRadius(gfx::RoundedCornersF());
    pane.web->SetBoundsRect(pane.frame->GetLocalBounds());
    if (!current())
      return;
  }
}
