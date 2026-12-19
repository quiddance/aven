// Included inside WindowsWindow. Commands carry the opening document identity
// and must be admitted again before reading or changing the effective profile.
SetPageTools set_page_tools_ = nullptr;
tools::ExtensionPanel extension_panel_;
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
      if (!owner->extension_panel_.Owns(sender))
        continue;
      if (!page || owner->extension_panel_.Source(id) != page)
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
  for (const auto& [key, owner] : LegacyCallbacks()) {
    if (!owner || !owner->active() ||
        owner->active()->GetBrowserContext() != profile ||
        !owner->IsWorkspacePageAccessible(owner->active()) ||
        GetForegroundWindow() != owner->host_)
      continue;
    owner->toolbar_tools_ = {};
    owner->UpdatePinnedPageActions();
    if (owner)
      owner->ShowRegularWindowWarning(
          u"Extension installed",
          base::UTF8ToUTF16(name) + u" is available in Page Actions.");
    return;
  }
}
static void ShowExtensionConsent(content::WebContents* sender,
                                 content::BrowserContext* profile,
                                 const std::u16string& title,
                                 const std::u16string& message,
                                 const std::string& origin,
                                 const std::u16string& accept,
                                 const std::u16string& cancel,
                                 bool offer_hosts,
                                 ExtensionRoutes::Reply reply) {
  for (const auto& [key, owner] : LegacyCallbacks()) {
    if (!owner || !owner->show_prompt_ || !owner->active() || !profile ||
        profile->IsOffTheRecord())
      continue;
    auto* page = owner->active();
    if (page->GetBrowserContext() != profile ||
        !owner->IsWorkspacePageAccessible(page))
      continue;
    bool popup = owner->extension_panel_.ActiveFor(page) &&
                 (!sender || owner->extension_panel_.Owns(sender));
    if (sender && sender != page && !popup)
      continue;
    if (!popup && GetForegroundWindow() != owner->host_)
      continue;
    struct Decision {
      base::WeakPtr<WindowsWindow> owner;
      base::WeakPtr<content::WebContents> page;
      content::WeakDocumentPtr document;
      ExtensionRoutes::Reply reply;
      base::OnceClosure restore;
    };
    auto pending = std::make_unique<Decision>(
        Decision{owner,
                 page->GetWeakPtr(),
                 page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                 std::move(reply),
                 {}});
    if (popup) {
      pending->restore = owner->extension_panel_.HideForConsent();
      if (!pending->owner || !pending->page) {
        std::move(pending->reply).Run(false, false);
        return;
      }
      SetForegroundWindow(pending->owner->host_);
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
              bool current =
                  answer->owner && answer->page &&
                  answer->owner->active() == answer->page.get() &&
                  answer->document.AsRenderFrameHostIfValid() ==
                      answer->page->GetPrimaryMainFrame() &&
                  answer->owner->IsWorkspacePageAccessible(answer->page.get());
              if (current && answer->restore &&
                  GetForegroundWindow() == answer->owner->host_)
                std::move(answer->restore).Run();
              std::move(answer->reply).Run(yes && current, grant);
            })) {
      pending.release();
      return;
    }
    if (pending->restore)
      std::move(pending->restore).Run();
    reply = std::move(pending->reply);
    break;
  }
  std::move(reply).Run(false, false);
}

struct ToolSession {
  uint64_t token = 0;
  std::optional<PinnedPageActionTarget> target;
};
ToolSession regular_tools_, private_tools_, toolbar_tools_;
void BindPageTools(const PinnedPageActionTarget& target,
                   bool off_record,
                   bool toolbar = false) {
  if (!set_page_tools_)
    return;
  static uint64_t sequence = 0;
  auto& session = toolbar      ? toolbar_tools_
                  : off_record ? private_tools_
                               : regular_tools_;
  if (toolbar && session.target &&
      SamePinnedPageActionTarget(*session.target, target))
    return;
  session = {++sequence, target};
  const PageToolBinding binding{
      this, session.token,
      [](void* opaque, uint64_t token, PageTool command, const wchar_t* value,
         bool enabled, void* sink, PageToolVisitor visitor) {
        auto found = LegacyCallbacks().find(opaque);
        if (found == LegacyCallbacks().end() || !found->second)
          return false;
        return found->second->PerformPageTool(
            token, command, value ? value : L"", enabled, sink, visitor);
      },
      toolbar};
  set_page_tools_(off_record ? private_key_.window : host_,
                  off_record ? static_cast<void*>(private_tab_context_.get())
                             : PresentationContext(),
                  &binding);
}

bool PerformPageTool(uint64_t token,
                     PageTool command,
                     const std::wstring& value,
                     bool enabled,
                     void* sink,
                     PageToolVisitor visitor) {
  auto weak = weak_factory_.GetWeakPtr();
  const bool priv = token == private_tools_.token;
  const bool toolbar = token == toolbar_tools_.token;
  if (toolbar != (command == PageTool::kReadPins ||
                  command == PageTool::kToolbarExtension))
    return false;
  const auto& session = toolbar ? toolbar_tools_
                        : priv  ? private_tools_
                                : regular_tools_;
  if (!token || session.token != token || !session.target ||
      !pinned_page_actions_)
    return false;
  const auto current =
      priv ? CurrentPrivatePageActionTarget() : CurrentPinnedPageActionTarget();
  if (!current || !SamePinnedPageActionTarget(*current, *session.target))
    return false;
  const HWND owner = priv ? private_key_.window : host_;
  if (command == PageTool::kToolbarExtension) {
    if (GetForegroundWindow() != host_ || pinned_page_action_target_ ||
        pinned_permission_ || pinned_password_ || !can_use_page_history_ ||
        !can_use_page_history_(host_) || !weak)
      return false;
  } else if (!toolbar && command != PageTool::kRead) {
    const auto& opened =
        priv ? private_page_action_target_ : pinned_page_action_target_;
    if (!opened || !SamePinnedPageActionTarget(*current, *opened) ||
        !pinned_page_actions_->can_act(
            owner, priv ? static_cast<void*>(private_tab_context_.get())
                        : PresentationContext()) ||
        !weak)
      return false;
  }
  auto* page = current->page.get();
  if (!page || !current->url.SchemeIsHTTPOrHTTPS())
    return false;
  auto* profile = Profile::FromBrowserContext(page->GetBrowserContext());
  if (!profile || profile->IsOffTheRecord() != priv)
    return false;
  auto url = current->url;
  std::string host(url.host());
  if (host.ends_with('.'))
    host.pop_back();
  if (host.empty())
    return false;
  const auto text = base::WideToUTF8(value);
  tools::Snapshot data;
  auto& state = data.state;
  if (command == PageTool::kCounts || command == PageTool::kRead) {
    if (!visitor)
      return false;
    const auto counts = BlockCounts(page);
    state.ads = counts.ads;
    state.trackers = counts.trackers;
    if (command == PageTool::kCounts) {
      data.Visit(sink, visitor);
      return true;
    }
  }
  switch (command) {
    case PageTool::kRead:
    case PageTool::kAllowAds:
    case PageTool::kAllowTrackers:
    case PageTool::kReadPins:
    case PageTool::kToolbarExtension:
    case PageTool::kPin:
    case PageTool::kTransparent:
    case PageTool::kEnableTransparency:
    case PageTool::kCleanup:
    case PageTool::kCSS:
    case PageTool::kUpdate:
    case PageTool::kReset:
      break;
    default: {
      if (priv &&
          (command == PageTool::kAdd || command == PageTool::kExtensions))
        return false;
      if (priv)
        ClosePrivatePageActions(false);
      else
        ClosePinnedPageActions(false);
      if (!weak)
        return false;
      auto check = priv ? CurrentPrivatePageActionTarget()
                        : CurrentPinnedPageActionTarget();
      if (!check || !SamePinnedPageActionTarget(*current, *check))
        return false;
      switch (command) {
        case PageTool::kShare: {
          if (priv && !private_page_share_)
            private_page_share_ =
                std::make_unique<windows::WindowsPageShare>(owner);
          auto* share =
              priv ? private_page_share_.get() : native_spaces_.share.get();
          return share && share->Share(base::UTF8ToWide(url.spec()),
                                       base::UTF16ToWide(page->GetTitle()));
        }
        case PageTool::kSave:
          return tools::CanSave(page) &&
                 windows::PerformShortcutPageAction(*page, "savePage");
        case PageTool::kPrint:
          return windows::PerformShortcutPageAction(*page, "printPage");
        case PageTool::kReload:
          return windows::PerformShortcutPageAction(*page, "reload");
        case PageTool::kPicture:
          return tools::Picture(page);
        case PageTool::kSettings:
          chrome::ShowSiteSettings(profile, url);
          return true;
        case PageTool::kAdd:
          return Submit(GURL("https://chromewebstore.google.com/"), true);
        case PageTool::kExtensions: {
          const auto* id = ProfileID(page);
          if (!id)
            return false;
          OpenProfileSettingsPage(
              *id, AVEN_PROFILE_PAGE_EXTENSIONS,
              base::BindRepeating(
                  [](base::WeakPtr<WindowsWindow> owner,
                     base::WeakPtr<content::WebContents> source,
                     content::WeakDocumentPtr document) {
                    return owner && source && owner->active() == source.get() &&
                           document.AsRenderFrameHostIfValid() ==
                               source->GetPrimaryMainFrame() &&
                           owner->IsWorkspacePageAccessible(source.get());
                  },
                  weak, page->GetWeakPtr(),
                  page->GetPrimaryMainFrame()->GetWeakDocumentPtr()),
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
          return extension_panel_.Run(page, text);
        default:
          return false;
      }
    }
  }
  const auto core = GetContentBlockingCore();
  if (command == PageTool::kRead || command == PageTool::kAllowAds ||
      command == PageTool::kAllowTrackers) {
    if (const auto blocking = RefreshContentBlocking()) {
      state.blocking = ContentBlockingAvailable();
      const auto match = blocking->exceptions.find(host);
      int flags = match == blocking->exceptions.end() ? 0 : match->second;
      state.allow_ads = (flags & 1) != 0;
      state.allow_trackers = (flags & 2) != 0;
      if (command != PageTool::kRead) {
        if (!core || !state.blocking)
          return false;
        char* error = nullptr;
        const auto saved = core->set_exception(
            core->workspace, host.c_str(),
            command == PageTool::kAllowAds ? enabled : state.allow_ads,
            command == PageTool::kAllowTrackers ? enabled
                                                : state.allow_trackers,
            0, &error);
        if (error)
          core->dispose(error);
        return saved == 0 && weak && RefreshContentBlocking().has_value();
      }
    } else if (command != PageTool::kRead)
      return false;
  }
  auto module = GetModuleHandleW(L"AvenCoreDesktopBridge.dll");
  if (command == PageTool::kRead || command == PageTool::kPin || toolbar) {
    data.host = base::UTF8ToWide(host);
    state.security = static_cast<int>(PageActionSecurity(page));
    state.private_page = priv;
    if (!toolbar) {
      tools::Media(page, state);
      if (auto* entry = page->GetController().GetLastCommittedEntry())
        data.favicon = PageFavicon::Encode(entry->GetFavicon().image);
    }
    auto available = tools::Actions(page, data);
    if (toolbar && available.empty())
      return false;
    data.profile = priv ? L"Private" : L"Current profile";
    if (!priv) {
      const auto* id = ProfileID(page);
      if (id) {
        if (!toolbar)
          for (const auto& item : PinnedLibraryProfiles())
            if (item.id == *id)
              data.profile = base::UTF16ToWide(item.title);
        using Pins = int32_t (*)(void*, const char*, const char*, const char*,
                                 void*, void (*)(void*, const char*));
        auto pins = module ? reinterpret_cast<Pins>(GetProcAddress(
                                 module, "aven_core_profile_extension_pins"))
                           : nullptr;
        if (pins && core) {
          const bool saved =
              pins(core->workspace, id->c_str(), available.c_str(),
                   command == PageTool::kPin ? text.c_str() : nullptr, &data,
                   [](void* ctx, const char* key) {
                     for (auto& item :
                          static_cast<tools::Snapshot*>(ctx)->extensions)
                       if (item.key == base::UTF8ToWide(key))
                         item.selected = true;
                   });
          if (command == PageTool::kPin)
            return saved;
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
          auto check = CurrentPinnedPageActionTarget();
          return check && SamePinnedPageActionTarget(*current, *check) &&
                 extension_panel_.Run(check->page.get(), text);
        }
      }
      return false;
    }
  }
  auto* styles = priv ? nullptr : SiteStyles();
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
        if (command == PageTool::kCleanup) {
          if (!cleanup ||
              !cleanup(draft.get(), text.c_str(), enabled, nullptr, nullptr))
            return false;
        } else if (command == PageTool::kCSS ||
                   command == PageTool::kTransparent) {
          auto css =
              command == PageTool::kCSS ? text : base::WideToUTF8(data.css);
          if (!api.draft_edit(draft.get(), host.c_str(),
                              command == PageTool::kTransparent
                                  ? enabled
                                  : state.transparent,
                              css.c_str()))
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

// Keep only weak references to live regular documents. The media observer
// owns pause, dismissal and PiP state across Space changes and tab transfers.
SetPlayback set_playback_ = nullptr;
std::vector<base::WeakPtr<content::WebContents>> playback_pages_;
bool playback_queued_ = false;
bool playback_shown_ = false;
bool playback_background_ = false;
bool playback_minimized_ = false;
base::OneShotTimer playback_settle_;
base::RepeatingTimer playback_focus_;

bool AllowsBackgroundPicture(content::WebContents* page) const override {
  auto* players = tools::Players::FromWebContents(page);
  return players && players->visit.Pending() &&
         IsWorkspacePageAccessible(page) && !WindowClosePending() &&
         !PictureInPictureWindowManager::GetInstance()->GetWebContents();
}
bool PlaybackBackground() const {
  if (!host_ || !IsWindowVisible(host_) || IsIconic(host_))
    return true;
  const HWND front = GetForegroundWindow();
  if (!front)
    return playback_background_;
  DWORD process = 0;
  GetWindowThreadProcessId(front, &process);
  // A compact window may itself be activated by the OS. It is not
  // a return to the original browser window.
  if (front == host_)
    return false;
  return process != GetCurrentProcessId() || playback_background_;
}
// The embedded Aura view can retain page focus when the WinUI host
// deactivates. Tell the renderer before dispatching the meeting action.
// Do not move Windows focus, hide a partially visible page or reselect a tab.
void UpdateMeetingFocus(content::WebContents* page,
                        tools::PictureVisit& visit,
                        bool mounted,
                        bool can_float) {
  if (!mounted) {
    visit.blurred_for_app_switch = false;
    return;
  }
  if (!visit.blurred_for_app_switch &&
      (!playback_background_ || visit.away || !can_float))
    return;

  auto* view = page->GetRenderWidgetHostView();
  auto* widget = view ? view->GetRenderWidgetHost() : nullptr;
  if (!widget || !view->HasFocus()) {
    visit.blurred_for_app_switch = false;
    return;
  }
  if (playback_background_) {
    if (!visit.blurred_for_app_switch) {
      visit.blurred_for_app_switch = true;
      widget->Blur();
    }
    return;
  }
  visit.blurred_for_app_switch = false;
  const HWND viewport = views::HWNDForNativeView(view->GetNativeView());
  // On activation the top-level host itself may hold focus until the
  // next click. Restore only the renderer's internal state in that case.
  const HWND focus = GetFocus();
  if (GetForegroundWindow() == host_ && viewport &&
      GetParent(viewport) == host_ &&
      (focus == host_ || focus == viewport ||
       IsRendererFocusChild(focus, viewport)))
    widget->Focus();
}
void QueuePlayback() {
  if (playback_queued_ || (!playback_shown_ && playback_pages_.empty()))
    return;
  playback_queued_ = true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&WindowsWindow::PublishPlayback,
                                weak_factory_.GetWeakPtr()));
}
void WatchPlayback(content::WebContents* page) {
  auto* players = tools::Players::FromWebContents(page);
  players->changed = base::BindRepeating(
      [](base::WeakPtr<WindowsWindow> owner,
         base::WeakPtr<content::WebContents> page) {
        if (!owner)
          return;
        if (page && !page->IsBeingDestroyed() &&
            page->GetDelegate() == owner.get() &&
            tools::Players::FromWebContents(page.get())->HasSource() &&
            !std::ranges::any_of(owner->playback_pages_, [&](const auto& item) {
              return page.get() == item.get();
            }))
          owner->playback_pages_.push_back(page);
        owner->QueuePlayback();
      },
      weak_factory_.GetWeakPtr(), page->GetWeakPtr());
  if (players->HasSource())
    players->changed.Run();
}
static bool PlaybackTrack(content::WebContents* page, bool next) {
  auto* session = content::MediaSession::GetIfExists(page);
  using Action = media_session::mojom::MediaSessionAction;
  return session && std::ranges::contains(
                        session->GetMediaSessionActionsSync(),
                        next ? Action::kNextTrack : Action::kPreviousTrack);
}
bool PerformPlayback(uint64_t token, PlaybackCommand command) {
  if (!token || !host_ || GetForegroundWindow() != host_ ||
      !IsWindowEnabled(host_) || WindowClosePending() ||
      ApplicationQuitPending() || RegularRestoreBusy())
    return false;
  for (auto weak : playback_pages_) {
    auto* page = weak.get();
    if (!page || page->IsBeingDestroyed())
      continue;
    auto* players = tools::Players::FromWebContents(page);
    if (!players || players->token != token || players->dismissed ||
        page->IsCrashed() || !IsWorkspacePageAccessible(page))
      continue;
    PageToolState state{};
    tools::Media(page, state);
    auto controls = players->Controls();
    if (state.meeting || controls.players.empty())
      return false;
    using Cmd = PlaybackCommand;
    switch (command) {
      case Cmd::kReturn:
        ReturnToPlayback(page);
        return true;
      case Cmd::kPrevious:
      case Cmd::kNext: {
        const bool next = command == Cmd::kNext;
        if (!PlaybackTrack(page, next))
          return false;
        auto* session = content::MediaSession::GetIfExists(page);
        if (next)
          session->NextTrack();
        else
          session->PreviousTrack();
        return true;
      }
      case Cmd::kPlay:
      case Cmd::kPause:
        return players->Toggle(controls, command == Cmd::kPlay);
      case Cmd::kMute:
      case Cmd::kUnmute:
        page->SetAudioMuted(command == Cmd::kMute);
        return true;
      case Cmd::kDismiss:
        players->dismissed = true;
        QueuePlayback();
        if (controls.playing)
          players->Toggle(controls, false);
        return true;
      case Cmd::kPicture:
        return !state.picture && players->Float(false, false);
      case Cmd::kExitPicture:
        return state.picture && tools::Picture(page);
    }
  }
  return false;
}
void PublishPlayback() {
  playback_queued_ = false;
  if (!host_ || !board_ || WindowClosePending() || ApplicationQuitPending())
    return;
  // Minimize runs a nested window transition. Do not open another
  // top-level surface or touch the XAML island inside that transition.
  const bool minimized = IsIconic(host_) != FALSE;
  if (minimized != playback_minimized_) {
    playback_minimized_ = minimized;
    playback_settle_.Stop();
    if (minimized) {
      playback_settle_.Start(FROM_HERE, base::Milliseconds(420),
                             base::BindOnce(&WindowsWindow::QueuePlayback,
                                            weak_factory_.GetWeakPtr()));
      return;
    }
  }
  if (playback_settle_.IsRunning())
    return;
  playback_background_ = PlaybackBackground();
  std::erase_if(playback_pages_, [&](const auto& page) {
    if (!page || page->IsBeingDestroyed() || page->GetDelegate() != this)
      return true;
    auto* players = tools::Players::FromWebContents(page.get());
    return !players || !players->HasSource();
  });
  if (playback_pages_.empty() && !minimized)
    playback_focus_.Stop();
  else if (!playback_focus_.IsRunning()) {
    // Foreground changes outside Aven need not cause any WebContents event.
    playback_focus_.Start(
        FROM_HERE, base::Milliseconds(200),
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner) {
              if (owner &&
                  (owner->playback_minimized_ !=
                       (IsIconic(owner->host_) != FALSE) ||
                   owner->playback_background_ != owner->PlaybackBackground()))
                owner->QueuePlayback();
            },
            weak_factory_.GetWeakPtr()));
  }
  struct Source {
    std::wstring title;
    std::vector<uint8_t> icon;
  };
  std::vector<Source> storage;
  std::vector<PlaybackRow> rows;
  const auto pages = playback_pages_;
  storage.reserve(pages.size());
  const auto self = weak_factory_.GetWeakPtr();
  for (auto weak : pages) {
    auto* page = weak.get();
    if (!page || page->IsCrashed() || !IsWorkspacePageAccessible(page))
      continue;
    auto* players = tools::Players::FromWebContents(page);
    if (!players)
      continue;
    PageToolState state{};
    tools::Media(page, state);
    const bool mounted =
        active() == page || std::ranges::any_of(panes_, [&](const Pane& pane) {
          return pane.frame && pane.frame->GetVisible() && pane.web &&
                 pane.web->web_contents() == page;
        });
    UpdateMeetingFocus(page, players->visit, mounted,
                       state.meeting && state.can_picture && !state.picture);
    if (!self || !weak)
      return;
    const bool away = playback_background_ || !mounted;
    const bool leaving = players->visit.Depart(away, state.picture);
    const bool app_switch = playback_background_ && mounted;
    const bool waiting = players->visit.WaitingForVisibility() && app_switch &&
                         state.meeting && state.can_picture && !state.picture;
    if ((leaving || waiting) && !players->dismissed && !RegularRestoreBusy()) {
      if (!players->Float(true, state.meeting, app_switch))
        players->SetMeetingBackground(false);
    } else if (players->visit.background_meeting) {
      players->SetMeetingBackground(app_switch && players->visit.automatic);
    }
    if (!away && state.picture && players->visit.automatic) {
      tools::Picture(page);
    }
    if (!self)
      return;
    if (minimized || !weak || state.meeting || players->dismissed)
      continue;
    auto controls = players->Controls();
    if (controls.players.empty()) {
      players->token = 0;
      continue;
    }
    static uint64_t serial = 0;
    if (!players->token)
      players->token = ++serial;
    auto& source = storage.emplace_back(base::UTF16ToWide(page->GetTitle()),
                                        LivePageFavicon(page));
    if (source.title.empty())
      source.title = L"Media";
    rows.push_back({players->token, source.title.c_str(), source.icon.data(),
                    source.icon.size(), controls.playing,
                    PlaybackTrack(page, false), PlaybackTrack(page, true), true,
                    page->IsAudioMuted(), controls.video.has_value(),
                    state.picture});
  }
  if (!minimized && set_playback_ && (playback_shown_ || !rows.empty()) &&
      set_playback_(
          host_, PresentationContext(), this,
          [](void* context, uint64_t token, PlaybackCommand command) {
            auto it = LegacyCallbacks().find(context);
            return it != LegacyCallbacks().end() && it->second &&
                   it->second->PerformPlayback(token, command);
          },
          rows.data(), rows.size()) &&
      self)
    playback_shown_ = !rows.empty();
}
