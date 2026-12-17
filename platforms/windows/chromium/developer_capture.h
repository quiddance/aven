// Included inside WindowsWindow. Keep the pixels, document identity and
// export authority on the native side. WinUI only borrows a preview.
struct DeveloperCaptureState {
  ShortcutRouteKey route;
  uint64_t serial, ticket;
  bool region;
  CaptureRect viewport;
  SkBitmap frame, output;
  uint64_t probe = 0;
  bool busy = false;
  bool selecting = false;
};
uint64_t next_capture_ = 0;
std::unique_ptr<DeveloperCaptureState> capture_;

CaptureRect CaptureViewport(content::WebContents* page) const {
  if (!page || !renderer_ || renderer_->IsClosed())
    return {};
  const HWND viewport = views::HWNDForWidget(renderer_.get());
  POINT origin{};
  const double scale = GetDpiForWindow(host_) / 96.0;
  if (!scale || !viewport || !ClientToScreen(viewport, &origin) ||
      !ScreenToClient(host_, &origin))
    return {};
  for (const auto& pane : panes_) {
    if (pane.web && pane.web->web_contents() == page && pane.web->IsDrawn()) {
      const auto bounds =
          pane.web->ConvertRectToWidget(pane.web->GetLocalBounds());
      return {origin.x / scale + bounds.x(), origin.y / scale + bounds.y(),
              double(bounds.width()), double(bounds.height())};
    }
  }
  return {};
}
bool CurrentCapture(uint64_t serial) const {
  if (!capture_ || capture_->serial != serial ||
      capture_->ticket != developer_ticket_ || pinned_library_ ||
      pinned_quick_view_surface_ || command_open_ || WindowClosePending() ||
      ApplicationQuitPending())
    return false;
  const auto page = ShortcutPage(capture_->route);
  if (!page || !DeveloperPageReady(*page) || !DeveloperEnabled(*page) ||
      page->GetPrimaryMainFrame() !=
          developer_document_.AsRenderFrameHostIfValid() ||
      page->GetLastCommittedURL() != developer_url_)
    return false;
  const auto now = CaptureViewport(page.get());
  const auto& old = capture_->viewport;
  return now.width == old.width && now.height == old.height && now.x == old.x &&
         now.y == old.y;
}

static void CaptureRequest(ShortcutRouteKey key,
                           uint64_t serial,
                           CaptureAction action,
                           CaptureRect rect) {
  auto* owner = PresentationWindow(FindPresentation(key.context));
  if (!owner || !owner->capture_ || owner->capture_->route != key ||
      owner->capture_->serial != serial)
    return;
  if (action == CaptureAction::kCancel || !owner->CurrentCapture(serial)) {
    owner->EndDeveloperCapture();
    return;
  }
  owner->HandleCaptureAction(action, rect);
}
bool PresentCapture(CaptureEvent event,
                    const SkBitmap* pixels = nullptr,
                    const wchar_t* message = L"",
                    CaptureRect rect = {}) {
  if (!capture_ || !pinned_settings_shortcut_icon_ ||
      !pinned_settings_shortcut_icon_->capture)
    return false;
  return pinned_settings_shortcut_icon_->capture(
      capture_->route,
      {event, capture_->serial, rect,
       pixels ? static_cast<const uint8_t*>(pixels->getPixels()) : nullptr,
       pixels ? pixels->width() : 0, pixels ? pixels->height() : 0,
       capture_->region, message, CaptureRequest});
}
void EndDeveloperCapture(const wchar_t* message = nullptr) {
  auto old = std::move(capture_);
  if (!old)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  if (pinned_settings_shortcut_icon_ && pinned_settings_shortcut_icon_->capture)
    pinned_settings_shortcut_icon_->capture(old->route, {CaptureEvent::kClose,
                                                         old->serial,
                                                         {},
                                                         nullptr,
                                                         0,
                                                         0,
                                                         old->region,
                                                         L"",
                                                         nullptr});
  if (weak && message && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(), message,
                       PinnedToastSymbol::kPage);
}

void BeginDeveloperCapture(ShortcutRouteKey key,
                           content::WebContents& page,
                           bool region) {
  if (capture_)
    return;
  const auto rect = CaptureViewport(&page);
  auto* view = page.GetRenderWidgetHostView();
  if (!view || rect.width < 2 || rect.height < 2)
    return;
  capture_ = std::make_unique<DeveloperCaptureState>();
  capture_->route = key;
  capture_->serial = ++next_capture_;
  capture_->ticket = developer_ticket_;
  capture_->region = region;
  capture_->viewport = rect;
  view->CopyFromSurface({}, {}, base::Seconds(2),
                        base::BindPostTaskToCurrentDefault(base::BindOnce(
                            &WindowsWindow::CaptureSurfaceReady,
                            weak_factory_.GetWeakPtr(), next_capture_)));
}

void CaptureSurfaceReady(uint64_t serial,
                         const content::CopyFromSurfaceResult& result) {
  if (!capture_ || serial != capture_->serial)
    return;
  if (!CurrentCapture(serial))
    return EndDeveloperCapture();
  if (!result || result->bitmap.drawsNothing())
    return EndDeveloperCapture(L"Screenshot unavailable");
  const auto& raw = result->bitmap;
  auto& frame = capture_->frame;
  if (raw.width() > 16384 || raw.height() > 16384 ||
      int64_t(raw.width()) * raw.height() > 32000000 ||
      !frame.tryAllocPixels(
          SkImageInfo::MakeN32Premul(raw.width(), raw.height())) ||
      !raw.readPixels(frame.pixmap(), 0, 0))
    return EndDeveloperCapture(L"Screenshot unavailable");
  frame.setImmutable();
  if (capture_->region) {
    capture_->selecting = true;
    if (!PresentCapture(CaptureEvent::kSelect, &frame, L"", capture_->viewport))
      EndDeveloperCapture(L"Screenshot unavailable");
  } else {
    RenderCapture(210);
  }
}

static SkBitmap FrameScreenshot(SkBitmap raw, SkBitmap wallpaper, double hue) {
  SkBitmap image;
  const int pad =
      std::max(1, int(std::round(0.09 * std::min(raw.width(), raw.height()))));
  if (!image.tryAllocN32Pixels(raw.width() + 2 * pad, raw.height() + 2 * pad))
    return {};
  SkCanvas canvas(image);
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
  base::ThreadPool::CreateCOMSTATaskRunner(
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE})
      ->PostTaskAndReplyWithResult(
          FROM_HERE,
          base::BindOnce(
              [](SkBitmap frame, double hue, HMONITOR monitor) {
                SkBitmap wallpaper;
                if (hue < 0) {
                  wallpaper = ReadCaptureWallpaper(monitor);
                  if (wallpaper.drawsNothing())
                    return SkBitmap();
                }
                return FrameScreenshot(frame, wallpaper, hue);
              },
              state.frame, hue,
              MonitorFromWindow(host_, MONITOR_DEFAULTTONEAREST)),
          base::BindOnce(
              [](base::WeakPtr<WindowsWindow> owner, uint64_t serial,
                 SkBitmap result) {
                if (!owner || !owner->capture_ ||
                    owner->capture_->serial != serial)
                  return;
                if (!owner->CurrentCapture(serial))
                  return owner->EndDeveloperCapture();
                auto& state = *owner->capture_;
                state.busy = false;
                if (result.drawsNothing()) {
                  if (state.output.drawsNothing())
                    return owner->EndDeveloperCapture(
                        L"Screenshot unavailable");
                  owner->PresentCapture(
                      CaptureEvent::kError, nullptr,
                      L"Unable to load this display’s wallpaper.");
                  return;
                }
                state.output = std::move(result);
                if (!owner->PresentCapture(CaptureEvent::kPreview,
                                           &state.output))
                  owner->EndDeveloperCapture(L"Screenshot unavailable");
              },
              weak_factory_.GetWeakPtr(), state.serial));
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
  if (box.width() < 2 || box.height() < 2 ||
      !state.output.tryAllocN32Pixels(box.width(), box.height()) ||
      !frame.readPixels(state.output.pixmap(), box.x(), box.y())) {
    PresentCapture(CaptureEvent::kError, nullptr, L"Select a larger area.");
    return;
  }
  state.output.setImmutable();
  state.selecting = false;
  state.frame.reset();
  if (!PresentCapture(CaptureEvent::kPreview, &state.output))
    EndDeveloperCapture(L"Screenshot unavailable");
}

void ProbeCapture(CaptureRect point, bool select) {
  auto& state = *capture_;
  state.busy = select;
  auto* frame = developer_document_.AsRenderFrameHostIfValid();
  const auto script = base::StringPrintf(R"JS((()=>{
    const w=innerWidth,h=innerHeight;
    const node=document.elementFromPoint(w*%.9f,h*%.9f);
    if(!node||node===document.body||node===document.documentElement)return [];
    const b=node.getBoundingClientRect();
    return [Math.max(0,b.x)/w,Math.max(0,b.y)/h,Math.min(w,b.right)/w,Math.min(h,b.bottom)/h];
  })())JS",
                                         point.x, point.y);
  frame->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t id, uint64_t probe,
             bool select, base::Value data) {
            if (!owner || !owner->CurrentCapture(id) ||
                !owner->capture_->selecting || owner->capture_->probe != probe)
              return;
            owner->capture_->busy = false;
            CaptureRect rect{};
            auto* list = data.GetIfList();
            if (list && list->size() == 4 &&
                std::ranges::all_of(*list, [](const base::Value& n) {
                  return (n.is_int() || n.is_double()) && n.GetDouble() >= 0 &&
                         n.GetDouble() <= 1;
                })) {
              rect.x = (*list)[0].GetDouble();
              rect.y = (*list)[1].GetDouble();
              rect.width = (*list)[2].GetDouble() - rect.x;
              rect.height = (*list)[3].GetDouble() - rect.y;
            }
            if (select && rect.width > 0 && rect.height > 0)
              return owner->CropCapture(rect);
            owner->PresentCapture(CaptureEvent::kHighlight, nullptr, L"", rect);
          },
          weak_factory_.GetWeakPtr(), state.serial, ++state.probe, select),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
}
enum class CaptureSaveStatus { kSaved, kCanceled, kFailed };
static CaptureSaveStatus SaveCaptureImage(HWND host,
                                          SkBitmap image,
                                          bool library,
                                          bool fixture,
                                          base::FilePath root) {
  base::FilePath path;
  if (library) {
    if (fixture && root.empty())
      return CaptureSaveStatus::kFailed;
    const auto pictures =
        fixture ? root.AppendASCII("Pictures")
                : base::FilePath(
                      windows::MediaKnownFolders().front().first.native());
    if (pictures.empty())
      return CaptureSaveStatus::kFailed;
    const auto folder = pictures.AppendASCII("Aven Screenshots");
    if (!base::CreateDirectory(folder) ||
        windows::InspectDownloadPath(folder.value(), true).state !=
            windows::DownloadFileState::kPresent)
      return CaptureSaveStatus::kFailed;
    path = folder.AppendASCII(
        "Screenshot-" + base::Uuid::GenerateRandomV4().AsLowercaseString() +
        ".png");
  } else {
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
        FAILED(picker->SetFileName(L"Screenshot.png")) || !IsWindow(host))
      return CaptureSaveStatus::kFailed;
    auto status = picker->Show(host);
    if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED))
      return CaptureSaveStatus::kCanceled;
    Microsoft::WRL::ComPtr<IShellItem> file;
    PWSTR name = nullptr;
    if (FAILED(status) || FAILED(picker->GetResult(&file)) ||
        FAILED(file->GetDisplayName(SIGDN_FILESYSPATH, &name)) || !name)
      return CaptureSaveStatus::kFailed;
    path = base::FilePath(name);
    CoTaskMemFree(name);
    if (!path.IsAbsolute() || path.ReferencesParent() ||
        !path.MatchesExtension(L".png"))
      return CaptureSaveStatus::kFailed;
  }
  const auto png = gfx::PNGCodec::EncodeBGRASkBitmap(image, false);
  return png && base::ImportantFileWriter::WriteFileAtomically(
                    path, base::as_string_view(*png))
             ? CaptureSaveStatus::kSaved
             : CaptureSaveStatus::kFailed;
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
    const auto key = state.route;
    const auto region = state.region;
    const auto page = ShortcutPage(key);
    const auto weak = weak_factory_.GetWeakPtr();
    EndDeveloperCapture();
    if (weak && page && ShortcutPage(key).get() == page.get())
      BeginDeveloperCapture(key, *page, region);
  } else if (action == CaptureAction::kCopy) {
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteImage(state.output);
    EndDeveloperCapture(L"Screenshot copied");
  } else if (!state.region && action == CaptureAction::kHue) {
    RenderCapture(std::clamp(rect.x, 0., 360.));
  } else if (!state.region && action == CaptureAction::kWallpaper) {
    RenderCapture(-1);
  } else if (action == CaptureAction::kSave ||
             action == CaptureAction::kLibrary) {
    state.busy = true;
    const bool library = action == CaptureAction::kLibrary;
    base::ThreadPool::CreateCOMSTATaskRunner(
        {base::MayBlock(), base::TaskPriority::USER_VISIBLE})
        ->PostTaskAndReplyWithResult(
            FROM_HERE,
            base::BindOnce(&WindowsWindow::SaveCaptureImage, host_,
                           state.output, library, NativeMediaFixture(),
                           NativeMediaFixtureRoot()),
            base::BindOnce(
                [](base::WeakPtr<WindowsWindow> owner, uint64_t serial,
                   bool library, CaptureSaveStatus result) {
                  if (!owner || !owner->capture_ ||
                      owner->capture_->serial != serial)
                    return;
                  owner->capture_->busy = false;
                  if (result == CaptureSaveStatus::kSaved)
                    return owner->EndDeveloperCapture(
                        library ? L"Screenshot added to Media"
                                : L"Screenshot saved");
                  owner->PresentCapture(
                      CaptureEvent::kError, nullptr,
                      result == CaptureSaveStatus::kCanceled
                          ? L""
                          : L"Unable to save the screenshot. Try again.");
                },
                weak_factory_.GetWeakPtr(), state.serial, library));
  }
}
