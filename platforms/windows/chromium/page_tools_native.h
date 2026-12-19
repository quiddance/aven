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
