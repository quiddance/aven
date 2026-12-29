// Included inside WindowsWindow. Commands carry the opening document identity
// and must be admitted again before reading or changing the effective profile.
ShowAvenPrompt show_prompt_ = nullptr;
AvenPromptKey prompt_key_ = nullptr;
SetPageTools set_page_tools_ = nullptr;
tools::ExtensionPanel extension_panel_;
base::WeakPtr<tools::ExtensionDock> extension_dock_;

base::WeakPtr<tools::ExtensionDock> ExtensionViewport(bool priv) {
  if (!priv)
    return extension_dock_;
  return private_page_ ? private_page_->dock_ : nullptr;
}

void ReconcileDock(bool priv) {
  if (auto dock = ExtensionViewport(priv))
    dock->Reconcile();
}

bool RunExtension(content::WebContents* page,
                  const std::string& id,
                  bool priv,
                  const std::string& space,
                  const std::string& profile) {
  auto dock = ExtensionViewport(priv);
  auto target = page->GetWeakPtr();
  auto current = base::BindRepeating(
      [](base::WeakPtr<WindowsWindow> owner,
         base::WeakPtr<tools::ExtensionDock> dock,
         base::WeakPtr<content::WebContents> source, bool priv,
         std::string space, std::string profile) {
        if (!owner || !dock ||
            owner->ExtensionViewport(priv).get() != dock.get() || !source ||
            source->IsBeingDestroyed() || source->IsCrashed() ||
            source->GetVisibility() == content::Visibility::HIDDEN)
          return false;
        if (priv)
          return owner->private_page_->OwnsPanelPage(source.get());
        const auto* current = owner->ProfileID(source.get());
        return current && *current == profile &&
               owner->Sidebar().space_id == space &&
               owner->active() == source.get() &&
               owner->InActiveSpace(source.get()) &&
               owner->IsWorkspacePageAccessible(source.get()) &&
               owner->RegularPageMounted(source.get()) &&
               !owner->pinned_library_ &&
               !owner->website_fullscreen_.active() &&
               !(owner->reader_ && owner->reader_->showing);
      },
      weak_factory_.GetWeakPtr(), dock, target, priv, space, profile);
  return extension_panel_.Run(
      page, id,
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner,
             base::WeakPtr<content::WebContents> source, bool priv) {
            if (!owner || !source || ApplicationQuitPending() ||
                GetForegroundWindow() !=
                    (priv ? owner->private_key_.window : owner->host_) ||
                (priv ? owner->private_page_action_target_.has_value()
                      : owner->pinned_page_action_target_ ||
                            owner->pinned_permission_ ||
                            owner->pinned_password_ || owner->web_prompt_.id()))
              return false;
            const auto current = priv ? owner->CurrentPrivatePageActionTarget()
                                      : owner->CurrentPinnedPanelTarget();
            return current && current->page.get() == source.get();
          },
          weak_factory_.GetWeakPtr(), target, priv),
      base::BindOnce(
          [](base::WeakPtr<tools::ExtensionDock> dock,
             base::WeakPtr<content::WebContents> source,
             tools::ExtensionDock::Current current,
             const extensions::Extension& ext) {
            return dock && source && current.Run() &&
                   dock->Toggle(source.get(), ext, std::move(current),
                                &WindowsWindow::PinnedRendererEndpoint);
          },
          dock, target, current));
}

// Source identity is independent of focus: a Views popup can be foreground.
// Never fall back from a closed or foreign popup to the current tab.
static content::WebContents* ExtensionSource(content::WebContents* sender,
                                             content::BrowserContext* context,
                                             const std::string& id) {
  if (!context || context->IsOffTheRecord())
    return nullptr;
  for (const auto& [key, owner] : LegacyCallbacks()) {
    if (!owner)
      continue;
    auto* page = owner->active();
    if (sender) {
      if (owner->extension_dock_ &&
          owner->extension_dock_->Source(sender, id) == page && page) {
        if (sender->GetBrowserContext() != context)
          return nullptr;
      } else if (!owner->extension_panel_.Owns(sender))
        continue;
      else if (!page || sender->GetBrowserContext() != context ||
               owner->extension_panel_.Source(id) != page ||
               !owner->extension_panel_.ActiveFor(page))
        return nullptr;
    } else if (GetForegroundWindow() != owner->host_)
      continue;
    if (page && page->GetBrowserContext() == context &&
        owner->IsWorkspacePageAccessible(page) && !owner->pinned_permission_ &&
        !owner->pinned_password_ &&
        extensions::ExtensionRegistry::Get(context)
            ->enabled_extensions()
            .Contains(id))
      return page;
  }
  return nullptr;
}
static void ExtensionInstalled(content::BrowserContext* profile,
                               const std::string& name) {
  for (const auto& [key, window] : LegacyCallbacks()) {
    const auto owner = window;
    if (!owner || !owner->active() ||
        owner->active()->GetBrowserContext() != profile ||
        !owner->IsWorkspacePageAccessible(owner->active()) ||
        GetForegroundWindow() != owner->host_)
      continue;
    owner->ClearToolbarTools();
    if (!owner)
      return;
    owner->UpdatePinnedPageActions();
    if (owner)
      owner->ShowRegularWindowWarning(
          u"Extension installed",
          base::UTF8ToUTF16(name) + u" is available in Page Actions.");
    return;
  }
}
static void ShowExtensionConsent(content::WebContents* sender,
                                 gfx::NativeWindow native_parent,
                                 const extensions::Extension* requester,
                                 content::BrowserContext* profile,
                                 const std::u16string& title,
                                 const std::u16string& message,
                                 const std::string& origin,
                                 const std::u16string& accept,
                                 const std::u16string& cancel,
                                 bool offer_hosts,
                                 ExtensionRoutes::Reply reply) {
  if (!native_parent || !profile || profile->IsOffTheRecord() ||
      (!sender && !requester)) {
    std::move(reply).Run(false, false);
    return;
  }
  for (const auto& [key, window] : LegacyCallbacks()) {
    const auto owner = window;
    if (!owner || !owner->show_prompt_)
      continue;
    const auto target = owner->CurrentPinnedPanelTarget();
    if (!target || target->page->GetBrowserContext() != profile)
      continue;
    // permissions.request supplies the actual native parent, often without
    // a WebContents. A foreground browser of the same profile is insufficient.
    auto* page = target->page.get();
    const bool popup = owner->extension_panel_.ActiveFor(page);
    auto* parent =
        popup ? owner->extension_panel_.ConsentParent(requester) : page;
    // A panel shares the page's native parent. A requester-only prompt
    // must expire with the matching extension document, even during close.
    if (!popup && !sender && owner->extension_dock_ &&
        owner->extension_dock_->MatchesRequester(requester))
      parent = owner->extension_dock_->ConsentParent(requester);
    if (!parent || (sender && sender != parent) ||
        native_parent != parent->GetTopLevelNativeWindow() ||
        parent->GetBrowserContext() != profile)
      continue;
    struct Decision {
      base::WeakPtr<WindowsWindow> owner;
      PinnedPageActionTarget source;
      base::WeakPtr<content::WebContents> parent;
      content::WeakDocumentPtr document;
      base::WeakPtr<aura::Window> native_parent;
      scoped_refptr<const extensions::Extension> requester;
      std::string space;
      ExtensionRoutes::Reply reply;
      base::OnceCallback<void(bool)> restore;
      std::unique_ptr<ScopedDisallowPictureInPicture> disallow_picture;
      bool Current(bool popup_active = false) const {
        if (!owner || !owner->can_use_page_history_ ||
            !owner->can_use_page_history_(owner->host_) || !owner ||
            ApplicationQuitPending() || owner->pinned_permission_ ||
            owner->pinned_password_ || owner->pinned_page_action_target_ ||
            owner->web_prompt_.id() || space.empty() ||
            owner->Sidebar().space_id != space)
          return false;
        auto current = owner->CurrentPinnedPanelTarget();
        if (!current || !SamePinnedPageActionTarget(source, *current) ||
            !parent || !native_parent ||
            parent->GetTopLevelNativeWindow() != native_parent.get() ||
            parent->GetController().GetPendingEntry() ||
            document.AsRenderFrameHostIfValid() !=
                parent->GetPrimaryMainFrame())
          return false;
        if (requester) {
          auto* registry = extensions::ExtensionRegistry::Get(
              source.page->GetBrowserContext());
          if (!registry || registry->enabled_extensions().GetByID(
                               requester->id()) != requester.get())
            return false;
        }
        if (parent.get() != source.page.get() &&
            owner->extension_panel_.ConsentParent(requester.get()) !=
                parent.get() &&
            (!owner->extension_dock_ || owner->extension_dock_->ConsentParent(
                                            requester.get()) != parent.get()))
          return false;
        return popup_active
                   ? owner->extension_panel_.ActiveFor(source.page.get())
                   : GetForegroundWindow() == owner->host_;
      }
    };
    auto pending = std::make_unique<Decision>(
        Decision{owner,
                 *target,
                 parent->GetWeakPtr(),
                 parent->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                 native_parent->GetWeakPtrAsWindow(),
                 base::WrapRefCounted(requester),
                 owner->Sidebar().space_id,
                 std::move(reply),
                 {},
                 {}});
    if (!pending->Current(popup)) {
      std::move(pending->reply).Run(false, false);
      return;
    }
    // Keep protection alive through the entire asynchronous WinUI decision.
    // Closing PiP or hiding a popup can reenter navigation and ownership.
    pending->disallow_picture =
        std::make_unique<ScopedDisallowPictureInPicture>();
    if (popup && pending->Current(true)) {
      pending->restore = owner->extension_panel_.HideForConsent();
      if (owner && pending->parent)
        SetForegroundWindow(owner->host_);
    }
    if (!pending->Current() || (popup && !pending->restore)) {
      if (pending->restore)
        std::move(pending->restore).Run(false);
      std::move(pending->reply).Run(false, false);
      return;
    }
    auto text = base::UTF16ToWide(message);
    if (owner->show_prompt_(
            owner->RegularApplicationQuitSource(),
            PromptKind::kExtensionConsent, base::UTF16ToWide(title).c_str(),
            text.data(), text.size(), base::UTF8ToWide(origin).c_str(), nullptr,
            0, base::UTF16ToWide(accept).c_str(),
            base::UTF16ToWide(cancel).c_str(), offer_hosts, pending.get(),
            [](void* opaque, bool yes, const wchar_t*, size_t, bool grant) {
              std::unique_ptr<Decision> answer(static_cast<Decision*>(opaque));
              const bool restoring = !!answer->restore;
              const bool current = answer->Current();
              if (restoring)
                std::move(answer->restore).Run(current);
              const bool approved =
                  yes && current && (!restoring || answer->Current(true));
              std::move(answer->reply).Run(approved, approved && grant);
            })) {
      pending.release();
      return;
    }
    if (pending->restore) {
      const bool current = pending->Current();
      std::move(pending->restore).Run(current);
    }
    reply = std::move(pending->reply);
    break;
  }
  std::move(reply).Run(false, false);
}

struct ToolSession {
  uint64_t token = 0;
  std::optional<PinnedPageActionTarget> target;
  std::string space, profile;
};
ToolSession regular_tools_, private_tools_, toolbar_tools_, private_toolbar_;
std::unique_ptr<tools::ActionUpdates> action_updates_;
std::unique_ptr<tools::ActionUpdates> private_action_updates_;
std::string private_pins_;
bool refresh_pins_queued_ = false;
void QueuePinRefresh() {
  if (refresh_pins_queued_)
    return;
  refresh_pins_queued_ = true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&WindowsWindow::RefreshPins, weak_factory_.GetWeakPtr()));
}

void RefreshPins() {
  refresh_pins_queued_ = false;
  auto weak = weak_factory_.GetWeakPtr();
  for (bool priv : {false, true}) {
    if (!weak)
      return;
    const auto& session = priv ? private_toolbar_ : toolbar_tools_;
    auto current =
        priv ? CurrentPrivatePageActionTarget() : CurrentPinnedPanelTarget();
    if (current && session.target &&
        SamePinnedPageActionTarget(*current, *session.target))
      BindPageTools(*current, priv, true, true);
  }
}

void ClearToolbarTools(bool priv = false) {
  auto& session = priv ? private_toolbar_ : toolbar_tools_;
  if (!session.token)
    return;
  const auto source = std::exchange(session, ToolSession{});
  (priv ? private_action_updates_ : action_updates_).reset();
  auto weak = weak_factory_.GetWeakPtr();
  if (source.target && source.target->page &&
      extension_panel_.web_contents() == source.target->page.get())
    extension_panel_.Reset();
  if (weak && !session.token && set_page_tools_ &&
      (priv ? private_page_actions_bound_ && private_tab_context_
            : pinned_page_actions_bound_))
    set_page_tools_(priv ? private_key_.window : host_,
                    priv ? static_cast<void*>(private_tab_context_.get())
                         : PresentationContext(),
                    nullptr);
}

bool EmptyExtensionOwner(const std::string& space,
                         const std::string& profile) const {
  if (active() || !pinned_page_actions_bound_ ||
      !HasRegularBrowsingContainer() || command_open_ || pinned_library_ ||
      pinned_permission_ || pinned_password_ || ApplicationQuitPending() ||
      space.empty() || profile.empty())
    return false;
  const auto current = Sidebar();
  return current.selected_tab_id.empty() && current.space_id == space &&
         ActiveSpaceProfileID() == profile &&
         IsWorkspaceSpaceAccessible(space) &&
         IsWorkspaceProfileAccessible(profile);
}

std::wstring ExtensionProfileName(const std::string& id) {
  for (const auto& item : PinnedLibraryProfiles())
    if (item.id == id)
      return base::UTF16ToWide(item.title);
  return L"Current profile";
}

bool EmptyExtensionCommand(uint64_t token,
                           PageTool command,
                           void* sink,
                           PageToolVisitor visitor) {
  const auto& session = toolbar_tools_;
  if (!token || token != session.token || session.target ||
      !EmptyExtensionOwner(session.space, session.profile))
    return false;
  if (command == PageTool::kReadPins && visitor) {
    tools::Snapshot data;
    data.host = base::UTF16ToWide(Sidebar().space_title);
    data.profile = ExtensionProfileName(session.profile);
    data.status = L"Open a tab to see extension actions.";
    data.Visit(sink, visitor);
    return true;
  }
  if (GetForegroundWindow() != host_ || !IsWindowEnabled(host_) || GetCapture())
    return false;
  if (command == PageTool::kAdd)
    return Submit(GURL("https://chromewebstore.google.com/"), true);
  if (command != PageTool::kExtensions)
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  OpenProfileSettingsPage(
      session.profile, AVEN_PROFILE_PAGE_EXTENSIONS,
      base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, uint64_t token,
             std::string space, std::string profile) {
            return owner && owner->toolbar_tools_.token == token &&
                   owner->EmptyExtensionOwner(space, profile);
          },
          weak, token, session.space, session.profile),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, std::u16string error) {
            if (owner && !error.empty())
              owner->ShowRegularWindowWarning(u"Extensions", std::move(error));
          },
          weak));
  return true;
}

uint64_t NextToolToken() {
  static uint64_t sequence = 0;
  return ++sequence;
}

bool EmptyPrivateExtensionOwner() const {
  return private_page_actions_bound_ && private_tab_context_ && private_page_ &&
         !ApplicationQuitPending() && private_page_->EmptyExtensionWindow();
}

bool ReadEmptyPrivateExtensions(uint64_t token,
                                PageTool command,
                                void* sink,
                                PageToolVisitor visitor) {
  if (!token || token != private_toolbar_.token || private_toolbar_.target ||
      command != PageTool::kReadPins || !visitor ||
      !EmptyPrivateExtensionOwner())
    return false;
  tools::Snapshot data;
  data.state.private_page = true;
  data.status = L"Open a tab to see extension actions.";
  data.Visit(sink, visitor);
  return true;
}

void BindEmptyExtensions() {
  const auto space = Sidebar().space_id;
  const auto profile = ActiveSpaceProfileID();
  if (!set_page_tools_ || !EmptyExtensionOwner(space, profile))
    return;
  toolbar_tools_ = {NextToolToken(), std::nullopt, space, profile};
  PublishToolBinding(toolbar_tools_.token, false, true);
}

void BindPageTools(const PinnedPageActionTarget& target,
                   bool off_record,
                   bool toolbar = false,
                   bool refresh = false) {
  if (toolbar && !off_record && (pinned_permission_ || pinned_password_)) {
    ClearToolbarTools();
    return;
  }
  if (!set_page_tools_ || !target.url.SchemeIsHTTPOrHTTPS())
    return;
  auto& session = toolbar ? (off_record ? private_toolbar_ : toolbar_tools_)
                  : off_record ? private_tools_
                               : regular_tools_;
  const auto space = off_record ? std::string() : Sidebar().space_id;
  const auto* id =
      off_record || !target.page ? nullptr : ProfileID(target.page.get());
  const auto profile = id ? *id : std::string();
  // Refreshing badge text must not invalidate a focused or open launcher.
  if (toolbar && session.target && session.space == space &&
      session.profile == profile &&
      SamePinnedPageActionTarget(*session.target, target)) {
    if (refresh)
      PublishToolBinding(session.token, off_record, true);
    return;
  }
  if (toolbar && target.page) {
    auto weak = weak_factory_.GetWeakPtr();
    ClearToolbarTools(off_record);
    if (!weak || session.token || !target.page)
      return;
    (off_record ? private_action_updates_ : action_updates_) =
        std::make_unique<tools::ActionUpdates>(
            target.page.get(),
            base::BindRepeating(&WindowsWindow::QueuePinRefresh,
                                weak_factory_.GetWeakPtr()));
  }
  session = {NextToolToken(), target, space, profile};
  PublishToolBinding(session.token, off_record, toolbar);
}

void PublishToolBinding(uint64_t generation, bool off_record, bool toolbar) {
  const PageToolBinding binding{
      this, generation,
      [](void* opaque, uint64_t token, PageTool command, const wchar_t* value,
         bool enabled, void* sink, PageToolVisitor visitor) {
        auto found = LegacyCallbacks().find(opaque);
        if (found == LegacyCallbacks().end() || !found->second)
          return false;
        if (token && token == found->second->private_toolbar_.token &&
            !found->second->private_toolbar_.target)
          return found->second->ReadEmptyPrivateExtensions(token, command, sink,
                                                           visitor);
        if (token && token == found->second->toolbar_tools_.token &&
            !found->second->toolbar_tools_.target)
          return found->second->EmptyExtensionCommand(token, command, sink,
                                                      visitor);
        if (command == PageTool::kCanShare) {
          const auto owner = found->second;
          const auto target = owner->CurrentPinnedPanelTarget();
          return owner && target && token &&
                 token == owner->toolbar_tools_.token &&
                 owner->toolbar_tools_.target &&
                 SamePinnedPageActionTarget(*target,
                                            *owner->toolbar_tools_.target) &&
                 owner->ReadPageTools(*target, false).display.can_share;
        }
        if (command == PageTool::kShare) {
          const auto owner = found->second;
          const auto key = owner->CurrentShortcutRoute();
          return owner && key && key->scope == 0 && token &&
                 owner->RunBrowserShortcut(*key, "sharePage", token);
        }
        return found->second->PerformPageTool(
            token, command, value ? value : L"", enabled, sink, visitor);
      },
      toolbar};
  set_page_tools_(off_record ? private_key_.window : host_,
                  off_record ? static_cast<void*>(private_tab_context_.get())
                             : PresentationContext(),
                  &binding);
}

// A pinned extension may be invoked while Reader covers the web view.
// Verify the actual pin before exiting, then recheck the same binding and
// document after WinUI releases Reader without taking renderer focus.
bool RetireReaderForExtension(const PinnedPageActionTarget& target,
                              bool toolbar,
                              uint64_t token,
                              HWND owner) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto reader = reader_;
  const auto current = [&] {
    if (!weak || !reader || reader_ != reader || !MatchesReader(target) ||
        owner != host_ || (toolbar && GetForegroundWindow() != owner) ||
        ApplicationQuitPending() || !pinned_page_actions_bound_ ||
        pinned_permission_ || pinned_password_)
      return false;
    const auto& session = toolbar ? toolbar_tools_ : regular_tools_;
    const auto* id = target.page ? ProfileID(target.page.get()) : nullptr;
    if (!id || *id != session.profile || Sidebar().space_id != session.space ||
        session.token != token || !session.target ||
        !SamePinnedPageActionTarget(target, *session.target))
      return false;
    if (toolbar ? pinned_page_action_target_.has_value()
                : !pinned_page_action_target_ ||
                      !SamePinnedPageActionTarget(target,
                                                  *pinned_page_action_target_))
      return false;
    auto fresh = CurrentPinnedPanelTarget();
    return fresh && SamePinnedPageActionTarget(target, *fresh);
  };
  if (!current() || !reader->showing)
    return false;
  ExitReader(/*restore_focus=*/false);
  if (!current() || reader->showing)
    return false;
  // WinUI's Page Actions popup may own foreground until dismissal. As
  // before Reader exit, can_act verifies that exact popup and its owner.
  const bool available =
      toolbar ? can_use_page_history_ && can_use_page_history_(owner)
              : pinned_page_actions_->can_act(owner, PresentationContext());
  return available && current() && !reader->showing;
}

tools::PictureTarget regular_picture_, private_picture_;

bool PerformPageTool(uint64_t token,
                     PageTool command,
                     const std::wstring& value,
                     bool enabled,
                     void* sink,
                     PageToolVisitor visitor) {
  auto weak = weak_factory_.GetWeakPtr();
  const bool priv =
      token == private_tools_.token || token == private_toolbar_.token;
  const bool toolbar =
      token == toolbar_tools_.token || token == private_toolbar_.token;
  const bool toolbar_only = command == PageTool::kReadPins ||
                            command == PageTool::kToolbarExtension ||
                            command == PageTool::kExtensionAnchor;
  if (!toolbar && toolbar_only)
    return false;
  if (toolbar && !toolbar_only && command != PageTool::kPin &&
      command != PageTool::kRunExtension &&
      (priv || (command != PageTool::kExtensions && command != PageTool::kAdd)))
    return false;
  const auto& session = toolbar ? (priv ? private_toolbar_ : toolbar_tools_)
                        : priv  ? private_tools_
                                : regular_tools_;
  if (!token || session.token != token || !session.target ||
      !pinned_page_actions_ || ApplicationQuitPending() ||
      (!priv && (pinned_password_ || pinned_permission_)))
    return false;
  const auto current =
      priv ? CurrentPrivatePageActionTarget() : CurrentPinnedPanelTarget();
  if (!current || !SamePinnedPageActionTarget(*current, *session.target))
    return false;
  const auto space = session.space;
  const auto profile_id = session.profile;
  const auto matches_profile = [&] {
    if (priv)
      return true;
    const auto* id = current->page ? ProfileID(current->page.get()) : nullptr;
    return id && !profile_id.empty() && *id == profile_id && !space.empty() &&
           space == Sidebar().space_id;
  };
  if (!matches_profile())
    return false;
  const HWND owner = priv ? private_key_.window : host_;
  const auto reader = reader_;
  const bool in_reader = !priv && reader && reader->showing;
  if (command == PageTool::kReadStreaming && (priv || in_reader))
    return false;
  if (toolbar && command != PageTool::kReadPins &&
      command != PageTool::kExtensionAnchor) {
    if (GetForegroundWindow() != owner ||
        (priv && private_reader_ && private_reader_->showing &&
         command != PageTool::kPin) ||
        (priv ? private_page_action_target_ : pinned_page_action_target_) ||
        (!priv && (!can_use_page_history_ ||
                   (!in_reader && !can_use_page_history_(host_)))) ||
        !weak || GetForegroundWindow() != owner)
      return false;
  } else if (!toolbar && command != PageTool::kRead &&
             command != PageTool::kReadAppearance &&
             command != PageTool::kReadStreaming) {
    const auto& opened =
        priv ? private_page_action_target_ : pinned_page_action_target_;
    if (!opened || !SamePinnedPageActionTarget(*current, *opened) ||
        !pinned_page_actions_->can_act(
            owner, priv ? static_cast<void*>(private_tab_context_.get())
                        : PresentationContext()) ||
        !weak)
      return false;
  }
  // The WinUI admission callbacks can reenter navigation, switch Space or
  // replace the binding. Do not use the earlier document until checked.
  const auto ready =
      priv ? CurrentPrivatePageActionTarget() : CurrentPinnedPanelTarget();
  if (session.token != token || !ready ||
      !SamePinnedPageActionTarget(*current, *ready) || !matches_profile() ||
      (!priv && (pinned_permission_ || pinned_password_)))
    return false;
  auto* page = current->page.get();
  if (!page || !current->url.SchemeIsHTTPOrHTTPS())
    return false;
  auto* profile = Profile::FromBrowserContext(page->GetBrowserContext());
  if (!profile || profile->IsOffTheRecord() != priv)
    return false;
  const auto& url = current->url;
  const auto text = base::WideToUTF8(value);
  tools::Snapshot data;
  auto& state = data.state;
  auto& picture = priv ? private_picture_ : regular_picture_;
  if (command == PageTool::kCounts || command == PageTool::kRead) {
    if (!visitor)
      return false;
    picture = tools::Media(page, state, token, !priv);
    const auto counts = BlockCounts(page);
    state.ads = counts.ads;
    state.trackers = counts.trackers;
    state.requests = counts.requests;
    if (command == PageTool::kCounts) {
      data.Visit(sink, visitor);
      return true;
    }
  }
  if (priv && !toolbar && command != PageTool::kRead &&
      command != PageTool::kPicture && command != PageTool::kRunExtension)
    return false;
  switch (command) {
    case PageTool::kExtensionAnchor: {
      if (enabled && sink) {
        using FocusReturn = tools::ExtensionPanel::FocusReturn;
        switch (extension_panel_.TakeFocusReturn(text)) {
          case FocusReturn::kWaiting:
            return true;
          case FocusReturn::kReady:
            static_cast<ExtensionAnchor*>(sink)->restore_focus =
                GetForegroundWindow() == owner;
            return false;
          case FocusReturn::kNone:
            break;
        }
      }
      return extension_panel_.Anchor(page, text, current->viewport,
                                     static_cast<const POINT*>(sink));
    }
    case PageTool::kReadStreaming: {
      if (!visitor)
        return false;
      const auto core = GetProfileSettingsCore();
      const auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
      const auto status =
          module
              ? reinterpret_cast<decltype(&aven_core_streaming_page_status)>(
                    GetProcAddress(module, "aven_core_streaming_page_status"))
              : nullptr;
      if (!core || !status)
        return false;
      const auto tab = SidebarPageTabID(page);
      switch (status(core->workspace, space.c_str(), tab.c_str(),
                     profile_id.c_str(), url.spec().c_str(), priv)) {
        case AVEN_STREAMING_LISTED:
          data.status =
              L"This site is on Aven’s candidate list. Videos that "
              L"require Widevine won’t play in this build.";
          break;
        case AVEN_STREAMING_STANDARD:
          data.status =
              L"Videos that require Widevine won’t play in this "
              L"build.";
          break;
        default:
          return false;
      }
      data.Visit(sink, visitor);
      return true;
    }
    case PageTool::kRead:
    case PageTool::kAllowAds:
    case PageTool::kAllowTrackers:
    case PageTool::kReadPins:
    case PageTool::kToolbarExtension:
    case PageTool::kPin:
    case PageTool::kTransparent:
    case PageTool::kEnableTransparency:
    case PageTool::kRestoreElement:
    case PageTool::kReadAppearance:
    case PageTool::kCleanup:
    case PageTool::kCSS:
    case PageTool::kUpdate:
    case PageTool::kReset:
      break;
    case PageTool::kAppearance:
    case PageTool::kHideElement:
    case PageTool::kPicture:
    case PageTool::kAdd:
    case PageTool::kExtensions:
    case PageTool::kRunExtension: {
      if (command == PageTool::kHideElement &&
          (!CurrentAppearance() || !screenshot::Allowed(*page)))
        return false;
      if (command == PageTool::kAppearance && !pinned_settings_general_)
        return false;
      const auto requested = picture;
      if (command == PageTool::kPicture &&
          (requested.token != token || !requested.Current(page)))
        return false;
      if (command != PageTool::kPicture && in_reader &&
          (reader_ != reader ||
           !RetireReaderForExtension(*current, toolbar, token, owner)))
        return false;
      if (priv && !toolbar && command == PageTool::kRunExtension &&
          (!RetirePanelReader(*current, true) || !weak ||
           private_tools_.token != token))
        return false;
      if (!toolbar) {
        if (priv)
          ClosePrivatePageActions(false);
        else
          ClosePinnedPageActions(false);
      }
      if (!weak)
        return false;
      auto check =
          priv ? CurrentPrivatePageActionTarget() : CurrentPinnedPanelTarget();
      if (!check || !SamePinnedPageActionTarget(*current, *check) ||
          (toolbar && session.token != token) ||
          GetForegroundWindow() != owner || ApplicationQuitPending() ||
          !matches_profile() ||
          (!priv && (pinned_permission_ || pinned_password_ ||
                     pinned_page_action_target_)) ||
          (priv && private_page_action_target_))
        return false;
      switch (command) {
        case PageTool::kHideElement:
          return BeginElementPicker(*page);
        case PageTool::kAppearance: {
          if (!OpenPinnedSettings() || !weak || !matches_profile() ||
              !pinned_settings_general_)
            return false;
          // Finish dismissal and activation before showing a XAML dialog in
          // the Settings window. A queued request never follows a new tab.
          return base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
              FROM_HERE,
              base::BindOnce(
                  [](base::WeakPtr<WindowsWindow> window,
                     PinnedPageActionTarget source, uint64_t presentation,
                     std::string space, std::string profile) {
                    if (!window ||
                        window->pinned_search_presentation_ != presentation ||
                        !window->pinned_settings_general_ ||
                        window->Sidebar().space_id != space)
                      return;
                    const auto selected = window->CurrentPinnedPanelTarget();
                    if (!selected ||
                        !SamePinnedPageActionTarget(source, *selected))
                      return;
                    const auto* id = window->ProfileID(selected->page.get());
                    if (id && *id == profile)
                      window->pinned_settings_general_->edit_current(
                          window->host_, window->PinnedSettingsContext());
                  },
                  weak, *current, pinned_search_presentation_, space,
                  profile_id));
        }
        case PageTool::kPicture:
          if (!priv) {
            if (auto* players = tools::Players::FromWebContents(page))
              players->request.reset();
          }
          return requested.Apply(page);
        case PageTool::kAdd: {
          // A typed new tab uses the Space default. An opener-bound link
          // preserves the selected page’s actual profile in mixed Spaces.
          content::OpenURLParams params(
              GURL("https://chromewebstore.google.com/"), content::Referrer(),
              WindowOpenDisposition::kNewForegroundTab,
              ui::PAGE_TRANSITION_AUTO_BOOKMARK, false);
          params.user_gesture = true;
          return page->GetDelegate() == this &&
                 page->GetDelegate()->OpenURLFromTab(page, params, {});
        }
        case PageTool::kExtensions: {
          OpenProfileSettingsPage(
              profile_id, AVEN_PROFILE_PAGE_EXTENSIONS,
              base::BindRepeating(
                  [](base::WeakPtr<WindowsWindow> owner,
                     base::WeakPtr<content::WebContents> source,
                     content::WeakDocumentPtr document, std::string profile_id,
                     std::string space) {
                    const auto* current_id =
                        owner && source ? owner->ProfileID(source.get())
                                        : nullptr;
                    return current_id && *current_id == profile_id &&
                           owner->Sidebar().space_id == space &&
                           owner->active() == source.get() &&
                           document.AsRenderFrameHostIfValid() ==
                               source->GetPrimaryMainFrame() &&
                           owner->IsWorkspacePageAccessible(source.get());
                  },
                  weak, page->GetWeakPtr(),
                  page->GetPrimaryMainFrame()->GetWeakDocumentPtr(), profile_id,
                  space),
              base::BindOnce(
                  [](base::WeakPtr<WindowsWindow> owner, std::u16string error) {
                    if (owner && !error.empty())
                      owner->ShowRegularWindowWarning(u"Extensions",
                                                      std::move(error));
                  },
                  weak));
          return true;
        }
        case PageTool::kRunExtension:
          return RunExtension(page, text, priv, space, profile_id);
        default:
          return false;
      }
    }
    default:
      return false;
  }
  const auto core = GetContentBlockingCore();
  const auto preferences = ReadPageTools(*current, priv);
  const auto& display = preferences.display;
  state.blocking = display.blocking;
  state.allow_ads = display.allow_ads;
  state.allow_trackers = display.allow_trackers;
  if (command == PageTool::kAllowAds)
    return ApplyPagePreference(
        enabled ? PageAction::kAllowAds : PageAction::kBlockAds, preferences);
  if (command == PageTool::kAllowTrackers)
    return ApplyPagePreference(
        enabled ? PageAction::kAllowTrackers : PageAction::kBlockTrackers,
        preferences);
  if (command == PageTool::kTransparent)
    return ApplyPagePreference(enabled ? PageAction::kEnableTransparency
                                       : PageAction::kDisableTransparency,
                               preferences);
  const auto& host = preferences.style_host;
  auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  if (command == PageTool::kRead || command == PageTool::kPin || toolbar) {
    data.host = toolbar ? (priv ? L"Private window"
                                : base::UTF16ToWide(Sidebar().space_title))
                        : base::UTF8ToWide(url.host());
    state.security = static_cast<int>(PageActionSecurity(page));
    state.private_page = priv;
    if (!toolbar) {
      if (auto* entry = page->GetController().GetLastCommittedEntry())
        data.favicon = PageFavicon::Encode(entry->GetFavicon().image);
    }
    auto available = tools::Actions(page, data);
    if (!weak || !matches_profile() || session.token != token)
      return false;
    data.profile = priv ? L"Private" : ExtensionProfileName(profile_id);
    if (!weak || !matches_profile() || session.token != token)
      return false;
    if (priv && toolbar) {
      // The private window never consults regular profile preferences.
      data.order_pins = true;
      if (command == PageTool::kPin) {
        auto toggle =
            module
                ? reinterpret_cast<decltype(&aven_core_session_extension_pins)>(
                      GetProcAddress(module,
                                     "aven_core_session_extension_pins"))
                : nullptr;
        std::string next;
        if (!toggle ||
            !toggle(private_pins_.c_str(), available.c_str(), text.c_str(),
                    &next, [](void* ctx, const char* key) {
                      auto& pins = *static_cast<std::string*>(ctx);
                      if (!pins.empty())
                        pins += ',';
                      pins += key;
                    }))
          return false;
        private_pins_ = std::move(next);
        QueuePinRefresh();
        return true;
      }
      for (const auto& id :
           base::SplitString(private_pins_, ",", base::KEEP_WHITESPACE,
                             base::SPLIT_WANT_NONEMPTY))
        data.SelectPin(base::UTF8ToWide(id));
    } else if (!priv) {
      using Pins =
          int32_t (*)(void*, const char*, const char*, const char*, const char*,
                      void*, void (*)(void*, const char*));
      auto pins = module ? reinterpret_cast<Pins>(GetProcAddress(
                               module, "aven_core_space_extension_pins"))
                         : nullptr;
      if (pins && core) {
        data.order_pins = toolbar;
        const bool saved =
            pins(core->workspace, profile_id.c_str(), space.c_str(),
                 available.c_str(),
                 command == PageTool::kPin ? text.c_str() : nullptr, &data,
                 [](void* ctx, const char* key) {
                   static_cast<tools::Snapshot*>(ctx)->SelectPin(
                       base::UTF8ToWide(key));
                 });
        if (!weak || !matches_profile() || session.token != token)
          return false;
        if (command == PageTool::kPin) {
          auto fresh = CurrentPinnedPanelTarget();
          if (!saved || !fresh || !SamePinnedPageActionTarget(*current, *fresh))
            return false;
          for (const auto& candidate : RegularWindowOwners()) {
            auto* window = candidate
                               ? static_cast<WindowsWindow*>(candidate.get())
                               : nullptr;
            if (window && window->toolbar_tools_.profile == profile_id &&
                window->toolbar_tools_.space == space)
              window->QueuePinRefresh();
          }
          return true;
        }
      }
    }
    if (command == PageTool::kPin)
      return false;
    if (command == PageTool::kReadPins) {
      if (!visitor)
        return false;
      data.Visit(sink, visitor);
      return true;
    }
    if (command == PageTool::kToolbarExtension) {
      for (const auto& item : data.extensions) {
        if (item.key == value && item.selected && item.enabled && weak) {
          if (in_reader &&
              (reader_ != reader ||
               !RetireReaderForExtension(*current, true, token, owner)))
            return false;
          auto check = priv ? CurrentPrivatePageActionTarget()
                            : CurrentPinnedPanelTarget();
          return check && SamePinnedPageActionTarget(*current, *check) &&
                 session.token == token && matches_profile() &&
                 RunExtension(check->page.get(), text, priv, space, profile_id);
        }
      }
      return false;
    }
  }
  auto* styles = display.styles ? SiteStyles() : nullptr;
  if (styles && styles->available()) {
    auto service = styles->service();
    const auto& api = service->core;
    const auto key = AVEN_BROWSER_PREF_TRANSPARENT_WEB_CONTENT;
    if (command == PageTool::kUpdate)
      return styles->Check(true);
    if (command == PageTool::kEnableTransparency) {
      char* error = nullptr;
      bool saved = api.set_preference(api.workspace, key, 1, &error) == 0;
      if (error)
        api.dispose(error);
      if (saved && weak && SiteStyles())
        SiteStyles()->PreferencesChanged();
      return saved;
    }
    const std::unique_ptr<void, decltype(api.draft_close)> draft(
        api.draft_open(service->value, host.c_str()), api.draft_close);
    if (draft) {
      state.styles =
          api.draft_visit(draft.get(), &data,
                          [](void* ctx, const char*, int32_t on,
                             const char* css, int32_t custom, int32_t) {
                            auto& dst = *static_cast<tools::Snapshot*>(ctx);
                            dst.state.transparent = on;
                            dst.state.custom = custom;
                            dst.css = base::UTF8ToWide(css);
                          });
      if (command == PageTool::kReadAppearance) {
        if (!visitor || !state.styles || !api.appearance || !api.element ||
            !pinned_settings_general_)
          return false;
        if (api.appearance(
                draft.get(), -1, &data,
                [](void* ctx, const char* selector, const char* label) {
                  static_cast<tools::Snapshot*>(ctx)->cleanup.push_back(
                      {base::UTF8ToWide(selector),
                       base::UTF8ToWide(label),
                       {},
                       false,
                       true,
                       {}});
                }) < 0)
          return false;
        data.Visit(sink, visitor);
        return true;
      }
      int32_t global = 0;
      state.globally_enabled =
          api.get_preference(api.workspace, key, &global) && global;
      using Cleanup = int32_t (*)(
          void*, const char*, int32_t, void*,
          void (*)(void*, const char*, const char*, const char*, int32_t));
      auto cleanup = module ? reinterpret_cast<Cleanup>(GetProcAddress(
                                  module, "aven_core_site_style_cleanup"))
                            : nullptr;
      if (command == PageTool::kRead) {
        api.visit(
            service->value, host.c_str(), &data,
            [](void* ctx, int32_t on, int32_t, int32_t updating, double,
               int64_t, const char* error) {
              auto& dst = *static_cast<tools::Snapshot*>(ctx);
              dst.state.updating = updating;
              dst.state.globally_enabled = on;
              if (error)
                dst.status = base::UTF8ToWide(error);
            },
            [](void*, const char*, int32_t, int32_t) {});
        if (cleanup)
          cleanup(draft.get(), nullptr, 0, &data,
                  [](void* ctx, const char* id, const char* title,
                     const char* detail, int32_t on) {
                    static_cast<tools::Snapshot*>(ctx)->cleanup.push_back(
                        {base::UTF8ToWide(id),
                         base::UTF8ToWide(title),
                         base::UTF8ToWide(detail),
                         on != 0,
                         true,
                         {}});
                  });
      } else {
        if (!state.styles)
          return false;
        if (command == PageTool::kRestoreElement) {
          if (!api.element || !api.element(draft.get(), text.c_str(), false))
            return false;
        } else if (command == PageTool::kCleanup) {
          if (!cleanup ||
              !cleanup(draft.get(), text.c_str(), enabled, nullptr, nullptr))
            return false;
        } else if (command == PageTool::kCSS) {
          if ((api.appearance &&
               api.appearance(draft.get(), 1, nullptr, nullptr) < 0) ||
              !api.draft_edit(draft.get(), host.c_str(), state.transparent,
                              text.c_str()))
            return false;
        } else if (command != PageTool::kReset)
          return false;
        char* error = nullptr;
        bool saved = api.draft_save(draft.get(), command == PageTool::kReset,
                                    &error) == 0;
        if (error)
          api.dispose(error);
        if (saved && weak && SiteStyles())
          SiteStyles()->RulesChanged();
        return saved;
      }
    }
  }
  if (command != PageTool::kRead)
    return false;
  data.Visit(sink, visitor);
  return true;
}
