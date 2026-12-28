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
      RefreshAllShortcutRoutes();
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
      owner->RefreshAllShortcutRoutes();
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
void RefreshAllShortcutRoutes() {
  // Refreshing WinUI can retire another window. Walk a weak snapshot.
  const auto source = weak_factory_.GetWeakPtr();
  for (const auto& owner : RegularWindowOwners()) {
    if (!owner)
      continue;
    auto* window = static_cast<WindowsWindow*>(owner.get());
    window->RefreshShortcutRouting();
    if (owner && window != source.get() &&
        window->pinned_settings_shortcut_icon_)
      window->pinned_settings_shortcut_icon_->refresh_shortcuts(
          window->host_, window->PinnedSettingsContext());
  }
}
void RefreshShortcutRouting() {
  if (!pinned_settings_shortcut_icon_ || !SupportsBrowserShortcuts())
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  if (IsPinnedRegularOwner()) {
    const bool bound = pinned_settings_shortcut_icon_->bind_route(
        {host_, nullptr, PinnedSettingsContext(), 0, 0});
    if (!weak)
      return;
    shortcut_regular_bound_ = bound;
    if (bound)
      RefreshDeveloperMenu({host_, nullptr, PinnedSettingsContext(), 0, 0});
    if (!weak)
      return;
    if (bound)
      RefreshShortcutLabels({host_, nullptr, PinnedSettingsContext(), 0, 0}, 0);
    if (!weak)
      return;
  }
  if (private_key_.window && private_page_ && private_tab_context_ &&
      private_session_ && private_session_->shortcut_intent) {
    const bool bound = pinned_settings_shortcut_icon_->bind_route(
        {private_key_.window, host_, private_tab_context_.get(),
         private_key_.generation, 1});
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
  static_assert(names.size() == kSplitShortcutActions.size());
  const auto selected = Sidebar().selected_tab_id;
  const auto ticket = PreparePinnedSplit(host_, selected.c_str(), 0,
                                         kSplitShortcutActions[index], "");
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

#include "open_file.h"

void CancelArchiveDecision() {
  const auto token = std::exchange(archive_confirmation_, uintptr_t{0});
  if (token && archive_tools_)
    archive_tools_->cancel(reinterpret_cast<void*>(token));
}

bool CanClearArchive() const {
  return archive_tools_ && show_prompt_ && !archive_confirmation_ &&
         !ApplicationQuitPending() && !WindowClosePending() &&
         !native_spaces_.open && !native_spaces_.busy && !command_open_ &&
         !pinned_recent_ && !web_prompt_.id() && !RegularRestoreBusy() &&
         CanUsePinnedLibrary() &&
         (!pinned_library_ ||
          (pinned_library_->section == LibrarySection::kArchive &&
           !pinned_library_->restore && PinnedLibraryCurrent()));
}

// While a native profile is sealing, Core may still hold its grant. Never
// display or confirm a projection wider than the native owner's access.
bool ArchiveProfilesAccessible(
    const std::vector<PinnedArchiveRow>& rows) const {
  std::set<std::string> checked;
  for (const auto& row : rows) {
    if (checked.insert(row.profile).second &&
        !IsWorkspaceProfileAccessible(row.profile))
      return false;
  }
  return true;
}

static bool ClearArchiveMenu(void* context, bool activate) {
  auto* owner = PresentationWindow(FindPresentation(context));
  if (!owner || !owner->CanClearArchive())
    return false;
  if (activate)
    return owner->RunBrowserShortcut(owner->RegularApplicationQuitSource(),
                                     "clearArchive");
  const auto rows = owner->PinnedArchiveRows({});
  return rows && !rows->empty() &&
         owner->IsWorkspaceSpaceAccessible(owner->Sidebar().space_id) &&
         owner->ArchiveProfilesAccessible(*rows);
}

struct ArchiveDecision {
  base::WeakPtr<WindowsWindow> owner;
  ShortcutRouteKey route;
  std::string space;
  uint64_t library;
  std::vector<PinnedArchiveRow> rows;
};

void FinishClearArchive(const ArchiveDecision& decision) {
  const auto weak = decision.owner;
  if (!CanClearArchive() || CurrentShortcutRoute() != decision.route || !weak ||
      (pinned_library_ ? pinned_library_->generation : 0) != decision.library ||
      Sidebar().space_id != decision.space || !weak ||
      !IsWorkspaceSpaceAccessible(decision.space))
    return;
  // Read the fresh revision *before* comparing the full unfiltered projection.
  // The transaction refuses any later revision or owner change.
  const auto snapshot = ReadSpacesManager();
  if (!weak)
    return;
  const auto current = PinnedArchiveRows({});
  if (!weak)
    return;
  if (!snapshot || !current || !ArchiveProfilesAccessible(*current) ||
      !std::ranges::equal(*current, decision.rows,
                          [](const auto& a, const auto& b) {
                            return a.id == b.id && a.profile == b.profile &&
                                   a.closed == b.closed && a.title == b.title &&
                                   a.host == b.host && a.enabled == b.enabled;
                          })) {
    ShowRegularWindowWarning(u"Clear Archived Tabs",
                             u"The archive changed. Review it and try again.");
    return;
  }
  const auto result = ApplySpacesManager(*snapshot, AVEN_SPACES_CLEAR_ARCHIVE,
                                         decision.space, {}, {}, {});
  if (!weak)
    return;
  if (!result.second.empty() || result.first.empty()) {
    ShowRegularWindowWarning(
        u"Clear Archived Tabs",
        u"Could not clear archived tabs. Please try again.");
    return;
  }
  for (const auto& owner : RegularWindowOwners()) {
    auto* window = owner ? static_cast<WindowsWindow*>(owner.get()) : nullptr;
    if (!window || !window->pinned_library_ ||
        window->pinned_library_->section != LibrarySection::kArchive)
      continue;
    auto& state = *window->pinned_library_;
    state.restore = 0;
    state.archive_status.clear();
    state.archive_dirty = true;
    window->UpdatePinnedLibrary();
  }
  if (weak && !pinned_library_ && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(),
                       L"0 archived tabs remaining in unlocked profiles",
                       PinnedToastSymbol::kPage);
}

bool ConfirmClearArchive(ShortcutRouteKey key) {
  if (!CanClearArchive() || key != RegularApplicationQuitSource() ||
      GetForegroundWindow() != host_)
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  auto rows = PinnedArchiveRows({});
  if (!weak || !rows || rows->empty() || !ArchiveProfilesAccessible(*rows))
    return false;
  const auto space = Sidebar().space_id;
  if (!weak || space.empty() || !IsWorkspaceSpaceAccessible(space))
    return false;
  const auto count = rows->size();
  auto pending = std::make_unique<ArchiveDecision>(ArchiveDecision{
      weak, key, space, pinned_library_ ? pinned_library_->generation : 0,
      std::move(*rows)});
  const auto message =
      L"Remove " + std::to_wstring(count) +
      (count == 1 ? L" archived tab and its saved navigation"
                  : L" archived tabs and their saved navigation") +
      L" from all unlocked profiles? Locked profiles, open tabs, "
      L"pins and downloaded files will stay.";
  const auto token = reinterpret_cast<uintptr_t>(pending.get());
  archive_confirmation_ = token;
  if (!show_prompt_(
          key, PromptKind::kDestructive, L"Clear archived tabs?",
          message.data(), message.size(), nullptr, nullptr, 0, L"Clear Archive",
          L"Cancel", false, pending.get(),
          +[](void* token, bool approved, const wchar_t*, size_t, bool) {
            std::unique_ptr<ArchiveDecision> decision(
                static_cast<ArchiveDecision*>(token));
            if (auto owner = decision->owner;
                owner && owner->archive_confirmation_ ==
                             reinterpret_cast<uintptr_t>(token)) {
              owner->archive_confirmation_ = 0;
              if (approved)
                owner->FinishClearArchive(*decision);
            }
          })) {
    if (weak && archive_confirmation_ == token)
      archive_confirmation_ = 0;
    return false;
  }
  pending.release();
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
  if (input.empty() || input.size() > 32768 || input.contains(u'\0') ||
      ui::Clipboard::GetForCurrentThread()->GetSequenceNumber(
          ui::ClipboardBuffer::kCopyPaste) != sequence)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto current = [&] {
    if (!weak || ApplicationQuitPending() ||
        CurrentShortcutRoute() != std::optional(key) || !weak ||
        !pinned_settings_shortcut_icon_ ||
        !pinned_settings_shortcut_icon_->can_route(key, "pasteAsTab") ||
        !weak || CurrentShortcutRoute() != std::optional(key) || !weak ||
        ShortcutSelected(key) != selected || !weak)
      return false;
    if (key.scope == 0) {
      if (command_open_ || pinned_library_ || Sidebar().space_id != space)
        return false;
    } else if (key.scope != 1 || !private_page_ ||
               private_page_->ShortcutCommandOpen() ||
               (private_media_ && private_media_->open)) {
      return false;
    }
    if (ui::Clipboard::GetForCurrentThread()->GetSequenceNumber(
            ui::ClipboardBuffer::kCopyPaste) != sequence)
      return false;
    const auto page = ShortcutPage(key);
    if (selected.empty())
      return !page;
    return page && !page->GetController().GetPendingEntry() &&
           page->GetPrimaryMainFrame() &&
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

// Only a message taken directly from the native input queue can authorize
// sidebar focus. Capture the original document before calling into WinUI.
struct SidebarReloadInput {
  ShortcutRouteKey route;
  HWND input;
  uint64_t generation;
  std::string space;
  std::string tab;
  content::WeakDocumentPtr document;
};

bool CaptureReloadInput(ShortcutRouteKey key,
                        HWND input,
                        std::optional<SidebarReloadInput>& sidebar) {
  const HWND viewport =
      renderer_ ? views::HWNDForWidget(renderer_.get()) : nullptr;
  if (key.scope != 0 || !input || !viewport ||
      GetParent(viewport) != key.window)
    return false;
  if (input == viewport || IsChild(viewport, input))
    return true;

  if (input != GetFocus() || !can_reload_sidebar_ || !active())
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto generation = ShortcutGeneration();
  const auto page = active()->GetWeakPtr();
  auto* frame = page->GetPrimaryMainFrame();
  if (!frame || !frame->IsRenderFrameLive() ||
      page->GetController().GetPendingEntry())
    return false;
  const auto document = frame->GetWeakDocumentPtr();
  const auto state = Sidebar();
  if (!weak || !page || page.get() != active() ||
      document.AsRenderFrameHostIfValid() != page->GetPrimaryMainFrame() ||
      state.space_id.empty() || state.selected_tab_id.empty() ||
      !can_reload_sidebar_)
    return false;
  sidebar = SidebarReloadInput{
      key, input, generation, state.space_id, state.selected_tab_id, document};
  return can_reload_sidebar_(key, input) && weak;
}

bool SidebarReloadCurrent(const SidebarReloadInput& source) {
  const auto weak = weak_factory_.GetWeakPtr();
  if (!can_reload_sidebar_ ||
      !can_reload_sidebar_(source.route, source.input) || !weak ||
      CurrentShortcutRoute() != std::optional(source.route) || !weak)
    return false;
  const auto state = Sidebar();
  if (!weak || state.space_id != source.space ||
      state.selected_tab_id != source.tab)
    return false;
  const auto page = ShortcutPage(source.route);
  auto* frame = source.document.AsRenderFrameHostIfValid();
  return weak && page && frame && frame == page->GetPrimaryMainFrame() &&
         frame->IsRenderFrameLive() &&
         !page->GetController().GetPendingEntry() && !pinned_library_ &&
         !pinned_recent_ && !ApplicationQuitPending() && !shortcut_composing_ &&
         !RecentTabsComposition(false) && !ShortcutRecording() &&
         ShortcutGeneration() == source.generation &&
         GetFocus() == source.input;
}

// This route is available only to the native input queue. The WinUI owner
// verifies the popup class and the focused editor before a binding can run.
std::optional<ShortcutRouteKey> EditorPopupShortcutRoute(HWND input) {
  if (!input || input != GetFocus() || input == host_ ||
      IsChild(host_, input) || GetAncestor(input, GA_ROOTOWNER) != host_ ||
      !shortcut_regular_bound_ || !pinned_space_editor_bound_ ||
      !pinned_settings_shortcut_icon_ || !IsPinnedRegularOwner())
    return std::nullopt;
  return ShortcutRouteKey{host_, input, PinnedSettingsContext(), 0, 0};
}

// Only restore a renderer that owned the shortcut. A focused sidebar or
// Manager control keeps WinUI's normal dialog focus return.
base::OnceClosure CaptureSpacePinResetFocus() {
  const auto route = RegularApplicationQuitSource();
  const auto page = ShortcutPage(route);
  if (!page || !can_use_page_history_ || !ShortcutPageHasFocus(route, *page))
    return base::DoNothing();
  const HWND viewport = views::HWNDForWidget(renderer_.get());
  const auto target =
      CapturePinnedRendererFocusTarget(*page, viewport, GetFocus());
  if (!target)
    return base::DoNothing();
  return base::BindOnce(
      [](base::WeakPtr<WindowsWindow> window, ShortcutRouteKey route,
         base::WeakPtr<content::WebContents> page, HWND viewport,
         PinnedRendererFocusTarget target) {
        if (!window || !page)
          return;
        // An unload decision can retire the page or change the selection.
        // Recheck before the handoff and after any native focus callbacks.
        auto current = base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey route,
               base::WeakPtr<content::WebContents> page, HWND viewport,
               const PinnedRendererFocusTarget& target, uint64_t input,
               HWND origin) {
              const HWND focus = GetFocus();
              return owner && !GetCapture() &&
                     owner->CurrentShortcutRoute() == route && owner &&
                     owner->pinned_split_input_ == input &&
                     (focus == origin || focus == viewport ||
                      focus == target.hwnd) &&
                     owner->can_use_page_history_ && page &&
                     owner->ShortcutPage(route).get() == page.get() && owner &&
                     page && !page->GetController().GetPendingEntry() &&
                     owner->MatchesPinnedRendererFocusTarget(target, *page,
                                                             viewport);
            },
            window, route, page, viewport, target, window->pinned_split_input_,
            GetFocus());
        if (!current.Run())
          return;
        if (window->split_layout_) {
          window->FocusPinnedSplitAfterCommand();
          return;
        }
        window->QueuePinnedPageFocus(
            *page, std::move(target), std::nullopt, std::nullopt, false,
            window->IsRegularChild(), std::move(current));
      },
      weak_factory_.GetWeakPtr(), route, page, viewport, *target);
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
  if (row == column->rows.end() || !(row->flags & AVEN_WORKSPACE_SELECTED) ||
      !(row->flags & AVEN_WORKSPACE_REPLACE_PINNED_URL) ||
      GURL(row->url) != address || !CanUseManagerPage(*row))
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

bool RunBrowserShortcut(ShortcutRouteKey key,
                        const std::string& command,
                        uint64_t share_token = 0,
                        const MSG* native_input = nullptr) {
  if (WebsiteFullscreen::ExitCommand(key, command))
    return true;
  if (ApplicationQuitPending() || archive_confirmation_ ||
      (key.scope == 0 && native_spaces_.pin_reset))
    return false;
  const bool editor_popup = key.scope == 0 && key.parent;
  if (editor_popup &&
      (!native_input || key.parent != native_input->hwnd || command == "quit"))
    return false;
  if (command == "quit")
    return RequestScopedApplicationQuit(key);
  if (key.scope == 7)
    return RunQuickViewTabShortcut(key, command);
  const auto weak = weak_factory_.GetWeakPtr();
  std::optional<SidebarReloadInput> sidebar_reload;
  if (native_input && command == "reload" && key.scope == 0 &&
      !CaptureReloadInput(key, native_input->hwnd, sidebar_reload))
    return false;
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
  // The effective binding has already been resolved, including remaps.
  // Downloads owns these commands even if the preview is loading or the
  // row has no PDF controls. Never fall through to the mounted page.
  if (library == 0 &&
      (command == "zoomIn" || command == "zoomOut" || command == "resetZoom" ||
       command == "printPage" || command == "savePage")) {
    return !(flags & 1) && !editor_popup &&
           ui->perform_ui(key, command.c_str());
  }
  const auto json = key.scope == 1 ? private_session_->shortcut_intent.Run(
                                         command, selected, flags, library)
                                   : BrowserShortcutIntentJSON(
                                         command, selected, flags, library);
  const auto plan =
      json ? base::JSONReader::ReadDict(*json, base::JSON_PARSE_RFC)
           : std::nullopt;
  if (!weak || !plan)
    return false;
  const auto current = editor_popup ? EditorPopupShortcutRoute(key.parent)
                                    : CurrentShortcutRoute();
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
  if (editor_popup &&
      (*kind != "selectSpace" || !pinned_settings_shortcut_icon_ ||
       !pinned_settings_shortcut_icon_->can_route(key, command.c_str()) ||
       !weak))
    return false;
  if (sidebar_reload || (key.scope == 1 && command == "reload")) {
    const auto* planned = plan->FindString("command");
    if (!planned || *planned != command || *kind != "pageAction" ||
        (flags & 1) || library != -1)
      return false;
  }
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
  if (*kind == "openFile" && command == "openFile" && key.scope == 0) {
    return base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&WindowsWindow::PickLocalFile, weak, key,
                                  selected, *id, *value));
  }
  if (*kind == "sharePage" && command == "sharePage") {
    const auto* address = plan->FindString("address");
    if (key.scope != 0 || !page || !frame || !address || (flags & 1) ||
        library != -1 || !base::EqualsCaseInsensitiveASCII(*id, selected))
      return false;
    const auto target = CurrentPinnedPanelTarget();
    if (!weak || !target || !page || target->page.get() != page.get() ||
        frame != document.AsRenderFrameHostIfValid() ||
        target->url != GURL(*address) ||
        (share_token &&
         (toolbar_tools_.token != share_token || !toolbar_tools_.target ||
          !SamePinnedPageActionTarget(*toolbar_tools_.target, *target))))
      return false;
    CommitPageTool(*target, PageAction::kShare, host_, false, {});
    return true;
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
    const auto target = key.scope == 1 ? CurrentPrivatePageActionTarget()
                                       : CurrentPinnedPanelTarget();
    if (!weak || !target || !address || value->empty() ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) || !page || !frame ||
        target->page.get() != page.get() ||
        frame != document.AsRenderFrameHostIfValid() ||
        target->url != GURL(*address) ||
        page->GetBrowserContext()->IsOffTheRecord() != (key.scope == 1))
      return false;
    if (key.scope == 1)
      MarkNativePrivateClipboard();
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteText(base::UTF8ToUTF16(*value));
    if (!weak)
      return true;
    if (key.scope == 1) {
      // The private owner presents its own confirmation without passing
      // private link text to the regular window.
      MarkNativePrivateClipboard();
      if (weak && CurrentShortcutRoute() == std::optional(key) && weak)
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
    if (command == "muteTab") {
      if (key.scope == 1) {
        page->SetAudioMuted(!page->IsAudioMuted());
        return true;
      }
      return key.scope == 0 &&
             SetRegularPageMuted(page.get(), !page->IsAudioMuted());
    }
    if (key.scope != 0)
      return false;
    const auto* address = plan->FindString("address");
    const auto target = CurrentPinnedPanelTarget();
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
        std::ranges::find_if(pinned_sidebar_.targets, [&](const auto& row) {
          return row.second.split_tab.empty() ? row.first == *id
                                              : row.second.split_tab == *id;
        });
    return row != pinned_sidebar_.targets.end() &&
           RunPinnedDuplicateTab(host_, row->first.c_str(), row->second.ticket,
                                 PinnedDuplicateTabAction::kDuplicate);
  }
  if (*kind == "reader" && command == "reader" &&
      (key.scope == 0 || key.scope == 1)) {
    const bool is_private = key.scope == 1;
    const auto target = ReaderTarget(is_private);
    if (!target || !page || !frame || target->page.get() != page.get() ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) ||
        frame != document.AsRenderFrameHostIfValid() ||
        frame != target->document.AsRenderFrameHostIfValid())
      return false;
    return ToggleReader(*target, is_private, /*shortcut=*/true);
  }
  if (*kind == "developerMode" && command == "developerMode" &&
      key.scope == 0) {
    if (!page || !frame || !DeveloperActionsAvailable() ||
        !base::EqualsCaseInsensitiveASCII(*id, selected) ||
        frame != document.AsRenderFrameHostIfValid() ||
        ShortcutPage(key).get() != page.get() || !weak || !page ||
        !DeveloperPageReady(*page) ||
        (split_layout_ && !SelectedSplitPaneMounted(page.get())))
      return false;
    const int mode = EffectiveDeveloperMode(*page);
    if (mode < 0)
      return false;
    page->SetUserData(&kDeveloperOverrideKey,
                      std::make_unique<DeveloperOverride>(mode == 0));
    Update();
    return true;
  }
  if (*kind == "clearArchive" && command == "clearArchive" && key.scope == 0)
    return ConfirmClearArchive(key);
  if (*kind == "resetPins" && command == "resetSpacePins" && key.scope == 0) {
    const auto space = Sidebar().space_id;
    return weak && !space.empty() &&
           base::EqualsCaseInsensitiveASCII(*id, space) &&
           ConfirmResetSpacePins(space);
  }
  if (*kind == "clearTabs" && key.scope == 0 && pinned_sidebar_.clear_ticket) {
    RunPinnedSidebarAction(PinnedSidebarAction::kClear,
                           pinned_sidebar_.clear_ticket);
    return true;
  }
  if (*kind == "pageAction") {
    if (!page || !frame ||
        page->GetPrimaryMainFrame() != document.AsRenderFrameHostIfValid() ||
        ShortcutPage(key).get() != page.get() || !weak || !page)
      return false;
    if (command == "reload" && key.scope == 1 &&
        (frame != document.AsRenderFrameHostIfValid() ||
         page->GetPrimaryMainFrame() != frame ||
         page->GetController().GetPendingEntry()))
      return false;
    if ((command == "savePage" || command == "printPage") &&
        ((flags & 1) || library != -1 ||
         frame != document.AsRenderFrameHostIfValid()))
      return false;
    if (command == "back" && key.scope == 0) {
      if (!CanGoBack(page.get()))
        return false;
      Run(Command::kBack);
      return true;
    }
    if (command == "reload" && key.scope == 0)
      return ReloadPinnedSelectedPage(
          page.get(), sidebar_reload ? &*sidebar_reload : nullptr);
    if (key.scope == 0 &&
        (command == "viewSource" || command == "developerTools" ||
         command == "console" || command == "inspectElements")) {
      if (!DeveloperActionsAvailable() ||
          (split_layout_ && !SelectedSplitPaneMounted(page.get())) ||
          !CanInspectPinnedPage(page.get()))
        return false;
      if (command == "developerTools") {
        auto* tools =
            DevToolsWindow::GetInstanceForInspectedWebContents(page.get());
        if (tools && tools->IsDocked()) {
          CloseDockedTools(tools);
          return true;
        }
        if (!split_layout_)
          return HandlePinnedInspectorShortcut(page.get(), true);
      }
    }
    return windows::PerformShortcutPageAction(*page, command);
  }
  return ui->perform_ui(key, command.c_str());
}
static bool IsBrowserShortcutEditing(const std::string& command) {
  return command == "undo" || command == "redo" || command == "cut" ||
         command == "copy" || command == "paste" ||
         command == "pasteMatchingStyle" || command == "selectAll";
}
// A dock shares its browser HWND. Consume editing shortcuts after one
// Chromium action, including remapped Paste. Never read the clipboard here.
std::optional<bool> DispatchDockShortcut(ShortcutRouteKey key,
                                         const std::string& command,
                                         bool repeat) {
  if (key.scope != 0 || key.parent)
    return std::nullopt;
  const auto dock = FocusedDockedTools();
  if (!dock)
    return std::nullopt;
  if (command == "find" || command == "dismissFeature")
    return false;
  const bool close = command == "closeTab" || command == "developerTools";
  if (!close && !IsBrowserShortcutEditing(command))
    return std::nullopt;
  const auto weak = weak_factory_.GetWeakPtr();
  auto* tools = *dock;
  if (!tools || !pinned_settings_shortcut_icon_ ||
      !pinned_settings_shortcut_icon_->can_route(key, command.c_str()) ||
      !weak || FocusedDockedTools() != dock)
    return true;
  if (close) {
    if (!repeat)
      CloseDockedTools(tools);
  } else if (!repeat ||
             (command != "paste" && command != "pasteMatchingStyle")) {
    windows::PerformShortcutPageAction(*tools->GetDevToolsWebContents(),
                                       command);
  }
  return true;
}
bool PreTranslateBrowserShortcut(const CHROME_MSG& message) {
  auto native = message;
  return PreTranslateBrowserShortcut(*ChromeToWindowsType(&native),
                                     /*from_renderer=*/true);
}
bool PreTranslateBrowserShortcut(const MSG& message,
                                 bool from_renderer = false) {
  if (message.message == WM_KILLFOCUS ||
      (message.message == WM_ACTIVATE && LOWORD(message.wParam) == WA_INACTIVE))
    shortcut_composing_ = false;
  const auto weak = weak_factory_.GetWeakPtr();
  auto route = CurrentShortcutRoute();
  if (!weak || pinned_recent_)
    return false;
  const bool editor_popup = !route || (message.hwnd != route->window &&
                                       !IsChild(route->window, message.hwnd));
  if (editor_popup) {
    if (from_renderer || (route && route->scope != 0) ||
        (message.message != WM_KEYDOWN && message.message != WM_SYSKEYDOWN))
      return false;
    route = EditorPopupShortcutRoute(message.hwnd);
    if (!weak || !route)
      return false;
  }
  if (message.message == WM_IME_STARTCOMPOSITION)
    shortcut_composing_ = true;
  if (message.message == WM_IME_ENDCOMPOSITION)
    shortcut_composing_ = false;
  if ((message.message != WM_KEYDOWN && message.message != WM_SYSKEYDOWN) ||
      shortcut_composing_ || RecentTabsComposition(route->scope == 1) ||
      ((GetKeyState(VK_RMENU) & 0x8000) && (GetKeyState(VK_CONTROL) & 0x8000)))
    return false;
  // A mounted command editor has first refusal before the same digit is
  // consumed by a tab shortcut, a custom binding or a retired default.
  if (!from_renderer && route->scope == 0 && message.wParam >= '1' &&
      message.wParam <= '5' &&
      windows::ShortcutModifiers() == windows::kShortcutControl &&
      command_presentation_bound_ && command_presentation_api_ &&
      command_presentation_api_->version >= 4 && CanUseCommandPresentation()) {
    if (command_presentation_api_->frequent_shortcut(
            host_, PinnedSettingsContext(), command_presentation_.ticket(),
            static_cast<uint32_t>(message.wParam),
            (message.lParam & (1L << 30)) != 0))
      return true;
    if (!weak)
      return false;
  }
  const int32_t scope = route->scope == 4   ? 0
                        : route->scope == 6 ? 1
                        : route->scope == 7 ? 0
                                            : route->scope;
  const auto generation = ShortcutGeneration();
  const auto effective = BrowserShortcuts(scope);
  if (!effective || !weak || generation != ShortcutGeneration())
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
    if (editor_popup && (!pinned_settings_shortcut_icon_ ||
                         !pinned_settings_shortcut_icon_->can_route(
                             *route, binding.command.c_str()) ||
                         !weak))
      return false;
    // The fullscreen cue blocks normal WinUI shortcut admission. Keep the
    // effective editing bindings on the focused document, including remaps.
    if (IsBrowserShortcutEditing(binding.command) &&
        WebsiteFullscreen::IsCurrent(*route)) {
      if (ApplicationQuitPending() || archive_confirmation_ ||
          (route->scope == 0 && native_spaces_.pin_reset))
        return true;
      const auto page = ShortcutPage(*route);
      if (weak && page && GetForegroundWindow() == route->window &&
          IsWindowEnabled(route->window) &&
          WebsiteFullscreen::IsCurrent(*route, page.get()) &&
          ShortcutPageHasFocus(*route, *page))
        windows::PerformShortcutPageAction(*page, binding.command);
      return true;
    }
    if (const auto dock = DispatchDockShortcut(*route, binding.command,
                                               message.lParam & (1L << 30)))
      return *dock;
    if (!(message.lParam & (1L << 30)) ||
        IsBrowserShortcutEditing(binding.command) ||
        binding.command == "zoomIn" || binding.command == "zoomOut")
      if (!RunBrowserShortcut(*route, binding.command, 0,
                              from_renderer ? nullptr : &message) &&
          (native_cancel || binding.command == "reader"))
        return false;
    return true;
  }
  // Escape still belongs to native menus and dialogs when no browser action
  // handles it.
  if (native_cancel || editor_popup)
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
