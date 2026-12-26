// Included inside WindowsWindow. Each pane owns its toolbar, page and dock in
// one clipped Views frame, below the WinUI title bar.
enum class DeveloperAction {
  kToggle,
  kLocation,
  kCopy,
  kVisible,
  kFullPage,
  kRegion,
  kConsole,
  kNetwork,
  kInspect,
  kPerformance,
  kSources,
  kViewSource,
};

struct DeveloperOverride final : base::SupportsUserData::Data {
  explicit DeveloperOverride(bool value) : enabled(value) {}
  bool enabled;
};
static inline constexpr int kDeveloperOverrideKey = 0;

static constexpr size_t CaptureButton(DeveloperAction action) {
  return action == DeveloperAction::kVisible    ? 2
         : action == DeveloperAction::kFullPage ? 3
                                                : 4;
}

struct DeveloperStrip {
  uint64_t ticket = 0;
  content::WeakDocumentPtr document;
  GURL url;
  bool enabled = false;
  bool can_inspect = false;
  raw_ptr<views::View> root = nullptr;
  raw_ptr<DeveloperAddress> location = nullptr;
  raw_ptr<views::ScrollView> scroll = nullptr;
  std::array<raw_ptr<views::ImageButton>, 10> buttons{};
  raw_ptr<views::Throbber> progress = nullptr;
};
uint64_t next_developer_ticket_ = 0;

static bool DeveloperPageReady(content::WebContents& page) {
  auto* frame = page.GetPrimaryMainFrame();
  const auto& url = page.GetLastCommittedURL();
  return !page.IsBeingDestroyed() && !page.IsCrashed() && frame &&
         frame->IsRenderFrameLive() && !frame->IsErrorDocument() &&
         url.SchemeIsHTTPOrHTTPS() && !url.has_username() &&
         !url.has_password() && url == page.GetVisibleURL() &&
         !page.GetController().GetPendingEntry() &&
         !page.GetBrowserContext()->IsOffTheRecord();
}

int32_t EffectiveDeveloperMode(content::WebContents& page) const {
  auto* setting =
      static_cast<DeveloperOverride*>(page.GetUserData(&kDeveloperOverrideKey));
  return DeveloperMode(page.GetLastCommittedURL(),
                       setting ? static_cast<int32_t>(setting->enabled) : -1);
}

static constexpr int kDeveloperTarget = 30;
static constexpr int kDeveloperRow = 34;
void MountDeveloperStrip(size_t index) {
  auto& pane = panes_[index];
  auto& strip = pane.developer;
  strip.root = pane.frame->AddChildViewAt(std::make_unique<views::View>(), 0);
  strip.root->SetBackground(views::CreateSolidBackground(ui::kColorSysSurface));
  strip.root->GetViewAccessibility().SetRole(ax::mojom::Role::kToolbar);
  strip.root->GetViewAccessibility().SetName(u"Developer toolbar");
  auto icon = [](views::View& parent, std::string_view symbol,
                 const std::u16string& title) {
    auto* button =
        parent.AddChildView(views::CreateVectorImageButtonWithNativeTheme(
            {}, icons::Vector(symbol), 16));
    button->SetFocusBehavior(views::View::FocusBehavior::ALWAYS);
    button->SetTooltipText(title);
    button->GetViewAccessibility().SetName(title);
    return button;
  };
  strip.buttons[0] =
      icon(*strip.root, "chevron.left.forwardslash.chevron.right",
           u"Hide Developer Mode");
  strip.buttons[0]->SetBounds(2, 2, kDeveloperTarget, kDeveloperTarget);
  strip.location =
      strip.root->AddChildView(std::make_unique<DeveloperAddress>());
  strip.location->SetFocusBehavior(views::View::FocusBehavior::ALWAYS);
  strip.scroll =
      strip.root->AddChildView(std::make_unique<views::ScrollView>());
  strip.scroll->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kHiddenButEnabled);
  strip.scroll->SetVerticalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  strip.scroll->SetBackgroundColor(ui::kColorSysSurface);
  auto* row = strip.scroll->SetContents(std::make_unique<views::View>());
  strip.buttons[1] = icon(*row, "link", u"Copy URL");
  strip.buttons[2] = icon(*row, "camera", u"Capture Visible Area");
  strip.buttons[3] = icon(*row, "doc", u"Capture Full Page");
  strip.progress =
      strip.buttons[3]->AddChildView(std::make_unique<views::Throbber>(22));
  strip.progress->SetBounds(4, 4, 22, 22);
  strip.progress->SetCanProcessEventsWithinSubtree(false);
  strip.progress->GetViewAccessibility().SetIsIgnored(true);
  strip.progress->SetVisible(false);
  strip.buttons[4] = icon(*row, "doc.viewfinder", u"Capture Region or Element");
  strip.buttons[5] = icon(*row, "terminal", u"Console");
  strip.buttons[6] = icon(*row, "network", u"Network Inspector");
  strip.buttons[7] = icon(*row, "scope", u"Inspect Element");
  strip.buttons[8] = icon(*row, "speedometer", u"Performance");
  strip.buttons[9] = icon(*row, "doc.text", u"Sources");
}

bool SupportsFullPageCapture() const {
  return publish_developer_capture_ && publish_full_page_capture_;
}

// Reader covers only the page. Keep the existing toolbar geometry stable
// while removing the action from keyboard, pointer and accessibility input.
void RefreshFullPageVisibility() {
  const bool visible =
      SupportsFullPageCapture() && !(reader_ && reader_->showing);
  const auto weak = weak_factory_.GetWeakPtr();
  for (auto& pane : panes_) {
    if (auto* button =
            pane.developer.buttons[CaptureButton(DeveloperAction::kFullPage)]
                .get())
      button->SetVisible(visible);
    if (!weak)
      return;
  }
}

void SetFullPageBusy(size_t index, bool busy) {
  auto& strip = panes_[index].developer;
  auto* button = strip.buttons[CaptureButton(DeveloperAction::kFullPage)].get();
  if (!button)
    return;
  const bool animate = busy && !gfx::Animation::PrefersReducedMotion() &&
                       gfx::Animation::ShouldRenderRichAnimation();
  if (animate)
    strip.progress->Start();
  else
    strip.progress->Stop();
  strip.progress->SetVisible(animate);
  views::SetImageFromVectorIconWithColor(
      button, icons::Vector(busy ? "xmark" : "doc"), animate ? 12 : 16,
      {ui::kColorIcon, ui::kColorIconDisabled});
  const auto* label = busy ? u"Cancel Full Page Capture" : u"Capture Full Page";
  button->SetTooltipText(label);
  button->GetViewAccessibility().SetName(label);
}

int LayoutDeveloperStrip(size_t index) {
  auto& pane = panes_[index];
  auto& strip = pane.developer;
  if (!strip.root || !strip.enabled)
    return 0;
  const int width = pane.frame->width();
  const int actions = strip.scroll->contents()->GetPreferredSize().width();
  const bool narrow = width < 210 + actions;
  const int height = kDeveloperRow * (narrow ? 2 : 1);
  strip.root->SetBounds(0, 0, width, height);
  strip.location->SetBounds(
      kDeveloperRow, 2,
      std::max(0, width - kDeveloperRow - 4 - (narrow ? 0 : actions)),
      kDeveloperTarget);
  const int visible = std::clamp(width - 4, 0, actions);
  strip.scroll->SetBounds(std::max(2, width - visible - 2),
                          height - kDeveloperRow + 2, visible,
                          kDeveloperTarget);
  return height;
}

void RefreshDeveloperStrip(size_t index) {
  auto& pane = panes_[index];
  auto& strip = pane.developer;
  auto* page = pane.web->web_contents();
  const int mode = page && page->GetDelegate() == this &&
                           DeveloperPageReady(*page) && IsPinnedRegularOwner()
                       ? EffectiveDeveloperMode(*page)
                       : -1;
  auto* frame = mode >= 0 ? page->GetPrimaryMainFrame() : nullptr;
  const auto url = frame ? page->GetLastCommittedURL() : GURL();
  const bool inspect = frame && CanInspectPinnedPage(page);
  if (strip.document.AsRenderFrameHostIfValid() == frame && strip.url == url &&
      strip.can_inspect == inspect && strip.enabled == (mode == 1))
    return;
  strip.ticket = frame ? ++next_developer_ticket_ : 0;
  strip.document =
      frame ? frame->GetWeakDocumentPtr() : content::WeakDocumentPtr();
  strip.url = url;
  strip.can_inspect = inspect;
  strip.enabled = mode == 1;
  if (!strip.enabled) {
    if (strip.root) {
      auto* focus = strip.root->GetFocusManager();
      const bool restore_focus =
          page && page == active() && focus &&
          strip.root->Contains(focus->GetFocusedView()) &&
          DeveloperActionsAvailable();
      const auto window = weak_factory_.GetWeakPtr();
      strip.root->SetVisible(false);
      if (!window)
        return;
      strip.location->SetText({});
      strip.location->SetTooltipText({});
      strip.location->GetViewAccessibility().SetName(u"Edit page address");
      if (restore_focus && window && page == active() && pane.web->IsDrawn())
        pane.web->RequestFocus();
    }
    return;
  }
  if (!strip.root)
    MountDeveloperStrip(index);
  const auto address = base::UTF8ToUTF16(url.spec());
  strip.location->SetText(address);
  strip.location->SetTooltipText(address);
  strip.location->GetViewAccessibility().SetName(u"Edit page address " +
                                                 address);
  auto bind = [this, index, ticket = strip.ticket](DeveloperAction action) {
    return base::BindRepeating(&WindowsWindow::QueueDeveloperAction,
                               weak_factory_.GetWeakPtr(), index, ticket,
                               action);
  };
  strip.location->SetCallback(bind(DeveloperAction::kLocation));
  constexpr std::array commands{
      DeveloperAction::kToggle,      DeveloperAction::kCopy,
      DeveloperAction::kVisible,     DeveloperAction::kFullPage,
      DeveloperAction::kRegion,      DeveloperAction::kConsole,
      DeveloperAction::kNetwork,     DeveloperAction::kInspect,
      DeveloperAction::kPerformance, DeveloperAction::kSources};
  int width = 0;
  for (size_t i = 0; i < commands.size(); ++i) {
    strip.buttons[i]->SetCallback(bind(commands[i]));
    const bool full_page = commands[i] == DeveloperAction::kFullPage;
    const bool available =
        full_page ? SupportsFullPageCapture()
                  : i < 2 || (i < 5 ? !!publish_developer_capture_ : inspect);
    strip.buttons[i]->SetVisible(available &&
                                 !(full_page && reader_ && reader_->showing));
    if (i && available) {
      strip.buttons[i]->SetBounds(width, 0, kDeveloperTarget, kDeveloperTarget);
      width += kDeveloperTarget;
    }
  }
  const gfx::Size size(width, kDeveloperTarget);
  strip.scroll->contents()->SetPreferredSize(size);
  strip.scroll->contents()->SetSize(size);
  strip.root->SetVisible(true);
}

void RefreshDeveloperMenu(ShortcutRouteKey key) {
  if (!publish_developer_mode_)
    return;
  for (const auto& pane : panes_) {
    const auto& strip = pane.developer;
    if (strip.ticket && pane.web->web_contents() == active() && active() &&
        !pinned_library_ && !pinned_quick_view_surface_) {
      publish_developer_mode_(
          key, strip.ticket, strip.enabled,
          strip.can_inspect && active()->GetController().CanViewSource(),
          DeveloperMenu);
      return;
    }
  }
  publish_developer_mode_(key, 0, false, false, nullptr);
}

static void DeveloperMenu(ShortcutRouteKey key, uint64_t ticket, bool source) {
  auto* owner = PresentationWindow(FindPresentation(key.context));
  if (!owner || !ticket || key.window != owner->host_ ||
      owner->CurrentShortcutRoute() != std::optional(key))
    return;
  for (size_t index = 0; index < owner->panes_.size(); ++index) {
    const auto& pane = owner->panes_[index];
    if (pane.developer.ticket == ticket &&
        pane.web->web_contents() == owner->active()) {
      owner->InvokeDeveloperAction(
          index, ticket,
          source ? DeveloperAction::kViewSource : DeveloperAction::kToggle);
      return;
    }
  }
}

bool RejectCompetingCapture(size_t index,
                            uint64_t ticket,
                            DeveloperAction action) {
  if (!capture_ || (action != DeveloperAction::kVisible &&
                    action != DeveloperAction::kFullPage &&
                    action != DeveloperAction::kRegion))
    return false;
  if (show_pinned_toast_ && !capture_->picker && ticket &&
      index < panes_.size() && panes_[index].developer.ticket == ticket &&
      panes_[index].developer.enabled && OwnsPinnedLibraryForeground() &&
      IsWindowEnabled(host_) && CurrentCapture(capture_->serial))
    show_pinned_toast_(host_, PresentationContext(),
                       L"A screenshot is already in progress",
                       PinnedToastSymbol::kPage);
  return true;
}

void QueueDeveloperAction(size_t index,
                          uint64_t ticket,
                          DeveloperAction action) {
  // Handle Cancel synchronously so a queued click cannot cancel a retry.
  if (action == DeveloperAction::kFullPage && capture_ &&
      capture_->full_page() && capture_->output.drawsNothing() &&
      capture_->index == index && capture_->ticket == ticket) {
    EndDeveloperCapture();
    return;
  }
  if (RejectCompetingCapture(index, ticket, action))
    return;
  // Leave the button's mouse capture before WinUI checks the shortcut route.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t input, size_t slot,
             uint64_t expected, DeveloperAction command) {
            if (owner && owner->pinned_split_input_ == input)
              owner->InvokeDeveloperAction(slot, expected, command);
          },
          weak_factory_.GetWeakPtr(), pinned_split_input_, index, ticket,
          action));
}

bool DeveloperActionsAvailable() const {
  return !capture_ && !pinned_close_queued_ && !command_open_ &&
         !pinned_library_ && !pinned_quick_view_surface_ &&
         !(reader_ && reader_->showing) && !pinned_permission_ &&
         !pinned_password_ && !pinned_page_action_target_ &&
         !web_prompt_.id() && !pinned_split_drop_ && !pinned_split_resize_ &&
         !pinned_split_motion_.IsRunning() && !pinned_recent_ &&
         !ShortcutRecording() && CanTraversePageFocus() && !GetCapture() &&
         GetForegroundWindow() == host_ && IsWindowEnabled(host_) &&
         !javascript_dialogs::AppModalDialogQueue::GetInstance()
              ->HasActiveDialog();
}

void InvokeDeveloperAction(size_t index,
                           uint64_t ticket,
                           DeveloperAction action) {
  // Another queued command may have started a capture since the click.
  if (RejectCompetingCapture(index, ticket, action))
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto key = CurrentShortcutRoute();
  if (!weak || !key || key->scope != 0 || !ticket ||
      !DeveloperActionsAvailable() ||
      !pinned_settings_shortcut_icon_->can_route(*key, "developerMode") ||
      !weak)
    return;
  auto& pane = panes_[index];
  auto* mounted = pane.web->web_contents();
  if (!mounted)
    return;
  const auto page = mounted->GetWeakPtr();
  const auto current = [&] {
    return weak && page && DeveloperActionsAvailable() &&
           pane.frame->IsDrawn() && pane.web->web_contents() == page.get() &&
           page->GetDelegate() == this && pane.developer.ticket == ticket &&
           DeveloperPageReady(*page) &&
           page->GetLastCommittedURL() == pane.developer.url &&
           page->GetPrimaryMainFrame() ==
               pane.developer.document.AsRenderFrameHostIfValid() &&
           IsWorkspacePageAccessible(page.get());
  };
  if (!current())
    return;
  if (active() != page.get())
    SelectFocusedPane(page.get());
  if (!current() || ShortcutPage(*key).get() != page.get() || !weak || !page ||
      (split_layout_ && !SelectedSplitPaneMounted(page.get())))
    return;
  if (action == DeveloperAction::kToggle ||
      action == DeveloperAction::kViewSource) {
    RunBrowserShortcut(*key, action == DeveloperAction::kToggle
                                 ? "developerMode"
                                 : "viewSource");
    return;
  }
  if (!pane.developer.enabled || !pane.developer.root->IsDrawn())
    return;
  if (action == DeveloperAction::kLocation ||
      action == DeveloperAction::kCopy) {
    RunBrowserShortcut(*key, action == DeveloperAction::kLocation
                                 ? "openLocation"
                                 : "copyURL");
    return;
  }
  if (action == DeveloperAction::kVisible ||
      action == DeveloperAction::kFullPage ||
      action == DeveloperAction::kRegion) {
    BeginDeveloperCapture(*key, index, ticket, *page, action);
    return;
  }
  if (!CanInspectPinnedPage(page.get()))
    return;
  switch (action) {
    case DeveloperAction::kNetwork:
      return OpenDeveloperPanel(*page, "network");
    case DeveloperAction::kPerformance:
      return OpenDeveloperPanel(*page, "timeline");
    case DeveloperAction::kSources:
      return OpenDeveloperPanel(*page, "sources");
    case DeveloperAction::kConsole:
      return OpenDeveloperPanel(*page, "console");
    case DeveloperAction::kInspect:
      windows::PerformShortcutPageAction(*page, "inspectElements");
      return;
    default:
      return;
  }
}

static void OpenDeveloperPanel(content::WebContents& page, const char* panel) {
  const auto weak = page.GetWeakPtr();
  const auto document = page.GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const content::DevToolsManagerDelegate::DevToolsOptions options{
      std::string(panel)};
  DevToolsWindow::OpenDevToolsWindow(
      &page, nullptr, DevToolsOpenedByAction::kMainMenuOrMainShortcut, options);
  // Initial panel options do not switch an already open frontend.
  auto* tools =
      weak ? DevToolsWindow::GetInstanceForInspectedWebContents(weak.get())
           : nullptr;
  if (!tools || !tools->GetDevToolsWebContents())
    return;
  tools->SetLoadCompletedCallback(base::BindOnce(
      [](base::WeakPtr<content::WebContents> inspected,
         content::WeakDocumentPtr document,
         base::WeakPtr<content::WebContents> frontend, std::string name) {
        if (!inspected || !frontend ||
            inspected->GetPrimaryMainFrame() !=
                document.AsRenderFrameHostIfValid() ||
            inspected->GetBrowserContext() != frontend->GetBrowserContext() ||
            !CanInspectPinnedPage(inspected.get()))
          return;
        auto* window =
            DevToolsWindow::GetInstanceForInspectedWebContents(inspected.get());
        if (!window || window->GetDevToolsWebContents() != frontend.get())
          return;
        auto* bindings = DevToolsUIBindings::ForWebContents(frontend.get());
        if (bindings && bindings->IsTrustedLocalFrontend())
          bindings->CallClientMethod("InspectorFrontendAPI", "showPanel",
                                     base::Value(name));
      },
      weak, document, tools->GetDevToolsWebContents()->GetWeakPtr(),
      std::string(panel)));
}
