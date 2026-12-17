// Included inside WindowsWindow, like the existing Spaces owner methods.
bool AdmitShortcutSettings(HWND settings, bool write) const {
  DWORD process = 0;
  return pinned_settings_shortcut_icon_ && SupportsBrowserShortcuts() &&
         CanUsePinnedSettings() && settings &&
         GetWindowThreadProcessId(settings, &process) == GetCurrentThreadId() &&
         process == GetCurrentProcessId() &&
         GetWindow(settings, GW_OWNER) == host_ && IsWindowVisible(settings) &&
         IsWindowEnabled(settings) &&
         pinned_settings_shortcut_icon_->admit_shortcuts(
             host_, const_cast<WindowsWindow*>(this)->PinnedSettingsContext(),
             settings, write);
}
void StopShortcutRecording(const std::wstring& error = L"") {
  if (!shortcut_recording_)
    return;
  const auto pending = std::move(*shortcut_recording_);
  shortcut_recording_.reset();
  if (ShortcutRecorderOwner().get() == this)
    ShortcutRecorderOwner().reset();
  const auto weak = weak_factory_.GetWeakPtr();
  const HWND owner = host_;
  void* const context = PinnedSettingsContext();
  ShortcutPolicyChanged();
  if (weak && pinned_settings_shortcut_icon_)
    pinned_settings_shortcut_icon_->record_state(
        owner, context, pending.settings, pending.command.c_str(), false,
        error.c_str());
}
bool BeginShortcutRecording(HWND settings,
                            const char* token,
                            const char* command) {
  const auto weak = weak_factory_.GetWeakPtr();
  if (!token || !command || !*command || strlen(command) > 80 ||
      strlen(token) > 32768 || !AdmitShortcutSettings(settings, true) ||
      !weak || GetForegroundWindow() != settings || GetCapture())
    return false;
  if (const auto previous = ShortcutRecorderOwner())
    previous->StopShortcutRecording();
  if (!weak || !AdmitShortcutSettings(settings, true) || !weak)
    return false;
  shortcut_recording_ = ShortcutRecordingSession{settings, command, token};
  ShortcutRecorderOwner() = weak;
  ShortcutPolicyChanged();
  if (!weak)
    return false;
  const bool shown = pinned_settings_shortcut_icon_->record_state(
      host_, PinnedSettingsContext(), settings, command, true, L"");
  if (!weak)
    return false;
  if (!shown)
    StopShortcutRecording();
  return shown;
}
bool ChangeShortcut(HWND settings,
                    const char* token,
                    int32_t action,
                    const char* command,
                    const char* key,
                    uint64_t modifiers,
                    void* sink,
                    void (*report)(void*, const wchar_t*)) {
  const auto weak = weak_factory_.GetWeakPtr();
  if (!token || !command || !key || !AdmitShortcutSettings(settings, true) ||
      !weak)
    return false;
  std::string error;
  const bool saved =
      SetBrowserShortcut(token, action, command, key, modifiers, &error);
  if (!weak)
    return false;
  if (saved) {
    ShortcutPolicyChanged();
    if (weak)
      RefreshShortcutRouting();
  }
  if (!weak)
    return false;
  if (!saved && report) {
    const auto text = error.empty() ? L"Could not save shortcuts. Read the "
                                      L"current settings and try again."
                                    : base::UTF8ToWide(error);
    report(sink, text.c_str());
  }
  return saved;
}
static bool PreTranslateShortcutRecording(const MSG& message) {
  const auto owner = ShortcutRecorderOwner();
  if (!owner || !owner->shortcut_recording_)
    return false;
  const HWND settings = owner->shortcut_recording_->settings;
  const bool click =
      message.message == WM_LBUTTONDOWN || message.message == WM_RBUTTONDOWN ||
      message.message == WM_MBUTTONDOWN || message.message == WM_XBUTTONDOWN ||
      message.message == WM_NCLBUTTONDOWN ||
      message.message == WM_POINTERDOWN || message.message == WM_NCPOINTERDOWN;
  const bool admitted = owner->AdmitShortcutSettings(settings, false);
  if (!owner)
    return false;
  if (!admitted || GetForegroundWindow() != settings || GetCapture() || click ||
      message.message == WM_IME_STARTCOMPOSITION ||
      message.message == WM_IME_COMPOSITION) {
    owner->StopShortcutRecording();
    return false;
  }
  if (message.message != WM_KEYDOWN && message.message != WM_SYSKEYDOWN)
    return message.message == WM_KEYUP || message.message == WM_SYSKEYUP;
  if (message.hwnd != settings && !IsChild(settings, message.hwnd)) {
    owner->StopShortcutRecording();
    return false;
  }
  if (message.lParam & (1L << 30))
    return true;
  const auto modifiers = windows::ShortcutModifiers();
  if (message.wParam == VK_ESCAPE && !modifiers) {
    owner->StopShortcutRecording();
    return true;
  }
  if ((GetKeyState(VK_RMENU) & 0x8000) && (GetKeyState(VK_CONTROL) & 0x8000)) {
    MessageBeep(MB_OK);
    return true;
  }
  const auto key = windows::ShortcutRecordedKey(message);
  if (!key)
    return true;
  const auto binding =
      owner->NormalizeBrowserShortcut(base::UTF16ToUTF8(*key), modifiers);
  if (!owner)
    return true;
  if (!binding) {
    MessageBeep(MB_OK);
    return true;
  }
  const auto pending = *owner->shortcut_recording_;
  std::string error;
  const bool saved =
      owner->SetBrowserShortcut(pending.token, 0, pending.command, binding->key,
                                binding->modifiers, &error);
  if (!owner)
    return true;
  if (saved) {
    ShortcutPolicyChanged();
    if (owner)
      owner->RefreshShortcutRouting();
  }
  if (owner)
    owner->StopShortcutRecording(
        saved           ? L""
        : error.empty() ? L"Could not save this shortcut. Try again."
                        : base::UTF8ToWide(error));
  return true;
}
void RefreshShortcutLabels(ShortcutRouteKey key, int32_t scope) {
  if (!pinned_settings_shortcut_icon_ ||
      !pinned_settings_shortcut_icon_->labels)
    return;
  const auto bindings = BrowserShortcuts(scope);
  if (!bindings)
    return;
  std::map<std::string, std::wstring> text;
  for (const auto& binding : *bindings) {
    auto& value = text[binding.command];
    if (!value.empty())
      value += L" / ";
    value += DesktopShortcutText(
        {0, base::UTF8ToUTF16(binding.key), binding.modifiers});
  }
  std::vector<BrowserShortcutLabel> rows;
  rows.reserve(text.size());
  for (const auto& [command, label] : text)
    rows.push_back({command.c_str(), label.c_str()});
  pinned_settings_shortcut_icon_->labels(key, rows.data(), rows.size());
}
// The override belongs to this live tab. Navigation keeps it, while closing
// the tab or replacing its WebContents releases it with the page.
struct DeveloperOverride final : base::SupportsUserData::Data {
  explicit DeveloperOverride(bool value) : enabled(value) {}
  bool enabled;
};
static inline constexpr int kDeveloperOverrideKey = 0;
static bool DeveloperEnabled(content::WebContents& page) {
  auto* setting =
      static_cast<DeveloperOverride*>(page.GetUserData(&kDeveloperOverrideKey));
  return setting ? setting->enabled
                 : net::IsLocalhost(page.GetLastCommittedURL());
}

uint64_t developer_ticket_ = 0;
content::WeakDocumentPtr developer_document_;
GURL developer_url_;
static bool DeveloperPageReady(content::WebContents& page) {
  const auto& url = page.GetLastCommittedURL();
  return url.SchemeIsHTTPOrHTTPS() && !url.has_username() &&
         !url.has_password() && url == page.GetVisibleURL() &&
         page.GetPrimaryMainFrame() &&
         page.GetPrimaryMainFrame()->IsRenderFrameLive();
}
static void OpenDeveloperPanel(content::WebContents& page, const char* panel) {
  const auto weak = page.GetWeakPtr();
  const content::DevToolsManagerDelegate::DevToolsOptions options{
      std::string(panel)};
  DevToolsWindow::OpenDevToolsWindow(
      &page, nullptr, DevToolsOpenedByAction::kMainMenuOrMainShortcut, options);
  // Initial panel options do not switch a frontend that's already open.
  auto* tools =
      weak ? DevToolsWindow::GetInstanceForInspectedWebContents(weak.get())
           : nullptr;
  if (!tools)
    return;
  tools->SetLoadCompletedCallback(base::BindOnce(
      [](base::WeakPtr<content::WebContents> inspected, std::string name) {
        auto* window = inspected
                           ? DevToolsWindow::GetInstanceForInspectedWebContents(
                                 inspected.get())
                           : nullptr;
        if (!window || !window->GetDevToolsWebContents())
          return;
        auto* bindings = DevToolsUIBindings::ForWebContents(
            window->GetDevToolsWebContents());
        if (bindings && bindings->IsTrustedLocalFrontend())
          bindings->CallClientMethod("InspectorFrontendAPI", "showPanel",
                                     base::Value(name));
      },
      weak, std::string(panel)));
}

#include "aven_desktop/developer_capture.h"

static void DeveloperClick(ShortcutRouteKey key,
                           uint64_t ticket,
                           DeveloperAction action) {
  auto* owner = PresentationWindow(FindPresentation(key.context));
  if (!owner || key.scope != 0 || owner->host_ != key.window || !ticket ||
      ticket != owner->developer_ticket_ ||
      owner->CurrentShortcutRoute() != std::optional(key) ||
      owner->pinned_library_ || owner->command_open_ ||
      owner->pinned_quick_view_surface_ ||
      !owner->pinned_settings_shortcut_icon_ ||
      !owner->pinned_settings_shortcut_icon_->can_route(key, "developerMode"))
    return;
  const auto page = owner->ShortcutPage(key);
  if (!page || !DeveloperPageReady(*page) ||
      page->GetPrimaryMainFrame() !=
          owner->developer_document_.AsRenderFrameHostIfValid() ||
      page->GetLastCommittedURL() != owner->developer_url_)
    return;
  if (action == DeveloperAction::kToggle) {
    owner->RunBrowserShortcut(key, "developerMode");
    return;
  }
  if (!DeveloperEnabled(*page))
    return;
  if (action == DeveloperAction::kLocation ||
      action == DeveloperAction::kCopy) {
    owner->RunBrowserShortcut(
        key, action == DeveloperAction::kLocation ? "openLocation" : "copyURL");
    return;
  }
  if (action == DeveloperAction::kVisible ||
      action == DeveloperAction::kRegion) {
    owner->BeginDeveloperCapture(key, *page,
                                 action == DeveloperAction::kRegion);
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
DeveloperBarDisplay PrepareDeveloperBar(ShortcutRouteKey key,
                                        std::wstring& address) {
  // During tab selection the new WebContents may not have been drawn yet.
  // Build the display from the selected document. Require a visible pane
  // again in DeveloperClick before acting on the display.
  auto* page = active();
  if (!page || page->GetDelegate() != this ||
      !IsWorkspacePageAccessible(page) || page->IsBeingDestroyed() ||
      page->IsCrashed() || SidebarPageTabID(page) != ShortcutSelected(key) ||
      !DeveloperPageReady(*page) || pinned_quick_view_surface_ ||
      pinned_library_) {
    developer_document_ = content::WeakDocumentPtr();
    developer_url_ = GURL();
    return {};
  }
  auto* frame = page->GetPrimaryMainFrame();
  if (developer_document_.AsRenderFrameHostIfValid() != frame ||
      developer_url_ != page->GetLastCommittedURL()) {
    ++developer_ticket_;
    developer_document_ = frame->GetWeakDocumentPtr();
    developer_url_ = page->GetLastCommittedURL();
  }
  const bool enabled = DeveloperEnabled(*page);
  if (enabled)
    address = base::UTF8ToWide(developer_url_.spec());
  return {address.c_str(), developer_ticket_, enabled,
          enabled && CanInspectPinnedPage(page), DeveloperClick};
}

void RefreshShortcutRouting() {
  if (!pinned_settings_shortcut_icon_ || !SupportsBrowserShortcuts())
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  if (IsPinnedRegularOwner()) {
    const ShortcutRouteKey route{host_, nullptr, PinnedSettingsContext(), 0, 0};
    std::wstring address;
    const auto developer = PrepareDeveloperBar(route, address);
    if (capture_ &&
        (!developer.enabled || developer.ticket != capture_->ticket ||
         !CurrentCapture(capture_->serial)))
      EndDeveloperCapture();
    if (!weak)
      return;
    const bool bound = pinned_settings_shortcut_icon_->bind_route(
        route, PresentationContext(), PageShareMenu, ClearArchiveMenu,
        &developer);
    if (!weak)
      return;
    shortcut_regular_bound_ = bound;
    if (bound)
      RefreshShortcutLabels({host_, nullptr, PinnedSettingsContext(), 0, 0}, 0);
    if (!weak)
      return;
  }
  if (private_key_.window && private_page_ && private_tab_context_ &&
      private_session_ && private_session_->shortcut_intent) {
    const bool bound = pinned_settings_shortcut_icon_->bind_route(
        {private_key_.window, host_, private_tab_context_.get(),
         private_key_.generation, 1},
        PresentationContext(), PageShareMenu, nullptr, nullptr);
    if (!weak)
      return;
    shortcut_private_bound_ = bound;
    private_page_->SetBrowserShortcutRouting(bound);
    if (bound)
      RefreshShortcutLabels(
          {private_key_.window, host_, private_tab_context_.get(),
           private_key_.generation, 1},
          1);
  }
}
std::optional<ShortcutRouteKey> CurrentShortcutRoute() const {
  if (!pinned_settings_shortcut_icon_)
    return std::nullopt;
  auto* const self = const_cast<WindowsWindow*>(this);
  const auto weak = self->weak_factory_.GetWeakPtr();
  auto* const context = self->PinnedSettingsContext();
  const HWND owner = host_;
  const HWND foreground = GetForegroundWindow();
  if (pinned_quick_view_surface_ &&
      foreground == pinned_quick_view_surface_->key.window) {
    const auto key = pinned_quick_view_surface_->key;
    const bool current = OwnsPinnedQuickViewSurface(key) &&
                         pinned_quick_view_surface_->preview &&
                         IsWindowVisible(foreground) &&
                         IsWindowEnabled(foreground);
    return current ? std::optional(ShortcutRouteKey{key.window, key.owner,
                                                    PinnedQuickViewContext(),
                                                    key.generation, 7})
                   : std::nullopt;
  }
  if (private_hover_quick_view_ && private_hover_quick_view_->open() &&
      foreground == private_hover_quick_view_->ApplicationQuitSource().window)
    return private_hover_quick_view_->ApplicationQuitSource();
  if (shortcut_regular_bound_ && foreground == shortcut_settings_window_) {
    const bool admitted = AdmitShortcutSettings(foreground, false);
    if (!weak || !admitted)
      return std::nullopt;
    return ShortcutRouteKey{foreground, owner, context, 0, 4};
  }
  if (shortcut_private_bound_ && foreground == private_key_.window &&
      private_page_ && private_tab_context_ && private_session_)
    return ShortcutRouteKey{foreground, host_, private_tab_context_.get(),
                            private_key_.generation, 1};
  if (shortcut_regular_bound_ && foreground == host_ && IsPinnedRegularOwner())
    return ShortcutRouteKey{
        host_, nullptr,
        const_cast<WindowsWindow*>(this)->PinnedSettingsContext(), 0, 0};
  return std::nullopt;
}
std::string ShortcutSelected(ShortcutRouteKey key) const {
  if (key.scope == 0)
    return Sidebar().selected_tab_id;
  if (key.scope != 1 || !private_session_ || !private_session_->read_tabs)
    return {};
  const auto rows = private_session_->read_tabs.Run();
  if (!rows)
    return {};
  const auto selected =
      std::ranges::find(*rows, true, &PinnedPrivateTab::selected);
  return selected == rows->end() ? std::string()
                                 : selected->id.AsLowercaseString();
}
base::WeakPtr<content::WebContents> ShortcutPage(ShortcutRouteKey key) const {
  if (key.scope == 1)
    return private_page_ ? private_page_->BrowserShortcutPage()
                         : base::WeakPtr<content::WebContents>();
  auto* page = active();
  if (key.scope != 0 || !page || !renderer_ || renderer_->IsClosed() ||
      !CanTraversePageFocus() || page->GetDelegate() != this ||
      !IsWorkspacePageAccessible(page) || page->IsBeingDestroyed() ||
      page->IsCrashed() ||
      page->GetVisibility() != content::Visibility::VISIBLE ||
      SidebarPageTabID(page) != ShortcutSelected(key) ||
      std::ranges::none_of(panes_, [page](const Pane& pane) {
        return pane.web && pane.web->web_contents() == page && pane.frame &&
               pane.frame->IsDrawn();
      }))
    return {};
  return page->GetWeakPtr();
}
bool ShortcutPageHasFocus(ShortcutRouteKey key,
                          content::WebContents& page) const {
  const auto widget = key.scope == 1 ? private_page_->RecentTabsWidget()
                                     : renderer_->GetWeakPtr();
  const HWND viewport = widget ? views::HWNDForWidget(widget.get()) : nullptr;
  const HWND focus = GetFocus();
  return viewport && GetParent(viewport) == key.window && focus &&
         (focus == viewport || IsChild(viewport, focus)) &&
         page.ContainsOrIsFocusedWebContents();
}
bool RunBrowserSplitShortcut(ShortcutRouteKey key, const std::string& command) {
  const std::array<std::string_view, 7> names{
      "addSplit",      "moveSplitLeft", "moveSplitRight", "moveSplitUp",
      "moveSplitDown", "rotateSplits",  "closeSplit"};
  const auto found = std::ranges::find(names, command);
  if (found == names.end())
    return false;
  const auto index = found - names.begin();
  if (key.scope == 1)
    return private_page_ && private_page_->RunSplitShortcut(index);
  if (key.scope != 0 || !CanRunPinnedSplit())
    return false;
  if (index == 0)
    return OpenSplitCommand();
  const std::array<PinnedSplitAction, 7> actions{
      PinnedSplitAction::kAddPane,   PinnedSplitAction::kMoveLeft,
      PinnedSplitAction::kMoveRight, PinnedSplitAction::kMoveUp,
      PinnedSplitAction::kMoveDown,  PinnedSplitAction::kRotate,
      PinnedSplitAction::kDetach};
  const auto selected = Sidebar().selected_tab_id;
  const auto ticket =
      PreparePinnedSplit(host_, selected.c_str(), 0, actions[index], "");
  return ticket && CommitPinnedSplit(host_, ticket);
}
static bool IsQuickViewTabShortcut(const std::string& command) {
  return command == "nextTab" || command == "previousTab" ||
         command == "lastTab" ||
         (command.size() == 4 && command.starts_with("tab") &&
          command[3] >= '1' && command[3] <= '8');
}

bool RunQuickViewTabShortcut(ShortcutRouteKey key, const std::string& command) {
  if (key.scope != 7 || !IsQuickViewTabShortcut(command) ||
      CurrentShortcutRoute() != std::optional(key) ||
      !pinned_quick_view_surface_ || !CanTraversePageFocus())
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto json =
      BrowserShortcutIntentJSON(command, Sidebar().selected_tab_id, 16, -1);
  const auto plan =
      json ? base::JSONReader::ReadDict(*json, base::JSON_PARSE_RFC)
           : std::nullopt;
  if (!weak || !plan || CurrentShortcutRoute() != std::optional(key))
    return false;
  const auto* kind = plan->FindString("kind");
  const auto* id = plan->FindString("id");
  if (!kind || *kind != "selectTab" || !id)
    return false;
  const std::string target = *id;
  SetForegroundWindow(host_);
  return weak && GetForegroundWindow() == host_ && SelectRegularTab(target);
}

bool CanClearArchive() const {
  return show_prompt_ && !archive_confirmation_pending_ &&
         !ApplicationQuitPending() && !WindowClosePending() && !command_open_ &&
         !native_spaces_.busy && CanTraversePageFocus() &&
         (!pinned_library_ ||
          (pinned_library_->section == LibrarySection::kArchive &&
           !pinned_library_->restore));
}

static bool ClearArchiveMenu(ShortcutRouteKey key, bool activate) {
  auto* owner = PresentationWindow(FindPresentation(key.context));
  if (!owner || key.scope != 0 || owner->host_ != key.window ||
      !owner->CanClearArchive())
    return false;
  if (activate)
    return owner->RunBrowserShortcut(key, "clearArchive");
  const auto rows = owner->PinnedArchiveRows({});
  return rows && !rows->empty();
}

// Capture the entire archive, independent of any search in the Library.
// Refresh the transaction revision on approval so unrelated page updates
// cannot invalidate a decision about an unchanged set of archived tabs.
std::vector<std::string> ArchiveIDs() const {
  std::vector<std::string> ids;
  if (const auto rows = PinnedArchiveRows({})) {
    ids.reserve(rows->size());
    for (const auto& row : *rows)
      ids.push_back(row.id);
  }
  return ids;
}

bool ConfirmClearArchive() {
  if (!CanClearArchive() || GetForegroundWindow() != host_)
    return false;
  struct Decision {
    base::WeakPtr<WindowsWindow> owner;
    std::vector<std::string> ids;
  };
  auto pending = std::make_unique<Decision>(
      Decision{weak_factory_.GetWeakPtr(), ArchiveIDs()});
  if (pending->ids.empty())
    return false;
  const std::wstring message =
      L"Remove archived tabs and their saved navigation from every profile? "
      L"Open tabs, pins and downloaded files will stay.";
  archive_confirmation_pending_ = true;
  const auto weak = pending->owner;
  if (!show_prompt_(
          RegularApplicationQuitSource(), PromptKind::kDestructive,
          L"Clear archived tabs?", message.data(), message.size(), nullptr,
          nullptr, 0, L"Clear Archive", L"Cancel", false, pending.get(),
          +[](void* token, bool approved, const wchar_t*, size_t, bool) {
            std::unique_ptr<Decision> decision(static_cast<Decision*>(token));
            auto owner = decision->owner;
            if (!owner)
              return;
            owner->archive_confirmation_pending_ = false;
            if (!approved || !owner->CanClearArchive())
              return;
            const auto snapshot = owner->ReadSpacesManager();
            if (!owner)
              return;
            if (!snapshot || decision->ids != owner->ArchiveIDs()) {
              owner->ShowRegularWindowWarning(
                  u"Clear Archived Tabs",
                  u"The archive changed. Review it and try again.");
              return;
            }
            const auto result = owner->ApplySpacesManager(
                *snapshot, AVEN_SPACES_CLEAR_ARCHIVE, owner->Sidebar().space_id,
                {}, {}, {});
            if (!owner)
              return;
            if (!result.second.empty()) {
              owner->ShowRegularWindowWarning(u"Clear Archived Tabs",
                                              result.second);
              return;
            }
            if (owner->pinned_library_) {
              owner->pinned_library_->archive_status.clear();
              owner->pinned_library_->archive_dirty = true;
            }
            owner->Update();
          })) {
    if (weak)
      archive_confirmation_pending_ = false;
    return false;
  }
  pending.release();
  return true;
}

// An open flyout may outlive a navigation or the originating window. Pass
// only an opaque ticket to WinUI and resolve the presentation again on click.
static uint64_t PageShareMenu(void* context,
                              ShortcutRouteKey key,
                              uint64_t ticket) {
  auto* owner = PresentationWindow(FindPresentation(context));
  if (!owner || owner->ApplicationQuitPending() ||
      (key.scope != 0 && key.scope != 1))
    return 0;
  if (ticket)
    return owner->RunBrowserShortcut(key, "sharePage", ticket);
  owner->prepared_page_share_.reset();
  const bool regular = key.scope == 0;
  if (regular ? (key.window != owner->host_ || key.context != context ||
                 owner->pinned_library_ || !owner->native_spaces_.share)
              : (key.window != owner->private_key_.window ||
                 key.generation != owner->private_key_.generation ||
                 key.context != owner->private_tab_context_.get() ||
                 (owner->private_media_ && owner->private_media_->open)))
    return 0;
  const auto weak = owner->weak_factory_.GetWeakPtr();
  auto target = regular ? owner->CurrentPinnedPageActionTarget()
                        : owner->CurrentPrivatePageActionTarget();
  if (!weak || !target || !target->page ||
      target->url != target->page->GetVisibleURL() ||
      owner->page_share_sequence_ == std::numeric_limits<uint64_t>::max())
    return 0;
  const auto next = ++owner->page_share_sequence_;
  owner->prepared_page_share_ =
      PreparedPageShare{next, key, std::move(*target)};
  return next;
}

bool ToggleSelectedTabMute(ShortcutRouteKey key,
                           content::WebContents& page,
                           const std::string& selected) {
  const bool muted = page.IsAudioMuted();
  if (!muted && !page.IsCurrentlyAudible())
    return false;
  if (key.scope == 1) {
    // Private audio belongs only to this live page, never the regular store.
    page.SetAudioMuted(!muted);
    return true;
  }
  if (key.scope != 0)
    return false;
  RunPinnedTabCommand(PinnedSidebarAction::kToggleMute, Sidebar().space_id,
                      selected, muted);
  return true;
}

bool ReplaceSelectedPin(const std::string& selected, const GURL& address) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto space = Sidebar().space_id;
  const auto snapshot = ReadSpacesManager();
  if (!weak || !snapshot || !IsWorkspaceSpaceAccessible(space))
    return false;
  const auto column = std::ranges::find(snapshot->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == snapshot->columns.end() || (column->flags & 16))
    return false;
  const auto row = std::ranges::find(column->rows, selected,
                                     &SpacesManagerSnapshot::Row::id);
  if (row == column->rows.end() || !(row->flags & 1) ||
      !(row->flags & AVEN_WORKSPACE_REPLACE_PINNED_URL) ||
      GURL(row->url) != address)
    return false;
  const auto result = ApplySpacesManager(
      *snapshot, AVEN_SPACES_REPLACE_PINNED_URL, space, selected, {}, {});
  if (weak) {
    if (result.second.empty())
      Update();
    else
      ShowRegularWindowWarning(u"Replace Pinned URL", result.second);
  }
  return true;
}

// Clipboard reads can complete after the user switches windows or tabs.
// Keep the original owner and selection authoritative through submission.
void FinishPasteAsNewTab(ShortcutRouteKey key,
                         std::string selected,
                         std::string space,
                         content::WeakDocumentPtr document,
                         ui::ClipboardSequenceNumberToken sequence,
                         std::u16string text) {
  const auto input =
      base::TrimWhitespace(std::u16string_view(text), base::TRIM_ALL);
  if (input.empty() || input.contains(u'\0') ||
      ui::Clipboard::GetForCurrentThread()->GetSequenceNumber(
          ui::ClipboardBuffer::kCopyPaste) != sequence)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto current = [&] {
    if (!weak || ApplicationQuitPending() ||
        CurrentShortcutRoute() != std::optional(key) || !weak ||
        !pinned_settings_shortcut_icon_->can_route(key, "pasteAsTab") ||
        !weak || ShortcutSelected(key) != selected || !weak)
      return false;
    if (key.scope == 0) {
      if (command_open_ || pinned_library_ || Sidebar().space_id != space)
        return false;
    } else if (key.scope != 1 || private_page_->ShortcutCommandOpen() ||
               (private_media_ && private_media_->open)) {
      return false;
    }
    const auto page = ShortcutPage(key);
    if (selected.empty())
      return !page;
    return page && page->GetPrimaryMainFrame() &&
           page->GetPrimaryMainFrame() == document.AsRenderFrameHostIfValid();
  };
  if (!current())
    return;
  if (key.scope == 1) {
    private_page_->PasteAsNewTab(input);
    return;
  }
  const auto url = Resolve(input, true).url;
  if (url.is_valid() && url.SchemeIsHTTPOrHTTPS() && current())
    Submit(url, true);
}

bool RunBrowserShortcut(ShortcutRouteKey key,
                        const std::string& command,
                        uint64_t share_ticket = 0) {
  if (ApplicationQuitPending())
    return false;
  if (command == "quit")
    return RequestScopedApplicationQuit(key);
  if (key.scope == 7)
    return RunQuickViewTabShortcut(key, command);
  const auto weak = weak_factory_.GetWeakPtr();
  const auto* ui = pinned_settings_shortcut_icon_.get();
  if (!ui || !ui->can_route(key, command.c_str()) || !weak)
    return false;
  if (key.scope == 4)
    return ui->perform_ui(key, command.c_str());
  if (command == "copyURL") {
    if (key.scope == 0)
      return CopyPinnedPageURL();
    return key.scope == 1 && ui->perform_ui(key, command.c_str());
  }
  const auto selected = ShortcutSelected(key);
  if (!weak)
    return false;
  const auto page = ShortcutPage(key);
  auto* frame = page ? page->GetPrimaryMainFrame() : nullptr;
  const auto document =
      frame ? frame->GetWeakDocumentPtr() : content::WeakDocumentPtr();
  if (IsBrowserShortcutEditing(command)) {
    if (page && ShortcutPageHasFocus(key, *page))
      return windows::PerformShortcutPageAction(*page, command);
    return ui->perform_ui(key, command.c_str());
  }
  int32_t flags =
      (key.scope == 1 ? private_page_->ShortcutCommandOpen() : command_open_)
          ? 1
          : 0;
  if (page)
    flags |= 16;
  if (key.scope == 0 && CanBeginSplitCommand())
    flags |= 4;
  if (key.scope == 1 && page)
    flags |= 4;
  if (key.scope == 0 && GetActiveSplit())
    flags |= 8;
  if (key.scope == 1 && private_session_->read_splits) {
    const auto groups = private_session_->read_splits.Run();
    if (!weak)
      return false;
    if (groups && std::ranges::any_of(*groups, [&](const auto& split) {
          return std::ranges::any_of(split.panes, [&](const auto& id) {
            return id.AsLowercaseString() == selected;
          });
        }))
      flags |= 8;
  }
  int32_t library = -1;
  if (key.scope == 0 && pinned_library_)
    library = pinned_library_->section == LibrarySection::kDownloads ? 0
              : pinned_library_->section == LibrarySection::kMedia   ? 1
              : pinned_library_->section == LibrarySection::kSpaces  ? 2
                                                                     : 3;
  if (key.scope == 1 && private_media_ && private_media_->open)
    library = private_media_->section == LibrarySection::kMedia ? 1 : 0;
  const auto json = key.scope == 1 ? private_session_->shortcut_intent.Run(
                                         command, selected, flags, library)
                                   : BrowserShortcutIntentJSON(
                                         command, selected, flags, library);
  const auto plan =
      json ? base::JSONReader::ReadDict(*json, base::JSON_PARSE_RFC)
           : std::nullopt;
  if (!weak || !plan)
    return false;
  const auto current = CurrentShortcutRoute();
  if (!weak || current != std::optional(key))
    return false;
  const auto current_selected = ShortcutSelected(key);
  if (!weak || current_selected != selected)
    return false;
  const auto* kind = plan->FindString("kind");
  const auto* id = plan->FindString("id");
  const auto* value = plan->FindString("value");
  const auto first = plan->FindInt("first");
  const auto flag = plan->FindBool("flag");
  if (!kind || !id || !value || !first || !flag)
    return false;
  if (*kind == "none")
    return false;
  if (*kind == "dismissCommandBar")
    return ui->perform_ui(key, "dismissFeature");
  if (*kind == "selectTab") {
    if (key.scope == 1)
      return private_page_->RunRecentTabAction(Action::kSelect, *id);
    if (!FinishPinnedSpaceEdit() || !weak)
      return false;
    return SelectRegularTab(*id);
  }
  if (*kind == "selectSpace") {
    if (key.scope != 0 || !FinishPinnedSpaceEdit() || !weak)
      return false;
    SelectSpace(*id, *flag);
    return true;
  }
  if (*kind == "recentTabs")
    return OpenPinnedRecentTabs(
        key.scope == 1, *flag,
        windows::ShortcutModifiers() & ~windows::kShortcutShift);
  if (*kind == "moveSplit" || *kind == "rotateSplit" || *kind == "closeSplit" ||
      (*kind == "commandBar" && *first))
    return RunBrowserSplitShortcut(key, command);
  if (*kind == "profileURL" && command == "newDocument")
    return false;
  if (*kind == "find") {
    if (key.scope == 1)
      return private_page_->RunFind(command == "find",
                                    command != "findPrevious");
    if (key.scope != 0)
      return false;
    Run(command == "find"       ? Command::kFind
        : command == "findNext" ? Command::kFindNext
                                : Command::kFindPrevious);
    return true;
  }
  if (*kind == "library") {
    if (key.scope == 1)
      return ui->perform_ui(key, command.c_str());
    if (*first < 0) {
      ClosePinnedLibrary(true);
      return true;
    }
    const std::array<LibrarySection, 4> sections{
        LibrarySection::kDownloads, LibrarySection::kMedia,
        LibrarySection::kSpaces, LibrarySection::kArchive};
    if (*first > 3)
      return false;
    if (pinned_library_) {
      SelectPinnedLibrarySection(sections[*first]);
      return true;
    }
    return OpenPinnedLibrary(sections[*first]);
  }
  if (*kind == "navigate") {
    const GURL url(*value);
    if (key.scope != 0 || !url.is_valid())
      return false;
    return Submit(url, true);
  }
  if (*kind == "sharePage" && command == "sharePage") {
    if ((key.scope != 0 && key.scope != 1) || !page || !frame || (flags & 1) ||
        library != -1)
      return false;
    const auto target = key.scope == 0 ? CurrentPinnedPageActionTarget()
                                       : CurrentPrivatePageActionTarget();
    const auto* address = plan->FindString("address");
    if (!weak || !target || !page || !address ||
        target->page.get() != page.get() ||
        frame != document.AsRenderFrameHostIfValid() ||
        target->url != page->GetVisibleURL() || target->url != GURL(*address))
      return false;
    if (share_ticket) {
      if (!prepared_page_share_ || prepared_page_share_->route != key ||
          prepared_page_share_->ticket != share_ticket ||
          !SamePinnedPageActionTarget(prepared_page_share_->target, *target))
        return false;
      prepared_page_share_.reset();
    }
    if (key.scope == 1 && !private_page_share_)
      private_page_share_ =
          std::make_unique<windows::WindowsPageShare>(key.window);
    auto* share =
        key.scope == 0 ? native_spaces_.share.get() : private_page_share_.get();
    if (!share)
      return false;
    // The system sheet owns this immutable snapshot after explicit activation.
    const bool shown = share->Share(base::UTF8ToWide(target->url.spec()),
                                    base::UTF8ToWide(*value));
    if (weak && !shown && key.scope == 0)
      ShowRegularWindowWarning(u"Share Page",
                               u"Windows sharing is unavailable. Try again.");
    return shown;
  }
  if (*kind == "pasteAsTab" && command == "pasteAsTab") {
    if ((key.scope != 0 && key.scope != 1) || (flags & 1) || library != -1 ||
        (!selected.empty() && !frame))
      return false;
    auto* clipboard = ui::Clipboard::GetForCurrentThread();
    const auto buffer = ui::ClipboardBuffer::kCopyPaste;
    clipboard->ReadText(
        buffer, std::nullopt,
        base::BindOnce(&WindowsWindow::FinishPasteAsNewTab, weak, key, selected,
                       key.scope == 0 ? Sidebar().space_id : std::string(),
                       document, clipboard->GetSequenceNumber(buffer)));
    return true;
  }
  if (*kind == "copyFormattedLink" &&
      (command == "copyMarkdown" || command == "copyQuote")) {
    const auto* address = plan->FindString("address");
    if (!address || value->empty() ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) || !page || !frame ||
        page->GetPrimaryMainFrame() != document.AsRenderFrameHostIfValid() ||
        ShortcutPage(key).get() != page.get() || !weak ||
        !page->GetVisibleURL().is_valid() ||
        page->GetVisibleURL() != GURL(*address) ||
        page->GetLastCommittedURL() != page->GetVisibleURL() ||
        page->GetBrowserContext()->IsOffTheRecord() != (key.scope == 1))
      return false;
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteText(base::UTF8ToUTF16(*value));
    if (!weak)
      return true;
    if (key.scope == 1) {
      // The private owner presents its own confirmation without passing
      // private link text to the regular window.
      ui->perform_ui(key, command.c_str());
    } else if (show_pinned_toast_) {
      show_pinned_toast_(host_, PresentationContext(),
                         command == "copyMarkdown" ? L"Link copied as Markdown"
                                                   : L"Link copied as quote",
                         PinnedToastSymbol::kLink);
    }
    return true;
  }
  if (*kind == "tabAction" &&
      (command == "muteTab" || command == "replacePin")) {
    if (!page || !frame || selected.empty() || (flags & 1) || library != -1 ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) ||
        ShortcutPage(key).get() != page.get() || !weak || !page ||
        page->GetPrimaryMainFrame() != document.AsRenderFrameHostIfValid())
      return false;
    if (command == "muteTab")
      return ToggleSelectedTabMute(key, *page, selected);
    if (key.scope != 0)
      return false;
    const auto* address = plan->FindString("address");
    const auto target = CurrentPinnedPageActionTarget();
    if (!weak || !address || !target || !page ||
        target->page.get() != page.get() ||
        target->url != page->GetVisibleURL() || target->url != GURL(*address))
      return false;
    return ReplaceSelectedPin(selected, target->url);
  }
  if (*kind == "tabAction" && command == "pinTab" && key.scope == 0) {
    const auto row =
        std::ranges::find_if(pinned_sidebar_.targets, [&](const auto& row) {
          return row.first == *id ||
                 (row.second.page &&
                  SidebarPageTabID(row.second.page.get()) == *id);
        });
    if (row == pinned_sidebar_.targets.end())
      return false;
    const auto ticket =
        PreparePinnedPin(host_, row->first.c_str(), row->second.ticket);
    return ticket && CommitPinnedPin(host_, ticket);
  }
  if (*kind == "tabAction" && command == "resetPin" && key.scope == 0 && page) {
    RunSidebarPinAction(page, Sidebar().space_id, SidebarPinAction::kReset);
    return true;
  }
  if (*kind == "tabAction" && command == "duplicateTab" && key.scope == 0) {
    const auto row =
        std::ranges::find_if(pinned_sidebar_.targets,
                             [&](const auto& row) { return row.first == *id; });
    return row != pinned_sidebar_.targets.end() &&
           RunPinnedDuplicateTab(host_, row->first.c_str(), row->second.ticket,
                                 PinnedDuplicateTabAction::kDuplicate);
  }
  if (*kind == "reader" && command == "reader" && key.scope == 0) {
    const auto target = CurrentPinnedPageActionTarget();
    return target && page && target->page.get() == page.get() &&
           base::EqualsCaseInsensitiveASCII(*id, selected) && frame &&
           frame == document.AsRenderFrameHostIfValid() &&
           RequestReader(*target, true);
  }
  if (*kind == "developerMode" && command == "developerMode" &&
      key.scope == 0) {
    if (!page || !frame || pinned_quick_view_surface_ || pinned_library_ ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) ||
        !DeveloperPageReady(*page) ||
        frame != document.AsRenderFrameHostIfValid() ||
        ShortcutPage(key).get() != page.get())
      return false;
    page->SetUserData(
        &kDeveloperOverrideKey,
        std::make_unique<DeveloperOverride>(!DeveloperEnabled(*page)));
    Update();
    return true;
  }
  if (*kind == "clearArchive" && command == "clearArchive" && key.scope == 0)
    return ConfirmClearArchive();
  if (*kind == "resetPins" && key.scope == 0)
    return ConfirmSpaceAction(Sidebar().space_id, true);
  if (*kind == "clearTabs" && key.scope == 0 && pinned_sidebar_.clear_ticket) {
    RunPinnedSidebarAction(PinnedSidebarAction::kClear,
                           pinned_sidebar_.clear_ticket);
    return true;
  }
  if (*kind == "pageAction") {
    if (!page || !frame ||
        page->GetPrimaryMainFrame() != document.AsRenderFrameHostIfValid() ||
        ShortcutPage(key).get() != page.get())
      return false;
    if (command == "back" && key.scope == 0) {
      if (!CanGoBack(page.get()))
        return false;
      Run(Command::kBack);
      return true;
    }
    if (command == "reload" && key.scope == 0)
      return ReloadPinnedSelectedPage(page.get());
    if (command == "developerTools" && key.scope == 0)
      return HandlePinnedInspectorShortcut(page.get(), true);
    return windows::PerformShortcutPageAction(*page, command);
  }
  return ui->perform_ui(key, command.c_str());
}
static bool IsBrowserShortcutEditing(const std::string& command) {
  return command == "undo" || command == "redo" || command == "cut" ||
         command == "copy" || command == "paste" ||
         command == "pasteMatchingStyle" || command == "selectAll";
}
bool PreTranslateBrowserShortcut(const CHROME_MSG& message) {
  auto native = message;
  return PreTranslateBrowserShortcut(*ChromeToWindowsType(&native));
}
bool PreTranslateBrowserShortcut(const MSG& message) {
  if (message.message == WM_KILLFOCUS ||
      (message.message == WM_ACTIVATE && LOWORD(message.wParam) == WA_INACTIVE))
    shortcut_composing_ = false;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto route = CurrentShortcutRoute();
  if (!weak || !route || pinned_recent_)
    return false;
  if (message.hwnd != route->window && !IsChild(route->window, message.hwnd))
    return false;
  if (message.message == WM_IME_STARTCOMPOSITION)
    shortcut_composing_ = true;
  if (message.message == WM_IME_ENDCOMPOSITION)
    shortcut_composing_ = false;
  if ((message.message != WM_KEYDOWN && message.message != WM_SYSKEYDOWN) ||
      shortcut_composing_ || RecentTabsComposition(route->scope == 1) ||
      ((GetKeyState(VK_RMENU) & 0x8000) && (GetKeyState(VK_CONTROL) & 0x8000)))
    return false;
  const int32_t scope = route->scope == 4   ? 0
                        : route->scope == 6 ? 1
                        : route->scope == 7 ? 0
                                            : route->scope;
  const auto effective = BrowserShortcuts(scope);
  if (!effective || !weak)
    return false;
  const bool native_cancel =
      message.wParam == VK_ESCAPE && windows::ShortcutModifiers() == 0;
  for (const auto& binding : *effective) {
    if ((route->scope == 6 ||
         (route->scope == 7 && !IsQuickViewTabShortcut(binding.command))) &&
        binding.command != "quit")
      continue;
    if (!MatchesDesktopShortcut(base::UTF8ToUTF16(binding.key),
                                binding.modifiers, message))
      continue;
    // A docked frontend shares the browser HWND. Keep editor commands
    // inside it and close the inspector before the inspected tab.
    if (auto* tools = FocusedDockedTools()) {
      if (IsBrowserShortcutEditing(binding.command) ||
          binding.command == "dismissFeature" || binding.command == "find")
        return false;
      if (binding.command == "closeTab" ||
          binding.command == "developerTools") {
        if (!(message.lParam & (1L << 30)))
          CloseDockedTools(tools);
        return true;
      }
    }
    if (!(message.lParam & (1L << 30)) ||
        IsBrowserShortcutEditing(binding.command) ||
        binding.command == "zoomIn" || binding.command == "zoomOut")
      if (!RunBrowserShortcut(*route, binding.command) && native_cancel)
        return false;
    return true;
  }
  // Escape still belongs to native menus and dialogs when no browser action
  // handles it.
  if (native_cancel)
    return false;
  const auto defaults = BrowserShortcuts(scope + 4);
  if (!defaults || !weak)
    return false;
  return std::ranges::any_of(*defaults, [&](const auto& binding) {
    if ((route->scope == 6 ||
         (route->scope == 7 && !IsQuickViewTabShortcut(binding.command))) &&
        binding.command != "quit")
      return false;
    return MatchesDesktopShortcut(base::UTF8ToUTF16(binding.key),
                                  binding.modifiers, message);
  });
}
