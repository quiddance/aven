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
  bool region;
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

CaptureRect CaptureBounds(views::View* view) const {
  if (!view || !view->IsDrawn() || !renderer_ || renderer_->IsClosed() ||
      view->GetWidget() != renderer_.get())
    return {};
  const HWND viewport = views::HWNDForWidget(renderer_.get());
  POINT origin{};
  const double scale = GetDpiForWindow(host_) / 96.0;
  if (!scale || !viewport || GetParent(viewport) != host_ ||
      !ClientToScreen(viewport, &origin) || !ScreenToClient(host_, &origin))
    return {};
  const auto bounds = view->ConvertRectToWidget(view->GetLocalBounds());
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
  return pinned_library_bound_ && native_media_.bound &&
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
  if (event == CaptureEvent::kPreview || event == CaptureEvent::kSelect)
    rect = capture_->viewport;
  const auto route = capture_->route;
  const CaptureDisplay data{event,
                            serial,
                            rect,
                            static_cast<const uint8_t*>(pixels.getPixels()),
                            pixels.width(),
                            pixels.height(),
                            capture_->region,
                            message,
                            CaptureRequest,
                            capture_->anchor,
                            CaptureLibraryAvailable(),
                            capture_->uses_wallpaper};
  if (!publish_developer_capture_(route, data) && weak && capture_ &&
      capture_->serial == serial)
    EndDeveloperCapture(L"Screenshot unavailable");
}

void EndDeveloperCapture(const wchar_t* message = nullptr,
                         bool restore_focus = false) {
  auto old = std::move(capture_);
  if (!old)
    return;
  *old->canceled = true;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto input = pinned_split_input_;
  publish_developer_capture_(old->route, {CaptureEvent::kClose,
                                          old->serial,
                                          {},
                                          nullptr,
                                          0,
                                          0,
                                          old->region,
                                          L"",
                                          nullptr,
                                          {},
                                          false});
  old->input.reset();
  if (!weak || capture_ || next_capture_ != old->serial)
    return;
  auto& pane = panes_[old->index];
  if (restore_focus && input == pinned_split_input_ && old->page && pane.web &&
      old->page.get() == active() && pane.web->web_contents() == active() &&
      pane.developer.ticket == old->ticket && pane.developer.enabled &&
      pane.developer.document.AsRenderFrameHostIfValid() ==
          active()->GetPrimaryMainFrame() &&
      IsWorkspacePageAccessible(active()) && DeveloperActionsAvailable()) {
    auto* button = pane.developer.buttons[old->region ? 3 : 2].get();
    if (button && button->IsDrawn())
      button->RequestFocus();
  }
  if (weak && message && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(), message,
                       PinnedToastSymbol::kPage);
}

void BeginDeveloperCapture(ShortcutRouteKey key,
                           size_t index,
                           uint64_t ticket,
                           content::WebContents& page,
                           bool region) {
  if (capture_ || !publish_developer_capture_ || index >= panes_.size())
    return;
  auto& pane = panes_[index];
  const auto selected = ShortcutSelected(key);
  const auto* profile = ProfileID(&page);
  auto* view = page.GetRenderWidgetHostView();
  auto state = std::make_unique<DeveloperCaptureState>();
  state->route = key;
  state->serial = ++next_capture_;
  state->ticket = ticket;
  state->index = index;
  state->region = region;
  state->page = page.GetWeakPtr();
  state->dpi = GetDpiForWindow(host_);
  state->scale = view ? view->GetDeviceScaleFactor() : 0;
  state->viewport = CaptureBounds(pane.web);
  state->anchor = CaptureBounds(pane.developer.buttons[region ? 3 : 2]);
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
  if (region) {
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
  if (capture_->region) {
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
  if (!state.valid_point(point.x, point.y))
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

static bool SaveCaptureImage(SkBitmap image,
                             base::FilePath path,
                             bool fixture,
                             std::shared_ptr<std::atomic_bool> canceled) {
  const auto png = gfx::PNGCodec::EncodeBGRASkBitmap(image, false);
  if (!png || *canceled)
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
  return !*canceled && base::ImportantFileWriter::WriteFileAtomically(
                           path, base::as_string_view(*png));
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
                     NativeMediaFixture(), capture_->canceled),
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

void HandleCaptureAction(CaptureAction action, CaptureRect rect) {
  auto& state = *capture_;
  if (state.busy || !std::isfinite(rect.x) || !std::isfinite(rect.y) ||
      !std::isfinite(rect.width) || !std::isfinite(rect.height))
    return;
  if (state.selecting) {
    if (action == CaptureAction::kCrop)
      CropCapture(rect);
    else if (action == CaptureAction::kHover ||
             action == CaptureAction::kElement)
      ProbeCapture(rect, action == CaptureAction::kElement);
    return;
  }
  if (state.output.drawsNothing())
    return;
  if (action == CaptureAction::kRetake) {
    const auto weak = weak_factory_.GetWeakPtr();
    const auto serial = state.serial;
    const auto index = state.index;
    const auto ticket = state.ticket;
    const auto command =
        state.region ? DeveloperAction::kRegion : DeveloperAction::kVisible;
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
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteImage(image);
    if (!weak || !capture_ || capture_->serial != serial)
      return;
    if (!CurrentCapture(serial))
      return EndDeveloperCapture();
    capture_->busy = false;
    if (!CaptureCopied(before, png))
      return PresentCapture(CaptureEvent::kError, {},
                            L"Unable to copy the screenshot. Try again.");
    EndDeveloperCapture(L"Screenshot copied", true);
  } else if (!state.region && action == CaptureAction::kHue) {
    RenderCapture(std::clamp(rect.x, 0., 360.));
  } else if (!state.region && action == CaptureAction::kWallpaper) {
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
