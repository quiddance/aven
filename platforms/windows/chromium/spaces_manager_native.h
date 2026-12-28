#ifndef AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_NATIVE_H_
#define AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_NATIVE_H_

// Included inside WindowsWindow. The manager owns no selection or Workspace;
// it borrows Core's explicit-Space projection and uses the existing host.
struct NativeSpacesState {
  struct Folder {
    SidebarFolderSnapshot snapshot;
    std::string selected;
    bool started = false;
  };
  std::map<uint64_t, Folder> folders;
  PinnedFolderCallbacks folder_callbacks{};
  std::optional<PinnedLibrarySource> query_source;
  DesktopDownloadIndex::LibrarySelection filter;
  std::optional<SpacesManagerSnapshot> snapshot;
  std::map<std::pair<std::string, std::string>, uint64_t> tickets;
  std::vector<content::WebContents::ScopedIgnoreInputEvents> input;
  std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>> ax;
  std::string editor_space, editor_profile;
  bool editor_commit = false;
  std::optional<SpaceEditorDraft> editor;
  uint64_t serial = 0, opening = 0, editor_ticket = 0, request = 0;
  std::wstring error;
  bool bound = false, open = false, publishing = false, succeeded = false;
  bool selection_bound = false, selection_pending = false;
  uint64_t pin_reset = 0;
  uintptr_t pin_prompt = 0;
  bool busy = false;
  bool reset_unlock = false;
  std::optional<WindowsVaultAvailability> storage;
  std::optional<SpaceAuthentication> authentication;
  std::optional<SpaceChange> change;
  bool remove_request = false;
  bool creating_profile = false;
  struct AuthenticationOptions {
    SpaceAuthentication identity;
    uint64_t serial = 0;
    WindowsVaultAuthenticationOptions value;
    uint64_t observed = 0;
  };
  std::map<std::string, AuthenticationOptions> authentication_options;
  uint64_t authentication_options_serial = 0;
  std::unique_ptr<windows::WindowsPageShare> share;
  uint64_t generation = 0;
  BOOL(WINAPI* unregister_session)(HWND) = nullptr;
  bool session_registered = false;
  HPOWERNOTIFY display_notification = nullptr;
};

bool ReadNativeSpaceAuthentication(const std::string& space,
                                   bool refresh = false) {
  if (refresh)
    native_spaces_.authentication_options.erase(space);
  if (!SupportsSDKPrivateSpaces())
    return false;
  const auto identity = InspectSpaceProtection(space);
  if (!identity)
    return false;
  const auto cached = native_spaces_.authentication_options.find(space);
  if (cached != native_spaces_.authentication_options.end() &&
      cached->second.identity.profile == identity->profile &&
      cached->second.identity.credential == identity->credential &&
      cached->second.identity.method == identity->method)
    return true;
  const auto serial = ++native_spaces_.authentication_options_serial;
  native_spaces_.authentication_options[space] = {*identity, serial, {}};
  ReadWindowsPrivateSpaceAuthentication(
      *identity,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, SpaceAuthentication expected,
             uint64_t serial, WindowsVaultAuthenticationOptions value) {
            if (!owner)
              return;
            auto cached = owner->native_spaces_.authentication_options.find(
                expected.space);
            const auto current = owner->InspectSpaceProtection(expected.space);
            if (cached == owner->native_spaces_.authentication_options.end() ||
                cached->second.serial != serial || !current ||
                current->profile != expected.profile ||
                current->credential != expected.credential ||
                current->method != expected.method)
              return;
            cached->second.value = value;
            cached->second.observed = static_cast<uint64_t>(
                base::Time::Now().InSecondsFSinceUnixEpoch());
            owner->PublishNativeSpaces();
          },
          weak_factory_.GetWeakPtr(), *identity, serial));
  return true;
}

// Two accessible Spaces can use different profiles even while the HWND
// stays active. Re-baseline both transitions before a delayed poll or read.
void SyncClipboardSpace(bool accessible) {
  if (!native_media_.bound || native_clipboard_->active_owner != host_ ||
      native_clipboard_->private_active)
    return;
  auto profile = accessible && !primary_ready_ && !regular_child_ready_
                     ? PinnedLibraryProfileID()
                     : std::string();
  if (profile != native_clipboard_->active_profile)
    native_clipboard_->ActivateRegular(host_, std::move(profile),
                                       NativeClipboardSequence());
}

void UpdateNativeSpaceAccess() {
  if (native_space_access_update_)
    return;
  native_space_access_update_ = true;
  const auto lifetime = weak_factory_.GetWeakPtr();
  base::ScopedClosureRunner updating(base::BindOnce(
      [](base::WeakPtr<WindowsWindow> owner) {
        if (owner)
          owner->native_space_access_update_ = false;
      },
      lifetime));
  std::vector<base::WeakPtr<content::WebContents>> pages;
  for (const auto& page : RetainedWorkspacePages())
    pages.push_back(page->GetWeakPtr());
  for (const auto& page : pages) {
    if (!page)
      continue;
    views::WebView* view = nullptr;
    for (const auto& pane : panes_) {
      if (pane.web && pane.web->web_contents() == page.get())
        view = pane.web;
    }
    UpdateProtectedPageHold(page.get(), view);
    if (!lifetime)
      return;
  }
  std::set<std::string> profiles;
  for (const auto& profile : PinnedLibraryProfiles())
    profiles.insert(profile.id);
  const bool profiles_changed = profiles != native_space_access_profiles_;
  if (profiles_changed) {
    const bool revoked =
        !std::ranges::includes(profiles, native_space_access_profiles_);
    native_space_access_profiles_ = profiles;
    CancelArchiveDecision();
    if (lifetime && revoked)
      CancelSpacePinPrompt();
    if (!lifetime)
      return;
    // A cross-profile archive may contain a revoked profile even when the
    // page underneath belongs to an ordinary Space. Background owners cannot
    // repaint the drawer. Retire it instead of retaining a stale projection.
    if (revoked && pinned_library_ &&
        pinned_library_->section == LibrarySection::kArchive) {
      ClosePinnedLibrary(false);
      if (!lifetime)
        return;
    }
    native_media_.download_batch.reset();
    native_clipboard_->Prune(profiles);
    native_media_exports_->Cleanup(native_clipboard_->entries,
                                   windows::MediaNow());
    std::erase_if(native_media_.downloads, [&](const auto& item) {
      return !item.profile.empty() && !profiles.contains(item.profile);
    });
    std::erase_if(native_media_.files, [&](const auto& item) {
      return !item.profile.empty() && !profiles.contains(item.profile);
    });
    if (native_media_.privacy_preview &&
        !FindNativeMedia(false, native_media_.privacy_preview))
      CloseNativeMediaPreview(false, true);
    if (NativeMediaOpen() &&
        !NativeMediaProfileAccessible(pinned_library_->source.profile)) {
      UpdatePinnedLibrary();
      if (!lifetime)
        return;
    }
    PublishNativeMedia(false);
    if (!lifetime)
      return;
    RefreshRankedCommand();
    if (!lifetime)
      return;
    if (pinned_library_) {
      pinned_library_->profile_tokens.clear();
      pinned_library_->downloads.clear();
      pinned_library_->media_rows.clear();
      pinned_library_->refresh_rows.clear();
      pinned_library_->request = pinned_library_->preview = 0;
      if (pinned_library_->section == LibrarySection::kArchive) {
        pinned_library_->archive_dirty = true;
        UpdatePinnedLibrary();
      } else if (!NativeMediaOpen()) {
        RequestPinnedDownloadHistory();
      }
      if (!lifetime)
        return;
    }
  }
  if (native_spaces_.query_source && !NativeSpacesQueryCurrent()) {
    native_spaces_.query_source.reset();
    native_spaces_.filter = {};
  }
  PinnedGlanceController::UpdateAccessAll(profiles_changed);
  if (!lifetime)
    return;
  UpdateProtectedQuickView();
  if (!lifetime)
    return;
  const bool accessible = IsWorkspaceSpaceAccessible(Sidebar().space_id);
  SyncClipboardSpace(accessible);
  if (!accessible && !native_space_locked_) {
    native_space_locked_ = true;
    CloseNativeMediaPreview(false, true);
    DismissFind(false);
    ClosePinnedPageActions(false);
    ClosePinnedChildDownloads();
    RefreshRankedCommand();
  } else if (accessible) {
    native_space_locked_ = false;
  }
}

std::string EncryptedPrivateParentProfile() const {
  if (!private_session_ || !private_session_->profile)
    return {};
  const auto name = private_session_->profile->GetOriginalProfile()
                        ->GetPath()
                        .BaseName()
                        .AsUTF8Unsafe();
  constexpr std::string_view prefix = "Profile ";
  if (!name.starts_with(prefix))
    return {};
  const auto profile = name.substr(prefix.size());
  const auto expected =
      g_browser_process->profile_manager()->user_data_dir().AppendASCII(
          "Profile " + profile);
  return IsEncryptedPrivateProfile(profile) &&
                 private_session_->profile->GetOriginalProfile()->GetPath() ==
                     expected
             ? profile
             : std::string();
}

void WithdrawPrivateSpaceConsumers(
    const std::string& profile,
    const std::shared_ptr<WindowsVault>& expected_vault) override {
  WithdrawPrivateMediaExports(profile, expected_vault);
}

void ClosePrivateSpaceConsumers(
    const std::set<std::string>& profiles) override {
  // Drop inert live/fading previews before their profile can drain.
  hover_preview_.reset();
  const auto lifetime = weak_factory_.GetWeakPtr();
  for (const auto& profile : profiles)
    RetirePrivateMediaExports(profile);
  UpdateNativeSpaceAccess();
  if (!lifetime)
    return;
  if (profiles.contains(pinned_native_download_state_.profile)) {
    CancelPinnedDownloadFolder();
    if (!lifetime)
      return;
    pinned_native_download_state_ = {};
    ++pinned_download_ticket_;
  }
  if (profiles.contains(pinned_native_search_state_.profile)) {
    pinned_native_search_state_ = {};
    ++pinned_search_ticket_;
  }
  if (pinned_library_ && profiles.contains(pinned_library_->source.profile)) {
    ClosePinnedLibrary(false);
    if (!lifetime)
      return;
  }
  const auto preview = FindNativeMedia(false, native_media_.privacy_preview);
  if (preview && profiles.contains(preview->profile)) {
    CloseNativeMediaPreview(false, true);
    if (!lifetime)
      return;
  }
  native_media_.download_batch.reset();
  if (private_session_ && private_session_->profile &&
      profiles.contains(EncryptedPrivateParentProfile())) {
    const auto key = private_key_;
    RetireNativeMedia(true);
    private_downloads_.reset();
    private_page_.reset();
    if (key.window)
      pinned_private_api_->abort(key);
    if (!lifetime)
      return;
    if (private_key_ == key)
      OnPinnedPrivateClosed(key, false);
    private_session_.reset();
  }
  PinnedGlanceController::SealProfiles(profiles);
  if (lifetime)
    UpdateNativeSpaceAccess();
}

bool NativeSpacesOwner() const {
  return native_spaces_.bound && host_ && !primary_ready_ &&
         !regular_child_ready_ && !pinned_close_queued_ &&
         !pinned_retire_failed_ && !parked_ && IsWindowVisible(host_) &&
         IsWindowEnabled(host_) &&
         (IsRegularChild() ? IsRegularChildOwner(host_)
                           : IsPrimaryOwner(host_));
}
bool NativeSpacesCurrent() const {
  return NativeSpacesOwner() && native_spaces_.open && CanTraversePageFocus();
}
bool CloseSidebarSelection() override {
  return native_spaces_.selection_bound && NativeSpacesOwner() &&
         !native_spaces_.open && !pinned_library_ && !command_open_ &&
         GetForegroundWindow() == host_ &&
         sidebar_selection_api_->close(host_, PinnedLibraryContext());
}
uint64_t NativeSpacesTicket(const std::string& space,
                            const std::string& row = {}) {
  auto& ticket = native_spaces_.tickets[{space, row}];
  if (!ticket && native_spaces_.serial < UINT64_MAX)
    ticket = ++native_spaces_.serial;
  return ticket;
}

template <typename Context>
void BindNativeSpaces(Context* context) {
  if (native_spaces_.bound || !spaces_manager_api_ || !SupportsSpacesManager())
    return;
  native_spaces_.folder_callbacks = {
      kPinnedFolderVersion,
      sizeof(PinnedFolderCallbacks),
      CallbackContext(context),
      [](void* value, HWND owner, const char* folder, uint64_t header,
         void* sink, VisitPinnedFolderRow visitor) {
        auto* window = CallbackWindow<Context>(value);
        return window ? window->QueryNativeSpacesFolder(owner, folder, header,
                                                        sink, visitor)
                      : 0;
      },
      [](void* value, HWND owner, uint64_t token) {
        auto* window = CallbackWindow<Context>(value);
        return window && window->NativeSpacesFolderCurrent(owner, token);
      },
      [](void* value, HWND owner, uint64_t token, const char* member) {
        auto* window = CallbackWindow<Context>(value);
        return window ? window->PrepareNativeSpacesFolder(owner, token, member)
                      : 0;
      },
      [](void* value, HWND owner, uint64_t token) {
        auto* window = CallbackWindow<Context>(value);
        return window && window->CommitNativeSpacesFolder(owner, token);
      },
      [](void* value, HWND owner, uint64_t token, PinnedFolderEdit edit,
         const wchar_t* text) {
        auto* window = CallbackWindow<Context>(value);
        return window ? window->EditNativeSpacesFolder(owner, token, edit, text)
                      : PinnedFolderEditResult::kStale;
      },
      [](void* value, HWND owner, uint64_t token, bool) {
        if (auto* window = CallbackWindow<Context>(value);
            window && owner == window->host_)
          window->native_spaces_.folders.erase(token);
      }};
  native_spaces_.bound = spaces_manager_api_->bind(
      host_, CallbackContext(context),
      [](void* value, const SpacesManagerRequest& request) {
        auto* window = CallbackWindow<Context>(value);
        return window && window->RunNativeSpaces(request);
      },
      [](void* value, uint64_t ticket, const SpaceStyleDisplay& style) {
        auto* window = CallbackWindow<Context>(value);
        return window && window->SaveNativeSpacesStyle(ticket, style);
      });
  if (native_spaces_.bound &&
      (!ObserveNativeSpaceLifecycle() || !EnableSpaceProtection())) {
    spaces_manager_api_->bind(host_, CallbackContext(context), nullptr,
                              nullptr);
    native_spaces_.bound = false;
  }
  if (!native_spaces_.bound) {
    const auto snapshot = ReadSpacesManager();
    if (snapshot &&
        std::ranges::any_of(snapshot->columns, [](const auto& column) {
          return (column.flags & 8) != 0;
        }))
      CloseWindow();
    return;
  }
  if (native_spaces_.bound) {
    if (sidebar_selection_api_ && SupportsSidebarSelection()) {
      native_spaces_.selection_bound = sidebar_selection_api_->bind(
          host_, CallbackContext(context),
          [](void* value, const char* space, const char* active,
             const char* clicked, const char* ordered, const char* selected,
             int32_t modifiers, void* sink, void (*visit)(void*, const char*)) {
            auto* window = CallbackWindow<Context>(value);
            if (!window || !window->native_spaces_.selection_bound || !visit)
              return false;
            const auto result = window->ResolveSidebarSelection(
                space, active, clicked, ordered, selected, modifiers);
            if (!result)
              return false;
            visit(sink, result->c_str());
            return true;
          });
    }
    native_spaces_.share = std::make_unique<windows::WindowsPageShare>(host_);
    ProbeNativeSpaceStorage();
    PublishNativeSpaces();
    const auto current = ReadSpacesManager();
    if (current) {
      const auto selected =
          std::ranges::find_if(current->columns, [](const auto& column) {
            return (column.flags & 1) && (column.flags & 8) &&
                   !(column.flags & 16);
          });
      if (selected != current->columns.end()) {
        const auto profile = selected->profile;
        EnsurePinnedLibraryProfile(
            profile, base::BindOnce(
                         [](base::WeakPtr<WindowsWindow> owner,
                            std::string profile, std::u16string error) {
                           if (owner && owner->NativeSpacesOwner() &&
                               error.empty() &&
                               owner->IsWorkspaceProfileAccessible(profile))
                             owner->RestoreTabs(false);
                         },
                         weak_factory_.GetWeakPtr(), profile));
      }
    }
  }
}

// A pin can appear or disappear when the renderer opens or closes, even
// with identical persisted workspace revisions. Never reuse a row ticket for
// a different visible sequence.
static bool SameNativeSpacesRows(const SpacesManagerSnapshot& left,
                                 const SpacesManagerSnapshot& right) {
  return left.revision == right.revision &&
         left.rows_revision == right.rows_revision &&
         std::ranges::equal(
             left.columns, right.columns, [](const auto& a, const auto& b) {
               return a.id == b.id &&
                      std::ranges::equal(
                          a.rows, b.rows, [](const auto& x, const auto& y) {
                            return x.id == y.id && x.kind == y.kind &&
                                   x.folder == y.folder;
                          });
             });
}

// Metadata for sleeping pins still authorizes commands, but it is not a
// visible icon target. Split panes use their displayed anchor's ticket.
static uint64_t NativeSpacesFaviconTicket(
    const SpacesManagerRow& row,
    const std::map<std::string_view, uint64_t>& panes) {
  const auto kind = row.display.kind;
  if (kind == SidebarRowKind::kEssential || kind == SidebarRowKind::kRegular ||
      kind == SidebarRowKind::kPin || kind == SidebarRowKind::kFolderTab)
    return row.ticket;
  if (kind == SidebarRowKind::kSidebar || kind == SidebarRowKind::kSplit) {
    const auto pane = panes.find(row.display.id);
    if (pane != panes.end())
      return pane->second;
  }
  return 0;
}

// Only editable fields can conflict with an in-progress edit. Effective
// defaults are derived at display time and are never written by this draft.
static bool SameNativeSpaceStyle(const SpaceEditorDraft& before,
                                 const SpaceEditorDraft& after) {
  const auto& a = before.backdrop;
  const auto& b = after.backdrop;
  return before.id == after.id && before.name == after.name &&
         before.symbol == after.symbol && before.opacity == after.opacity &&
         before.grain == after.grain && a.dark == b.dark && a.tint == b.tint &&
         a.gradient.has_value() == b.gradient.has_value() &&
         (!a.gradient || (a.gradient->hues == b.gradient->hues &&
                          a.gradient->third == b.gradient->third &&
                          a.gradient->saturation == b.gradient->saturation &&
                          before.gradient_spread == after.gradient_spread));
}

bool NativeSpaceEditorCurrent(const SpacesManagerSnapshot& next) const {
  const auto& state = native_spaces_;
  if (!state.editor || !state.editor_ticket || !state.snapshot ||
      state.editor_space.empty() || state.editor_profile.empty() ||
      !PrivateSpaceStatus(state.editor_space).empty())
    return false;
  const auto& previous = state.snapshot->columns;
  const auto before = std::ranges::find(previous, state.editor_space,
                                        &SpacesManagerSnapshot::Column::id);
  const auto after = std::ranges::find(next.columns, state.editor_space,
                                       &SpacesManagerSnapshot::Column::id);
  if (before == previous.end() || after == next.columns.end() ||
      !before->style || !after->style ||
      before->style->id != state.editor_space ||
      after->style->id != state.editor_space ||
      before->profile != state.editor_profile ||
      after->profile != state.editor_profile || (before->flags & 16) ||
      (after->flags & 16) || ((before->flags ^ after->flags) & (8 | 128)) ||
      before->protection != after->protection)
    return false;
  // Core may normalize a successful edit (for example by trimming a name).
  // Only that synchronous acknowledgement may change the saved base.
  return state.editor_commit ||
         SameNativeSpaceStyle(*before->style, *after->style);
}

void RefreshNativeSpacesTickets(const SpacesManagerSnapshot& next) {
  auto& state = native_spaces_;
  if (!state.snapshot || !SameNativeSpacesRows(*state.snapshot, next))
    state.tickets.clear();
  if (state.editor) {
    if (NativeSpaceEditorCurrent(next)) {
      // Issue a fresh ticket after rotation. Never retain the old ticket for
      // other commands on the same column, including protection requests.
      state.editor_ticket = NativeSpacesTicket(state.editor_space);
    } else {
      state.tickets.erase({state.editor_space, {}});
      state.editor.reset();
      state.editor_ticket = 0;
    }
  }
  state.editor_commit = false;
}

void PublishNativeSpaces() {
  if (!native_spaces_.bound || native_spaces_.publishing || !host_)
    return;
  native_spaces_.publishing = true;
  const auto lifetime = weak_factory_.GetWeakPtr();
  base::ScopedClosureRunner publishing(base::BindOnce(
      [](base::WeakPtr<WindowsWindow> owner) {
        if (owner)
          owner->native_spaces_.publishing = false;
      },
      lifetime));
  auto snapshot = ReadSpacesManager();
  if (!snapshot)
    return;
  RefreshNativeSpacesTickets(*snapshot);
  native_spaces_.snapshot = std::move(snapshot);
  const auto& data = *native_spaces_.snapshot;
  struct Labels {
    std::wstring title, icon, url, pinned;
  };
  struct ColumnData {
    std::wstring name, symbol, profile_name, tint, authentication_error;
    std::vector<Labels> labels, profile_labels;
    std::vector<SpacesManagerRow> rows;
    std::vector<SpacesManagerProfile> profiles;
    std::vector<SidebarFaviconData> images;
    std::vector<SidebarFaviconDisplay> favicons;
    std::vector<std::vector<SplitPaneDisplay>> panes;
    std::vector<std::vector<std::wstring>> pane_titles;
  };
  std::vector<ColumnData> labels(data.columns.size());
  std::vector<SpacesManagerColumn> columns;
  columns.reserve(data.columns.size());
  auto profile_labels = std::vector<Labels>(data.profiles.size());
  std::vector<SpacesManagerProfile> profiles;
  profiles.reserve(data.profiles.size());
  for (size_t index = 0; index < data.profiles.size(); ++index) {
    const auto& source = data.profiles[index];
    auto& text = profile_labels[index];
    text.title = base::UTF16ToWide(source.name);
    text.icon = base::UTF16ToWide(source.icon);
    profiles.push_back(
        {source.id.c_str(), text.title.c_str(), text.icon.c_str()});
  }
  for (size_t index = 0; index < data.columns.size(); ++index) {
    const auto& source = data.columns[index];
    auto& text = labels[index];
    text.name = base::UTF16ToWide(source.name);
    text.symbol = base::UTF16ToWide(source.symbol);
    text.profile_name = base::UTF16ToWide(source.profile_name);
    text.tint = base::UTF16ToWide(source.tint);
    const bool sealing = !PrivateSpaceStatus(source.id).empty();
    const bool locked = (source.flags & 16) != 0 || sealing;
    text.labels.reserve(source.rows.size());
    text.images.reserve(source.rows.size());
    text.panes.reserve(data.splits.size());
    text.pane_titles.reserve(data.splits.size());
    uint64_t column_capabilities = 0;
    column_capabilities |= kSpacesStorageRequired;
    if (native_spaces_.reset_unlock)
      column_capabilities |= kSpacesResetUnlock;
    if (sealing)
      column_capabilities |= kSpacesStorageSealing;
    if (locked && (source.flags & 128)) {
      const auto seal = PrivateSealFor(source.id, source.profile);
      if (seal == PrivateSeal::kRetrying)
        column_capabilities |= kSpacesStorageRetrying;
      else if (seal == PrivateSeal::kSealed)
        column_capabilities |= kSpacesStorageSealed;
    }
    if (SupportsBundledSDKPrivateSpaces()) {
      if (SupportsSDKPrivateSpaces() && native_spaces_.storage &&
          native_spaces_.storage->state ==
              WindowsVaultAvailability::State::kReady)
        column_capabilities |= kSpacesStorageReady;
      if (source.flags & 128)
        column_capabilities |= kSpacesStorageEncrypted;
      if (native_spaces_.storage &&
          native_spaces_.storage->state ==
              WindowsVaultAvailability::State::kInstallRequired)
        column_capabilities |= SpacesManagerCapability(
            SpacesManagerAction::kInstallStorageSupport);
    }
    for (auto action : {SpacesManagerAction::kCreateSpace,
                        SpacesManagerAction::kCreateProfile,
                        SpacesManagerAction::kMoveSpaceLeft,
                        SpacesManagerAction::kMoveSpaceRight})
      column_capabilities |= SpacesManagerCapability(action);
    if (SupportsSDKPrivateSpaces()) {
      column_capabilities |=
          SpacesManagerCapability(SpacesManagerAction::kUnlockSpace);
      if (source.flags & 8)
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kRemoveProtection);
    }
    if (!locked) {
      if (native_spaces_.editor && native_spaces_.editor_ticket &&
          native_spaces_.editor_space == source.id)
        column_capabilities |= kSpacesEditorCurrent;
      if (source.flags & (1 << 8)) {
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kCopySpaceLinks);
        if (native_spaces_.share)
          column_capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kShareSpaceLinks);
      }
      if (native_spaces_.selection_bound && (source.flags & 1)) {
        for (auto action : {SpacesManagerAction::kCheckSelection,
                            SpacesManagerAction::kMoveSelection,
                            SpacesManagerAction::kCloseSelection})
          column_capabilities |= SpacesManagerCapability(action);
      }
      if ((source.flags & (1 << 9)) && !IsDetachedWindow() && show_prompt_ &&
          end_prompt_ && !native_spaces_.busy &&
          !native_spaces_.selection_pending && !HasPendingSpaceProfileChange())
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kResetSpacePins);
      if (source.flags & 8)
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kLockSpace);
      if (source.flags & 32)
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kDeleteSpace);
      if (source.flags & 64)
        column_capabilities |=
            SpacesManagerCapability(SpacesManagerAction::kExportSpace);
      for (auto action :
           {SpacesManagerAction::kEditSpace, SpacesManagerAction::kCreateFolder,
            SpacesManagerAction::kAssignProfile,
            SpacesManagerAction::kClearTabs})
        column_capabilities |= SpacesManagerCapability(action);
      if (SupportsSDKPrivateSpaces()) {
        for (auto action : {SpacesManagerAction::kProtectSpace,
                            SpacesManagerAction::kRemoveProtection})
          column_capabilities |= SpacesManagerCapability(action);
      }
      std::map<std::string_view, uint64_t> pane_tickets;
      for (const auto& row : source.rows) {
        auto& title = text.labels.emplace_back(
            base::UTF16ToWide(row.title), base::UTF16ToWide(row.icon),
            base::UTF16ToWide(row.url), base::UTF16ToWide(row.pinned_url));
        const auto kind =
            row.kind == AVEN_WORKSPACE_TAB          ? SidebarRowKind::kSidebar
            : row.kind == AVEN_WORKSPACE_ESSENTIAL  ? SidebarRowKind::kEssential
            : row.kind == AVEN_WORKSPACE_PIN        ? SidebarRowKind::kPin
            : row.kind == AVEN_WORKSPACE_FOLDER     ? SidebarRowKind::kFolder
            : row.kind == AVEN_WORKSPACE_FOLDER_TAB ? SidebarRowKind::kFolderTab
            : row.kind == AVEN_WORKSPACE_DIVIDER    ? SidebarRowKind::kDivider
                                                    : SidebarRowKind::kRegular;
        const auto ticket = NativeSpacesTicket(source.id, row.id);
        SidebarRowDisplay display{kind,
                                  row.id.c_str(),
                                  title.title.c_str(),
                                  title.icon.c_str(),
                                  (row.flags & 1) != 0,
                                  (row.flags & 2) != 0,
                                  (row.flags & 4) != 0,
                                  row.profile.c_str()};
        const auto split = std::ranges::find(
            data.splits, row.id, &SpacesManagerSnapshot::Split::anchor);
        if (split != data.splits.end()) {
          auto& titles = text.pane_titles.emplace_back();
          auto& panes = text.panes.emplace_back();
          titles.reserve(split->panes.size());
          for (const auto& id : split->panes) {
            const auto pane = std::ranges::find(
                source.rows, id, &SpacesManagerSnapshot::Row::id);
            if (pane == source.rows.end())
              continue;
            pane_tickets.emplace(pane->id, ticket);
            titles.push_back(base::UTF16ToWide(pane->title));
            panes.push_back({pane->id.c_str(), titles.back().c_str(),
                             pane->id == split->selected});
          }
          display.kind = SidebarRowKind::kSplit;
          display.split_id = split->id.c_str();
          display.split_panes = panes.data();
          display.split_pane_count = panes.size();
        }
        uint64_t capabilities = 0;
        for (auto action : {SpacesManagerAction::kSelectTab,
                            SpacesManagerAction::kCloseTab,
                            SpacesManagerAction::kCloseLiveTab,
                            SpacesManagerAction::kChangeTabIcon,
                            SpacesManagerAction::kRenameTab,
                            SpacesManagerAction::kToggleMute,
                            SpacesManagerAction::kOpenSplit,
                            SpacesManagerAction::kDuplicateTab,
                            SpacesManagerAction::kShowTabInWindow,
                            SpacesManagerAction::kCheckMoveTab,
                            SpacesManagerAction::kPinTab,
                            SpacesManagerAction::kUnpinTab,
                            SpacesManagerAction::kMakeEssential,
                            SpacesManagerAction::kToggleFolder,
                            SpacesManagerAction::kRenameFolder,
                            SpacesManagerAction::kChangeFolderIcon,
                            SpacesManagerAction::kRemoveFolder,
                            SpacesManagerAction::kDissolveSplit,
                            SpacesManagerAction::kCheckGroupTabs,
                            SpacesManagerAction::kGroupTabs})
          capabilities |= SpacesManagerCapability(action);
        if (split != data.splits.end() && SupportsSidebarSelection())
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kCloseSplit);
        if (row.flags & AVEN_WORKSPACE_MANAGED_FOLDER) {
          for (auto edit : {SpacesManagerAction::kRenameFolder,
                            SpacesManagerAction::kChangeFolderIcon,
                            SpacesManagerAction::kRemoveFolder})
            capabilities &= ~SpacesManagerCapability(edit);
        }
        const bool current_page = CanUseManagerPage(row);
        if (current_page) {
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kCopyLink);
          if (native_spaces_.share &&
              windows::CanSharePageText(row.url, row.title))
            capabilities |=
                SpacesManagerCapability(SpacesManagerAction::kShare);
        }
        if (row.flags & AVEN_WORKSPACE_SHARED_ESSENTIAL)
          capabilities |= kSpacesSharedEssential;
        if (row.flags & AVEN_WORKSPACE_EDIT_PINNED_URL)
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kEditPinnedURL);
        if (current_page && (row.flags & AVEN_WORKSPACE_REPLACE_PINNED_URL))
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kReplacePinnedURL);
        if (row.pin_away && !row.pinned_url.empty() &&
            !(row.flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION) &&
            (row.kind != AVEN_WORKSPACE_ESSENTIAL || CanReturnEssential(row)))
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kReturnPinnedURL);
        if (row.flags & AVEN_WORKSPACE_MOVE_TO_SPACE)
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kMoveTab);
        if (row.flags & AVEN_WORKSPACE_SET_WEBSITE_PROFILE)
          capabilities |=
              SpacesManagerCapability(SpacesManagerAction::kSetWebsiteProfile);
        text.rows.push_back(
            {display, ticket, row.folder.c_str(), title.url.c_str(),
             title.pinned.c_str(), row.website_profile.c_str(), row.muted,
             row.pin_away, ManagerPinCloseRemoves(row.id), capabilities});
      }
      for (const auto& row : text.rows) {
        const auto ticket = NativeSpacesFaviconTicket(row, pane_tickets);
        if (!ticket || !*row.url)
          continue;
        auto& image = text.images.emplace_back(
            ManagerSidebarFavicon(source.id, row.display.id));
        text.favicons.push_back({row.display.id, 0, ticket, row.display.icon,
                                 image.live.data(), image.live.size(),
                                 image.saved.data(), image.saved.size()});
      }
    }
    text.profile_labels.reserve(source.profiles.size());
    for (const auto& profile : source.profiles) {
      auto& title = text.profile_labels.emplace_back(
          base::UTF16ToWide(profile.name), base::UTF16ToWide(profile.icon), L"",
          L"");
      text.profiles.push_back(
          {profile.id.c_str(), title.title.c_str(), title.icon.c_str()});
    }
    SpaceStyleDisplay style{};
    if (source.style) {
      style = WinUISpaceBackdrop(source.style->backdrop, text.tint);
      style.id = source.id.c_str();
      style.name = text.name.c_str();
      style.symbol = text.symbol.c_str();
      style.opacity = source.style->opacity.value_or(-1);
      style.grain = source.style->grain.value_or(-1);
      style.spread = source.style->gradient_spread;
    }
    columns.push_back(
        {source.id.c_str(),
         source.profile.c_str(),
         text.name.c_str(),
         text.symbol.c_str(),
         text.profile_name.c_str(),
         text.tint.c_str(),
         (source.flags & 1) != 0,
         (source.flags & 8) != 0,
         locked,
         (source.flags & 2) != 0,
         (source.flags & 4) != 0,
         (source.flags & 32) != 0,
         (source.flags & 64) != 0,
         NativeSpacesTicket(source.id),
         column_capabilities,
         static_cast<SpacesManagerProtectionMethod>(source.protection),
         style,
         text.rows.data(),
         text.rows.size(),
         text.favicons.data(),
         text.favicons.size(),
         native_spaces_.folder_callbacks,
         text.profiles.data(),
         text.profiles.size()});
    if ((source.flags & 8) && (source.flags & 1) && locked)
      ReadNativeSpaceAuthentication(source.id);
    const auto options = native_spaces_.authentication_options.find(source.id);
    if (options != native_spaces_.authentication_options.end() &&
        options->second.identity.profile == source.profile) {
      const auto& value = options->second.value;
      const auto& available = value.availability;
      columns.back().authentication = {
          value.result == CUSTOS_OK,
          value.hardware,
          available.mode,
          available.password_enabled != 0,
          available.presence_enabled != 0,
          available.fallback_required != 0,
          available.password_retry_after_seconds
              ? options->second.observed +
                    available.password_retry_after_seconds
              : 0,
          available.presence_retry_after_seconds
              ? options->second.observed +
                    available.presence_retry_after_seconds
              : 0};
      if (options->second.observed && value.result != CUSTOS_OK) {
        text.authentication_error =
            base::UTF16ToWide(WindowsVault::FailureMessage(value.result, 1));
        columns.back().authentication.recovery_required =
            value.result == CUSTOS_RETRY_STATE_UNAVAILABLE;
        columns.back().authentication.error = text.authentication_error.c_str();
      }
    }
  }
  const auto pending_space = native_spaces_.authentication
                                 ? native_spaces_.authentication->space
                                 : std::string();
  const auto storage_guidance =
      !SupportsBundledSDKPrivateSpaces()
          ? std::wstring(
                L"Aven's bundled encryption is unavailable. Repair or "
                L"reinstall Aven.")
      : native_spaces_.storage &&
              native_spaces_.storage->state !=
                  WindowsVaultAvailability::State::kReady &&
              !native_spaces_.storage->detail.empty()
          ? base::UTF16ToWide(native_spaces_.storage->detail)
          : native_spaces_.error;
  const auto hardware = native_spaces_.storage
                            ? native_spaces_.storage->hardware_capabilities
                            : 0;
  const SpacesManagerProtectionState protection{
      (hardware & 4) != 0, native_spaces_.busy, pending_space.c_str(),
      storage_guidance.c_str(), (hardware & 1) != 0};
  const SpacesManagerResult result{
      native_spaces_.request,
      native_spaces_.busy || native_spaces_.selection_pending,
      native_spaces_.succeeded, native_spaces_.error.c_str()};
  native_spaces_.reset_unlock = false;
  spaces_manager_api_->update(host_, PinnedLibraryContext(), columns.data(),
                              columns.size(), profiles.data(), profiles.size(),
                              protection, result, native_spaces_.error.c_str());
}

bool NativeSpacesFolderCurrent(HWND owner, uint64_t token) {
  if (pinned_folder_visiting_ || owner != host_ || !NativeSpacesCurrent() ||
      !OwnsPinnedLibraryForeground())
    return false;
  const auto found = native_spaces_.folders.find(token);
  if (found == native_spaces_.folders.end())
    return false;
  const auto& saved = found->second.snapshot;
  const auto current = ReadSidebarFolder(saved.space, saved.id, true);
  return current && *current == saved;
}
uint64_t QueryNativeSpacesFolder(HWND owner,
                                 const char* folder,
                                 uint64_t header,
                                 void* sink,
                                 VisitPinnedFolderRow visitor) {
  if (!folder || !visitor || owner != host_ || !NativeSpacesCurrent() ||
      pinned_folder_visiting_ || !OwnsPinnedLibraryForeground() ||
      native_spaces_.serial == UINT64_MAX)
    return 0;
  const auto ticket =
      std::ranges::find_if(native_spaces_.tickets, [&](const auto& item) {
        return item.second == header && item.first.second == folder;
      });
  if (ticket == native_spaces_.tickets.end())
    return 0;
  auto snapshot = ReadSidebarFolder(ticket->first.first, folder, true);
  if (!snapshot)
    return 0;
  auto rows = BuildPinnedFolderRows(*snapshot);
  if (!rows)
    return 0;
  const auto token = ++native_spaces_.serial;
  native_spaces_.folders.emplace(
      token, NativeSpacesState::Folder{*snapshot, {}, false});
  const auto lifetime = weak_factory_.GetWeakPtr();
  pinned_folder_visiting_ = true;
  base::ScopedClosureRunner visiting(base::BindOnce(
      [](base::WeakPtr<WindowsWindow> owner) {
        if (owner)
          owner->pinned_folder_visiting_ = false;
      },
      lifetime));
  for (const auto& payload : *rows) {
    visitor(sink, payload.Display());
    if (!lifetime)
      return 0;
  }
  pinned_folder_visiting_ = false;
  if (!NativeSpacesFolderCurrent(owner, token)) {
    native_spaces_.folders.erase(token);
    return 0;
  }
  return token;
}
uint64_t PrepareNativeSpacesFolder(HWND owner,
                                   uint64_t token,
                                   const char* member) {
  if (!member || !NativeSpacesFolderCurrent(owner, token) ||
      native_spaces_.serial == UINT64_MAX)
    return 0;
  const auto source = native_spaces_.folders.at(token);
  const auto row = std::ranges::find(source.snapshot.members, member,
                                     &SidebarFolderMember::id);
  if (row == source.snapshot.members.end() ||
      (row->flags & AVEN_WORKSPACE_UNSUPPORTED_NAVIGATION))
    return 0;
  const auto intent = ++native_spaces_.serial;
  auto saved = source;
  saved.selected = member;
  native_spaces_.folders.erase(token);
  native_spaces_.folders.emplace(intent, std::move(saved));
  return intent;
}
bool CommitNativeSpacesFolder(HWND owner, uint64_t token) {
  if (!NativeSpacesFolderCurrent(owner, token))
    return false;
  auto& saved = native_spaces_.folders.at(token);
  if (saved.started || saved.selected.empty())
    return false;
  const auto member = std::ranges::find(saved.snapshot.members, saved.selected,
                                        &SidebarFolderMember::id);
  if (member == saved.snapshot.members.end())
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  auto prepare = PrepareRecentTabSelection(
      member->id, saved.snapshot.space, member->profile,
      base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t token,
             std::string space, bool selected) {
            return owner &&
                   (selected ? owner->NativeSpacesCurrent() &&
                                   owner->IsWorkspaceSpaceAccessible(space)
                             : owner->NativeSpacesFolderCurrent(owner->host_,
                                                                token));
          },
          weak, token, saved.snapshot.space),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t token,
             std::u16string error) {
            if (!owner)
              return;
            owner->native_spaces_.folders.erase(token);
            if (error.empty())
              owner->CloseNativeSpaces(true);
            else {
              owner->native_spaces_.error = base::UTF16ToWide(error);
              owner->PublishNativeSpaces();
            }
          },
          weak, token));
  if (!prepare)
    return false;
  saved.started = true;
  std::move(prepare).Run();
  return true;
}
PinnedFolderEditResult EditNativeSpacesFolder(HWND owner,
                                              uint64_t token,
                                              PinnedFolderEdit operation,
                                              const wchar_t* value) {
  if (!value || !NativeSpacesFolderCurrent(owner, token))
    return PinnedFolderEditResult::kStale;
  const auto saved = native_spaces_.folders.at(token);
  if (saved.snapshot.managed || !saved.selected.empty())
    return PinnedFolderEditResult::kStale;
  if (operation >= PinnedFolderEdit::kNewSubfolder) {
    native_spaces_.folders.erase(token);
    return OrganizeFolder(saved.snapshot, operation, value);
  }
  const int action = operation == PinnedFolderEdit::kRename ? 4
                     : operation == PinnedFolderEdit::kIcon ? 5
                                                            : 6;
  const auto current = ReadSpacesManager();
  if (!current || current->revision != saved.snapshot.revision ||
      current->rows_revision != saved.snapshot.rows_revision)
    return PinnedFolderEditResult::kStale;
  auto result =
      ApplySpacesManager(*current, action, saved.snapshot.space,
                         saved.snapshot.id, {}, base::WideToUTF16(value));
  if (!result.second.empty())
    return NativeSpacesFolderCurrent(owner, token)
               ? PinnedFolderEditResult::kRetry
               : PinnedFolderEditResult::kStale;
  native_spaces_.folders.erase(token);
  Update();
  return PinnedFolderEditResult::kDone;
}

bool NativeSpacesQueryCurrent() const {
  return native_spaces_.query_source &&
         SamePinnedLibrarySource(*native_spaces_.query_source) &&
         IsWorkspaceProfileAccessible(native_spaces_.query_source->profile) &&
         IsWorkspaceSpaceAccessible(native_spaces_.query_source->space);
}

bool OpenNativeSpaces() {
  if (!NativeSpacesOwner() || native_spaces_.open || !CanTraversePageFocus() ||
      GetCapture() || !OwnsPinnedLibraryForeground() || !pinned_library_api_ ||
      native_spaces_.serial == UINT64_MAX)
    return false;
  if (pinned_library_ && pinned_library_->section == LibrarySection::kFolios &&
      !FlushLocalFolios())
    return false;
  const auto lifetime = weak_factory_.GetWeakPtr();
  const bool handoff = pinned_library_.has_value();
  native_spaces_.query_source.reset();
  native_spaces_.filter = {};
  const bool same_source =
      handoff && SamePinnedLibrarySource(pinned_library_->source) &&
      IsWorkspaceProfileAccessible(pinned_library_->source.profile) &&
      IsWorkspaceSpaceAccessible(pinned_library_->source.space);
  if (same_source) {
    native_spaces_.query_source = pinned_library_->source;
    auto& filter = native_spaces_.filter;
    filter.profile = pinned_library_->filter.profile;
    filter.kind = pinned_library_->filter.kind;
    filter.media_kind = pinned_library_->filter.media_kind;
    filter.state = pinned_library_->filter.state;
    filter.query = NativeMediaOpen() ? base::WideToUTF8(native_media_.query)
                                     : pinned_library_->query;
  } else if (!handoff) {
    auto source = CapturePinnedLibrarySource();
    if (source && SamePinnedLibrarySource(*source) &&
        IsWorkspaceProfileAccessible(source->profile) &&
        IsWorkspaceSpaceAccessible(source->space))
      native_spaces_.query_source = std::move(source);
  }
  native_spaces_.open = true;
  const auto opening = ++native_spaces_.serial;
  native_spaces_.opening = opening;
  const auto current = [&] {
    return lifetime && native_spaces_.open && native_spaces_.opening == opening;
  };
  const auto library_generation = handoff ? pinned_library_->generation : 0;
  const auto fail = [&] {
    if (current()) {
      const bool library =
          pinned_library_ && pinned_library_->generation == library_generation;
      CloseNativeSpaces(false, library);
      if (lifetime && library && pinned_library_ &&
          pinned_library_->generation == library_generation)
        ClosePinnedLibrary(false);
    }
    return false;
  };
  const bool transfer = same_source && !NativeMediaOpen();
  if (transfer) {
    const auto widget = pinned_library_->source.widget;
    const bool enabled = pinned_library_->source.enabled;
    if (!widget || !library_page_fade_.ContinueInputHold(*widget, enabled))
      return fail();
    if (!current() || !pinned_library_ ||
        pinned_library_->generation != library_generation)
      return fail();
    native_spaces_.input = std::move(pinned_library_->input);
    native_spaces_.ax = std::move(pinned_library_->ax);
  } else {
    std::vector<base::WeakPtr<content::WebContents>> pages;
    for (const auto& pane : panes_) {
      if (pane.web && pane.web->web_contents())
        pages.push_back(pane.web->web_contents()->GetWeakPtr());
    }
    const auto view_for = [&](content::WebContents* page) -> views::WebView* {
      for (const auto& pane : panes_) {
        if (pane.web && pane.web->web_contents() == page)
          return pane.web;
      }
      return nullptr;
    };
    for (const auto& page : pages) {
      if (!current() || !page)
        return fail();
      auto input = page->IgnoreInputEvents(std::nullopt);
      if (!current() || !page)
        return fail();
      auto* view = view_for(page.get());
      if (!view)
        return fail();
      auto ax = view->DisconnectWebContentsAccessibility();
      if (!current() || !page || view_for(page.get()) != view)
        return fail();
      native_spaces_.input.push_back(std::move(input));
      native_spaces_.ax.push_back(std::move(ax));
    }
  }
  if (handoff)
    ClosePinnedLibrary(false, true);
  if (!current())
    return false;
  PublishNativeSpaces();
  if (!current())
    return false;
  const bool presented =
      handoff ? pinned_library_api_->select(host_, PinnedLibraryContext(),
                                            LibrarySection::kSpaces, L"")
              : pinned_library_api_->open(host_, PinnedLibraryContext(),
                                          LibrarySection::kSpaces);
  if (!current())
    return false;
  if (!presented)
    return fail();
  DismissFind(false);
  return current();
}
void CloseNativeSpaces(bool restore_focus, bool keep_shell = false) {
  if (!std::exchange(native_spaces_.open, false))
    return;
  native_spaces_.opening = 0;
  const auto lifetime = weak_factory_.GetWeakPtr();
  const auto selected = active() ? active()->GetWeakPtr() : nullptr;
  auto* frame = selected ? selected->GetPrimaryMainFrame() : nullptr;
  const auto document =
      frame ? frame->GetWeakDocumentPtr() : content::WeakDocumentPtr();
  const auto epoch = pinned_create_input_;
  auto source =
      NativeSpacesQueryCurrent() ? native_spaces_.query_source : std::nullopt;
  library_focus_handoff_.Cancel();
  if (restore_focus && selected) {
    library_focus_handoff_.Reset(base::BindOnce(
        [](base::WeakPtr<WindowsWindow> owner,
           base::WeakPtr<content::WebContents> page,
           content::WeakDocumentPtr document, uint64_t input,
           std::optional<PinnedLibrarySource> source) {
          if (!owner || !page || owner->active() != page.get() ||
              owner->native_spaces_.open || owner->pinned_library_ ||
              owner->pinned_create_input_ != input ||
              document.AsRenderFrameHostIfValid() !=
                  page->GetPrimaryMainFrame() ||
              !owner->IsWorkspacePageAccessible(page.get()))
            return;
          if (!source || !owner->SamePinnedLibrarySource(*source) ||
              !owner->IsWorkspaceProfileAccessible(source->profile) ||
              !owner->IsWorkspaceSpaceAccessible(source->space))
            source = owner->CapturePinnedLibrarySource();
          if (!source || source->page.get() != page.get())
            return;
          auto can_restore = base::BindRepeating(
              [](base::WeakPtr<WindowsWindow> owner,
                 PinnedLibrarySource source) {
                return owner && owner->SamePinnedLibrarySource(source) &&
                       owner->IsWorkspaceProfileAccessible(source.profile) &&
                       owner->IsWorkspaceSpaceAccessible(source.space);
              },
              owner, *source);
          if (!can_restore.Run())
            return;
          owner->QueuePinnedPageFocus(*page, std::move(source->focus),
                                      std::nullopt, std::nullopt, false, false,
                                      std::move(can_restore));
        },
        lifetime, selected, document, epoch, std::move(source)));
  }
  native_spaces_.input.clear();
  native_spaces_.ax.clear();
  native_spaces_.folders.clear();
  native_spaces_.query_source.reset();
  native_spaces_.filter = {};
  if (!lifetime)
    return;
  ++pinned_library_serial_;
  if (!keep_shell)
    pinned_library_api_->close(host_, PinnedLibraryContext(), false);
  if (!lifetime)
    return;
  if (restore_focus && selected && renderer_ && library_page_fade_.ready() &&
      IsWindowVisible(views::HWNDForWidget(renderer_.get())) &&
      !library_focus_handoff_.IsCancelled())
    library_focus_handoff_.callback().Run();
}

bool NativeSpacesRequestCurrent(const SpacesManagerRequest& request,
                                bool command) const {
  if (!NativeSpacesOwner() || !native_spaces_.snapshot ||
      static_cast<uint32_t>(request.action) >
          static_cast<uint32_t>(SpacesManagerAction::kCloseLiveTab) ||
      static_cast<uint32_t>(request.method) > 2 || request.credential < 1 ||
      request.credential > 2 || request.protection_mode < 1 ||
      request.protection_mode > 3 ||
      request.placement > SpacesManagerPlacement::kAfterPinnedSibling ||
      request.text_count > 32768 || request.argument_count > 32768 ||
      (request.text_count && !request.text) ||
      (request.argument_count && !request.argument))
    return false;
  // Publishing refreshes the dialog's Create button. These pure checks
  // examine only the supplied text and grant no workspace authority.
  if (!command && (request.action == SpacesManagerAction::kValidateName ||
                   request.action == SpacesManagerAction::kValidateSecret))
    return true;
  if (native_spaces_.publishing)
    return false;
  // Set Profile saves a new profile before asking to reopen its tabs. The
  // original projection is now stale, but its form still owns cancellation.
  if (!command && request.action == SpacesManagerAction::kCancelRequest &&
      NativeSpacesCreationPending())
    return native_spaces_.busy && request.request &&
           request.request == native_spaces_.request;
  if (command && (!CanTraversePageFocus() || !OwnsPinnedLibraryForeground() ||
                  !spaces_manager_api_->can_invoke(
                      host_, PinnedLibraryContext(), request.request)))
    return false;
  const auto current = ReadSpacesManager();
  return current && SameNativeSpacesRows(*current, *native_spaces_.snapshot);
}

bool SaveNativeSpacesStyle(uint64_t ticket, const SpaceStyleDisplay& edit) {
  const auto current = ReadSpacesManager();
  if (!current || !native_spaces_.snapshot ||
      current->revision != native_spaces_.snapshot->revision ||
      current->rows_revision != native_spaces_.snapshot->rows_revision)
    return false;
  if (!NativeSpacesOwner() || native_spaces_.editor_commit ||
      !NativeSpaceEditorCurrent(*current) ||
      ticket != native_spaces_.editor_ticket || !edit.id ||
      native_spaces_.editor_space != edit.id || !edit.name || !edit.symbol ||
      !edit.tint ||
      (edit.gradient_count != 0 && edit.gradient_count != 2 &&
       edit.gradient_count != 3) ||
      !spaces_manager_api_->can_invoke(host_, PinnedLibraryContext(), 0))
    return false;
  auto draft = *native_spaces_.editor;
  draft.name = base::WideToUTF16(edit.name);
  draft.symbol = base::WideToUTF16(edit.symbol);
  draft.backdrop.tint = base::WideToUTF8(edit.tint);
  draft.backdrop.dark =
      edit.appearance == SpaceAppearance::kAutomatic
          ? std::nullopt
          : std::optional(edit.appearance == SpaceAppearance::kDark);
  draft.opacity =
      edit.opacity == -1 ? std::nullopt : std::optional(edit.opacity);
  draft.grain = edit.grain == -1 ? std::nullopt : std::optional(edit.grain);
  draft.gradient_spread = edit.spread;
  draft.backdrop.gradient.reset();
  if (edit.gradient_count > 1)
    draft.backdrop.gradient = SpaceBackdropStyle::Gradient{
        {edit.hue, edit.second_hue, edit.third_hue},
        edit.saturation,
        edit.gradient_count == 3};
  if (!SaveManagerSpaceEdit(draft).empty())
    return false;
  native_spaces_.editor = std::move(draft);
  native_spaces_.editor_commit = true;
  const auto owner = weak_factory_.GetWeakPtr();
  if (native_spaces_.editor_space != Sidebar().space_id) {
    SpaceChanged();
    if (!owner)
      return true;
  }
  Update();
  if (owner)
    native_spaces_.editor_commit = false;
  return true;
}

// Keep the Space-level decision separate from beforeunload. The Desktop
// transaction already owns a fixed set of pages and their weak documents.
void CancelSpacePinPrompt() {
  const auto token = std::exchange(native_spaces_.pin_prompt, uintptr_t{0});
  if (token && end_prompt_)
    end_prompt_(reinterpret_cast<void*>(token), false);
}

void ShowSpacePinPrompt(uint64_t ticket, const std::wstring& name) {
  if (native_spaces_.pin_reset != ticket)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  PublishNativeSpaces();
  if (!weak || native_spaces_.pin_reset != ticket)
    return;
  if (!NativeSpacesOwner() || !OwnsPinnedLibraryForeground() ||
      !CurrentSpacePinReset(ticket)) {
    AnswerSpacePinReset(ticket, false);
    return;
  }
  struct Decision {
    base::WeakPtr<WindowsWindow> owner;
    uint64_t ticket;
  };
  auto pending = std::make_unique<Decision>(Decision{weak, ticket});
  const auto message = L"Return all pinned tabs and Essentials in “" + name +
                       L"” to their saved pages. Unsaved changes may be lost. "
                       L"Other tabs will stay open.";
  native_spaces_.pin_prompt = reinterpret_cast<uintptr_t>(pending.get());
  if (show_prompt_(
          RegularApplicationQuitSource(), PromptKind::kDestructive,
          L"Reset pinned tabs?", message.data(), message.size(), nullptr,
          nullptr, 0, L"Reset Pinned Tabs", L"Cancel", false, pending.get(),
          +[](void* token, bool accepted, const wchar_t*, size_t, bool) {
            std::unique_ptr<Decision> answer(static_cast<Decision*>(token));
            const auto owner = answer->owner;
            if (!owner || owner->native_spaces_.pin_reset != answer->ticket)
              return;
            const auto active =
                std::exchange(owner->native_spaces_.pin_prompt, uintptr_t{0});
            owner->AnswerSpacePinReset(
                answer->ticket,
                accepted && active == reinterpret_cast<uintptr_t>(token) &&
                    owner->OwnsPinnedLibraryForeground());
          })) {
    pending.release();
  } else if (weak && native_spaces_.pin_reset == ticket) {
    native_spaces_.pin_prompt = 0;
    AnswerSpacePinReset(ticket, false);
  }
}

bool ConfirmResetSpacePins(const std::string& space, uint64_t request = 0) {
  if (!NativeSpacesOwner() || !CanTraversePageFocus() || !show_prompt_ ||
      !end_prompt_ || IsDetachedWindow() || native_spaces_.busy ||
      native_spaces_.selection_pending || !OwnsPinnedLibraryForeground() ||
      !IsWorkspaceSpaceAccessible(space) ||
      !PrivateSpaceStatus(space).empty() || (native_spaces_.open && !request))
    return false;
  const auto snapshot = ReadSpacesManager();
  if (!snapshot)
    return false;
  const auto column = std::ranges::find(snapshot->columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == snapshot->columns.end() || (column->flags & 16) ||
      !(column->flags & (1 << 9)) || (!request && !(column->flags & 1)))
    return false;
  auto prepared =
      PrepareSpaceChange(AVEN_SPACE_CHANGE_RESET_PINS, space, u"", 0);
  if (!prepared.first)
    return false;
  auto& plan = *prepared.first;
  if (!plan.token || plan.space != space || plan.retiring.empty()) {
    CancelSpaceChange(plan);
    return false;
  }
  const auto ticket = plan.token;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto name = base::UTF16ToWide(column->name);
  auto focus = request ? base::OnceClosure() : CaptureSpacePinResetFocus();
  plan.selection = plan.retiring;
  plan.selection_space = space;
  plan.selection_current = base::BindRepeating(
      [](base::WeakPtr<WindowsWindow> owner, uint64_t ticket, uint64_t opening,
         uint64_t generation, uint64_t revision, uint64_t rows) {
        if (!owner || !owner->NativeSpacesOwner() ||
            owner->native_spaces_.pin_reset != ticket ||
            owner->native_spaces_.opening != opening ||
            owner->native_spaces_.generation != generation)
          return false;
        const auto current = owner->ReadSpacesManager();
        return current && current->revision == revision &&
               current->rows_revision == rows;
      },
      weak, ticket, native_spaces_.opening, ++native_spaces_.generation,
      snapshot->revision, snapshot->rows_revision);
  native_spaces_.selection_pending = true;
  native_spaces_.pin_reset = ticket;
  const bool admitted = CommitSpaceChange(
      std::move(plan), false,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t ticket,
             uint64_t request, std::string space, std::wstring name,
             base::OnceClosure focus, bool committed, std::u16string error) {
            if (!owner || owner->native_spaces_.pin_reset != ticket)
              return;
            owner->native_spaces_.pin_reset = 0;
            owner->native_spaces_.selection_pending = false;
            owner->native_spaces_.request = request;
            owner->native_spaces_.succeeded = committed;
            owner->native_spaces_.error.clear();
            owner->CancelSpacePinPrompt();
            if (!owner)
              return;
            if (committed) {
              // RestoreTabs already refreshed the participating sidebars.
              owner->PublishNativeSpaces();
            } else {
              // During consent a live pin temporarily loses its close action.
              // Row selection also checks that action against its ticket.
              owner->NotifyOtherWindowOfWorkspaceChange();
              if (owner)
                owner->Update();
            }
            if (!owner || !owner->NativeSpacesOwner())
              return;
            if (owner->show_pinned_toast_ &&
                owner->IsWorkspaceSpaceAccessible(space)) {
              const auto text =
                  committed ? L"Reset pinned tabs in “" + name + L"”."
                            : L"Pinned tabs in “" + name + L"” were kept. " +
                                  base::UTF16ToWide(error);
              owner->show_pinned_toast_(
                  owner->host_, owner->PresentationContext(), text.c_str(),
                  committed ? PinnedToastSymbol::kCheckmark
                            : PinnedToastSymbol::kPage);
            }
            if (owner && focus)
              std::move(focus).Run();
          },
          weak, ticket, request, space, name, std::move(focus)));
  if (!weak)
    return admitted;
  if (!admitted) {
    native_spaces_.selection_pending = false;
    native_spaces_.pin_reset = 0;
    return false;
  }
  native_spaces_.request = request;
  native_spaces_.succeeded = false;
  native_spaces_.error.clear();
  // The invoking menu may still hold capture on this stack.
  if (!base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, base::BindOnce(&WindowsWindow::ShowSpacePinPrompt, weak,
                                    ticket, name)))
    AnswerSpacePinReset(ticket, false);
  return true;
}

bool RunNativeSpaces(const SpacesManagerRequest& request) {
  const bool validation =
      request.action == SpacesManagerAction::kValidateName ||
      request.action == SpacesManagerAction::kCheckSelection ||
      request.action == SpacesManagerAction::kValidateSecret ||
      request.action == SpacesManagerAction::kCancelRequest ||
      request.action == SpacesManagerAction::kReadAuthentication;
  if (pinned_folder_visiting_ ||
      !NativeSpacesRequestCurrent(request, !validation))
    return false;
  if (request.action == SpacesManagerAction::kValidateSecret) {
    auto secret = NativeSpacesSecret(request.text, request.text_count);
    auto confirmation =
        NativeSpacesSecret(request.argument, request.argument_count);
    const bool valid = secret && confirmation && *secret == *confirmation &&
                       ValidateSpaceSecret(*secret);
    if (secret && !secret->empty())
      SecureZeroMemory(secret->data(), secret->size());
    if (confirmation && !confirmation->empty())
      SecureZeroMemory(confirmation->data(), confirmation->size());
    return valid;
  }
  if (request.action == SpacesManagerAction::kCancelRequest) {
    if (!CancelNativeSpacesRequest(request.request))
      return false;
    // Cancellation can synchronously invoke the retired completion. Publish
    // only after the request and its busy state have both been cleared.
    PublishNativeSpaces();
    return true;
  }
  std::u16string text;
  const bool secret_text =
      request.action == SpacesManagerAction::kUnlockSpace ||
      request.action == SpacesManagerAction::kProtectSpace ||
      request.action == SpacesManagerAction::kRemoveProtection;
  if (!secret_text) {
    // The table lends exactly text_count UTF16 units for this callback.
    const auto units = UNSAFE_BUFFERS(
        std::span(request.text, static_cast<size_t>(request.text_count)));
    text = base::WideToUTF16(std::wstring(units.begin(), units.end()));
  }
  if (request.action == SpacesManagerAction::kValidateName)
    return ValidateSpaceName(text);
  const std::string space = request.source_space ? request.source_space : "";
  const std::string row = request.row ? request.row : "";
  const std::string target =
      request.destination_space ? request.destination_space : "";
  const auto& snapshot = *native_spaces_.snapshot;
  const auto column = std::ranges::find(snapshot.columns, space,
                                        &SpacesManagerSnapshot::Column::id);
  if (column == snapshot.columns.end())
    return false;
  const auto record =
      std::ranges::find(column->rows, row, &SpacesManagerSnapshot::Row::id);
  auto expected_ticket = native_spaces_.tickets.find({space, row});
  bool ticket_matches = expected_ticket != native_spaces_.tickets.end() &&
                        expected_ticket->second == request.ticket;
  if (!ticket_matches && record != column->rows.end()) {
    for (const auto& split : snapshot.splits) {
      const auto wrapper = native_spaces_.tickets.find({space, split.anchor});
      if (wrapper != native_spaces_.tickets.end() &&
          wrapper->second == request.ticket &&
          std::ranges::contains(split.panes, row))
        ticket_matches = true;
    }
  }
  if (!ticket_matches)
    return false;
  if (request.action == SpacesManagerAction::kResetSpacePins)
    return request.request && row.empty() && target.empty() &&
           (!request.folder || !*request.folder) &&
           (!request.anchor || !*request.anchor) && !request.text_count &&
           !request.argument_count &&
           request.placement == SpacesManagerPlacement::kUnchanged &&
           request.method == SpacesManagerProtectionMethod::kNone &&
           ConfirmResetSpacePins(space, request.request);
  if (request.action == SpacesManagerAction::kCopySpaceLinks ||
      request.action == SpacesManagerAction::kShareSpaceLinks) {
    if (!row.empty() || !target.empty() || (column->flags & (8 | 16)) ||
        !(column->flags & (1 << 8)) || !IsWorkspaceSpaceAccessible(space) ||
        !PrivateSpaceStatus(space).empty())
      return false;
    const auto result =
        ApplySpacesManager(snapshot, AVEN_SPACES_WEB_LINKS, space, {}, {}, {});
    if (!result.second.empty() || result.first.empty())
      return false;
    const auto weak = weak_factory_.GetWeakPtr();
    if (request.action == SpacesManagerAction::kCopySpaceLinks) {
      ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
          .WriteText(base::UTF8ToUTF16(result.first));
      if (weak && show_pinned_toast_)
        show_pinned_toast_(host_, PinnedLibraryContext(), L"Space links copied",
                           PinnedToastSymbol::kLink);
      return true;
    }
    const bool shown =
        native_spaces_.share &&
        native_spaces_.share->Share(base::UTF8ToWide(result.first),
                                    base::UTF16ToWide(column->name), true);
    if (weak && !shown && show_pinned_toast_)
      show_pinned_toast_(host_, PinnedLibraryContext(),
                         L"Windows sharing is unavailable. Try again.",
                         PinnedToastSymbol::kLink);
    return shown;
  }
  if (request.action == SpacesManagerAction::kExportSpace &&
      (!row.empty() || space == target || !(column->flags & 64) ||
       !IsWorkspaceSpaceAccessible(space) ||
       !IsWorkspaceSpaceAccessible(target) ||
       !PrivateSpaceStatus(space).empty() ||
       !PrivateSpaceStatus(target).empty()))
    return false;
  if (request.action == SpacesManagerAction::kCheckSelection ||
      request.action == SpacesManagerAction::kMoveSelection ||
      request.action == SpacesManagerAction::kCloseSelection) {
    const bool check = request.action == SpacesManagerAction::kCheckSelection;
    if (!native_spaces_.selection_bound || !row.empty() ||
        !(column->flags & 1) || native_spaces_.open || pinned_library_ ||
        command_open_ || text.empty() || (!check && !request.request))
      return false;
    return RunNativeSelection(
        request, *column,
        base::SplitString(base::UTF16ToUTF8(text), ",", base::KEEP_WHITESPACE,
                          base::SPLIT_WANT_ALL));
  }
  if (request.action == SpacesManagerAction::kReadAuthentication) {
    if (!(column->flags & 8))
      return false;
    return ReadNativeSpaceAuthentication(space, true);
  }
  if (request.action == SpacesManagerAction::kEditSpace) {
    if ((column->flags & 16) || !column->style || !row.empty() ||
        !target.empty() || !PrivateSpaceStatus(space).empty() ||
        !IsWorkspaceSpaceAccessible(space))
      return false;
    native_spaces_.editor = column->style;
    native_spaces_.editor_space = space;
    native_spaces_.editor_profile = column->profile;
    native_spaces_.editor_ticket = request.ticket;
    return true;
  }
  if (request.action == SpacesManagerAction::kSelectTab) {
    if (record == column->rows.end() || (column->flags & 16))
      return false;
    const auto weak = weak_factory_.GetWeakPtr();
    auto prepare = PrepareRecentTabSelection(
        row, space, record->profile,
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner, bool) {
              return owner && owner->NativeSpacesCurrent() &&
                     owner->OwnsPinnedLibraryForeground();
            },
            weak),
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, std::u16string error) {
              if (!owner)
                return;
              if (error.empty())
                owner->CloseNativeSpaces(true);
              else {
                owner->native_spaces_.error = base::UTF16ToWide(error);
                owner->PublishNativeSpaces();
              }
            },
            weak));
    if (!prepare)
      return false;
    std::move(prepare).Run();
    return true;
  }
  if (request.action == SpacesManagerAction::kShowTabInWindow)
    return record != column->rows.end() &&
           ShowManagerTabInNewWindow(snapshot, space, row);
  if (request.action == SpacesManagerAction::kCloseSplit) {
    const auto split = std::ranges::find(snapshot.splits, row,
                                         &SpacesManagerSnapshot::Split::anchor);
    if (!SupportsSidebarSelection() || !NativeSpacesCurrent() ||
        split == snapshot.splits.end() || split->panes.size() < 2 ||
        split->panes.size() > 4)
      return false;
    return RunNativeSelection(request, *column, split->panes);
  }
  if (request.action == SpacesManagerAction::kCopyLink) {
    if (record == column->rows.end() || (column->flags & 16) ||
        !CanUseManagerPage(*record))
      return false;
    ui::ScopedClipboardWriter(ui::ClipboardBuffer::kCopyPaste)
        .WriteText(record->url);
    return true;
  }
  if (request.action == SpacesManagerAction::kClearTabs) {
    auto clear = CaptureManagerClear(space);
    if (!clear)
      return false;
    const auto weak = weak_factory_.GetWeakPtr();
    auto valid = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, std::string space) {
          return owner && owner->NativeSpacesCurrent() &&
                 owner->IsWorkspaceSpaceAccessible(space);
        },
        weak, space);
    ClearSidebarTabs(std::move(*clear), valid, valid);
    return true;
  }
  if (request.action == SpacesManagerAction::kCloseTab ||
      request.action == SpacesManagerAction::kCloseLiveTab) {
    if (!NativeSpacesCurrent() || record == column->rows.end() ||
        (request.action == SpacesManagerAction::kCloseLiveTab &&
         !HasLiveTabInAnyWindow(row)))
      return false;
    const auto weak = weak_factory_.GetWeakPtr();
    const auto opening = native_spaces_.opening;
    return CloseManagerTab(
        snapshot, space, row,
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner, uint64_t opening,
               const std::string& space) {
              // Desktop checks the exact pending page while consent is open.
              return owner && owner->NativeSpacesOwner() &&
                     owner->native_spaces_.open &&
                     owner->native_spaces_.opening == opening &&
                     owner->IsWorkspaceSpaceAccessible(space);
            },
            weak, opening, space),
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, uint64_t opening, bool,
               std::u16string error) {
              if (owner && owner->native_spaces_.open &&
                  owner->native_spaces_.opening == opening) {
                owner->native_spaces_.error = base::UTF16ToWide(error);
                owner->Update();
              }
            },
            weak, opening));
  }
  if (native_spaces_.busy || native_spaces_.selection_pending)
    return false;
  if (request.action == SpacesManagerAction::kCreateSpaceDraft &&
      (!request.request || native_spaces_.change ||
       native_spaces_.authentication))
    return false;
  if (request.action == SpacesManagerAction::kMoveTab ||
      request.action == SpacesManagerAction::kCheckMoveTab ||
      request.action == SpacesManagerAction::kCheckGroupTabs ||
      request.action == SpacesManagerAction::kGroupTabs ||
      ((request.action == SpacesManagerAction::kCreateSpace ||
        request.action == SpacesManagerAction::kCreateSpaceDraft) &&
       request.method == SpacesManagerProtectionMethod::kNone)) {
    int operation = AVEN_SPACE_CHANGE_TRANSFER;
    if (request.action == SpacesManagerAction::kCheckMoveTab)
      operation = AVEN_SPACE_CHANGE_CHECK_TRANSFER;
    else if (request.action == SpacesManagerAction::kCreateSpace)
      operation = AVEN_SPACE_CHANGE_CREATE_SPACE;
    else if (request.action == SpacesManagerAction::kCreateSpaceDraft)
      operation = AVEN_SPACE_CHANGE_CREATE_DRAFT;
    else if (request.action == SpacesManagerAction::kGroupTabs ||
             request.action == SpacesManagerAction::kCheckGroupTabs) {
      operation = request.action == SpacesManagerAction::kCheckGroupTabs
                      ? AVEN_SPACE_CHANGE_CHECK_GROUP_TABS
                      : AVEN_SPACE_CHANGE_GROUP_TABS;
      if (text.empty())
        text = u"New Folder";
    } else if (request.action == SpacesManagerAction::kMoveTab &&
               !native_spaces_.open)
      operation = AVEN_SPACE_CHANGE_MOVE_TO_SPACE;
    auto prepared = PrepareSpaceChange(
        operation,
        operation == AVEN_SPACE_CHANGE_CREATE_SPACE ||
                operation == AVEN_SPACE_CHANGE_CREATE_DRAFT
            ? ""
            : space,
        text, 0, row, target, request.folder ? request.folder : "",
        request.anchor ? request.anchor : "",
        static_cast<int32_t>(request.placement));
    if (!prepared.first)
      return false;
    if (request.action == SpacesManagerAction::kCheckMoveTab ||
        request.action == SpacesManagerAction::kCheckGroupTabs)
      return true;
    const auto weak = weak_factory_.GetWeakPtr();
    const auto serial = request.request;
    // Profile loading can outlive the transaction. A late transfer must
    // never replace a newer form's result or take over its Cancel token.
    const auto generation = ++native_spaces_.generation;
    const bool creating =
        request.action == SpacesManagerAction::kCreateSpaceDraft;
    if (creating) {
      // A transfer can pause for beforeunload. Keep Cancel tied to this
      // exact uncommitted plan until Core accepts or retires it.
      native_spaces_.request = serial;
      native_spaces_.change = *prepared.first;
      native_spaces_.busy = true;
      native_spaces_.succeeded = false;
      native_spaces_.error.clear();
    }
    const bool accepted = CommitSpaceChange(
        std::move(*prepared.first), false,
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, uint64_t generation,
               uint64_t request, bool creating, bool committed,
               std::u16string error) {
              if (!owner || owner->native_spaces_.generation != generation)
                return;
              if (creating) {
                if (owner->native_spaces_.request != request)
                  return;
                owner->native_spaces_.busy = false;
                owner->native_spaces_.change.reset();
              }
              owner->native_spaces_.request = request;
              owner->native_spaces_.succeeded = committed;
              owner->native_spaces_.error = base::UTF16ToWide(error);
              owner->Update();
            },
            weak, generation, serial, creating));
    if (!accepted && weak && creating &&
        native_spaces_.generation == generation &&
        native_spaces_.request == serial)
      CancelNativeSpacesRequest(serial);
    return accepted;
  }
  if (request.action == SpacesManagerAction::kReturnPinnedURL) {
    if (record == column->rows.end() || (column->flags & 16) ||
        !record->pin_away || record->pinned_url.empty() ||
        (record->flags & AVEN_WORKSPACE_PENDING_WEB_NAVIGATION))
      return false;
    const bool essential = record->kind == AVEN_WORKSPACE_ESSENTIAL;
    const bool manager = native_spaces_.open;
    if (essential ? !CanReturnEssential(*record) : !manager)
      return false;
    const auto weak = weak_factory_.GetWeakPtr();
    const auto home = base::UTF16ToUTF8(record->pinned_url);
    auto prepare = PrepareRecentTabSelection(
        row, space, record->profile,
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner, bool manager,
               uint64_t revision, uint64_t rows, bool selected) {
              if (!owner || !owner->NativeSpacesOwner() ||
                  owner->native_spaces_.open != manager ||
                  !owner->CanTraversePageFocus() ||
                  !owner->OwnsPinnedLibraryForeground())
                return false;
              if (selected)
                return true;
              const auto current = owner->ReadSpacesManager();
              return current && current->revision == revision &&
                     current->rows_revision == rows;
            },
            weak, manager, snapshot.revision, snapshot.rows_revision),
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, bool manager, bool essential,
               GURL url, std::u16string error) {
              if (!owner || owner->native_spaces_.open != manager)
                return;
              if (error.empty() && !essential && !owner->Submit(url, false))
                error = u"The pinned page could not be opened. Try again.";
              if (!owner)
                return;
              if (manager) {
                if (error.empty())
                  owner->CloseNativeSpaces(true);
                else
                  owner->native_spaces_.error = base::UTF16ToWide(error);
              } else if (!error.empty()) {
                owner->ShowRegularWindowWarning(u"Reset to Original URL",
                                                std::move(error));
              }
              if (owner)
                owner->Update();
            },
            weak, manager, essential, GURL(home)),
        essential ? home : std::string());
    if (!prepare)
      return false;
    std::move(prepare).Run();
    return true;
  }
  if (request.action == SpacesManagerAction::kShare) {
    if (record == column->rows.end() || (column->flags & 16) ||
        !CanUseManagerPage(*record) || !native_spaces_.share ||
        !windows::CanSharePageText(record->url, record->title))
      return false;
    // This exact immutable pair is the user's explicit export. OS share UI
    // may relock the Space; the helper reads no page/model after this point.
    const auto url = base::UTF16ToWide(record->url);
    const auto title = base::UTF16ToWide(record->title);
    const auto weak = weak_factory_.GetWeakPtr();
    const bool shown = native_spaces_.share->Share(url, title);
    if (weak && !shown && show_pinned_toast_) {
      show_pinned_toast_(host_, PresentationContext(),
                         L"Windows sharing is unavailable. Try again.",
                         PinnedToastSymbol::kLink);
    }
    return shown;
  }
  if (request.action == SpacesManagerAction::kLockSpace) {
    if (!(column->flags & 8) || (column->flags & 16))
      return false;
    SealPrivateSpace(space);
    return true;
  }
  if (request.action == SpacesManagerAction::kUnlockSpace && !request.request) {
    if (!(column->flags & 16))
      return false;
    SelectSpace(space, false);
    const auto current = ReadSpacesManager();
    if (current &&
        std::ranges::any_of(current->columns, [&](const auto& entry) {
          return entry.id == space && (entry.flags & 1);
        }))
      CloseNativeSpaces(false);
    return true;
  }
  if (request.action == SpacesManagerAction::kUnlockSpace ||
      request.action == SpacesManagerAction::kProtectSpace ||
      request.action == SpacesManagerAction::kRemoveProtection ||
      request.action == SpacesManagerAction::kDeleteSpace ||
      (request.action == SpacesManagerAction::kCreateSpace &&
       request.method != SpacesManagerProtectionMethod::kNone))
    return BeginNativeSpacesAuthentication(request, space, text);
  if (request.action == SpacesManagerAction::kInstallStorageSupport)
    return InstallNativeSpaceStorage(request);
  return DispatchNativeSpacesMutation(
      request, *column, record == column->rows.end() ? nullptr : &*record, text,
      space, row, target);
}

// A manager split supplies its exact pane list. Sidebar gestures supply the
// IDs under the current Space ticket. Both take one Core transaction through
// the existing cross-window beforeunload and document validation path.
bool RunNativeSelection(const SpacesManagerRequest& request,
                        const SpacesManagerSnapshot::Column& source,
                        const std::vector<std::string>& ids) {
  const bool check = request.action == SpacesManagerAction::kCheckSelection;
  const bool close = request.action == SpacesManagerAction::kCloseSelection ||
                     request.action == SpacesManagerAction::kCloseSplit;
  const std::string target =
      request.destination_space ? request.destination_space : "";
  const std::string folder = request.folder ? request.folder : "";
  const std::string anchor = request.anchor ? request.anchor : "";
  if (ids.empty() || (source.flags & 16) || !CanTraversePageFocus() ||
      native_spaces_.busy || native_spaces_.selection_pending ||
      !IsWorkspaceSpaceAccessible(source.id) ||
      (close ? (!target.empty() || !folder.empty() || !anchor.empty() ||
                request.placement != SpacesManagerPlacement::kUnchanged)
             : !IsWorkspaceSpaceAccessible(target)))
    return false;

  std::u16string members;
  std::set<std::string> unique;
  std::vector<SpaceChange::Retirement> selection;
  for (const auto& id : ids) {
    const auto row =
        std::ranges::find(source.rows, id, &SpacesManagerSnapshot::Row::id);
    if (row == source.rows.end() || row->url.empty() ||
        !base::Uuid::ParseCaseInsensitive(id).is_valid() ||
        !unique.insert(id).second ||
        !IsWorkspaceProfileAccessible(row->profile))
      return false;
    if (!members.empty())
      members += u",";
    // Never accept the unloaded-pin marker from the UI.
    if (close && (row->flags & AVEN_WORKSPACE_PINNED) &&
        SelectionPinCloseRemoves(id))
      members += u"-";
    members += base::UTF8ToUTF16(id);
    selection.push_back({id, {}, row->profile, GURL(row->url)});
  }
  auto prepared =
      PrepareSpaceChange(close ? AVEN_SPACE_CHANGE_CLOSE_SELECTION
                               : AVEN_SPACE_CHANGE_MOVE_SELECTION,
                         source.id, members, 0, {}, target, folder, anchor,
                         static_cast<int32_t>(request.placement));
  if (!prepared.first)
    return false;
  auto& plan = *prepared.first;
  for (const auto& retiring : plan.retiring) {
    if (!unique.erase(retiring.previous)) {
      CancelSpaceChange(plan);
      return false;
    }
  }
  if (close && !unique.empty()) {
    CancelSpaceChange(plan);
    return false;
  }
  if (check) {
    CancelSpaceChange(plan);
    return true;
  }
  plan.selection = std::move(selection);
  plan.selection_space = source.id;
  const auto weak = weak_factory_.GetWeakPtr();
  if (request.action == SpacesManagerAction::kCloseSplit) {
    // Consent can be collected in another window. Dismissing or reopening
    // the initiating manager must invalidate its original close request.
    plan.selection_current = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, uint64_t opening) {
          return owner && owner->NativeSpacesOwner() && opening &&
                 owner->native_spaces_.open &&
                 owner->native_spaces_.opening == opening;
        },
        weak, native_spaces_.opening);
  }
  ++native_spaces_.generation;
  native_spaces_.selection_pending = true;
  const bool accepted = CommitSpaceChange(
      std::move(plan), false,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t serial,
             bool committed, std::u16string error) {
            if (!owner)
              return;
            owner->native_spaces_.selection_pending = false;
            owner->native_spaces_.request = serial;
            owner->native_spaces_.succeeded = committed;
            owner->native_spaces_.error = base::UTF16ToWide(error);
            if (!committed)
              owner->NotifyOtherWindowOfWorkspaceChange();
            owner->Update();
          },
          weak, request.request));
  if (!accepted && weak)
    weak->native_spaces_.selection_pending = false;
  return accepted;
}

bool NativeSpacesCreationPending() const {
  return native_spaces_.creating_profile ||
         (native_spaces_.change &&
          native_spaces_.change->operation == AVEN_SPACE_CHANGE_CREATE_DRAFT);
}

void CancelNativeSpacesCreation() {
  CancelManagerSpaceChange(native_spaces_.creating_profile
                               ? std::nullopt
                               : std::optional(native_spaces_.change->token));
}

bool CancelNativeSpacesRequest(uint64_t request) {
  if (!request || request != native_spaces_.request || !native_spaces_.busy)
    return false;
  ++native_spaces_.generation;
  if (NativeSpacesCreationPending()) {
    CancelNativeSpacesCreation();
    native_spaces_.creating_profile = false;
  } else {
    CancelPrivateSpaceOpen();
    if (native_spaces_.change)
      CancelSpaceChange(*native_spaces_.change);
    else if (native_spaces_.authentication)
      FinishSpaceAuthentication(native_spaces_.authentication->token, false);
  }
  native_spaces_.change.reset();
  native_spaces_.authentication.reset();
  native_spaces_.busy = false;
  native_spaces_.request = 0;
  native_spaces_.succeeded = false;
  native_spaces_.error.clear();
  return true;
}

bool DispatchNativeSpacesMutation(const SpacesManagerRequest& request,
                                  const SpacesManagerSnapshot::Column& column,
                                  const SpacesManagerSnapshot::Row* record,
                                  const std::u16string& text,
                                  const std::string& space,
                                  const std::string& row,
                                  const std::string& target) {
  if (request.action == SpacesManagerAction::kAssignProfile ||
      request.action == SpacesManagerAction::kCreateProfile) {
    const auto count = static_cast<size_t>(request.argument_count);
    const auto units = UNSAFE_BUFFERS(std::span(request.argument, count));
    const auto icon =
        base::WideToUTF16(std::wstring(units.begin(), units.end()));
    const auto weak = weak_factory_.GetWeakPtr();
    const auto serial = request.request;
    const bool creating = request.action == SpacesManagerAction::kCreateProfile;
    if (creating && !serial)
      return false;
    const auto generation = ++native_spaces_.generation;
    if (creating) {
      native_spaces_.creating_profile = true;
      native_spaces_.request = serial;
      native_spaces_.busy = true;
      native_spaces_.succeeded = false;
      native_spaces_.error.clear();
    }
    const bool accepted = AssignManagerSpaceProfile(
        *native_spaces_.snapshot, space,
        request.action == SpacesManagerAction::kCreateProfile ? "" : target,
        request.action == SpacesManagerAction::kCreateProfile ? text : u"",
        icon,
        base::BindOnce(
            [](base::WeakPtr<WindowsWindow> owner, uint64_t generation,
               uint64_t serial, std::u16string error) {
              if (!owner || owner->native_spaces_.generation != generation)
                return;
              owner->native_spaces_.creating_profile = false;
              owner->native_spaces_.busy = false;
              owner->native_spaces_.request = serial;
              owner->native_spaces_.succeeded = error.empty();
              owner->native_spaces_.error = base::UTF16ToWide(error);
              owner->PublishNativeSpaces();
            },
            weak, generation, serial));
    if (!accepted && weak && creating &&
        native_spaces_.generation == generation) {
      native_spaces_.creating_profile = false;
      native_spaces_.busy = false;
      native_spaces_.request = 0;
    }
    return accepted;
  }
  int operation = -1;
  switch (request.action) {
    case SpacesManagerAction::kMoveSpaceLeft:
      operation = 0;
      break;
    case SpacesManagerAction::kMoveSpaceRight:
      operation = 1;
      break;
    case SpacesManagerAction::kCreateFolder:
      operation = 2;
      break;
    case SpacesManagerAction::kToggleFolder:
      operation = 3;
      break;
    case SpacesManagerAction::kRenameFolder:
      operation = 4;
      break;
    case SpacesManagerAction::kChangeFolderIcon:
      operation = 5;
      break;
    case SpacesManagerAction::kRemoveFolder:
      operation = 6;
      break;
    case SpacesManagerAction::kRenameTab:
      operation = 7;
      break;
    case SpacesManagerAction::kChangeTabIcon:
      operation = 8;
      break;
    case SpacesManagerAction::kEditPinnedURL:
      if (!record || !(record->flags & AVEN_WORKSPACE_EDIT_PINNED_URL))
        return false;
      operation = 9;
      break;
    case SpacesManagerAction::kReplacePinnedURL:
      if (!record || !(record->flags & AVEN_WORKSPACE_REPLACE_PINNED_URL) ||
          !CanUseManagerPage(*record))
        return false;
      operation = 10;
      break;
    case SpacesManagerAction::kToggleMute:
      operation = 11;
      break;
    case SpacesManagerAction::kExportSpace:
      operation = 12;
      break;
    case SpacesManagerAction::kCreateSpace:
      if (request.method == SpacesManagerProtectionMethod::kNone)
        operation = 13;
      break;
    case SpacesManagerAction::kPinTab:
      operation = 14;
      break;
    case SpacesManagerAction::kUnpinTab:
      operation = 15;
      break;
    case SpacesManagerAction::kMakeEssential:
      operation = 16;
      break;
    case SpacesManagerAction::kOpenSplit:
      operation = 17;
      break;
    case SpacesManagerAction::kDissolveSplit:
      operation = 18;
      break;
    case SpacesManagerAction::kDuplicateTab:
      operation = 19;
      break;
    case SpacesManagerAction::kSetWebsiteProfile:
      if (!record || !(record->flags & AVEN_WORKSPACE_SET_WEBSITE_PROFILE) ||
          (column.flags & (8 | 16)) ||
          (!native_spaces_.open && !(column.flags & 1)))
        return false;
      operation = 20;
      break;
    default:
      break;
  }
  if (operation < 0)
    return false;
  const auto expected = *native_spaces_.snapshot;
  std::string item = row;
  if (operation == 18) {
    const auto split = std::ranges::find(expected.splits, row,
                                         &SpacesManagerSnapshot::Split::anchor);
    if (split == expected.splits.end())
      return false;
    item = split->id;
  }
  const auto weak = weak_factory_.GetWeakPtr();
  const auto opening = native_spaces_.opening;
  const auto generation = ++native_spaces_.generation;
  auto result =
      ApplySpacesManager(expected, operation, space, item, target, text);
  if (!weak || native_spaces_.generation != generation)
    return true;
  native_spaces_.request = request.request;
  native_spaces_.succeeded = result.second.empty();
  native_spaces_.error = base::UTF16ToWide(result.second);
  if (result.second.empty()) {
    // Removing the rule leaves the live document in its existing profile.
    if (operation == 20 && !target.empty()) {
      const auto current = base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, std::string space,
             uint64_t opening) {
            // Beforeunload blocks traversal during our own replacement.
            // Keep the original sidebar or Manager session and owner instead.
            return owner && owner->NativeSpacesOwner() &&
                   owner->native_spaces_.opening == opening &&
                   !owner->ApplicationQuitPending() &&
                   !owner->WindowClosePending() &&
                   owner->IsWorkspaceSpaceAccessible(space);
          },
          weak, space, opening);
      const bool rebound =
          RebindManagerWebsiteProfile(space, row, target, current);
      if (!weak)
        return true;
      if (!rebound)
        native_spaces_.error =
            L"The website rule was saved, but this tab could not change "
            L"profile. Try again.";
    }
    if (request.action == SpacesManagerAction::kMoveSpaceLeft ||
        request.action == SpacesManagerAction::kMoveSpaceRight) {
      SpaceChanged();
      if (!weak)
        return true;
    }
    if (operation == 12 || operation == 13 || operation == 17 ||
        operation == 19)
      RestoreTabs(false);
    if (operation == 17 || operation == 19)
      CloseNativeSpaces(true);
    Update();
  } else {
    PublishNativeSpaces();
  }
  return true;
}

// Secrets use explicit UTF16 lengths. Invalid surrogate sequences must not
// become replacement characters before the shared Swift policy or derivation.
static std::optional<std::string> NativeSpacesSecret(const wchar_t* value,
                                                     uint64_t count) {
  if (!count)
    return std::string();
  if (!value || count > 1024)
    return std::nullopt;
  const int bytes = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value,
                                        static_cast<int>(count), nullptr, 0,
                                        nullptr, nullptr);
  if (bytes <= 0 || bytes > 1024)
    return std::nullopt;
  std::string result(static_cast<size_t>(bytes), '\0');
  if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value,
                          static_cast<int>(count), result.data(), bytes,
                          nullptr, nullptr) != bytes)
    return std::nullopt;
  return result;
}

bool ObserveNativeSpaceLifecycle() {
  if (empty_primary_focus_owner_ != host_ &&
      !InstallEmptyPrimaryFocusSubclass())
    return false;
  const auto module =
      LoadLibraryExW(L"wtsapi32.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!module)
    return false;
  const auto observe = reinterpret_cast<BOOL(WINAPI*)(HWND, DWORD)>(
      GetProcAddress(module, "WTSRegisterSessionNotification"));
  native_spaces_.unregister_session = reinterpret_cast<BOOL(WINAPI*)(HWND)>(
      GetProcAddress(module, "WTSUnRegisterSessionNotification"));
  native_spaces_.session_registered = observe &&
                                      native_spaces_.unregister_session &&
                                      observe(host_, NOTIFY_FOR_THIS_SESSION);
  if (native_spaces_.session_registered)
    native_spaces_.display_notification = RegisterPowerSettingNotification(
        host_, &GUID_SESSION_DISPLAY_STATUS, DEVICE_NOTIFY_WINDOW_HANDLE);
  return native_spaces_.session_registered &&
         native_spaces_.display_notification;
}

void ProbeNativeSpaceStorage() {
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&WindowsVault::Probe),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner,
             WindowsVaultAvailability availability) {
            if (!owner)
              return;
            owner->SetSDKPrivateStorageReady(
                availability.state == WindowsVaultAvailability::State::kReady,
                availability.custos_available);
            owner->native_spaces_.storage = std::move(availability);
            owner->PublishNativeSpaces();
          },
          weak_factory_.GetWeakPtr()));
}

bool InstallNativeSpaceStorage(const SpacesManagerRequest& request) {
  if (!SupportsBundledSDKPrivateSpaces() || !request.request ||
      native_spaces_.busy || !NativeSpacesOwner() ||
      !spaces_manager_api_->can_invoke(host_, PinnedLibraryContext(),
                                       request.request) ||
      !native_spaces_.storage ||
      native_spaces_.storage->state !=
          WindowsVaultAvailability::State::kInstallRequired)
    return false;
  native_spaces_.request = request.request;
  native_spaces_.busy = true;
  native_spaces_.succeeded = false;
  native_spaces_.error = L"Installing Private Spaces storage support…";
  const auto generation = ++native_spaces_.generation;
  PublishNativeSpaces();
  WindowsPrivateSpaceWorker()->PostTaskAndReplyWithResult(
      FROM_HERE,
      base::BindOnce(
          [](HWND owner) {
            auto availability = WindowsVault::Probe();
            DWORD result = ERROR_INVALID_DATA;
            std::vector<uint8_t> hash;
            windows::space_vault::Binary binary{availability.installer.value(),
                                                {}};
            if (availability.state ==
                    WindowsVaultAvailability::State::kInstallRequired &&
                base::HexStringToBytes(availability.installer_sha256, &hash) &&
                hash.size() == binary.sha256.size()) {
              std::copy(hash.begin(), hash.end(), binary.sha256.begin());
              auto installer = windows::space_vault::AdmitBinary(binary);
              std::array<wchar_t, MAX_PATH> system{};
              const UINT count =
                  GetSystemDirectoryW(system.data(), system.size());
              if (installer && count && count < system.size()) {
                const auto executable =
                    std::wstring(system.data(), count) + L"\\msiexec.exe";
                const auto arguments =
                    L"/i " + windows::space_vault::Quote(binary.path) +
                    L" /passive /norestart REBOOT=ReallySuppress";
                SHELLEXECUTEINFOW info{sizeof(info)};
                info.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC;
                info.hwnd = owner;
                info.lpVerb = L"runas";
                info.lpFile = executable.c_str();
                info.lpParameters = arguments.c_str();
                info.nShow = SW_SHOWNORMAL;
                if (ShellExecuteExW(&info) && info.hProcess) {
                  windows::space_vault::Handle process(info.hProcess);
                  if (WaitForSingleObject(process.get(), INFINITE) ==
                      WAIT_OBJECT_0)
                    GetExitCodeProcess(process.get(), &result);
                } else {
                  result = GetLastError();
                }
              }
            }
            availability = WindowsVault::Probe();
            if (result == ERROR_SUCCESS_REBOOT_REQUIRED) {
              availability.state =
                  WindowsVaultAvailability::State::kRestartRequired;
              availability.detail = u"Restart Windows to finish storage setup.";
            }
            return std::make_pair(std::move(availability), result);
          },
          host_),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t generation,
             std::pair<WindowsVaultAvailability, DWORD> result) {
            if (!owner)
              return;
            owner->SetSDKPrivateStorageReady(
                result.first.state == WindowsVaultAvailability::State::kReady,
                result.first.custos_available);
            owner->native_spaces_.storage = std::move(result.first);
            if (owner->native_spaces_.generation == generation) {
              owner->native_spaces_.busy = false;
              owner->native_spaces_.succeeded = false;
              owner->native_spaces_.error =
                  result.second == ERROR_INSTALL_USEREXIT ||
                          result.second == ERROR_CANCELLED
                      ? L"Storage setup was cancelled. You can try again."
                  : owner->native_spaces_.storage->state ==
                          WindowsVaultAvailability::State::kReady
                      ? L"Storage support is installed. You can continue."
                      : base::UTF16ToWide(
                            owner->native_spaces_.storage->detail);
            }
            owner->PublishNativeSpaces();
          },
          weak_factory_.GetWeakPtr(), generation));
  return true;
}
void LockNativeSpacesForSystem() {
  if (native_spaces_.pin_reset) {
    const auto weak = weak_factory_.GetWeakPtr();
    ++native_spaces_.generation;
    CancelSpacePinPrompt();
    if (!weak)
      return;
  }
  if (NativeSpacesCreationPending()) {
    // Unlike dialog dismissal, a lock leaves the form mounted. Keep its
    // matching completion for either a refusal or an already saved creation.
    const auto weak = weak_factory_.GetWeakPtr();
    CancelNativeSpacesCreation();
    if (!weak)
      return;
  } else if (native_spaces_.request) {
    CancelNativeSpacesRequest(native_spaces_.request);
  }
  native_spaces_.reset_unlock = true;
  // Revoke even when storage availability can no longer be probed.
  SealPrivateSpace({});
}
void RetireNativeSpaces() {
  CancelSpacePinPrompt();
  if (native_spaces_.share)
    native_spaces_.share->Cancel();
  if (native_spaces_.display_notification)
    UnregisterPowerSettingNotification(
        std::exchange(native_spaces_.display_notification, nullptr));
  if (native_spaces_.session_registered && native_spaces_.unregister_session)
    native_spaces_.unregister_session(host_);
  native_spaces_.session_registered = false;
  if (native_spaces_.request)
    CancelNativeSpacesRequest(native_spaces_.request);
  if (std::exchange(native_spaces_.selection_bound, false) && host_)
    sidebar_selection_api_->bind(host_, PinnedLibraryContext(), nullptr);
  if (native_spaces_.bound && spaces_manager_api_ && host_)
    spaces_manager_api_->bind(host_, PinnedLibraryContext(), nullptr, nullptr);
  const bool bound = std::exchange(native_spaces_.bound, false);
  // Registered regular owners share this workspace's protection grants.
  if (bound &&
      !std::ranges::any_of(RegularWindowOwners(), [this](const auto& current) {
        auto* owner =
            current ? static_cast<WindowsWindow*>(current.get()) : nullptr;
        return owner && owner != this && owner->native_spaces_.bound &&
               !owner->primary_ready_ && !owner->regular_child_ready_ &&
               !owner->pinned_close_queued_ && !owner->pinned_retire_failed_ &&
               owner->IsPinnedRegularOwner();
      })) {
    LockProtectedSpaces();
  }
  native_spaces_.open = false;
  native_spaces_.opening = 0;
  native_spaces_.folders.clear();
  native_spaces_.query_source.reset();
  native_spaces_.filter = {};
  native_spaces_.input.clear();
  native_spaces_.ax.clear();
}

bool BeginNativeSpacesAuthentication(const SpacesManagerRequest& request,
                                     const std::string& space,
                                     const std::u16string& text) {
  if (!request.request || native_spaces_.busy || !NativeSpacesOwner() ||
      !spaces_manager_api_->can_invoke(host_, PinnedLibraryContext(),
                                       request.request) ||
      PrivateSpaceBusy())
    return false;
  const auto action = request.action;
  const bool enrollment = action == SpacesManagerAction::kProtectSpace ||
                          action == SpacesManagerAction::kCreateSpace;
  const bool ordinary = action == SpacesManagerAction::kDeleteSpace;
  if (!ordinary && !SupportsBundledSDKPrivateSpaces()) {
    native_spaces_.error =
        L"Aven's bundled encryption is unavailable. Repair or reinstall Aven.";
    PublishNativeSpaces();
    return false;
  }
  if (enrollment &&
      (!native_spaces_.storage ||
       request.method != SpacesManagerProtectionMethod::kPassword ||
       !WindowsSpaceEnrollment(native_spaces_.storage->hardware_capabilities,
                               request.credential, request.protection_mode))) {
    native_spaces_.error =
        L"Device protection is unavailable. Check the TPM in Windows "
        L"Security and restart Aven. No weaker protection was used.";
    PublishNativeSpaces();
    return false;
  }
  if (!ordinary && (!SupportsSDKPrivateSpaces() || !native_spaces_.storage ||
                    native_spaces_.storage->state !=
                        WindowsVaultAvailability::State::kReady)) {
    native_spaces_.error =
        native_spaces_.storage && native_spaces_.storage->state !=
                                      WindowsVaultAvailability::State::kReady
            ? base::UTF16ToWide(native_spaces_.storage->detail)
            : L"Private Spaces are unavailable while another change is "
              L"finishing. Try again.";
    PublishNativeSpaces();
    return false;
  }
  std::optional<SpaceChange> change;
  std::optional<SpaceAuthentication> authentication;
  if (enrollment || ordinary) {
    const int operation = action == SpacesManagerAction::kProtectSpace
                              ? AVEN_SPACE_CHANGE_PROTECT
                          : action == SpacesManagerAction::kCreateSpace
                              ? AVEN_SPACE_CHANGE_CREATE_PRIVATE
                              : AVEN_SPACE_CHANGE_DELETE;
    auto prepared = PrepareSpaceChange(
        operation, action == SpacesManagerAction::kCreateSpace ? "" : space,
        action == SpacesManagerAction::kCreateSpace ? text : u"",
        static_cast<int32_t>(request.method),
        action == SpacesManagerAction::kCreateSpace
            ? (request.row ? request.row : "")
            : "");
    if (!prepared.first) {
      ++native_spaces_.generation;
      native_spaces_.request = request.request;
      native_spaces_.error = base::UTF16ToWide(prepared.second);
      native_spaces_.succeeded = false;
      PublishNativeSpaces();
      return false;
    }
    change = std::move(prepared.first);
    authentication = static_cast<const SpaceAuthentication&>(*change);
  } else {
    authentication = BeginSpaceAuthentication(
        space, action == SpacesManagerAction::kRemoveProtection ? 1 : 0);
    if (!authentication)
      return false;
  }
  native_spaces_.request = request.request;
  native_spaces_.authentication = authentication;
  native_spaces_.change = change;
  native_spaces_.busy = true;
  native_spaces_.succeeded = false;
  native_spaces_.error.clear();
  native_spaces_.remove_request =
      action == SpacesManagerAction::kRemoveProtection;
  const uint64_t generation = ++native_spaces_.generation;
  PublishNativeSpaces();
  if (ordinary) {
    CompleteNativeSpacesAuthentication(generation, true, L"");
    return true;
  }
  if ((authentication->method != 1 && authentication->method != 2) ||
      PrivateSpaceStorageState(authentication->token) != 2) {
    CompleteNativeSpacesAuthentication(
        generation, false, L"This Private Space format is not supported.");
    return true;
  }
  auto secret = NativeSpacesSecret(
      action == SpacesManagerAction::kCreateSpace ? request.argument
                                                  : request.text,
      action == SpacesManagerAction::kCreateSpace ? request.argument_count
                                                  : request.text_count);
  if (!secret) {
    CompleteNativeSpacesAuthentication(generation, false,
                                       L"The password is not valid.");
    return true;
  }
  auto capsule = std::make_unique<windows::SpaceSecret>();
  capsule->utf8 = *secret;
  SecureZeroMemory(secret->data(), secret->size());
  StartNativeSpacesPassword(
      generation, *authentication, std::move(capsule),
      {host_, request.credential, request.protection_mode}, enrollment);
  return true;
}

static base::FilePath ChooseNativeSpaceRecovery(HWND owner,
                                                std::wstring& error) {
  Microsoft::WRL::ComPtr<IFileSaveDialog> dialog;
  const COMDLG_FILTERSPEC types[] = {
      {L"Aven recovery key", L"*.aven-recovery"}};
  FILEOPENDIALOGOPTIONS options = 0;
  if (FAILED(CoCreateInstance(CLSID_FileSaveDialog, nullptr,
                              CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog))) ||
      FAILED(dialog->GetOptions(&options)) ||
      FAILED(dialog->SetOptions((options & ~FOS_OVERWRITEPROMPT) |
                                FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST |
                                FOS_NOREADONLYRETURN | FOS_DONTADDTORECENT |
                                FOS_NOTESTFILECREATE)) ||
      FAILED(dialog->SetTitle(L"Save Private Space Recovery Key")) ||
      FAILED(dialog->SetFileTypes(1, types)) ||
      FAILED(dialog->SetDefaultExtension(L"aven-recovery")) ||
      FAILED(dialog->SetFileName(L"Aven Private Space.aven-recovery"))) {
    error = L"The recovery key file picker is unavailable. Try again.";
    return {};
  }
  Microsoft::WRL::ComPtr<IFileDialogCustomize> explanation;
  if (FAILED(dialog.As(&explanation)) ||
      FAILED(explanation->AddText(
          1,
          L"Keep this recovery key safe. It can unlock this Space without "
          L"your password."))) {
    error = L"The recovery key file picker is unavailable. Try again.";
    return {};
  }
  const auto user_data = g_browser_process->profile_manager()->user_data_dir();
  const auto cache = base::CommandLine::ForCurrentProcess()->GetSwitchValuePath(
      "disk-cache-dir");
  HRESULT result;
  {
    base::CurrentThread::ScopedAllowApplicationTasksInNativeNestedLoop allow;
    result = dialog->Show(owner);
  }
  if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    error = L"Private Space setup was cancelled. No recovery key was created.";
    return {};
  }
  Microsoft::WRL::ComPtr<IShellItem> item;
  PWSTR raw = nullptr;
  if (FAILED(result) || FAILED(dialog->GetResult(&item)) ||
      FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &raw)) || !raw) {
    error = L"The recovery key destination is unavailable. Try again.";
    return {};
  }
  const base::FilePath path(raw);
  CoTaskMemFree(raw);
  if (!path.IsAbsolute() || path.ReferencesParent() || user_data == path ||
      user_data.IsParent(path) ||
      (!cache.empty() && (cache == path || cache.IsParent(path))) ||
      GetFileAttributesW(path.value().c_str()) != INVALID_FILE_ATTRIBUTES ||
      GetLastError() != ERROR_FILE_NOT_FOUND) {
    error =
        L"Choose a new recovery key file outside Aven's data and cache "
        L"folders.";
    return {};
  }
  return path;
}

void StartNativeSpacesPassword(uint64_t generation,
                               SpaceAuthentication authentication,
                               std::unique_ptr<windows::SpaceSecret> secret,
                               WindowsVaultAuthentication options,
                               bool enrollment) {
  const bool needs_password =
      enrollment ? options.mode != 2 : options.credential == 1;
  if (!secret || (needs_password && !ValidateSpaceSecret(secret->utf8)) ||
      (!needs_password && !secret->utf8.empty())) {
    CompleteNativeSpacesAuthentication(generation, false,
                                       L"The password is not valid.");
    return;
  }
  const auto weak = weak_factory_.GetWeakPtr();
  std::wstring error;
  const auto recovery =
      enrollment ? ChooseNativeSpaceRecovery(host_, error) : base::FilePath();
  // The modal picker pumps messages; its original owner/proof may have retired.
  if (!weak || weak->native_spaces_.generation != generation ||
      !weak->native_spaces_.busy || !weak->native_spaces_.authentication ||
      weak->native_spaces_.authentication->token != authentication.token)
    return;
  if ((enrollment && recovery.empty()) || !weak->NativeSpacesOwner() ||
      !weak->spaces_manager_api_->can_invoke(weak->host_,
                                             weak->PinnedLibraryContext(),
                                             weak->native_spaces_.request)) {
    weak->CompleteNativeSpacesAuthentication(
        generation, false,
        error.empty() ? L"Opening the Space was cancelled." : std::move(error));
    return;
  }
  weak->OpenWindowsPrivateSpace(
      authentication, weak->native_spaces_.change, std::move(secret), options,
      recovery, weak->native_spaces_.remove_request,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t generation,
             std::u16string error, bool password_rejected) {
            if (!owner || owner->native_spaces_.generation != generation)
              return;
            const auto space = owner->native_spaces_.authentication
                                   ? owner->native_spaces_.authentication->space
                                   : std::string();
            owner->native_spaces_.busy = false;
            owner->native_spaces_.authentication.reset();
            owner->ReadNativeSpaceAuthentication(space, true);
            owner->native_spaces_.change.reset();
            owner->native_spaces_.succeeded =
                error.empty() && !password_rejected;
            owner->native_spaces_.error =
                password_rejected && error.empty()
                    ? L"The password or passcode is incorrect."
                    : base::UTF16ToWide(error);
            owner->Update();
          },
          weak, generation));
}

void CompleteNativeSpacesAuthentication(uint64_t generation,
                                        bool accepted,
                                        std::wstring error) {
  if (native_spaces_.generation != generation || !native_spaces_.busy ||
      !native_spaces_.authentication)
    return;
  const auto authentication = *native_spaces_.authentication;
  accepted = accepted && NativeSpacesOwner() &&
             spaces_manager_api_->can_invoke(host_, PinnedLibraryContext(),
                                             native_spaces_.request);
  if (native_spaces_.change && accepted) {
    if (CommitSpaceChange(
            *native_spaces_.change, true,
            base::BindOnce(
                [](base::WeakPtr<WindowsWindow> owner, uint64_t generation,
                   bool committed, std::u16string message) {
                  if (!owner || owner->native_spaces_.generation != generation)
                    return;
                  owner->native_spaces_.busy = false;
                  owner->native_spaces_.authentication.reset();
                  owner->native_spaces_.change.reset();
                  owner->native_spaces_.succeeded = committed;
                  owner->native_spaces_.error = base::UTF16ToWide(message);
                  owner->Update();
                },
                weak_factory_.GetWeakPtr(), generation)))
      return;
    accepted = false;
    error = L"The Space changed before this request completed.";
  }
  if (native_spaces_.change)
    CancelSpaceChange(*native_spaces_.change);
  else if (!FinishSpaceAuthentication(authentication.token, accepted)) {
    accepted = false;
    error = L"This authentication request is no longer current.";
  }
  native_spaces_.busy = false;
  native_spaces_.authentication.reset();
  native_spaces_.change.reset();
  native_spaces_.succeeded = accepted;
  native_spaces_.error = std::move(error);
  Update();
}

std::set<std::string> native_space_access_profiles_;
bool native_space_access_update_ = false;
bool native_space_locked_ = false;
NativeSpacesState native_spaces_;
raw_ptr<const SpacesManagerApi> spaces_manager_api_ = nullptr;
raw_ptr<const SidebarSelectionApi> sidebar_selection_api_ = nullptr;

#endif  // AVEN_WINDOWS_CHROMIUM_SPACES_MANAGER_NATIVE_H_
