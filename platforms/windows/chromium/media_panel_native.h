#ifndef AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_NATIVE_H_
#define AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_NATIVE_H_

// Included in WindowsWindow: this keeps native page ownership at the existing
// host, rather than adding a second browser or persistence model.
struct NativeMediaDownloadBatch {
  bool queried = false, unavailable = false, limited = false;
  size_t count = 0, pending = 0;
  std::vector<windows::MediaRecord> files;
};
struct NativeMediaFocusReturn {
  uint64_t token, request, input;
  PinnedLibrarySource source;
  GURL url;
};
struct NativeMediaPageClose {
  uint64_t token;
  HWND owner, viewport;
  raw_ptr<void> context;
  PrivateWindowKey key;
  base::WeakPtr<views::Widget> widget;
  base::WeakPtr<content::WebContents> page;
  base::OnceClosure restore_focus;
};
struct NativeMediaState {
  std::vector<windows::MediaRecord> files, downloads;
  std::wstring query, notice, folder_notice, download_notice;
  std::shared_ptr<std::atomic_bool> canceled;
  std::shared_ptr<NativeMediaDownloadBatch> download_batch;
  std::optional<NativeMediaFocusReturn> focus_return;
  std::optional<NativeMediaPageClose> page_close;
  uint64_t generation = 0, preview = 0, preview_request = 0, published = 0,
           privacy_preview = 0;
  double refreshed = 0;
  bool bound = false, loading = false, refresh_on_resume = false;
  double preview_motion = 0, preview_from = 0, preview_to = 0;
  base::TimeTicks preview_started;
  base::RepeatingTimer preview_clock;
  uint64_t validating_preview = 0;
};
struct NativePrivateMediaExport {
  windows::MediaRecord item;
  std::shared_ptr<WindowsVault> vault;
  std::shared_ptr<windows::PrivateMediaExportSignal> signal;
  std::shared_ptr<windows::PreparedPrivateMediaFile> image;
  std::string profile;
  bool is_private = false;
  uint64_t generation = 0, request = 0, gesture_ticket = 0;
  HWND owner = nullptr;
  bool failed = false;
};

void CancelNativePrivateMediaExport() {
  ++native_private_media_export_request_;
  if (native_private_media_export_)
    native_private_media_export_->signal->Cancel();
  native_private_media_export_.reset();
}

void RetirePrivateMediaExports(const std::string& profile) {
  if (native_private_media_export_ &&
      native_private_media_export_->profile == profile)
    CancelNativePrivateMediaExport();
  ++native_clipboard_->capture_generation;
  if (std::erase_if(native_clipboard_->entries,
                    [&](const auto& item) { return item.profile == profile; }))
    ++native_clipboard_->revision;
  native_media_exports_->Cleanup(native_clipboard_->entries,
                                 windows::MediaNow());
  for (const bool is_private : {false, true}) {
    auto& state = NativeMedia(is_private);
    for (auto* entries : {&state.files, &state.downloads})
      std::erase_if(*entries,
                    [&](const auto& item) { return item.profile == profile; });
    if (state.privacy_preview &&
        !FindNativeMedia(is_private, state.privacy_preview))
      CloseNativeMediaPreview(is_private, true);
    PublishNativeMedia(is_private);
  }
}

void WithdrawPrivateMediaExports(
    const std::string& profile,
    const std::shared_ptr<WindowsVault>& expected_vault) {
  windows::WithdrawPrivateMediaExportRecords(profile, expected_vault);
  if (native_private_media_export_ &&
      native_private_media_export_->profile == profile &&
      native_private_media_export_->vault == expected_vault)
    CancelNativePrivateMediaExport();
}

std::shared_ptr<NativePrivateMediaExport> PrepareNativePrivateMediaExport(
    bool is_private,
    const windows::MediaRecord& item) {
  const auto profile =
      is_private ? EncryptedPrivateParentProfile() : item.profile;
  if (!IsEncryptedPrivateProfile(profile))
    return {};
  const auto vault = PrivateSpaceVault(profile);
  if (!vault)
    return {};
  if (native_private_media_export_ &&
      !native_private_media_export_->signal->canceled &&
      native_private_media_export_->is_private == is_private &&
      native_private_media_export_->vault == vault &&
      native_private_media_export_->owner == NativeMediaOwner(is_private) &&
      native_private_media_export_->generation ==
          NativeMedia(is_private).generation &&
      native_private_media_export_->item.token == item.token &&
      native_private_media_export_->item.SameContent(item))
    return native_private_media_export_;
  CancelNativePrivateMediaExport();
  base::ScopedClosureRunner lease(BeginPrivateSpaceFileOperation(profile));
  if (!lease)
    return {};
  auto request = std::make_shared<NativePrivateMediaExport>();
  request->item = item;
  request->vault = vault;
  request->signal = std::make_shared<windows::PrivateMediaExportSignal>();
  request->profile = profile;
  request->is_private = is_private;
  request->generation = NativeMedia(is_private).generation;
  request->request = native_private_media_export_request_;
  request->owner = NativeMediaOwner(is_private);
  if (!request->signal->released)
    return {};
  native_private_media_export_ = request;
  windows::RegisterPrivateMediaExport(profile, vault, request->signal);
  auto reply = base::BindOnce(
      [](base::WeakPtr<WindowsWindow> owner,
         std::shared_ptr<NativePrivateMediaExport> request,
         std::shared_ptr<windows::PreparedPrivateMediaFile> image) {
        const auto reject = [&] {
          request->signal->Cancel();
          if (owner && owner->native_private_media_export_ == request)
            owner->CancelNativePrivateMediaExport();
        };
        if (!owner || request->signal->canceled ||
            owner->native_private_media_export_ != request ||
            owner->native_private_media_export_request_ != request->request ||
            !owner->NativeMediaCurrent(request->is_private) ||
            owner->NativeMediaOwner(request->is_private) != request->owner ||
            owner->NativeMedia(request->is_private).generation !=
                request->generation ||
            owner->PrivateSpaceVault(request->profile) != request->vault) {
          reject();
          return;
        }
        const auto current =
            owner->FindNativeMedia(request->is_private, request->item.token);
        if (!current || !current->SameContent(request->item)) {
          reject();
          return;
        }
        request->image = std::move(image);
        request->failed = !request->image;
        owner->NativeMedia(request->is_private).notice =
            request->failed
                ? L"This file could not be prepared. Refresh Media to retry."
                : L"";
        owner->TraceNativeMediaDrag(8, request->is_private);
        owner->PublishNativeMedia(request->is_private);
      },
      weak_factory_.GetWeakPtr(), request);
  const auto ui = base::SingleThreadTaskRunner::GetCurrentDefault();
  // No COM objects live on this blocking worker or depend on its event loop.
  const bool posted = base::ThreadPool::PostTask(
      FROM_HERE,
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
       base::TaskShutdownBehavior::BLOCK_SHUTDOWN},
      base::BindOnce(
          [](std::shared_ptr<WindowsVault> vault, windows::MediaRecord item,
             std::shared_ptr<windows::PrivateMediaExportSignal> signal,
             base::ScopedClosureRunner lease, base::FilePath fixture_root,
             scoped_refptr<base::SingleThreadTaskRunner> ui,
             base::OnceCallback<void(
                 std::shared_ptr<windows::PreparedPrivateMediaFile>)> reply) {
            const std::string blocked = "aven-owned-private-media-gate\n";
            while (!signal->canceled && !fixture_root.empty()) {
              const auto bytes = ReadMediaFixtureFile(
                  fixture_root.AppendASCII("private-media.prepare-blocked"),
                  64);
              if (std::string(bytes.begin(), bytes.end()) != blocked)
                break;
              Sleep(10);
            }
            windows::PrivateMediaImage staging;
            windows::InspectedDownloadPath inspected;
            std::filesystem::path prepared_path;
            if (!signal->canceled && item.image.empty()) {
              auto candidate = item.path;
              candidate.make_preferred();
              const auto& path = candidate.native();
              const auto& root = vault->profile_path().value();
              const bool inside =
                  path.size() >= root.size() &&
                  CompareStringOrdinal(
                      path.data(), static_cast<int>(root.size()), root.data(),
                      static_cast<int>(root.size()), TRUE) == CSTR_EQUAL &&
                  (path.size() == root.size() || path[root.size()] == L'\\');
              inspected = inside
                              ? vault->InspectFile(candidate, false)
                              : windows::InspectDownloadPath(candidate, false);
              if (!signal->canceled && vault->ValidateProfileRoot() &&
                  inspected.state == windows::DownloadFileState::kPresent &&
                  inspected.identity == item.identity)
                prepared_path = inspected.canonical_path;
            } else if (!signal->canceled &&
                       staging.Prepare(
                           vault->profile_path().value(),
                           vault->InspectFile(vault->profile_path().value(),
                                              true),
                           item,
                           [vault] { return vault->ValidateProfileRoot(); },
                           signal->canceled)) {
              prepared_path = staging.path();
            }
            if (!prepared_path.empty()) {
              auto image =
                  std::make_shared<windows::PreparedPrivateMediaFile>();
              image->path = std::move(prepared_path);
              image->signal = signal;
              ui->PostTask(FROM_HERE,
                           base::BindOnce(std::move(reply), std::move(image)));
              while (!signal->CanRetire())
                WaitForSingleObject(signal->released.get(), 100);
            } else {
              ui->PostTask(FROM_HERE,
                           base::BindOnce(std::move(reply), nullptr));
            }
            // Retain the existing profile lease until held consumers close and
            // only our identity-checked staging files have been retired.
            while (!signal->withdrawn && !staging.Retire())
              Sleep(100);
            if (signal->withdrawn)
              staging.CloseWithdrawn();
            inspected = {};
            lease.RunAndReset();
          },
          vault, item, request->signal, std::move(lease),
          NativeMediaFixture() ? NativeMediaFixtureRoot() : base::FilePath(),
          ui, std::move(reply)));
  if (!posted) {
    request->signal->Cancel();
    native_private_media_export_.reset();
    return {};
  }
  return request;
}

bool NativeMediaOpen() const {
  return native_media_.bound && pinned_library_ &&
         pinned_library_->section == LibrarySection::kMedia;
}
bool NativePrivateMediaOpen() const {
  return native_private_media_.bound && private_media_ &&
         private_media_->open &&
         private_media_->section == LibrarySection::kMedia;
}
NativeMediaState& NativeMedia(bool is_private) {
  return is_private ? native_private_media_ : native_media_;
}
HWND NativeMediaOwner(bool is_private) const {
  return is_private ? private_key_.window : host_;
}
void* NativeMediaContext(bool is_private) const {
  return is_private ? PrivateLibraryContext() : PinnedLibraryContext();
}
bool NativeMediaCurrent(bool is_private) const {
  return is_private ? NativePrivateMediaOpen() && PrivateLibraryCurrent()
                    : NativeMediaOpen() && PinnedLibraryCurrent();
}
bool CanDismissLegacyMediaFromPage(const MSG& message) const {
  // A bound shortcut dispatcher has already had its chance. Its refusal
  // leaves Escape to the editor, menu, preview or IME that owns it.
  if (shortcut_regular_bound_ || message.message != WM_KEYDOWN ||
      message.wParam != VK_ESCAPE || (message.lParam & (1L << 30)) ||
      windows::ShortcutModifiers() || !NativeMediaCurrent(false) ||
      command_open_ || pinned_recent_ || native_media_.preview ||
      native_media_.focus_return || native_media_.privacy_preview ||
      shortcut_composing_ || RecentTabsComposition(false) ||
      ShortcutRecording() || ApplicationQuitPending() || GetCapture() ||
      GetForegroundWindow() != host_ || message.hwnd != GetFocus() ||
      !SamePinnedLibrarySource(pinned_library_->source))
    return false;
  const ShortcutRouteKey key{host_};
  const auto page = ShortcutPage(key);
  return page && page.get() == pinned_library_->source.page.get() &&
         ShortcutPageHasFocus(key, *page);
}
bool NativeMediaPageClosing(bool is_private) const {
  const auto& close =
      (is_private ? native_private_media_ : native_media_).page_close;
  if (!close || close->owner != NativeMediaOwner(is_private) ||
      close->context != NativeMediaContext(is_private) || !close->widget ||
      close->widget->IsClosed() ||
      views::HWNDForWidget(close->widget.get()) != close->viewport ||
      GetParent(close->viewport) != close->owner)
    return false;
  if (is_private
          ? (!private_page_ || close->key != private_key_ ||
             private_page_->RecentTabsWidget().get() != close->widget.get() ||
             private_page_->RecentTabsPage().get() != close->page.get())
          : (renderer_.get() != close->widget.get() ||
             active() != close->page.get() || !close->page ||
             !IsWorkspacePageAccessible(close->page.get())))
    return false;
  return close->page && !close->page->IsBeingDestroyed() &&
         !close->page->IsCrashed();
}
bool NativeMediaPageCloseAction(bool is_private, bool begin, uint64_t token) {
  if (!token)
    return false;
  auto& close = NativeMedia(is_private).page_close;
  if (!begin) {
    if (!close || close->token != token ||
        close->owner != NativeMediaOwner(is_private) ||
        close->context != NativeMediaContext(is_private) ||
        (is_private && close->key != private_key_))
      return false;
    auto restore = std::move(close->restore_focus);
    close.reset();
    // Finish the WinUI layout and publish the unblocked viewport first.
    if (restore)
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::move(restore));
    return true;
  }
  if (is_private
          ? !NativeMediaCurrent(true)
          : (!native_media_.bound || !pinned_library_closing_ ||
             !closing_media_source_ || pinned_library_ ||
             !closing_media_source_->page ||
             !SamePinnedLibrarySource(*closing_media_source_) ||
             !IsWorkspacePageAccessible(closing_media_source_->page.get()) ||
             closing_media_source_->owner != host_ ||
             closing_media_source_->widget.get() != renderer_.get() ||
             !renderer_ ||
             closing_media_source_->viewport !=
                 views::HWNDForWidget(renderer_.get())))
    return false;
  const auto widget =
      is_private ? private_page_->RecentTabsWidget() : renderer_->GetWeakPtr();
  const auto page = is_private ? private_page_->RecentTabsPage()
                               : closing_media_source_->page;
  // An empty private window can retain the widget after its last tab closes.
  // No renderer needs a closing lease in that case. WinUI owns empty focus.
  if (!page || !widget || widget->IsClosed())
    return false;
  const HWND owner = NativeMediaOwner(is_private);
  const HWND viewport = views::HWNDForWidget(widget.get());
  if (!viewport || GetParent(viewport) != owner)
    return false;
  close = NativeMediaPageClose{token,
                               owner,
                               viewport,
                               NativeMediaContext(is_private),
                               is_private ? private_key_ : PrivateWindowKey{},
                               widget,
                               page,
                               {}};
  return true;
}
bool NativeMediaFixture() const {
  return base::CommandLine::ForCurrentProcess()->HasSwitch(
      "aven-media-fixture-root");
}
static base::FilePath NativeMediaFixtureRoot() {
  const auto* command = base::CommandLine::ForCurrentProcess();
  const auto root = command->GetSwitchValuePath("aven-media-fixture-root");
  const auto profile = command->GetSwitchValuePath("user-data-dir");
  const auto expected = root.AppendASCII("profile");
  if (root.empty() ||
      CompareStringOrdinal(profile.value().c_str(), -1,
                           expected.value().c_str(), -1, TRUE) != CSTR_EQUAL)
    return {};
  const auto marker =
      ReadMediaFixtureFile(root.AppendASCII(".aven-media-fixture"), 64);
  const std::string contents(marker.begin(), marker.end());
  return contents == "aven-owned-media-fixture\n" ? root : base::FilePath();
}
static std::vector<uint8_t> ReadMediaFixtureFile(const base::FilePath& path,
                                                 size_t limit) {
  auto file = windows::InspectDownloadPath(path.value(), false);
  LARGE_INTEGER size{};
  if (file.state != windows::DownloadFileState::kPresent ||
      !GetFileSizeEx(file.handles.back().get(), &size) || size.QuadPart <= 0 ||
      static_cast<uint64_t>(size.QuadPart) > limit)
    return {};
  std::vector<uint8_t> bytes(static_cast<size_t>(size.QuadPart));
  DWORD count = 0;
  if (!ReadFile(file.handles.back().get(), bytes.data(),
                static_cast<DWORD>(bytes.size()), &count, nullptr) ||
      count != bytes.size())
    return {};
  return bytes;
}
static windows::MediaClipboardSnapshot CaptureMediaFixture(base::FilePath root,
                                                           DWORD expected) {
  windows::MediaClipboardSnapshot snapshot;
  if (root.empty())
    return snapshot;
  const auto sequence =
      ReadMediaFixtureFile(root.AppendASCII("clipboard.sequence"), 32);
  unsigned value = 0;
  if (sequence.empty())
    return snapshot;
  const std::string sequence_text(sequence.begin(), sequence.end());
  if (!base::StringToUint(sequence_text, &value) || value != expected)
    return snapshot;
  snapshot.sequence = value;
  snapshot.captured_at = windows::MediaNow();
  auto object = Microsoft::WRL::Make<windows::MediaDataObject>();
  const auto bytes =
      ReadMediaFixtureFile(root.AppendASCII("clipboard.txt"), 262144);
  if (!bytes.empty()) {
    const std::string text(bytes.begin(), bytes.end());
    if (base::IsStringUTF8(text)) {
      const auto wide = base::UTF8ToWide(text);
      object->Add(CF_UNICODETEXT, wide.c_str(),
                  (wide.size() + 1) * sizeof(wchar_t));
    }
  }
  const auto png =
      ReadMediaFixtureFile(root.AppendASCII("clipboard.png"), 16 * 1024 * 1024);
  if (!png.empty())
    object->Add(static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"PNG")),
                png.data(), png.size());
  if (!ReadMediaFixtureFile(root.AppendASCII("clipboard.exclude"), 1).empty()) {
    const char marker = 1;
    object->Add(static_cast<CLIPFORMAT>(RegisterClipboardFormatW(
                    L"ExcludeClipboardContentFromMonitorProcessing")),
                &marker, 1);
  }
  const auto file_bytes =
      ReadMediaFixtureFile(root.AppendASCII("clipboard.files"), 20 * 32768 * 4);
  if (!file_bytes.empty()) {
    const std::string text(file_bytes.begin(), file_bytes.end());
    std::wstring names;
    size_t start = 0, count = 0;
    bool valid = base::IsStringUTF8(text);
    const auto prefix = root.value() + L"\\";
    while (valid && start < text.size()) {
      const auto end = text.find('\n', start);
      auto line = text.substr(
          start, end == std::string::npos ? text.size() - start : end - start);
      if (!line.empty() && line.back() == '\r')
        line.pop_back();
      if (!line.empty()) {
        const auto path = base::UTF8ToWide(line);
        valid =
            ++count <= 20 && path.size() < 32768 &&
            path.size() > prefix.size() &&
            CompareStringOrdinal(
                path.data(), static_cast<int>(prefix.size()), prefix.c_str(),
                static_cast<int>(prefix.size()), TRUE) == CSTR_EQUAL;
        if (valid) {
          names += path;
          names.push_back(0);
        }
      }
      if (end == std::string::npos)
        break;
      start = end + 1;
    }
    if (valid && !names.empty()) {
      names.push_back(0);
      std::vector<uint8_t> drop_bytes(sizeof(DROPFILES) +
                                      names.size() * sizeof(wchar_t));
      DROPFILES drop{};
      drop.pFiles = sizeof(drop);
      drop.fWide = TRUE;
      const auto header =
          std::bit_cast<std::array<uint8_t, sizeof(DROPFILES)>>(drop);
      std::ranges::copy(header, drop_bytes.begin());
      std::ranges::transform(
          std::as_bytes(std::span(names)),
          drop_bytes.begin() + sizeof(DROPFILES),
          [](std::byte byte) { return std::to_integer<uint8_t>(byte); });
      object->Add(CF_HDROP, drop_bytes.data(), drop_bytes.size());
    }
  }
  snapshot.items = windows::ReadMediaClipboard(*object.Get());
  return snapshot;
}
DWORD NativeClipboardSequence() const {
  if (NativeMediaFixture()) {
    const auto root = NativeMediaFixtureRoot();
    if (root.empty())
      return 0;
    const auto bytes =
        ReadMediaFixtureFile(root.AppendASCII("clipboard.sequence"), 32);
    unsigned value = 0;
    const std::string sequence_text(bytes.begin(), bytes.end());
    if (!base::StringToUint(sequence_text, &value))
      return 0;
    return value;
  }
  return GetClipboardSequenceNumber();
}

template <typename Context>
void BindNativeMedia(Context* context, bool is_private) {
  if (!media_panel_api_ ||
      !media_panel_api_->bind(
          NativeMediaOwner(is_private), CallbackContext(context),
          [](void* value, MediaPanelAction action, uint64_t token,
             const wchar_t* text) {
            auto* owner = CallbackWindow<Context>(value);
            return owner && owner->RunNativeMedia(false, action, token, text);
          }))
    return;
  NativeMedia(is_private).bound = true;
  // Establish a baseline before the first poll, even with Media closed.
  UpdateNativeClipboardOwner(NativeClipboardSequence());
  ScheduleNativeClipboardExpiry();
  if (!native_media_timer_.IsRunning())
    native_media_timer_.Start(FROM_HERE, base::Milliseconds(750), this,
                              &WindowsWindow::PollNativeMedia);
}
template <typename Context>
void BindNativePrivateMedia() {
  if (!media_panel_api_ ||
      !media_panel_api_->bind(
          private_key_.window, PrivateLibraryContext(),
          [](void* value, MediaPanelAction action, uint64_t token,
             const wchar_t* text) {
            auto* owner = PrivateLibraryOwner<Context>(value);
            return owner && owner->RunNativeMedia(true, action, token, text);
          }))
    return;
  native_private_media_.bound = true;
}

void ApplyNativeMediaPreviewMotion(bool is_private, double amount) {
  auto& state = NativeMedia(is_private);
  state.preview_motion = amount;
  const auto apply = [amount](views::WebView* view) {
    if (!view || !view->layer())
      return;
    gfx::Transform transform;
    transform.Translate(view->width() * 0.02 * amount,
                        view->height() * 0.02 * amount);
    transform.Scale(1 - 0.04 * amount, 1 - 0.04 * amount);
    view->layer()->SetTransform(transform);
    view->layer()->SetOpacity(1 - 0.4 * amount);
  };
  if (is_private) {
    if (private_page_)
      apply(private_page_->MediaPreviewView());
  } else {
    for (const auto& pane : panes_)
      apply(pane.web);
  }
}
void AnimateNativeMediaPreview(bool is_private,
                               bool presented,
                               bool immediate) {
  auto& state = NativeMedia(is_private);
  state.preview_clock.Stop();
  state.preview_from = state.preview_motion;
  state.preview_to = presented ? 1 : 0;
  if (immediate || !gfx::Animation::ShouldRenderRichAnimation()) {
    ApplyNativeMediaPreviewMotion(is_private, state.preview_to);
    return;
  }
  state.preview_started = base::TimeTicks::Now();
  state.preview_clock.Start(
      FROM_HERE, base::Milliseconds(16),
      base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, bool is_private) {
            if (!owner)
              return;
            auto& state = owner->NativeMedia(is_private);
            const double time =
                std::clamp((base::TimeTicks::Now() - state.preview_started)
                                   .InMillisecondsF() /
                               240,
                           0.0, 1.0);
            gfx::CubicBezier easing(0.22, 1, 0.36, 1);
            owner->ApplyNativeMediaPreviewMotion(
                is_private,
                state.preview_from + (state.preview_to - state.preview_from) *
                                         easing.Solve(time));
            if (time == 1)
              state.preview_clock.Stop();
          },
          weak_factory_.GetWeakPtr(), is_private));
}

bool SetNativeMediaModal(bool is_private, bool presented) {
  if (is_private) {
    if (!private_media_ || !private_page_)
      return false;
    private_media_->input.clear();
    private_media_->accessibility.clear();
    private_page_->SetRecentTabsPresented(presented);
    if (presented) {
      private_media_->input = private_page_->HoldLibraryInput();
      private_media_->accessibility =
          private_page_->HoldRecentTabsAccessibility();
      if (private_page_->RecentTabsPage() &&
          (private_media_->input.empty() ||
           private_media_->accessibility.empty())) {
        private_media_->input.clear();
        private_media_->accessibility.clear();
        private_page_->SetRecentTabsPresented(false);
        return false;
      }
    }
    return true;
  }
  if (!pinned_library_)
    return true;
  pinned_library_->input.clear();
  pinned_library_->ax.clear();
  if (presented) {
    for (const auto& pane : panes_) {
      if (pane.web && pane.web->web_contents()) {
        pinned_library_->input.push_back(
            pane.web->web_contents()->IgnoreInputEvents(std::nullopt));
        pinned_library_->ax.push_back(
            pane.web->DisconnectWebContentsAccessibility());
      }
    }
  }
  return true;
}
std::optional<PinnedLibrarySource> CapturePrivateLibraryFocus() {
  // Downloads holds the viewport disabled. PrivateLibraryCurrent validates
  // its retained document, whereas Media follows the live selection.
  if (!private_media_ || !private_media_->open || !PrivateLibraryCurrent())
    return std::nullopt;
  const auto page = private_page_->RecentTabsPage();
  const auto widget = private_page_->RecentTabsWidget();
  auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
  if (!frame || !widget || widget->IsClosed())
    return std::nullopt;
  const HWND viewport = views::HWNDForWidget(widget.get());
  if (!viewport || GetParent(viewport) != private_key_.window)
    return std::nullopt;
  return PinnedLibrarySource{private_key_.window,
                             viewport,
                             widget,
                             page,
                             frame->GetWeakDocumentPtr(),
                             {},
                             private_media_->policy_profile,
                             {},
                             {},
                             IsWindowEnabled(viewport) != FALSE};
}
std::optional<PinnedLibrarySource> CaptureNativeMediaFocus(bool is_private) {
  if (!is_private)
    return CapturePinnedLibrarySource();
  return NativePrivateMediaOpen() ? CapturePrivateLibraryFocus() : std::nullopt;
}
bool NativeMediaFocusCurrent(bool is_private,
                             const NativeMediaFocusReturn& saved) const {
  const auto& state = is_private ? native_private_media_ : native_media_;
  const auto& source = saved.source;
  const auto* frame = source.document.AsRenderFrameHostIfValid();
  if (!NativeMediaCurrent(is_private) || state.preview ||
      state.preview_request != saved.request ||
      pinned_create_input_ != saved.input || !source.page || !frame ||
      source.page->GetPrimaryMainFrame() != frame ||
      source.page->IsBeingDestroyed() || source.page->IsCrashed() ||
      !source.widget || source.widget->IsClosed() ||
      source.page->GetLastCommittedURL() != saved.url ||
      source.owner != NativeMediaOwner(is_private) ||
      GetForegroundWindow() != source.owner || GetCapture() ||
      !IsWindowVisible(source.owner) || !IsWindowEnabled(source.owner) ||
      !IsWindowVisible(source.viewport) || !IsWindowEnabled(source.viewport) ||
      GetParent(source.viewport) != source.owner ||
      views::HWNDForWidget(source.widget.get()) != source.viewport)
    return false;
  if (!is_private)
    return !command_open_ && SamePinnedLibrarySource(source);
  return private_media_->policy_profile == source.profile &&
         private_page_->RecentTabsWidget().get() == source.widget.get() &&
         private_page_->RecentTabsPage().get() == source.page.get() &&
         source.document.AsRenderFrameHostIfValid() ==
             source.page->GetPrimaryMainFrame();
}
bool RetireNativeMediaFocus(bool is_private, uint64_t token) {
  auto& state = NativeMedia(is_private);
  auto saved = std::exchange(state.focus_return, std::nullopt);
  if (!saved || saved->token != token ||
      !NativeMediaFocusCurrent(is_private, *saved))
    return false;
  if (is_private) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner,
               NativeMediaFocusReturn saved) {
              if (owner && owner->NativeMediaFocusCurrent(true, saved))
                owner->private_page_->FocusAfterRecentTabs(
                    saved.source.page, saved.source.document);
            },
            weak_factory_.GetWeakPtr(), std::move(*saved)));
  } else {
    auto can_restore = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, NativeMediaFocusReturn saved) {
          return owner && owner->NativeMediaFocusCurrent(false, saved);
        },
        weak_factory_.GetWeakPtr(), *saved);
    QueuePinnedPageFocus(*saved->source.page, saved->source.focus, std::nullopt,
                         std::nullopt, false, false, std::move(can_restore));
  }
  return true;
}
void CloseNativeMediaPreview(bool is_private,
                             bool immediate,
                             bool focus = false) {
  auto& state = NativeMedia(is_private);
  state.focus_return.reset();
  if (focus && !immediate && state.preview) {
    auto source = CaptureNativeMediaFocus(is_private);
    if (source && source->page) {
      const auto url = source->page->GetLastCommittedURL();
      state.focus_return =
          NativeMediaFocusReturn{state.preview, state.preview_request + 1,
                                 pinned_create_input_, std::move(*source), url};
    }
  }
  state.preview = 0;
  if (immediate)
    state.privacy_preview = 0;
  ++state.preview_request;
  if (!immediate && state.privacy_preview) {
    const auto token = state.privacy_preview;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, bool is_private,
               uint64_t token) {
              if (owner && !owner->NativeMedia(is_private).preview &&
                  owner->NativeMedia(is_private).privacy_preview == token)
                owner->NativeMedia(is_private).privacy_preview = 0;
            },
            weak_factory_.GetWeakPtr(), is_private, token),
        base::Milliseconds(240));
  }
  SetNativeMediaModal(is_private, false);
  AnimateNativeMediaPreview(is_private, false, immediate);
  if (state.bound && media_panel_api_)
    media_panel_api_->preview(
        NativeMediaOwner(is_private), NativeMediaContext(is_private), 0,
        MediaPreviewState::kNone, L"", L"", L"", nullptr, false, immediate);
}
void RetireNativeMedia(bool is_private) {
  if (native_private_media_export_ &&
      native_private_media_export_->is_private == is_private)
    CancelNativePrivateMediaExport();
  auto& state = NativeMedia(is_private);
  if (state.canceled)
    *state.canceled = true;
  ++state.generation;
  state.loading = false;
  state.refresh_on_resume = false;
  state.notice.clear();
  state.folder_notice.clear();
  state.download_notice.clear();
  state.files.clear();
  state.downloads.clear();
  state.download_batch.reset();
  state.validating_preview = 0;
  CloseNativeMediaPreview(is_private, true);
}

bool NativeMediaProfileAccessible(const std::string& id) const {
  return id.empty() || IsWorkspaceProfileAccessible(id);
}
std::optional<windows::MediaRecord> FindNativeMedia(bool is_private,
                                                    uint64_t token) const {
  const auto& state = is_private ? native_private_media_ : native_media_;
  const double now = windows::MediaNow();
  if (!is_private) {
    const auto item = std::ranges::find(native_clipboard_->entries, token,
                                        &windows::MediaRecord::token);
    if (item != native_clipboard_->entries.end() &&
        NativeMediaProfileAccessible(item->profile) &&
        (!item->expires || item->expires > now))
      return *item;
  }
  for (const auto* files : {&state.files, &state.downloads}) {
    const auto item =
        std::ranges::find(*files, token, &windows::MediaRecord::token);
    if (item != files->end() &&
        (is_private || NativeMediaProfileAccessible(item->profile)))
      return *item;
  }
  return std::nullopt;
}
void PublishNativeMedia(bool is_private) {
  if (!NativeMediaCurrent(is_private))
    return;
  auto& state = NativeMedia(is_private);
  std::vector<windows::MediaRecord> items;
  const double now = windows::MediaNow();
  if (!is_private) {
    for (const auto& item : native_clipboard_->entries) {
      if ((!item.expires || item.expires > now) &&
          NativeMediaProfileAccessible(item.profile))
        items.push_back(item);
    }
  }
  const bool has_clips = !items.empty();
  const auto merged = windows::MergeMediaFiles(state.downloads, state.files);
  for (const auto& item : merged) {
    if (is_private || NativeMediaProfileAccessible(item.profile))
      items.push_back(item);
  }
  std::vector<MediaPanelRow> rows;
  for (const auto& item : items) {
    if (!state.query.empty() &&
        !windows::MediaMatches(item.title, state.query) &&
        !windows::MediaMatches(item.source, state.query) &&
        !windows::MediaMatches(item.text, state.query))
      continue;
    rows.push_back({item.token, item.title.c_str(), item.source.c_str(),
                    item.kind.c_str(), item.created, item.expires,
                    item.clipboard, !item.path.empty()});
  }
  auto notice = state.notice;
  for (const auto* source : {&state.folder_notice, &state.download_notice}) {
    if (!source->empty()) {
      if (!notice.empty())
        notice += L" ";
      notice += *source;
    }
  }
  state.published = native_clipboard_->revision;
  media_panel_api_->update(NativeMediaOwner(is_private),
                           NativeMediaContext(is_private), rows.data(),
                           rows.size(), state.loading || state.download_batch,
                           !is_private && native_clipboard_->paused, has_clips,
                           is_private, notice.c_str());
}
// Check the generation or batch identity before calling. A minimized or
// disabled owner can still have an open panel, but cannot publish or resolve
// more files. Discard this pass and retry once the owner is current again.
bool CanFinishNativeMediaRefresh(bool is_private) {
  if (NativeMediaCurrent(is_private))
    return true;
  auto& state = NativeMedia(is_private);
  if (state.canceled)
    *state.canceled = true;
  state.loading = false;
  state.download_batch.reset();
  state.refresh_on_resume = true;
  return false;
}

void CompleteNativeMediaDownloads(
    const std::shared_ptr<NativeMediaDownloadBatch>& batch) {
  if (native_media_.download_batch != batch || !batch->queried ||
      batch->pending || !CanFinishNativeMediaRefresh(false))
    return;
  for (auto& item : batch->files) {
    const auto old =
        std::ranges::find_if(native_media_.downloads, [&](const auto& old) {
          return old.path == item.path && old.identity == item.identity;
        });
    item.token = old == native_media_.downloads.end()
                     ? windows::NextMediaToken()
                     : old->token;
  }
  std::ranges::sort(batch->files, [](const auto& a, const auto& b) {
    return a.created > b.created;
  });
  native_media_.downloads = std::move(batch->files);
  auto& notice = native_media_.download_notice;
  notice.clear();
  if (batch->unavailable)
    notice = native_media_.downloads.empty()
                 ? L"Couldn’t read Aven Downloads."
                 : L"Couldn’t read some items in Aven Downloads.";
  if (batch->limited) {
    if (!notice.empty())
      notice += L" ";
    notice += L"Checked only the first 500 Aven downloads.";
  }
  native_media_.download_batch.reset();
  PublishNativeMedia(false);
}
void ReadNativeMediaDownloads(
    std::shared_ptr<NativeMediaDownloadBatch> batch,
    std::optional<DesktopDownloadIndex::Cursor> before = std::nullopt) {
  if (native_media_.download_batch != batch ||
      !CanFinishNativeMediaRefresh(false))
    return;
  auto* index = PinnedLibraryDownloadIndex();
  DesktopDownloadIndex::LibraryFilter filter;
  filter.media = true;
  filter.state = 1;
  if (index && index->library_ready()) {
    for (const auto& profile : PinnedLibraryProfiles())
      filter.profiles.push_back(profile.id);
  }
  if (filter.profiles.empty()) {
    batch->unavailable = true;
    batch->queried = true;
    CompleteNativeMediaDownloads(batch);
    return;
  }
  index->ReadLibrary(
      std::move(filter), std::move(before),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner,
             std::shared_ptr<NativeMediaDownloadBatch> batch,
             DesktopDownloadIndex::LibraryPage page) {
            if (!owner || owner->native_media_.download_batch != batch ||
                !owner->CanFinishNativeMediaRefresh(false))
              return;
            if (page.status != 0) {
              batch->unavailable = true;
              batch->queried = true;
              owner->CompleteNativeMediaDownloads(batch);
              return;
            }
            for (auto& row : page.rows) {
              if (++batch->count > 500)
                break;
              if (!owner->NativeMediaProfileAccessible(row.profile) ||
                  row.state != 1 || (row.flags & 4) ||
                  (row.kind != "image" && row.kind != "video" &&
                   row.kind != "audio"))
                continue;
              auto* index = owner->PinnedLibraryDownloadIndex();
              if (!index || !index->library_ready()) {
                batch->unavailable = true;
                break;
              }
              ++batch->pending;
              index->OpenLibraryFile(
                  row.profile, row.id, {}, row.name, row.started,
                  base::BindOnce(
                      [](base::WeakPtr<WindowsWindow> owner,
                         std::shared_ptr<NativeMediaDownloadBatch> batch,
                         DesktopDownloadIndex::LibraryRow row,
                         DesktopDownloadIndex::LibraryFileResult file) {
                        if (!owner ||
                            owner->native_media_.download_batch != batch ||
                            !owner->CanFinishNativeMediaRefresh(false))
                          return;
                        --batch->pending;
                        if (file.stream && !file.identity.empty() &&
                            owner->NativeMediaProfileAccessible(row.profile)) {
                          windows::MediaRecord item;
                          item.title = base::UTF8ToWide(row.name);
                          item.source = L"Aven Downloads";
                          item.kind = base::UTF8ToWide(row.kind);
                          item.path =
                              base::FilePath::FromUTF8Unsafe(file.path).value();
                          item.identity = std::move(file.identity);
                          item.profile = row.profile;
                          item.created = row.started;
                          batch->files.push_back(std::move(item));
                        } else if (owner->NativeMediaProfileAccessible(
                                       row.profile)) {
                          batch->unavailable = true;
                        }
                        owner->CompleteNativeMediaDownloads(batch);
                      },
                      owner, batch, row));
              if (!owner || owner->native_media_.download_batch != batch)
                return;
            }
            if (page.next && batch->count < 500)
              owner->ReadNativeMediaDownloads(batch, page.next);
            else {
              batch->limited = batch->count > 500 || page.next.has_value();
              batch->queried = true;
              owner->CompleteNativeMediaDownloads(batch);
            }
          },
          weak_factory_.GetWeakPtr(), std::move(batch)));
}
void RefreshNativePrivateDownloads() {
  auto& notice = native_private_media_.download_notice;
  notice.clear();
  if (!private_media_ || !private_session_)
    return;
  ObservePrivateMediaFiles();
  content::DownloadManager::DownloadVector transfers;
  private_session_->profile->GetDownloadManager()->GetAllDownloads(&transfers);
  std::vector<windows::MediaRecord> files;
  for (const auto& transfer : transfers) {
    const auto* item = transfer.get();
    if (!item || item->GetState() != download::DownloadItem::COMPLETE ||
        item->IsDangerous() || item->IsInsecure() || item->IsTransient() ||
        item->IsTemporary() || item->IsSavePackageDownload())
      continue;
    const auto token = private_media_->tokens.find(item->GetGuid());
    if (token == private_media_->tokens.end())
      continue;
    const auto identity = private_media_->identities.find(token->second);
    if (identity == private_media_->identities.end() ||
        private_media_->unavailable.contains(token->second))
      continue;
    windows::MediaRecord record;
    record.path = item->GetTargetFilePath().value();
    record.kind = windows::MediaKind(record.path);
    if (record.kind == L"file")
      continue;
    if (files.size() == 500) {
      notice = L"Showing only the first 500 Aven downloads.";
      break;
    }
    record.identity = identity->second;
    record.title = item->GetFileNameToReportUser().BaseName().value();
    record.source = L"Aven Downloads";
    record.created = item->GetStartTime().InSecondsFSinceUnixEpoch();
    const auto old = std::ranges::find_if(
        native_private_media_.downloads, [&](const auto& old) {
          return old.path == record.path && old.identity == record.identity;
        });
    record.token = old == native_private_media_.downloads.end()
                       ? windows::NextMediaToken()
                       : old->token;
    files.push_back(std::move(record));
  }
  std::ranges::sort(files, [](const auto& a, const auto& b) {
    return a.created > b.created;
  });
  native_private_media_.downloads = std::move(files);
}

void FinishNativeMediaScan(bool is_private,
                           uint64_t generation,
                           windows::MediaScanResult result) {
  auto& state = NativeMedia(is_private);
  if (state.generation != generation || !state.loading ||
      !CanFinishNativeMediaRefresh(is_private))
    return;
  state.loading = false;
  for (auto& item : result.files) {
    const auto old = std::ranges::find_if(state.files, [&](const auto& old) {
      return old.path == item.path && old.identity == item.identity;
    });
    item.token =
        old == state.files.end() ? windows::NextMediaToken() : old->token;
  }
  state.files = std::move(result.files);
  state.folder_notice = std::move(result.notice);
  PublishNativeMedia(is_private);
}

void RefreshNativeMedia(bool is_private) {
  if (!NativeMediaCurrent(is_private))
    return;
  auto& state = NativeMedia(is_private);
  if (state.loading)
    return;
  state.loading = true;
  state.refresh_on_resume = false;
  state.notice.clear();
  state.folder_notice.clear();
  state.download_notice.clear();
  state.refreshed = windows::MediaNow();
  if (state.canceled)
    *state.canceled = true;
  state.canceled = std::make_shared<std::atomic_bool>(false);
  const auto canceled = state.canceled;
  const auto generation = ++state.generation;
  const auto owner = weak_factory_.GetWeakPtr();
  if (is_private) {
    RefreshNativePrivateDownloads();
  } else if (!state.download_batch) {
    // An indexed read may span multiple folder polls. Keep its callbacks
    // eligible until the batch completes or this panel retires it.
    state.download_batch = std::make_shared<NativeMediaDownloadBatch>();
    ReadNativeMediaDownloads(state.download_batch);
  }
  if (!owner || *canceled)
    return;
  const bool fixture = NativeMediaFixture();
  const auto fixture_root = NativeMediaFixtureRoot();
  PublishNativeMedia(is_private);
  if (!owner || *canceled)
    return;
  const auto runner = base::ThreadPool::CreateCOMSTATaskRunner(
      {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
       base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN});
  const bool posted = runner->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](bool fixture, base::FilePath root,
             std::shared_ptr<std::atomic_bool> canceled) {
            if (fixture && root.empty())
              return windows::MediaScanResult{{},
                                              L"Media fixture unavailable."};
            auto roots =
                fixture
                    ? std::vector<std::pair<
                          std::filesystem::path,
                          std::wstring>>{{root.AppendASCII("Pictures").value(),
                                          L"Pictures"},
                                         {root.AppendASCII("Videos").value(),
                                          L"Videos"},
                                         {root.AppendASCII("Music").value(),
                                          L"Music"}}
                    : windows::MediaKnownFolders();
            return windows::ScanMediaFolders(roots, *canceled);
          },
          fixture, fixture_root, canceled),
      base::BindOnce(&WindowsWindow::FinishNativeMediaScan, owner, is_private,
                     generation));
  if (!posted && owner) {
    owner->FinishNativeMediaScan(
        is_private, generation,
        {{}, L"Couldn’t scan media folders. Try Refresh."});
  }
}

void MarkNativePrivateClipboard() {
  native_clipboard_->EnterPrivate(NativeClipboardSequence());
}
void ReleaseNativePrivateClipboardBarrier() {
  if (native_failed_private_owner_)
    native_clipboard_->RemovePrivateBarrier(
        std::exchange(native_failed_private_owner_, nullptr),
        NativeClipboardSequence());
}

// Polling windows share a session. Resolve the nearest Aven owner even when
// an inactive window polls first, or a popup has several intermediate owners.
void UpdateNativeClipboardOwner(DWORD sequence) {
  const HWND foreground = GetForegroundWindow();
  const HWND root =
      foreground ? GetAncestor(foreground, GA_ROOTOWNER) : nullptr;
  HWND window = foreground;
  for (unsigned depth = 0; window && depth < 32; ++depth) {
    const HWND parent = GetWindow(window, GW_OWNER);
    for (const auto& [key, owner] : LegacyCallbacks()) {
      if (!owner || owner->native_clipboard_ != native_clipboard_)
        continue;
      if (windows::MediaForegroundIsPrivate(window, parent, root,
                                            owner->private_key_.window)) {
        native_clipboard_->EnterPrivate(sequence);
        return;
      }
      if (window != owner->host_)
        continue;
      if (!owner->native_media_.bound || owner->primary_ready_ ||
          owner->regular_child_ready_ || owner->native_space_locked_) {
        native_clipboard_->ActivateRegular(window, {}, sequence);
      } else {
        native_clipboard_->ActivateRegular(
            window, owner->PinnedLibraryProfileID(), sequence);
      }
      return;
    }
    window = parent;
  }
  // Unknown external applications retain the last regular association.
  // An unresolved ownership chain cannot grant capture authority.
  if (window)
    native_clipboard_->EnterPrivate(sequence);
}

void ScheduleNativeClipboardExpiry() {
  native_clipboard_expiry_.Stop();
  if (const double next = native_clipboard_->NextExpiry()) {
    native_clipboard_expiry_.Start(
        FROM_HERE, base::Seconds(std::max(0.0, next - windows::MediaNow())),
        this, &WindowsWindow::ExpireNativeClipboard);
  }
}

void ExpireNativeClipboard() {
  if (native_clipboard_->Expire(windows::MediaNow()))
    NotifyNativeClipboardChanged();
  else
    ScheduleNativeClipboardExpiry();
}

void PruneNativeMediaExports(double now) {
  if (native_private_media_export_ &&
      (native_private_media_export_->signal->canceled ||
       !NativeMediaCurrent(native_private_media_export_->is_private) ||
       native_private_media_export_->generation !=
           NativeMedia(native_private_media_export_->is_private).generation ||
       PrivateSpaceVault(native_private_media_export_->profile) !=
           native_private_media_export_->vault ||
       !FindNativeMedia(native_private_media_export_->is_private,
                        native_private_media_export_->item.token)))
    CancelNativePrivateMediaExport();
  native_media_exports_->Cleanup(native_clipboard_->entries, now);
}

// A preview or pending drag may belong to another window. Do not leave it
// alive until that window's next poll. Snapshot weak owners before UI calls.
void NotifyNativeClipboardChanged() {
  std::vector<base::WeakPtr<WindowsWindow>> owners;
  for (const auto& [key, owner] : LegacyCallbacks()) {
    if (owner && owner->native_clipboard_ == native_clipboard_ &&
        owner->native_media_.bound)
      owners.push_back(owner);
  }
  for (const auto& owner : owners) {
    if (!owner)
      continue;
    owner->ScheduleNativeClipboardExpiry();
    owner->PruneNativeMediaExports(windows::MediaNow());
    const auto token = owner->native_media_.privacy_preview;
    if (token && !owner->FindNativeMedia(false, token))
      owner->CloseNativeMediaPreview(false, true);
    if (owner)
      owner->PublishNativeMedia(false);
  }
}

void PollNativeMediaRefresh(bool is_private, double now) {
  const auto& state = NativeMedia(is_private);
  if (state.refresh_on_resume || now - state.refreshed >= 30)
    RefreshNativeMedia(is_private);
}

void PollNativeMedia() {
  const double now = windows::MediaNow();
  const auto revision = native_clipboard_->revision;
  native_clipboard_->Expire(now);
  std::set<std::string> profiles;
  for (const auto& profile : PinnedLibraryProfiles())
    profiles.insert(profile.id);
  native_clipboard_->Prune(profiles);
  PruneNativeMediaExports(now);
  std::erase_if(native_media_.downloads, [&](const auto& item) {
    return !profiles.contains(item.profile);
  });
  if (revision != native_clipboard_->revision) {
    const auto life = weak_factory_.GetWeakPtr();
    NotifyNativeClipboardChanged();
    if (!life)
      return;
  }
  const auto sequence = NativeClipboardSequence();
  UpdateNativeClipboardOwner(sequence);
  if (!sequence || !native_clipboard_->seen || native_clipboard_->paused ||
      native_clipboard_->private_active ||
      native_clipboard_->active_profile.empty() ||
      !NativeMediaProfileAccessible(native_clipboard_->active_profile))
    native_clipboard_->seen = sequence;
  if (!native_clipboard_->reading &&
      native_clipboard_->CanRead(host_, sequence)) {
    native_clipboard_->reading = true;
    const auto profile = native_clipboard_->active_profile;
    const auto generation = native_clipboard_->capture_generation;
    base::ThreadPool::CreateCOMSTATaskRunner(
        {base::MayBlock(), base::TaskPriority::USER_VISIBLE,
         base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN})
        ->PostTaskAndReplyWithResult(
            FROM_HERE,
            base::BindOnce(
                [](bool fixture, base::FilePath root, DWORD expected) {
                  auto snapshot =
                      fixture ? CaptureMediaFixture(root, expected)
                              : windows::CaptureMediaClipboard(expected);
                  const auto core =
                      GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
                  const auto policy =
                      reinterpret_cast<windows::MediaClipboardPolicy>(
                          core ? GetProcAddress(
                                     core,
                                     "aven_core_clipboard_temporary_lifetime")
                               : nullptr);
                  windows::ClassifyMediaClipboard(snapshot, policy);
                  return snapshot;
                },
                NativeMediaFixture(), NativeMediaFixtureRoot(), sequence),
            base::BindOnce(
                [](base::WeakPtr<WindowsWindow> owner,
                   std::weak_ptr<windows::MediaClipboardHistory> session,
                   std::string profile, uint64_t generation,
                   DWORD expected_sequence,
                   windows::MediaClipboardSnapshot snapshot) {
                  const auto history = session.lock();
                  if (!history)
                    return;
                  history->reading = false;
                  if (!owner || history->capture_generation != generation)
                    return;
                  const auto current = owner->NativeClipboardSequence();
                  owner->UpdateNativeClipboardOwner(current);
                  if (history->capture_generation != generation ||
                      !history->CanRead(owner->host_, current) ||
                      snapshot.sequence != expected_sequence ||
                      current != expected_sequence ||
                      !owner->NativeMediaProfileAccessible(profile))
                    return;
                  history->Accept(std::move(snapshot), profile,
                                  windows::MediaNow());
                  owner->NotifyNativeClipboardChanged();
                },
                weak_factory_.GetWeakPtr(), std::weak_ptr(native_clipboard_),
                profile, generation, sequence));
  }
  for (const bool is_private : {false, true}) {
    if (!NativeMediaCurrent(is_private))
      continue;
    auto& state = NativeMedia(is_private);
    if (is_private &&
        private_page_->RecentTabsPage().get() != private_media_->page.get()) {
      CloseNativeMediaPreview(true, true);
      private_media_->page = private_page_->RecentTabsPage();
      if (private_media_->page && private_media_->page->GetPrimaryMainFrame())
        private_media_->document =
            private_media_->page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    }
    if (state.privacy_preview &&
        !FindNativeMedia(is_private, state.privacy_preview))
      CloseNativeMediaPreview(is_private, true);
    if (state.privacy_preview &&
        state.validating_preview != state.privacy_preview) {
      const auto item = FindNativeMedia(is_private, state.privacy_preview);
      if (item && !item->path.empty()) {
        const auto profile =
            is_private ? EncryptedPrivateParentProfile() : item->profile;
        std::shared_ptr<WindowsVault> vault;
        base::OnceClosure private_access;
        if (IsEncryptedPrivateProfile(profile)) {
          vault = PrivateSpaceVault(profile);
          if (!vault) {
            CloseNativeMediaPreview(is_private, true);
            continue;
          }
          private_access = BeginPrivateSpaceFileOperation(profile);
          if (!private_access) {
            CloseNativeMediaPreview(is_private, true);
            continue;
          }
        }
        state.validating_preview = item->token;
        DesktopDownloadIndex::OpenSessionLibraryFile(
            windows::MediaUTF8(item->path.native()), item->identity,
            base::BindOnce(
                [](base::WeakPtr<WindowsWindow> owner, bool is_private,
                   uint64_t token,
                   DesktopDownloadIndex::LibraryFileResult file) {
                  if (!owner)
                    return;
                  auto& state = owner->NativeMedia(is_private);
                  if (state.validating_preview != token)
                    return;
                  state.validating_preview = 0;
                  if (state.privacy_preview == token && !file.stream)
                    owner->CloseNativeMediaPreview(is_private, true);
                },
                weak_factory_.GetWeakPtr(), is_private, item->token),
            std::move(vault), std::move(private_access));
      }
    }
    if (!is_private && state.published != native_clipboard_->revision)
      PublishNativeMedia(is_private);
    PollNativeMediaRefresh(is_private, now);
  }
}

void NativeMediaError(bool is_private, const wchar_t* message) {
  NativeMedia(is_private).notice = message;
  PublishNativeMedia(is_private);
  if (!is_private && show_pinned_toast_)
    show_pinned_toast_(host_, PinnedLibraryContext(), message,
                       PinnedToastSymbol::kPage);
}
void TraceNativeMediaDrag(unsigned stage,
                          bool is_private,
                          HRESULT result = S_OK,
                          DWORD effect = 0) const {
  if (!NativeMediaFixture() || NativeMediaFixtureRoot().empty())
    return;
  LOG(INFO) << "AvenMediaDrag stage=" << stage << " private=" << is_private
            << " current=" << NativeMediaCurrent(is_private)
            << " left=" << ((GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0)
            << " capture=" << (GetCapture() != nullptr)
            << " hr=" << static_cast<int64_t>(result) << " effect=" << effect;
}
bool RunNativeMedia(bool is_private,
                    MediaPanelAction action,
                    uint64_t token,
                    const wchar_t* text) {
  if (action == MediaPanelAction::kDrag)
    TraceNativeMediaDrag(0, is_private);
  if (!text)
    return false;
  std::optional<uint64_t> gesture_ticket;
  if (action == MediaPanelAction::kPrepareDrag ||
      action == MediaPanelAction::kDragReady ||
      action == MediaPanelAction::kCancelDrag ||
      action == MediaPanelAction::kDrag) {
    const auto count = UNSAFE_BUFFERS(wcsnlen(text, 21));
    if (count <= 20)
      gesture_ticket = ParseMediaDragTicket(std::wstring_view(text, count));
  }
  if (action == MediaPanelAction::kCancelDrag) {
    const auto prepared = native_private_media_export_;
    if (!gesture_ticket || !prepared || prepared->is_private != is_private ||
        prepared->item.token != token ||
        prepared->gesture_ticket != *gesture_ticket)
      return false;
    CancelNativePrivateMediaExport();
    TraceNativeMediaDrag(9, is_private);
    return true;
  }
  if (action == MediaPanelAction::kPreviewRetired)
    return RetireNativeMediaFocus(is_private, token);
  if (action == MediaPanelAction::kPageCloseBegin ||
      action == MediaPanelAction::kPageCloseEnd)
    return NativeMediaPageCloseAction(
        is_private, action == MediaPanelAction::kPageCloseBegin, token);
  if (!NativeMediaCurrent(is_private) ||
      !(is_private ? PrivateLibraryCurrent(true)
                   : OwnsPinnedLibraryForeground())) {
    if (action == MediaPanelAction::kDrag)
      TraceNativeMediaDrag(1, is_private);
    return false;
  }
  auto& state = NativeMedia(is_private);
  if (action == MediaPanelAction::kPrepareDrag) {
    if (!gesture_ticket)
      return false;
    std::string profile = is_private ? EncryptedPrivateParentProfile() : "";
    if (!is_private) {
      for (const auto* entries :
           {&native_clipboard_->entries, &state.files, &state.downloads}) {
        const auto found =
            std::ranges::find(*entries, token, &windows::MediaRecord::token);
        if (found != entries->end()) {
          profile = found->profile;
          break;
        }
      }
    }
    if (!IsEncryptedPrivateProfile(profile))
      return false;
    const auto item = FindNativeMedia(is_private, token);
    if (!item)
      return true;
    if (!item->text.empty())
      return false;
    const auto prepared = PrepareNativePrivateMediaExport(is_private, *item);
    if (prepared)
      prepared->gesture_ticket = *gesture_ticket;
    TraceNativeMediaDrag(7, is_private);
    return true;
  }
  if (action == MediaPanelAction::kDragReady) {
    const auto prepared = native_private_media_export_;
    const auto item = FindNativeMedia(is_private, token);
    return gesture_ticket && prepared && item && prepared->image &&
           !prepared->failed && !prepared->signal->canceled &&
           prepared->is_private == is_private &&
           prepared->gesture_ticket == *gesture_ticket &&
           prepared->request == native_private_media_export_request_ &&
           prepared->generation == state.generation &&
           prepared->owner == NativeMediaOwner(is_private) &&
           PrivateSpaceVault(prepared->profile) == prepared->vault &&
           prepared->item.token == token && item->SameContent(prepared->item);
  }
  if (action == MediaPanelAction::kClosePreview) {
    CloseNativeMediaPreview(is_private, false, true);
    return true;
  }
  if (action == MediaPanelAction::kQuery) {
    // SAFETY: the synchronous UI contract supplies a valid NUL-terminated
    // query; this bounded length check stops at its NUL or 513 code units.
    if (UNSAFE_BUFFERS(wcsnlen(text, 513)) > 512)
      return false;
    state.query = text;
    PublishNativeMedia(is_private);
    return true;
  }
  if (action == MediaPanelAction::kRefresh) {
    RefreshNativeMedia(is_private);
    return true;
  }
  if (action == MediaPanelAction::kPauseClipboard ||
      action == MediaPanelAction::kClearClipboard ||
      action == MediaPanelAction::kRemoveClipboard) {
    if (is_private ||
        (action == MediaPanelAction::kPauseClipboard && token > 1))
      return false;
    if (action == MediaPanelAction::kPauseClipboard)
      native_clipboard_->Pause(token != 0, NativeClipboardSequence());
    else if (action == MediaPanelAction::kClearClipboard)
      native_clipboard_->Clear(NativeClipboardSequence());
    else
      native_clipboard_->Remove(token);
    NotifyNativeClipboardChanged();
    return true;
  }
  auto item = FindNativeMedia(is_private, token);
  if (!item) {
    if (action == MediaPanelAction::kDrag)
      TraceNativeMediaDrag(2, is_private);
    return false;
  }
  if (action == MediaPanelAction::kInsertText) {
    const bool accepted = !is_private && InsertNativeMediaText(*item);
    if (!accepted)
      NativeMediaError(
          is_private,
          L"Click an input on the page, then double-click the text again.");
    return accepted;
  }
  if (action == MediaPanelAction::kDrag) {
    if (!(GetAsyncKeyState(VK_LBUTTON) & 0x8000)) {
      TraceNativeMediaDrag(3, is_private);
      return false;
    }
    const auto owner = weak_factory_.GetWeakPtr();
    std::shared_ptr<NativePrivateMediaExport> prepared;
    const auto protected_profile =
        is_private ? EncryptedPrivateParentProfile() : item->profile;
    if (item->text.empty() && IsEncryptedPrivateProfile(protected_profile)) {
      prepared = native_private_media_export_;
      if (!gesture_ticket || !prepared || prepared->is_private != is_private ||
          prepared->item.token != token ||
          prepared->gesture_ticket != *gesture_ticket || !prepared->image ||
          prepared->failed) {
        return false;
      }
    }
    auto available = [owner, is_private, token, prepared] {
      if (prepared &&
          (!owner || prepared->signal->canceled ||
           owner->native_private_media_export_request_ != prepared->request ||
           owner->NativeMediaOwner(prepared->is_private) != prepared->owner ||
           owner->NativeMedia(prepared->is_private).generation !=
               prepared->generation ||
           owner->PrivateSpaceVault(prepared->profile) != prepared->vault))
        return false;
      if (!owner || !owner->NativeMediaCurrent(is_private))
        return false;
      const auto current = owner->FindNativeMedia(is_private, token);
      return current && (!prepared || current->SameContent(prepared->item));
    };
    if (prepared && (!(GetAsyncKeyState(VK_LBUTTON) & 0x8000) ||
                     GetForegroundWindow() != prepared->owner || !available()))
      return false;
    // OLE pumps messages and can destroy the owner before it returns.
    const auto exports = native_media_exports_;
    const bool temporary = !prepared && !item->image.empty();
    auto data = windows::CreateMediaDrag(*item, available, exports,
                                         prepared ? prepared->image : nullptr);
    if (!data) {
      if (temporary)
        exports->Finish(token, false);
      TraceNativeMediaDrag(4, is_private);
      NativeMediaError(is_private, L"This file is no longer available.");
      return false;
    }
    auto source = Microsoft::WRL::Make<windows::MediaDropSource>();
    source->available = std::move(available);
    DWORD effect = DROPEFFECT_NONE;
    TraceNativeMediaDrag(5, is_private);
    const HRESULT result =
        DoDragDrop(data.Get(), source.Get(), DROPEFFECT_COPY, &effect);
    data.Reset();
    if (temporary)
      exports->Finish(token,
                      result == DRAGDROP_S_DROP && (effect & DROPEFFECT_COPY));
    if (owner)
      owner->TraceNativeMediaDrag(6, is_private, result, effect);
    return true;
  }
  const bool thumbnail = action == MediaPanelAction::kThumbnail;
  if (action != MediaPanelAction::kPreview && !thumbnail &&
      action != MediaPanelAction::kOpen && action != MediaPanelAction::kReveal)
    return false;
  if (!item->text.empty())
    return false;
  if (action == MediaPanelAction::kPreview) {
    state.focus_return.reset();
    state.preview = token;
    state.privacy_preview = token;
    ++state.preview_request;
    if (!SetNativeMediaModal(is_private, true)) {
      state.preview = 0;
      state.privacy_preview = 0;
      ++state.preview_request;
      NativeMediaError(is_private, L"Could not open this preview.");
      return false;
    }
    AnimateNativeMediaPreview(is_private, true, false);
  }
  const auto request = state.preview_request;
  const auto mime = NativeMediaMime(*item);
  if (!item->image.empty()) {
    if (!thumbnail && action != MediaPanelAction::kPreview)
      return false;
    Microsoft::WRL::ComPtr<IStream> stream;
    stream.Attach(SHCreateMemStream(item->image.data(),
                                    static_cast<UINT>(item->image.size())));
    const bool shown = media_panel_api_->preview(
        NativeMediaOwner(is_private), NativeMediaContext(is_private), token,
        stream ? MediaPreviewState::kFile : MediaPreviewState::kMissing,
        item->title.c_str(), item->source.c_str(), mime.c_str(), stream.Get(),
        thumbnail, false);
    if (!shown && !thumbnail) {
      CloseNativeMediaPreview(is_private, true);
      return false;
    }
    return true;
  }
  if (action == MediaPanelAction::kPreview &&
      !media_panel_api_->preview(
          NativeMediaOwner(is_private), NativeMediaContext(is_private), token,
          MediaPreviewState::kLoading, item->title.c_str(),
          item->source.c_str(), mime.c_str(), nullptr, false, false)) {
    CloseNativeMediaPreview(is_private, true);
    return false;
  }
  // Keep the row intact while file arguments and callback are evaluated.
  const auto profile =
      is_private ? EncryptedPrivateParentProfile() : item->profile;
  std::shared_ptr<WindowsVault> vault;
  base::OnceClosure private_access;
  if (IsEncryptedPrivateProfile(profile)) {
    vault = PrivateSpaceVault(profile);
    if (!vault) {
      if (!thumbnail && action == MediaPanelAction::kPreview)
        CloseNativeMediaPreview(is_private, true);
      return false;
    }
    private_access = BeginPrivateSpaceFileOperation(profile);
    if (!private_access) {
      if (!thumbnail && action == MediaPanelAction::kPreview)
        CloseNativeMediaPreview(is_private, true);
      return false;
    }
  }
  DesktopDownloadIndex::OpenSessionLibraryFile(
      windows::MediaUTF8(item->path.native()), item->identity,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, bool is_private,
             windows::MediaRecord item, MediaPanelAction action,
             uint64_t request, std::wstring mime,
             DesktopDownloadIndex::LibraryFileResult file) {
            if (!owner || !owner->NativeMediaCurrent(is_private) ||
                !owner->FindNativeMedia(is_private, item.token))
              return;
            auto& state = owner->NativeMedia(is_private);
            const bool thumbnail = action == MediaPanelAction::kThumbnail;
            if (!thumbnail && (state.preview_request != request ||
                               (action == MediaPanelAction::kPreview &&
                                state.preview != item.token)))
              return;
            if (action == MediaPanelAction::kPreview || thumbnail) {
              const bool shown = owner->media_panel_api_->preview(
                  owner->NativeMediaOwner(is_private),
                  owner->NativeMediaContext(is_private), item.token,
                  file.stream ? MediaPreviewState::kFile
                              : MediaPreviewState::kMissing,
                  item.title.c_str(), item.source.c_str(), mime.c_str(),
                  file.stream.Get(), thumbnail, !file.stream);
              if (owner && !shown && !thumbnail)
                owner->CloseNativeMediaPreview(is_private, true);
            } else if (file.stream && !GetCapture() &&
                       GetForegroundWindow() ==
                           owner->NativeMediaOwner(is_private)) {
              bool succeeded = false;
              if (action == MediaPanelAction::kReveal)
                succeeded = file.item && SUCCEEDED(SHOpenFolderAndSelectItems(
                                             file.item.get(), 0, nullptr, 0));
              else if (action == MediaPanelAction::kOpen)
                succeeded = reinterpret_cast<INT_PTR>(ShellExecuteW(
                                owner->NativeMediaOwner(is_private), L"open",
                                base::FilePath::FromUTF8Unsafe(file.path)
                                    .value()
                                    .c_str(),
                                nullptr, nullptr, SW_SHOWNORMAL)) > 32;
              if (owner && !succeeded)
                owner->NativeMediaError(
                    is_private,
                    L"Could not open this file. Select it again to retry.");
            } else if (action == MediaPanelAction::kOpen ||
                       action == MediaPanelAction::kReveal) {
              owner->NativeMediaError(is_private,
                                      L"This file is no longer available.");
            }
          },
          weak_factory_.GetWeakPtr(), is_private, *item, action, request, mime),
      std::move(vault), std::move(private_access));
  return true;
}
static std::wstring NativeMediaMime(const windows::MediaRecord& item) {
  if (!item.image.empty())
    return L"image/png";
  std::string mime;
  if (net::GetMimeTypeFromFile(base::FilePath(item.path.native()), &mime))
    return base::UTF8ToWide(mime);
  return L"application/octet-stream";
}
bool InsertNativeMediaText(const windows::MediaRecord& item) {
  auto* page = active();
  auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
  if (!frame || !IsWorkspacePageAccessible(page) || item.text.empty() ||
      windows::MediaUTF8(item.text).size() > 262144 || page->IsLoading() ||
      command_open_ || native_media_.preview || GetCapture())
    return false;
  const auto owner = weak_factory_.GetWeakPtr();
  const auto token = item.token;
  const auto document = frame->GetWeakDocumentPtr();
  // A focused iframe can navigate while the main page and URL stay intact.
  auto* focused = page->GetFocusedFrame();
  const auto target = focused ? focused->GetWeakDocumentPtr() : document;
  const auto selected = page->GetWeakPtr();
  const auto url = page->GetLastCommittedURL();
  const auto profile = PinnedLibraryProfileID();
  const auto generation = native_media_.generation;
  const auto text = base::WideToUTF16(item.text);
  page->Focus();
  if (!owner || !selected)
    return true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner,
             base::WeakPtr<content::WebContents> page,
             content::WeakDocumentPtr document, content::WeakDocumentPtr target,
             GURL url, std::string profile, uint64_t generation, uint64_t token,
             std::u16string text) {
            if (!owner || !page || !owner->NativeMediaCurrent(false) ||
                owner->native_media_.generation != generation ||
                owner->active() != page.get() ||
                !owner->IsWorkspacePageAccessible(page.get()) ||
                document.AsRenderFrameHostIfValid() !=
                    page->GetPrimaryMainFrame() ||
                !target.AsRenderFrameHostIfValid() ||
                page->GetLastCommittedURL() != url || page->IsLoading() ||
                owner->PinnedLibraryProfileID() != profile ||
                owner->command_open_ || owner->native_media_.preview ||
                GetCapture() || GetForegroundWindow() != owner->host_ ||
                !owner->FindNativeMedia(false, token))
              return;
            auto* view = static_cast<content::RenderWidgetHostViewAura*>(
                page->GetRenderWidgetHostView());
            auto* focused_frame = page->GetFocusedFrame();
            if (!focused_frame || !view || !view->HasFocus() ||
                view->GetTextInputType() == ui::TEXT_INPUT_TYPE_NONE) {
              if (owner->show_pinned_toast_)
                owner->show_pinned_toast_(owner->host_,
                                          owner->PinnedLibraryContext(),
                                          L"Click an input on the page, then "
                                          L"double-click the text again.",
                                          PinnedToastSymbol::kPage);
              return;
            }
            if (target.AsRenderFrameHostIfValid() != focused_frame)
              return;
            static_cast<content::WebContentsImpl*>(page.get())
                ->ExecuteEditCommand("InsertText", text);
          },
          owner, selected, document, target, url, profile, generation, token,
          text),
      base::Milliseconds(30));
  return true;
}

raw_ptr<const MediaPanelApi> media_panel_api_ = nullptr;
NativeMediaState native_media_, native_private_media_;
std::shared_ptr<windows::MediaClipboardHistory> native_clipboard_ =
    SharedNativeMediaClipboard();
std::shared_ptr<windows::MediaExports> native_media_exports_ =
    std::make_shared<windows::MediaExports>();
std::shared_ptr<NativePrivateMediaExport> native_private_media_export_;
uint64_t native_private_media_export_request_ = 0;
base::RepeatingTimer native_media_timer_;
base::OneShotTimer native_clipboard_expiry_;
bool native_private_activation_bound_ = false;
HWND native_failed_private_owner_ = nullptr;

#endif  // AVEN_WINDOWS_CHROMIUM_MEDIA_PANEL_NATIVE_H_
