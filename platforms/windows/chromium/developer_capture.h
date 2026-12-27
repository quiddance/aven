// Included inside WindowsWindow. WinUI borrows a snapshot for one synchronous
// call. The pane, document, Core ticket and export authority stay here.
struct DeveloperCaptureState {
  ShortcutRouteKey route;
  uint64_t serial, ticket;
  size_t index;
  base::WeakPtr<content::WebContents> page;
  std::unique_ptr<void, decltype(&aven_core_capture_destroy)> request{nullptr,
                                                                      nullptr};
  decltype(&aven_core_capture_matches) matches = nullptr;
  decltype(&aven_core_capture_valid_point) valid_point = nullptr;
  decltype(&aven_core_capture_valid_rect) valid_rect = nullptr;
  std::optional<AppearanceTarget> picker;
  std::shared_ptr<void> draft;
  std::string path;
  std::wstring site;
  base::ScopedClosureRunner preview;
  DeveloperAction action = DeveloperAction::kRegion;
  bool region() const { return action == DeveloperAction::kRegion; }
  bool full_page() const { return action == DeveloperAction::kFullPage; }
  std::shared_ptr<const std::vector<uint8_t>> png;
  UINT dpi;
  float scale;
  double hue = 210;
  bool uses_wallpaper = false;
  CaptureRect viewport, anchor;
  SkBitmap frame, output;
  uint64_t probe = 0;
  bool busy = false;
  bool selecting = false;
  std::shared_ptr<std::atomic_bool> canceled =
      std::make_shared<std::atomic_bool>(false);
  ~DeveloperCaptureState() { *canceled = true; }
  std::optional<content::WebContents::ScopedIgnoreInputEvents> input;
};
uint64_t next_capture_ = 0;
std::unique_ptr<DeveloperCaptureState> capture_;

CaptureRect CaptureBounds(views::View* view, bool visible_only = false) const {
  if (!view || !view->IsDrawn() || !renderer_ || renderer_->IsClosed() ||
      view->GetWidget() != renderer_.get())
    return {};
  const HWND viewport = views::HWNDForWidget(renderer_.get());
  POINT origin{};
  const double scale = GetDpiForWindow(host_) / 96.0;
  if (!scale || !viewport || GetParent(viewport) != host_ ||
      !ClientToScreen(viewport, &origin) || !ScreenToClient(host_, &origin))
    return {};
  const auto local =
      visible_only ? view->GetVisibleBounds() : view->GetLocalBounds();
  if (local.IsEmpty())
    return {};
  const auto bounds = view->ConvertRectToWidget(local);
  return {origin.x / scale + bounds.x(), origin.y / scale + bounds.y(),
          double(bounds.width()), double(bounds.height())};
}

bool CurrentCapture(uint64_t serial) const {
  if (!capture_ || capture_->serial != serial || !capture_->page ||
      !shortcut_regular_bound_ || !CanTraversePageFocus() || !renderer_ ||
      renderer_->IsClosed() || pinned_quick_view_surface_ || command_open_ ||
      pinned_close_queued_ || pinned_retire_failed_ || pinned_permission_ ||
      pinned_password_ || pinned_page_action_target_ || web_prompt_.id() ||
      pinned_recent_ || pinned_split_drop_ || pinned_split_resize_ ||
      pinned_split_motion_.IsRunning() || native_space_locked_ ||
      !IsWindowVisible(host_) || IsIconic(host_))
    return false;
  const auto& state = *capture_;
  const auto& pane = panes_[state.index];
  const auto& strip = pane.developer;
  auto* page = state.page.get();
  if (state.picker) {
    auto* view = page->GetRenderWidgetHostView();
    const auto bounds = CaptureBounds(pane.web);
    const auto& original = state.viewport;
    return pane.web && pane.web->web_contents() == page && view &&
           page->GetDelegate() == this && AppearanceCurrent(*state.picker) &&
           screenshot::Allowed(*page) && GetDpiForWindow(host_) == state.dpi &&
           view->GetDeviceScaleFactor() == state.scale &&
           bounds.width == original.width && bounds.height == original.height &&
           bounds.x == original.x && bounds.y == original.y;
  }
  if (page != active() || !pane.web || pane.web->web_contents() != page ||
      page->GetDelegate() != this || !DeveloperPageReady(*page) ||
      strip.ticket != state.ticket || !strip.enabled ||
      !strip.root->IsDrawn() ||
      page->GetPrimaryMainFrame() !=
          strip.document.AsRenderFrameHostIfValid() ||
      page->GetLastCommittedURL() != strip.url || !screenshot::Allowed(*page) ||
      !IsWorkspacePageAccessible(page) ||
      (split_layout_ && !SelectedSplitPaneMounted(page)) ||
      GetDpiForWindow(host_) != state.dpi)
    return false;
  auto* view = page->GetRenderWidgetHostView();
  const auto now = CaptureBounds(pane.web);
  const auto& old = state.viewport;
  if (!view || view->GetDeviceScaleFactor() != state.scale ||
      now.width != old.width || now.height != old.height || now.x != old.x ||
      now.y != old.y)
    return false;
  const auto selected = ShortcutSelected(state.route);
  const auto* profile = ProfileID(page);
  return profile && selected == SidebarPageTabID(page) &&
         state.matches(state.request.get(), selected.c_str(), strip.ticket,
                       profile->c_str(), strip.url.spec().c_str(),
                       EffectiveDeveloperMode(*page) == 1, !!pinned_library_,
                       reader_ && reader_->showing);
}

bool CaptureLibraryAvailable() const {
  // Media indexes Pictures outside any encrypted Space. Do not offer that
  // implicit export even while the protected profile is unlocked.
  const auto profile = PinnedLibraryProfileID();
  return capture_ && !capture_->route.scope && capture_->page &&
         !capture_->page->GetBrowserContext()->IsOffTheRecord() &&
         pinned_library_bound_ && native_media_.bound &&
         !pinned_library_closing_ && !profile.empty() &&
         !IsEncryptedPrivateProfile(profile);
}

static void CaptureRequest(ShortcutRouteKey key,
                           uint64_t serial,
                           CaptureAction action,
                           CaptureRect rect) {
  auto* owner = PresentationWindow(FindPresentation(key.context));
  if (!owner || !owner->capture_ || owner->capture_->route != key ||
      owner->capture_->serial != serial)
    return;
  if (!owner->CurrentCapture(serial) || !owner->OwnsPinnedLibraryForeground() ||
      !IsWindowEnabled(owner->host_))
    return owner->EndDeveloperCapture();
  if (action == CaptureAction::kCancel)
    return owner->EndDeveloperCapture(nullptr, true);
  owner->HandleCaptureAction(action, rect);
}

// Retain the pixels across synchronous reentry. A failing presentation may
// retire its own serial, never a replacement installed by a nested callback.
void PresentCapture(CaptureEvent event,
                    SkBitmap pixels = {},
                    const wchar_t* message = L"",
                    CaptureRect rect = {}) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto serial = capture_->serial;
  if (!CurrentCapture(serial))
    return EndDeveloperCapture();
  if (event == CaptureEvent::kPick || event == CaptureEvent::kPreview ||
      event == CaptureEvent::kFullPagePreview || event == CaptureEvent::kSelect)
    rect = capture_->viewport;
  const auto route = capture_->route;
  const CaptureDisplay data{event,
                            serial,
                            rect,
                            static_cast<const uint8_t*>(pixels.getPixels()),
                            pixels.width(),
                            pixels.height(),
                            capture_->region(),
                            message,
                            CaptureRequest,
                            capture_->anchor,
                            CaptureLibraryAvailable(),
                            capture_->uses_wallpaper};
  const auto publish = capture_->full_page() ? publish_full_page_capture_
                                             : publish_developer_capture_;
  if (!publish(route, data) && weak && capture_ && capture_->serial == serial)
    EndDeveloperCapture(capture_->picker ? L"Element selection unavailable"
                                         : L"Screenshot unavailable");
}

// The embedded viewport can own Views focus while WinUI remains the
// active window. Route Enter only to its focused capture button.
bool HandleCaptureButtonEnter(const MSG& message) {
  if (message.message != WM_KEYDOWN || message.wParam != VK_RETURN ||
      !renderer_ || renderer_->IsClosed() || !message.hwnd ||
      message.hwnd != views::HWNDForWidget(renderer_.get()) ||
      ::GetFocus() != message.hwnd || !DeveloperActionsAvailable() ||
      (GetKeyState(VK_CONTROL) & 0x8000) || (GetKeyState(VK_MENU) & 0x8000) ||
      (GetKeyState(VK_SHIFT) & 0x8000) || (GetKeyState(VK_LWIN) & 0x8000) ||
      (GetKeyState(VK_RWIN) & 0x8000))
    return false;
  auto* manager = renderer_->GetFocusManager();
  auto* focused = manager ? manager->GetFocusedView() : nullptr;
  if (!focused || !focused->IsDrawn() || !focused->GetEnabled())
    return false;
  for (size_t index = 0; index < panes_.size(); ++index) {
    const auto& strip = panes_[index].developer;
    if (!strip.enabled || !strip.ticket)
      continue;
    for (auto action : {DeveloperAction::kVisible, DeveloperAction::kFullPage,
                        DeveloperAction::kRegion}) {
      if (strip.buttons[CaptureButton(action)].get() == focused) {
        if (!(message.lParam & (1L << 30)))
          QueueDeveloperAction(index, strip.ticket, action);
        return true;
      }
    }
  }
  return false;
}

void RestoreCaptureButtonFocus(const DeveloperCaptureState& source,
                               uint64_t input) {
  const auto current = [&]() -> views::View* {
    if (capture_ || next_capture_ != source.serial ||
        pinned_split_input_ != input || !source.page ||
        source.page.get() != active() || !DeveloperActionsAvailable())
      return nullptr;
    const auto& pane = panes_[source.index];
    const auto& strip = pane.developer;
    if (!pane.web || pane.web->web_contents() != active() ||
        strip.ticket != source.ticket || !strip.enabled ||
        strip.document.AsRenderFrameHostIfValid() !=
            active()->GetPrimaryMainFrame() ||
        !IsWorkspacePageAccessible(active()))
      return nullptr;
    auto* button = strip.buttons[CaptureButton(source.action)].get();
    return button && button->IsDrawn() ? button : nullptr;
  };
  auto* button = current();
  if (!button)
    return;
  // WinUI can still own keyboard input after the preview closes. Moving
  // native focus can synchronously close the window or change the pane.
  const auto weak = weak_factory_.GetWeakPtr();
  views::ViewTracker tracker(button);
  if (tools::FocusDockViewport(*button) && weak && tracker.view() &&
      current() == button && extension_dock_)
    extension_dock_->FocusCaptureButton(*button);
}

void EndDeveloperCapture(const wchar_t* message = nullptr,
                         bool restore_focus = false) {
  auto old = std::move(capture_);
  if (!old)
    return;
  *old->canceled = true;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto input = pinned_split_input_;
  if (old->full_page() && old->output.drawsNothing())
    SetFullPageBusy(old->index, false);
  if (!weak)
    return;
  publish_developer_capture_(old->route, {CaptureEvent::kClose,
                                          old->serial,
                                          {},
                                          nullptr,
                                          0,
                                          0,
                                          old->region(),
                                          L"",
                                          nullptr,
                                          {},
                                          false});
  old->input.reset();
  old->preview.RunAndReset();
  if (!weak || capture_ || next_capture_ != old->serial)
    return;
  if (old->picker) {
    if (restore_focus && input == pinned_split_input_ &&
        GetForegroundWindow() == host_ && AppearanceCurrent(*old->picker)) {
      // WinUI returns focus to its first button as the popup closes. Hand
      // the actual renderer HWND back to Chromium after that dispatch.
      if (split_layout_) {
        FocusPinnedSplitAfterCommand();
      } else {
        const HWND viewport = views::HWNDForWidget(renderer_.get());
        const HWND endpoint = PinnedRendererEndpoint(*old->page, viewport);
        auto target =
            CapturePinnedRendererFocusTarget(*old->page, viewport, endpoint);
        if (target) {
          auto current = base::BindRepeating(
              [](base::WeakPtr<WindowsWindow> window, AppearanceTarget source,
                 uint64_t serial, uint64_t input) {
                return window && !window->capture_ &&
                       !window->pinned_page_action_target_ &&
                       window->next_capture_ == serial &&
                       window->pinned_split_input_ == input &&
                       GetForegroundWindow() == window->host_ &&
                       !GetCapture() && window->AppearanceCurrent(source);
              },
              weak, *old->picker, old->serial, input);
          QueuePinnedPageFocus(*old->page, target, std::nullopt, std::nullopt,
                               false, IsRegularChild(), std::move(current));
        }
      }
    }
  } else if (restore_focus) {
    RestoreCaptureButtonFocus(*old, input);
  }
  if (weak && message && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(), message,
                       PinnedToastSymbol::kPage);
}

bool BeginElementPicker(content::WebContents& page) {
  const auto target = CurrentAppearance();
  const auto route = CurrentShortcutRoute();
  if (!target || target->page.get() != &page || capture_ || !route ||
      route->scope || !publish_developer_capture_ || !screenshot::Allowed(page))
    return false;
  auto service = SiteStyles()->service();
  const auto& api = service->core;
  if (!api.preview || !api.element)
    return false;
  auto state = std::make_unique<DeveloperCaptureState>();
  state->picker = target;
  state->draft = std::shared_ptr<void>(
      api.draft_open(service->value, std::string(target->url.host()).c_str()),
      api.draft_close);
  auto* view = page.GetRenderWidgetHostView();
  if (!state->draft || !view ||
      !api.draft_visit(state->draft.get(), &state->site,
                       [](void* output, const char* host, int32_t, const char*,
                          int32_t, int32_t) {
                         *static_cast<std::wstring*>(output) =
                             base::UTF8ToWide(host);
                       }) ||
      state->site.empty())
    return false;
  state->route = *route;
  state->serial = ++next_capture_;
  state->selecting = true;
  state->page = target->page;
  state->dpi = GetDpiForWindow(host_);
  state->scale = view->GetDeviceScaleFactor();
  state->anchor = {};
  for (state->index = 0; state->index < panes_.size(); ++state->index) {
    auto* pane = panes_[state->index].web.get();
    if (pane && pane->web_contents() == &page && pane->IsDrawn())
      break;
  }
  if (state->index == panes_.size())
    return false;
  state->viewport = CaptureBounds(panes_[state->index].web);
  const auto serial = state->serial;
  const auto weak = weak_factory_.GetWeakPtr();
  capture_ = std::move(state);
  auto input = page.IgnoreInputEvents(std::nullopt);
  if (!weak || !capture_ || capture_->serial != serial)
    return false;
  capture_->input.emplace(std::move(input));
  PresentCapture(CaptureEvent::kPick, {}, L"Click an element to hide it");
  return weak && capture_ && capture_->serial == serial;
}

void HandleElementPicker(CaptureAction action, CaptureRect point) {
  auto& state = *capture_;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto serial = state.serial;
  auto service = SiteStyles()->service();
  if (!state.path.empty()) {
    if (action == CaptureAction::kUndoElement) {
      if (!service->core.element(state.draft.get(), state.path.c_str(), false))
        return EndDeveloperCapture();
      state.path.clear();
      state.preview.RunAndReset();
      if (weak && capture_ && capture_->serial == serial)
        PresentCapture(CaptureEvent::kResumePicking, {},
                       L"Click an element to hide it");
    } else if (action == CaptureAction::kSaveElement) {
      auto* style = SiteStylePage::FromWebContents(state.page.get());
      char* error = nullptr;
      const bool saved =
          state.preview && style && style->previewing() &&
          service->core.draft_save(state.draft.get(), false, &error) == 0;
      if (error)
        service->core.dispose(error);
      if (saved && weak && SiteStyles())
        SiteStyles()->RulesChanged();
      if (weak && capture_ && capture_->serial == serial) {
        if (saved)
          EndDeveloperCapture(nullptr, true);
        else
          PresentCapture(CaptureEvent::kError, {},
                         L"Site settings changed or could not be saved. Cancel "
                         L"and try again.");
      }
    }
    return;
  }
  if (!(point.x >= 0 && point.x <= 1 && point.y >= 0 && point.y <= 1))
    return;
  if (action == CaptureAction::kHover)
    return ProbeCapture(point, false);
  if (action != CaptureAction::kElement)
    return;
  ++state.probe;
  state.busy = true;
  screenshot::ProbeSiteElement(
      *state.page, point.x, point.y,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t serial,
             std::string path) {
            if (!owner || !owner->capture_ || owner->capture_->serial != serial)
              return;
            if (!owner->CurrentCapture(serial) ||
                !owner->OwnsPinnedLibraryForeground())
              return owner->EndDeveloperCapture();
            auto& state = *owner->capture_;
            state.busy = false;
            const auto service = owner->SiteStyles()->service();
            if (path.empty() ||
                !service->core.element(state.draft.get(), path.c_str(), true))
              return owner->PresentCapture(
                  CaptureEvent::kError, {},
                  L"Cannot hide this element. Try another or check the 50 "
                  L"element limit.");
            state.path = std::move(path);
            auto preview = owner->PreviewAppearance(*state.picker,
                                                    state.draft.get(), nullptr);
            if (!owner || !owner->capture_ || owner->capture_->serial != serial)
              return;
            if (!preview)
              return owner->EndDeveloperCapture();
            state.preview = std::move(preview);
            const auto text = L"Hide on " + state.site + L" and subdomains?";
            owner->PresentCapture(CaptureEvent::kPicked, {}, text.c_str());
          },
          weak, serial));
}

void BeginDeveloperCapture(ShortcutRouteKey key,
                           size_t index,
                           uint64_t ticket,
                           content::WebContents& page,
                           DeveloperAction action) {
  if (capture_ || !publish_developer_capture_ || index >= panes_.size() ||
      (action == DeveloperAction::kFullPage && !SupportsFullPageCapture()))
    return;
  if (screenshot::FullPage::InFlight(page)) {
    if (show_pinned_toast_)
      show_pinned_toast_(host_, PresentationContext(),
                         L"The previous screenshot is finishing",
                         PinnedToastSymbol::kPage);
    return;
  }
  auto& pane = panes_[index];
  const auto selected = ShortcutSelected(key);
  const auto* profile = ProfileID(&page);
  auto* view = page.GetRenderWidgetHostView();
  auto state = std::make_unique<DeveloperCaptureState>();
  state->route = key;
  state->serial = ++next_capture_;
  state->ticket = ticket;
  state->index = index;
  state->action = action;
  state->page = page.GetWeakPtr();
  state->dpi = GetDpiForWindow(host_);
  state->scale = view ? view->GetDeviceScaleFactor() : 0;
  state->viewport = CaptureBounds(pane.web);
  state->anchor = CaptureBounds(pane.developer.buttons[CaptureButton(action)],
                                /*visible_only=*/state->full_page());
  const HMODULE core = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  if (core && profile && state->viewport.width >= 2 &&
      state->viewport.height >= 2 && state->anchor.width > 0) {
    const auto create = reinterpret_cast<decltype(&aven_core_capture_create)>(
        GetProcAddress(core, "aven_core_capture_create"));
    const auto destroy = reinterpret_cast<decltype(&aven_core_capture_destroy)>(
        GetProcAddress(core, "aven_core_capture_destroy"));
    state->matches = reinterpret_cast<decltype(state->matches)>(
        GetProcAddress(core, "aven_core_capture_matches"));
    state->valid_point = reinterpret_cast<decltype(state->valid_point)>(
        GetProcAddress(core, "aven_core_capture_valid_point"));
    state->valid_rect = reinterpret_cast<decltype(state->valid_rect)>(
        GetProcAddress(core, "aven_core_capture_valid_rect"));
    if (create && destroy && state->matches && state->valid_point &&
        state->valid_rect) {
      state->request.get_deleter() = destroy;
      state->request.reset(create(selected.c_str(), ticket, profile->c_str(),
                                  page.GetLastCommittedURL().spec().c_str(),
                                  EffectiveDeveloperMode(page) == 1,
                                  !!pinned_library_,
                                  reader_ && reader_->showing));
    }
  }
  const auto serial = state->serial;
  capture_ = std::move(state);
  if (!capture_->request || !CurrentCapture(serial))
    return EndDeveloperCapture(L"Screenshot unavailable", true);
  const auto weak = weak_factory_.GetWeakPtr();
  if (capture_->full_page()) {
    if (!CanInspectPinnedPage(&page))
      return EndDeveloperCapture(L"Full page capture unavailable");
    const auto source = page.GetWeakPtr();
    SetFullPageBusy(index, true);
    if (!weak || !capture_ || capture_->serial != serial)
      return;
    if (!source || !CurrentCapture(serial))
      return EndDeveloperCapture();
    capture_->busy = true;
    screenshot::FullPage::Capture(
        *source,
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner, uint64_t serial) {
              return owner && owner->CurrentCapture(serial) &&
                     owner->OwnsPinnedLibraryForeground();
            },
            weak, serial),
        base::BindOnce(&WindowsWindow::FullPageCaptured, weak, serial),
        base::BindOnce(&WindowsWindow::RestoreFullPageLayout, source));
    return;
  }
  if (capture_->region()) {
    auto input = page.IgnoreInputEvents(std::nullopt);
    if (!weak || !capture_ || capture_->serial != serial)
      return;
    capture_->input.emplace(std::move(input));
    if (!CurrentCapture(serial))
      return EndDeveloperCapture();
  }
  screenshot::CopySurface(
      page, {0, 0, 1, 1}, false,
      base::BindOnce(&WindowsWindow::CaptureSurfaceReady, weak, serial));
}

// Keep only the bounded display bitmap and the untouched original PNG.
// WinUI's texture size limit can be smaller than an eligible document.
static SkBitmap FullPagePreview(
    std::shared_ptr<const std::vector<uint8_t>> png) {
  SkBitmap image = gfx::PNGCodec::Decode(*png);
  if (image.drawsNothing())
    return {};
  const double scale =
      std::min({1., 1024. / image.width(), 640. / image.height()});
  SkBitmap preview;
  if (!preview.tryAllocN32Pixels(
          std::max(1, int(std::round(scale * image.width()))),
          std::max(1, int(std::round(scale * image.height())))) ||
      !image.pixmap().scalePixels(preview.pixmap(),
                                  SkSamplingOptions(SkFilterMode::kLinear)))
    return {};
  preview.setImmutable();
  return preview;
}

static void RestoreFullPageLayout(base::WeakPtr<content::WebContents> source) {
  // Page.captureScreenshot resizes the widget, not its Aura container.
  // Restore from the live mount even if the original owner closed, moved
  // this tab or cancelled while Chromium was taking the screenshot.
  if (source && !source->IsBeingDestroyed()) {
    const auto size = source->GetContainerBounds().size();
    auto* view = source->GetRenderWidgetHostView();
    if (view && !size.IsEmpty() && view->GetViewBounds().size() != size)
      view->SetSize(size);
  }
}

void FullPageCaptured(uint64_t serial, std::string png, std::string error) {
  if (!capture_ || capture_->serial != serial)
    return;
  if (!CurrentCapture(serial) || !OwnsPinnedLibraryForeground())
    return EndDeveloperCapture();
  if (!error.empty() || png.empty())
    return EndDeveloperCapture(error.empty() ? L"Screenshot unavailable"
                                             : base::UTF8ToWide(error).c_str());
  auto& state = *capture_;
  state.png =
      std::make_shared<const std::vector<uint8_t>>(png.begin(), png.end());
  if (!base::ThreadPool::PostTaskAndReplyWithResult(
          FROM_HERE, {base::TaskPriority::USER_VISIBLE},
          base::BindOnce(&WindowsWindow::FullPagePreview, state.png),
          base::BindOnce(&WindowsWindow::FullPagePreviewReady,
                         weak_factory_.GetWeakPtr(), serial)))
    EndDeveloperCapture(L"Screenshot unavailable");
}

void FullPagePreviewReady(uint64_t serial, SkBitmap preview) {
  if (!capture_ || capture_->serial != serial)
    return;
  if (!CurrentCapture(serial) || !OwnsPinnedLibraryForeground())
    return EndDeveloperCapture();
  if (preview.drawsNothing())
    return EndDeveloperCapture(L"Screenshot unavailable");
  capture_->busy = false;
  capture_->output = std::move(preview);
  const auto weak = weak_factory_.GetWeakPtr();
  SetFullPageBusy(capture_->index, false);
  if (!weak || !capture_ || capture_->serial != serial)
    return;
  if (!CurrentCapture(serial) || !OwnsPinnedLibraryForeground())
    return EndDeveloperCapture();
  // The strip can scroll independently while the document is being captured.
  // Anchor to the exposed part of the button, never its old position.
  auto& strip = panes_[capture_->index].developer;
  capture_->anchor =
      CaptureBounds(strip.buttons[CaptureButton(DeveloperAction::kFullPage)],
                    /*visible_only=*/true);
  if (capture_->anchor.width <= 0 || capture_->anchor.height <= 0)
    return EndDeveloperCapture(
        L"Scroll back to Capture Full Page and try again");
  PresentCapture(CaptureEvent::kFullPagePreview, capture_->output);
}

void CaptureSurfaceReady(uint64_t serial, SkBitmap raw) {
  if (!capture_ || serial != capture_->serial)
    return;
  if (!CurrentCapture(serial) || !OwnsPinnedLibraryForeground())
    return EndDeveloperCapture();
  auto& frame = capture_->frame;
  if (raw.drawsNothing() ||
      !frame.tryAllocPixels(
          SkImageInfo::MakeN32Premul(raw.width(), raw.height())) ||
      !raw.readPixels(frame.pixmap(), 0, 0))
    return EndDeveloperCapture(L"Screenshot unavailable", true);
  frame.setImmutable();
  if (capture_->region()) {
    capture_->selecting = true;
    PresentCapture(CaptureEvent::kSelect, frame);
  } else {
    RenderCapture(capture_->hue);
  }
}

static SkBitmap FrameScreenshot(SkBitmap raw, SkBitmap wallpaper, double hue) {
  SkBitmap image;
  const int pad =
      std::max(1, int(std::round(0.09 * std::min(raw.width(), raw.height()))));
  if (!image.tryAllocN32Pixels(raw.width() + 2 * pad, raw.height() + 2 * pad))
    return {};
  SkCanvas canvas(image);
  canvas.clear(SK_ColorWHITE);
  const auto bounds = SkRect::MakeIWH(image.width(), image.height());
  if (!wallpaper.drawsNothing()) {
    const float scale = std::max(bounds.width() / wallpaper.width(),
                                 bounds.height() / wallpaper.height());
    SkRect target =
        SkRect::MakeWH(scale * wallpaper.width(), scale * wallpaper.height());
    target.offset((bounds.width() - target.width()) / 2,
                  (bounds.height() - target.height()) / 2);
    canvas.drawImageRect(wallpaper.asImage(), target,
                         SkSamplingOptions(SkFilterMode::kLinear));
  } else {
    const SkScalar start[] = {float(hue), .44f, .95f},
                   finish[] = {float(std::fmod(hue + 43.2, 360.)), .74f, .74f};
    const SkColor4f colors[] = {SkColor4f::FromColor(SkHSVToColor(start)),
                                SkColor4f::FromColor(SkHSVToColor(finish))};
    const SkPoint points[] = {{0, 0}, {bounds.right(), bounds.bottom()}};
    SkPaint paint;
    paint.setShader(SkShaders::LinearGradient(
        points,
        SkGradient(SkGradient::Colors(colors, SkTileMode::kClamp), {})));
    canvas.drawPaint(paint);
  }
  auto page = SkRect::MakeXYWH(pad, pad, raw.width(), raw.height());
  const float radius = std::min(24.f, pad * .2f);
  SkPaint shadow;
  shadow.setAntiAlias(true);
  shadow.setColor(SK_ColorBLACK);
  shadow.setAlphaf(.034f);
  for (int i = 1; i <= 10; ++i) {
    float r = pad * i * .024f;
    canvas.drawRoundRect(page.makeOutset(r, r).makeOffset(0, pad * .07f),
                         radius + r, radius + r, shadow);
  }
  canvas.clipRRect(SkRRect::MakeRectXY(page, radius, radius), true);
  canvas.drawImage(raw.asImage(), pad, pad);
  image.setImmutable();
  return image;
}

static SkBitmap ReadCaptureWallpaper(HMONITOR monitor) {
  MONITORINFO info{sizeof(info)};
  Microsoft::WRL::ComPtr<IDesktopWallpaper> desktop;
  UINT count = 0;
  if (!GetMonitorInfo(monitor, &info) ||
      FAILED(CoCreateInstance(CLSID_DesktopWallpaper, nullptr, CLSCTX_ALL,
                              IID_PPV_ARGS(&desktop))) ||
      FAILED(desktop->GetMonitorDevicePathCount(&count)))
    return {};
  for (UINT i = 0; i < count; ++i) {
    PWSTR id = nullptr, path = nullptr;
    RECT bounds{};
    if (FAILED(desktop->GetMonitorDevicePathAt(i, &id)))
      continue;
    const bool match = SUCCEEDED(desktop->GetMonitorRECT(id, &bounds)) &&
                       EqualRect(&bounds, &info.rcMonitor);
    if (match)
      desktop->GetWallpaper(id, &path);
    CoTaskMemFree(id);
    if (!path)
      continue;
    Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
    Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
    Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
    Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
    const bool opened = SUCCEEDED(CoCreateInstance(
                            CLSID_WICImagingFactory, nullptr,
                            CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) &&
                        SUCCEEDED(factory->CreateDecoderFromFilename(
                            path, nullptr, GENERIC_READ,
                            WICDecodeMetadataCacheOnDemand, &decoder));
    CoTaskMemFree(path);
    UINT w = 0, h = 0;
    SkBitmap result;
    if (!opened || FAILED(decoder->GetFrame(0, &frame)) ||
        FAILED(frame->GetSize(&w, &h)) || !w || !h ||
        uint64_t(w) * h > 32000000 || w > 16384 || h > 16384 ||
        FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppPBGRA,
                                     WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom)) ||
        !result.tryAllocN32Pixels(w, h) ||
        FAILED(converter->CopyPixels(nullptr, 4 * w, 4 * w * h,
                                     static_cast<BYTE*>(result.getPixels()))))
      return {};
    result.setImmutable();
    return result;
  }
  return {};
}
void RenderCapture(double hue) {
  auto& state = *capture_;
  state.busy = true;
  const bool wallpaper = hue < 0;
  if (!wallpaper)
    state.hue = hue;
  base::ThreadPool::CreateCOMSTATaskRunner(
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE})
      ->PostTaskAndReplyWithResult(
          FROM_HERE,
          base::BindOnce(
              [](SkBitmap frame, double hue, bool wallpaper, HMONITOR monitor) {
                auto background =
                    wallpaper ? ReadCaptureWallpaper(monitor) : SkBitmap();
                return std::pair{FrameScreenshot(frame, background, hue),
                                 wallpaper && background.drawsNothing()};
              },
              state.frame, state.hue, wallpaper,
              MonitorFromWindow(host_, MONITOR_DEFAULTTONEAREST)),
          base::BindOnce(
              [](base::WeakPtr<WindowsWindow> owner, uint64_t serial,
                 bool wallpaper, std::pair<SkBitmap, bool> styled) {
                if (!owner || !owner->capture_ ||
                    owner->capture_->serial != serial)
                  return;
                if (!owner->CurrentCapture(serial) ||
                    !owner->OwnsPinnedLibraryForeground())
                  return owner->EndDeveloperCapture();
                auto& state = *owner->capture_;
                state.busy = false;
                if (styled.first.drawsNothing()) {
                  if (state.output.drawsNothing())
                    return owner->EndDeveloperCapture(
                        L"Screenshot unavailable");
                  owner->PresentCapture(CaptureEvent::kError, {},
                                        L"Unable to style the screenshot.");
                  return;
                }
                state.uses_wallpaper = wallpaper && !styled.second;
                state.output = std::move(styled.first);
                owner->PresentCapture(
                    CaptureEvent::kPreview, state.output,
                    styled.second ? L"Wallpaper unavailable. Using a gradient."
                                  : L"");
              },
              weak_factory_.GetWeakPtr(), state.serial, wallpaper));
}

void CropCapture(CaptureRect rect) {
  auto& state = *capture_;
  const auto& frame = state.frame;
  const auto x = [&](double v) {
    return int(std::round(std::clamp(v, 0., 1.) * frame.width()));
  };
  const auto y = [&](double v) {
    return int(std::round(std::clamp(v, 0., 1.) * frame.height()));
  };
  auto box = SkIRect::MakeLTRB(x(rect.x), y(rect.y), x(rect.x + rect.width),
                               y(rect.y + rect.height));
  if (!state.valid_rect(rect.x, rect.y, rect.width, rect.height) ||
      rect.width < 2 / state.viewport.width ||
      rect.height < 2 / state.viewport.height || box.width() < 2 ||
      box.height() < 2 ||
      !state.output.tryAllocN32Pixels(box.width(), box.height()) ||
      !frame.readPixels(state.output.pixmap(), box.x(), box.y())) {
    PresentCapture(CaptureEvent::kError, {}, L"Select a larger area.");
    return;
  }
  const auto& view = state.viewport;
  state.anchor = {view.x + rect.x * view.width, view.y + rect.y * view.height,
                  rect.width * view.width, rect.height * view.height};
  state.output.setImmutable();
  state.selecting = false;
  state.frame.reset();
  const auto weak = weak_factory_.GetWeakPtr();
  const auto serial = state.serial;
  auto input = std::exchange(state.input, std::nullopt);
  input.reset();
  if (weak && capture_ && capture_->serial == serial)
    PresentCapture(CaptureEvent::kPreview, state.output);
}

void ProbeCapture(CaptureRect point, bool select) {
  auto& state = *capture_;
  if (!state.picker && !state.valid_point(point.x, point.y))
    return PresentCapture(CaptureEvent::kError, {},
                          L"Select a point on the page.");
  state.busy = select;
  screenshot::ProbeElement(
      *state.page, point.x, point.y,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t id, uint64_t probe,
             bool select, screenshot::Element result) {
            if (!owner || !owner->capture_ || owner->capture_->serial != id ||
                !owner->capture_->selecting || owner->capture_->probe != probe)
              return;
            if (!owner->CurrentCapture(id))
              return owner->EndDeveloperCapture();
            owner->capture_->busy = false;
            CaptureRect rect{result[0], result[1], result[2], result[3]};
            if (select && rect.width > 0 && rect.height > 0)
              return owner->CropCapture(rect);
            if (select)
              return owner->PresentCapture(
                  CaptureEvent::kError, {},
                  L"No element here. Drag a rectangle or click an element.");
            owner->PresentCapture(CaptureEvent::kHighlight, {}, L"", rect);
          },
          weak_factory_.GetWeakPtr(), state.serial, ++state.probe, select));
}

// Cancel is distinct from an error so WinUI can restore the parked preview.
static std::optional<base::FilePath> PickCaptureDestination(
    HWND host,
    std::shared_ptr<std::atomic_bool> canceled) {
  Microsoft::WRL::ComPtr<IFileSaveDialog> picker;
  const COMDLG_FILTERSPEC types[] = {{L"PNG image", L"*.png"}};
  FILEOPENDIALOGOPTIONS options = 0;
  if (FAILED(CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&picker))) ||
      FAILED(picker->GetOptions(&options)) ||
      FAILED(picker->SetOptions(options | FOS_FORCEFILESYSTEM |
                                FOS_PATHMUSTEXIST | FOS_OVERWRITEPROMPT |
                                FOS_STRICTFILETYPES)) ||
      FAILED(picker->SetFileTypes(1, types)) ||
      FAILED(picker->SetDefaultExtension(L"png")) ||
      FAILED(picker->SetFileName(L"Screenshot.png")) || *canceled ||
      !IsWindow(host))
    return std::nullopt;
  auto status = picker->Show(host);
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED))
    return base::FilePath();
  Microsoft::WRL::ComPtr<IShellItem> file;
  PWSTR name = nullptr;
  if (FAILED(status) || FAILED(picker->GetResult(&file)) ||
      FAILED(file->GetDisplayName(SIGDN_FILESYSPATH, &name)) || !name)
    return std::nullopt;
  const base::FilePath path(name);
  CoTaskMemFree(name);
  if (!path.IsAbsolute() || path.ReferencesParent() ||
      !path.MatchesExtension(L".png"))
    return std::nullopt;
  return path;
}

static bool SaveCaptureImage(
    SkBitmap image,
    base::FilePath path,
    bool fixture,
    std::shared_ptr<std::atomic_bool> canceled,
    std::shared_ptr<const std::vector<uint8_t>> original) {
  const auto encoded =
      original ? std::nullopt : gfx::PNGCodec::EncodeBGRASkBitmap(image, false);
  if ((!original && !encoded) || *canceled)
    return false;
  // Keep all ancestors open through the atomic write. The marked Media
  // fixture never falls back to a real Pictures directory, even on failure.
  windows::InspectedDownloadPath parent, directory;
  if (path.empty()) {
    base::FilePath pictures;
    if (fixture) {
      const auto root = NativeMediaFixtureRoot();
      if (root.empty())
        return false;
      pictures = root.AppendASCII("Pictures");
    } else {
      pictures =
          base::FilePath(windows::MediaKnownFolders().front().first.native());
    }
    parent = windows::InspectDownloadPath(pictures.value(), true);
    if (parent.state != windows::DownloadFileState::kPresent)
      return false;
    const auto folder = pictures.AppendASCII("Aven Screenshots");
    if (!base::CreateDirectory(folder))
      return false;
    directory = windows::InspectDownloadPath(folder.value(), true);
    if (directory.state != windows::DownloadFileState::kPresent)
      return false;
    path = folder.AppendASCII(
        "Screenshot-" + base::Uuid::GenerateRandomV4().AsLowercaseString() +
        ".png");
    if (windows::InspectDownloadPath(path.value(), false).state !=
        windows::DownloadFileState::kMissing)
      return false;
  }
  return !*canceled &&
         base::ImportantFileWriter::WriteFileAtomically(
             path, base::as_string_view(original ? *original : *encoded));
}

void CaptureSaveFailed(bool canceled = false) {
  capture_->busy = false;
  PresentCapture(CaptureEvent::kError, {},
                 canceled ? L"" : L"Unable to save the screenshot. Try again.");
}

void WriteCapture(uint64_t serial,
                  bool library,
                  std::optional<base::FilePath> path) {
  if (!capture_ || capture_->serial != serial)
    return;
  if (!CurrentCapture(serial))
    return EndDeveloperCapture();
  if (!path || (library && !CaptureLibraryAvailable()))
    return CaptureSaveFailed();
  if (!library && path->empty())
    return CaptureSaveFailed(true);
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&WindowsWindow::SaveCaptureImage, capture_->output, *path,
                     NativeMediaFixture(), capture_->canceled, capture_->png),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t serial, bool library,
             bool saved) {
            if (!owner || !owner->capture_ || owner->capture_->serial != serial)
              return;
            if (!owner->CurrentCapture(serial))
              return owner->EndDeveloperCapture();
            if (!saved)
              return owner->CaptureSaveFailed();
            owner->EndDeveloperCapture(
                library ? L"Screenshot added to Media" : L"Screenshot saved",
                true);
          },
          weak_factory_.GetWeakPtr(), serial, library));
}

static bool CaptureCopied(DWORD before, UINT png) {
  const auto after = GetClipboardSequenceNumber();
  const auto owner = GetClipboardOwner();
  DWORD process = 0;
  return png && after && after != before && owner &&
         GetWindowThreadProcessId(owner, &process) &&
         process == GetCurrentProcessId() && IsClipboardFormatAvailable(png) &&
         owner == GetClipboardOwner() && after == GetClipboardSequenceNumber();
}

// ScopedClipboardWriter::WriteImage always re-encodes a bitmap. Publish
// Chromium's original bytes in the standard Windows PNG format instead.
static bool CopyFullPage(HWND owner,
                         UINT format,
                         std::shared_ptr<const std::vector<uint8_t>> png) {
  if (!format || !png || png->empty())
    return false;
  auto bytes = skia::CreateHGlobalForByteArray(*png);
  if (!bytes)
    return false;
  bool copied = false;
  if (OpenClipboard(owner)) {
    copied = EmptyClipboard() && SetClipboardData(format, bytes);
    CloseClipboard();
  }
  if (!copied)
    GlobalFree(bytes);
  return copied;
}

void HandleCaptureAction(CaptureAction action, CaptureRect rect) {
  auto& state = *capture_;
  if (state.busy || !std::isfinite(rect.x) || !std::isfinite(rect.y) ||
      !std::isfinite(rect.width) || !std::isfinite(rect.height))
    return;
  if (state.picker)
    return HandleElementPicker(action, rect);
  if (state.selecting) {
    if (action == CaptureAction::kCrop)
      CropCapture(rect);
    else if (action == CaptureAction::kHover ||
             action == CaptureAction::kElement)
      ProbeCapture(rect, action == CaptureAction::kElement);
    return;
  }
  if (state.output.drawsNothing() || (state.full_page() && !state.png))
    return;
  if (action == CaptureAction::kRetake) {
    const auto weak = weak_factory_.GetWeakPtr();
    const auto serial = state.serial;
    const auto index = state.index;
    const auto ticket = state.ticket;
    const auto command = state.action;
    EndDeveloperCapture();
    if (weak && next_capture_ == serial)
      QueueDeveloperAction(index, ticket, command);
  } else if (action == CaptureAction::kCopy) {
    const auto weak = weak_factory_.GetWeakPtr();
    const auto serial = state.serial;
    const auto image = state.output;
    state.busy = true;
    const auto before = GetClipboardSequenceNumber();
    const auto png = RegisterClipboardFormatW(L"PNG");
    bool copied = true;
    if (state.full_page())
      copied = CopyFullPage(host_, png, state.png);
    else
      ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
          .WriteImage(image);
    if (!weak || !capture_ || capture_->serial != serial)
      return;
    if (!CurrentCapture(serial))
      return EndDeveloperCapture();
    capture_->busy = false;
    if (!copied || !CaptureCopied(before, png))
      return PresentCapture(CaptureEvent::kError, {},
                            L"Unable to copy the screenshot. Try again.");
    EndDeveloperCapture(L"Screenshot copied", true);
  } else if (state.action == DeveloperAction::kVisible &&
             action == CaptureAction::kHue) {
    RenderCapture(std::clamp(rect.x, 0., 360.));
  } else if (state.action == DeveloperAction::kVisible &&
             action == CaptureAction::kWallpaper) {
    RenderCapture(state.uses_wallpaper ? state.hue : -1);
  } else if (action == CaptureAction::kLibrary) {
    state.busy = true;
    WriteCapture(state.serial, true, base::FilePath());
  } else if (action == CaptureAction::kSave) {
    state.busy = true;
    base::ThreadPool::CreateCOMSTATaskRunner(
        {base::MayBlock(), base::TaskPriority::USER_VISIBLE})
        ->PostTaskAndReplyWithResult(
            FROM_HERE,
            base::BindOnce(&WindowsWindow::PickCaptureDestination, host_,
                           state.canceled),
            base::BindOnce(&WindowsWindow::WriteCapture,
                           weak_factory_.GetWeakPtr(), state.serial, false));
  }
}
