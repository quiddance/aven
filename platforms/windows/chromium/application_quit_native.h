// Included inside WindowsWindow. Parts remains the only application request.
PreparedCloseKey application_quit_key_;
bool application_quit_ui_ready_ = false;
std::vector<content::WebContents::ScopedIgnoreInputEvents>
    application_quit_input_;
std::vector<std::unique_ptr<views::WebView::ScopedAxDisconnectLock>>
    application_quit_ax_;
uint64_t update_application_quit_serial_ = 0;

ShortcutRouteKey RegularApplicationQuitSource() {
  return {host_, nullptr, PinnedSettingsContext(), 0, 0};
}
bool RequestLastRegularWindowQuit() {
  if (!pinned_settings_shortcut_icon_ || !IsPinnedRegularOwner() ||
      RegularRestoreBusy())
    return false;
  const auto owners = RegularWindowOwners();
  if (owners.empty() || std::ranges::none_of(owners, [this](const auto& owner) {
        return owner.get() == this;
      }))
    return false;
  for (const auto& owner : owners) {
    if (!owner || (owner.get() != this &&
                   !static_cast<WindowsWindow*>(owner.get())->parked_))
      return false;
  }
  BeginScopedApplicationQuit(RegularApplicationQuitSource(), false);
  return true;
}

ShortcutRouteKey PrivateApplicationQuitSource() const {
  return {private_key_.window, host_, private_tab_context_.get(),
          private_key_.generation, 1};
}
bool OwnsApplicationQuitQuickViewSource(const ShortcutRouteKey& source,
                                        bool require_visible) const {
  return source.scope == 7 && source.parent == host_ &&
         source.context == PinnedQuickViewContext() &&
         pinned_quick_view_surface_ && pinned_quick_view_surface_->preview &&
         OwnsPinnedQuickViewSurface(
             {source.parent, source.window, source.generation}) &&
         (!require_visible ||
          (GetForegroundWindow() == source.window &&
           IsWindowVisible(source.window) && IsWindowEnabled(source.window)));
}
bool ValidApplicationQuitSource(const ShortcutRouteKey& source,
                                bool pending = false) {
  if (!pinned_settings_shortcut_icon_ || !source.window || !source.context ||
      (!pending &&
       (ApplicationQuitPending() || ShortcutRecording() || GetCapture())) ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()->HasActiveDialog())
    return false;
  if (source.scope == 2 || source.scope == 5) {
    const auto core = GetLinksSettingsCore();
    return core && PinnedGlanceController::ValidateApplicationQuitSource(
                       source, core->workspace);
  }
  if (source.scope == 7)
    return OwnsApplicationQuitQuickViewSource(source, !pending);
  if (source.scope == 6)
    return private_hover_quick_view_ && private_hover_quick_view_->open() &&
           private_hover_quick_view_->ApplicationQuitSource() == source;
  if (source.scope == 1)
    return source == PrivateApplicationQuitSource() &&
           CurrentPrivateHoverOwner(private_key_);
  if (source.scope == 4)
    return source.parent == host_ && !source.generation &&
           source.context == PinnedSettingsContext() &&
           OwnsPinnedGeneralSettings(source.window);
  return source.scope == 0 && source == RegularApplicationQuitSource() &&
         IsPinnedRegularOwner() && !pinned_close_queued_ &&
         !pinned_retire_failed_;
}

void ApplicationQuitStateChanged(PreparedCloseKey key, bool pending) override {
  if (!key || (application_quit_key_ && application_quit_key_ != key))
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  if (pending) {
    if (application_quit_key_)
      return;
    application_quit_key_ = key;
    application_quit_ui_ready_ = true;
    // Synchronously release the global registration/lease before consent.
    RefreshAllLinksEffects();
    if (!weak)
      return;
    if (IsPinnedRegularOwner()) {
      const auto source = RegularApplicationQuitSource();
      application_quit_ui_ready_ =
          pinned_settings_shortcut_icon_ &&
          pinned_settings_shortcut_icon_->quit_ui(
              source, key, int32_t(ApplicationQuitUiAction::kBusy));
      if (!weak)
        return;
      for (const auto& pane : panes_) {
        auto* view = pane.web.get();
        auto* page = view ? view->web_contents() : nullptr;
        if (!page)
          continue;
        const auto identity = page->GetWeakPtr();
        auto input = page->IgnoreInputEvents(std::nullopt);
        if (!weak || !identity)
          return;
        auto ax = view->DisconnectWebContentsAccessibility();
        if (!weak)
          return;
        if (!identity || !ax || view->web_contents() != identity.get()) {
          application_quit_ui_ready_ = false;
          break;
        }
        application_quit_input_.push_back(std::move(input));
        application_quit_ax_.push_back(std::move(ax));
      }
    }
    if (pinned_quick_view_surface_ && pinned_quick_view_surface_->preview &&
        pinned_quick_view_surface_->web) {
      const auto page = pinned_quick_view_surface_->preview;
      auto* view = pinned_quick_view_surface_->web.get();
      auto input = page->IgnoreInputEvents(std::nullopt);
      if (!weak || !page)
        return;
      auto ax = view->DisconnectWebContentsAccessibility();
      if (!weak)
        return;
      if (!ax || !pinned_quick_view_surface_ ||
          pinned_quick_view_surface_->preview.get() != page.get() ||
          view->web_contents() != page.get())
        application_quit_ui_ready_ = false;
      else {
        application_quit_input_.push_back(std::move(input));
        application_quit_ax_.push_back(std::move(ax));
      }
      if (!SetQuickViewPromptPresented(true))
        application_quit_ui_ready_ = false;
      if (!weak)
        return;
    }
    if (private_key_.window && private_page_) {
      const bool ui = pinned_settings_shortcut_icon_ &&
                      pinned_settings_shortcut_icon_->quit_ui(
                          PrivateApplicationQuitSource(), key,
                          int32_t(ApplicationQuitUiAction::kBusy));
      if (!weak)
        return;
      auto input = private_page_->HoldLibraryInput();
      if (!weak)
        return;
      auto ax = private_page_->HoldRecentTabsAccessibility();
      if (!weak)
        return;
      if (!ui || input.size() != ax.size() ||
          (private_page_->RecentTabsPage() && input.empty()))
        application_quit_ui_ready_ = false;
      for (auto& value : input)
        application_quit_input_.push_back(std::move(value));
      for (auto& value : ax)
        application_quit_ax_.push_back(std::move(value));
    }
    if (private_hover_quick_view_ && private_hover_quick_view_->open()) {
      if (!private_hover_quick_view_->ApplicationQuitStateChanged(key, true))
        application_quit_ui_ready_ = false;
      if (!weak)
        return;
    }
    if (ApplicationPrimaryOwner() == this) {
      const auto core = GetLinksSettingsCore();
      if (core)
        PinnedGlanceController::ApplicationQuitStateChanged(key, true,
                                                            core->workspace);
    }
    return;
  }
  if (!application_quit_key_) {
    RefreshAllLinksEffects();
    return;
  }
  if (pinned_quick_view_surface_)
    SetQuickViewPromptPresented(false);
  if (!weak)
    return;
  if (private_hover_quick_view_)
    private_hover_quick_view_->ApplicationQuitStateChanged(key, false);
  if (!weak)
    return;
  if (pinned_settings_shortcut_icon_) {
    if (private_key_.window)
      pinned_settings_shortcut_icon_->quit_ui(
          PrivateApplicationQuitSource(), key,
          int32_t(ApplicationQuitUiAction::kRestore));
    if (!weak)
      return;
    if (IsPinnedRegularOwner())
      pinned_settings_shortcut_icon_->quit_ui(
          RegularApplicationQuitSource(), key,
          int32_t(ApplicationQuitUiAction::kRestore));
  }
  if (!weak)
    return;
  if (ApplicationPrimaryOwner() == this) {
    const auto core = GetLinksSettingsCore();
    if (core)
      PinnedGlanceController::ApplicationQuitStateChanged(key, false,
                                                          core->workspace);
  }
  if (!weak)
    return;
  application_quit_ax_.clear();
  application_quit_input_.clear();
  application_quit_key_ = {};
  application_quit_ui_ready_ = false;
  RefreshAllLinksEffects();
}

bool CollectApplicationQuitParticipants(
    std::vector<ApplicationQuitParticipant>& result) override {
  if (application_quit_key_ && !application_quit_ui_ready_)
    return false;
  if (!Desktop::CollectApplicationQuitParticipants(result))
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  if (private_session_ && !private_key_.window)
    return false;
  if (private_key_.window) {
    if (!private_page_ || !private_session_ || !private_tab_context_)
      return false;
    const auto key = private_key_;
    ApplicationQuitParticipant item;
    item.key = {reinterpret_cast<uintptr_t>(private_tab_context_.get()),
                key.generation, 1};
    item.order = 2;
    item.prepare = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, PrivateWindowKey expected,
           PreparedCloseKey ticket, base::OnceCallback<void(bool)> ready) {
          return owner && owner->private_key_ == expected &&
                 owner->private_page_ && owner->application_quit_ui_ready_ &&
                 owner->private_page_->PrepareClose(ticket, std::move(ready));
        },
        weak, key);
    item.validate = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, PrivateWindowKey expected,
           PreparedCloseKey ticket) {
          return owner && owner->private_key_ == expected &&
                 owner->private_page_ && owner->application_quit_ui_ready_ &&
                 owner->private_page_->ValidatePreparedClose(ticket);
        },
        weak, key);
    item.cancel = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, PrivateWindowKey expected,
           PreparedCloseKey ticket) {
          return owner && owner->private_key_ == expected &&
                 owner->private_page_ &&
                 owner->private_page_->CancelPreparedClose(ticket);
        },
        weak, key);
    item.commit = base::BindRepeating(
        [](base::WeakPtr<WindowsWindow> owner, PrivateWindowKey expected,
           PreparedCloseKey ticket, base::OnceCallback<void(bool)> retired) {
          return owner && owner->private_key_ == expected &&
                 owner->private_page_ &&
                 owner->private_page_->CommitPreparedClose(ticket,
                                                           std::move(retired));
        },
        weak, key);
    result.push_back(std::move(item));
    if (private_hover_quick_view_ && private_hover_quick_view_->open()) {
      const auto source = private_hover_quick_view_->ApplicationQuitSource();
      ApplicationQuitParticipant child;
      child.key = {reinterpret_cast<uintptr_t>(source.context),
                   source.generation, 3};
      child.parent = reinterpret_cast<uintptr_t>(private_tab_context_.get());
      child.order = 0;
      child.prepare = base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey expected,
             PreparedCloseKey ticket, base::OnceCallback<void(bool)> ready) {
            return owner && owner->private_hover_quick_view_ &&
                   owner->private_hover_quick_view_->ApplicationQuitSource() ==
                       expected &&
                   owner->private_hover_quick_view_->PrepareClose(
                       ticket, std::move(ready));
          },
          weak, source);
      child.validate = base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey expected,
             PreparedCloseKey ticket) {
            return owner && owner->private_hover_quick_view_ &&
                   owner->private_hover_quick_view_->ApplicationQuitSource() ==
                       expected &&
                   owner->private_hover_quick_view_->ValidatePreparedClose(
                       ticket);
          },
          weak, source);
      child.cancel = base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey expected,
             PreparedCloseKey ticket) {
            return owner && owner->private_hover_quick_view_ &&
                   owner->private_hover_quick_view_->ApplicationQuitSource() ==
                       expected &&
                   owner->private_hover_quick_view_->CancelPreparedClose(
                       ticket);
          },
          weak, source);
      child.commit = base::BindRepeating(
          [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey expected,
             PreparedCloseKey ticket, base::OnceCallback<void(bool)> retired) {
            return owner && owner->private_hover_quick_view_ &&
                   owner->private_hover_quick_view_->ApplicationQuitSource() ==
                       expected &&
                   owner->private_hover_quick_view_->CommitPreparedClose(
                       ticket, std::move(retired));
          },
          weak, source);
      result.push_back(std::move(child));
    }
  }
  if (ApplicationPrimaryOwner() == this) {
    const auto core = GetLinksSettingsCore();
    if (!core)
      return false;
    PinnedGlanceController::CollectApplicationQuitParticipants(result,
                                                               core->workspace);
  }
  return !!weak;
}

std::optional<std::string> CaptureApplicationQuitDraft(
    PreparedCloseKey key) override {
  if (application_quit_key_ != key || !application_quit_ui_ready_ ||
      !pinned_settings_shortcut_icon_)
    return std::nullopt;
  base::ListValue drafts;
  const auto visit = +[](void* opaque, const SpaceStyleDisplay* before,
                         const SpaceStyleDisplay* next) {
    auto& drafts = *static_cast<base::ListValue*>(opaque);
    if (!before && !next)
      return;
    if (!before || !next || !before->id || !next->id) {
      drafts.Append(false);
      return;
    }
    const auto value = [](const SpaceStyleDisplay& style) {
      base::DictValue result;
      result.Set("id", style.id);
      result.Set("name", base::WideToUTF8(style.name ? style.name : L""));
      result.Set("symbol", base::WideToUTF8(style.symbol ? style.symbol : L""));
      result.Set("tint", base::WideToUTF8(style.tint ? style.tint : L""));
      result.Set("appearance", int32_t(style.appearance));
      result.Set("opacity", style.opacity);
      result.Set("grain", style.grain);
      result.Set("gradientCount", style.gradient_count);
      result.Set("hue", style.hue);
      result.Set("spread", style.spread);
      result.Set("saturation", style.saturation);
      return result;
    };
    base::DictValue draft;
    draft.Set("base", value(*before));
    draft.Set("value", value(*next));
    drafts.Append(std::move(draft));
  };
  const auto weak = weak_factory_.GetWeakPtr();
  const bool accepted = pinned_settings_shortcut_icon_->quit_draft(
      RegularApplicationQuitSource(), key, &drafts, visit);
  return weak && accepted ? base::WriteJson(drafts) : std::nullopt;
}

bool BeginScopedApplicationQuit(ShortcutRouteKey source, bool restart) {
  if (!ValidApplicationQuitSource(source) ||
      GetForegroundWindow() != source.window)
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto selected = source.scope == 0
                            ? ShortcutPage(source)
                            : base::WeakPtr<content::WebContents>();
  const auto document =
      selected ? selected->GetPrimaryMainFrame()->GetWeakDocumentPtr()
               : content::WeakDocumentPtr();
  const bool can_close = selected && CanCloseSelectedTab() && !restart;
  auto close_tab = std::make_shared<bool>(false);
  auto consented = std::make_shared<bool>(false);
  auto consent = base::BindOnce(
      [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey source,
         bool can_close, std::shared_ptr<bool> close_tab,
         std::shared_ptr<bool> consented, PreparedCloseKey ticket,
         base::OnceCallback<void(bool, std::optional<bool>)> done) {
        if (!owner || owner->application_quit_key_ != ticket ||
            !owner->application_quit_ui_ready_) {
          std::move(done).Run(false, std::nullopt);
          return;
        }
        if (!owner->GetWarnBeforeQuitting().value_or(false)) {
          *consented = true;
          std::move(done).Run(true, std::nullopt);
          return;
        }
        struct Result {
          base::WeakPtr<WindowsWindow> owner;
          PreparedCloseKey ticket;
          std::shared_ptr<bool> close_tab, consented;
          base::OnceCallback<void(bool, std::optional<bool>)> done;
        };
        auto* raw =
            new Result{owner, ticket, close_tab, consented, std::move(done)};
        const bool shown =
            owner->pinned_settings_shortcut_icon_->confirm_application_quit(
                source, ticket, owner->GetRestoreSession().value_or(false),
                can_close, raw, +[](void* opaque, QuitAction action, bool ask) {
                  auto result =
                      std::unique_ptr<Result>(static_cast<Result*>(opaque));
                  if (!result->owner ||
                      result->owner->application_quit_key_ != result->ticket) {
                    std::move(result->done).Run(false, std::nullopt);
                    return;
                  }
                  *result->close_tab = action == QuitAction::kCloseCurrentTab;
                  *result->consented = action == QuitAction::kQuit;
                  std::move(result->done)
                      .Run(action == QuitAction::kQuit,
                           action == QuitAction::kQuit ? std::optional(ask)
                                                       : std::nullopt);
                });
        if (!shown) {
          auto result = std::unique_ptr<Result>(raw);
          if (result->done)
            std::move(result->done).Run(false, std::nullopt);
        }
      },
      weak, source, can_close, close_tab, consented);
  return RequestApplicationQuit(
      std::move(consent),
      base::BindOnce(
          [](base::WeakPtr<WindowsWindow> owner, ShortcutRouteKey source,
             base::WeakPtr<content::WebContents> page,
             content::WeakDocumentPtr doc, std::shared_ptr<bool> close_tab,
             std::shared_ptr<bool> consented, bool restart, bool success) {
            if (!owner)
              return;
            if (restart && !success)
              if (auto* updates = owner->BrowserUpdates())
                updates->CancelRestart();
            if (!success && *close_tab &&
                owner->ValidApplicationQuitSource(source) && page &&
                owner->active() == page.get() &&
                page->GetPrimaryMainFrame() == doc.AsRenderFrameHostIfValid() &&
                owner->CanCloseSelectedTab())
              owner->RunSelectedClose(source.window, false, false, true);
            else if (!success && *consented && !restart)
              owner->ShowRegularWindowWarning(
                  u"Aven stayed open",
                  u"A window was not ready to close. Your remaining pages and "
                  u"drafts were kept.");
          },
          weak, source, selected, document, close_tab, consented, restart),
      restart);
}
bool RequestScopedApplicationQuit(const ShortcutRouteKey& source) override {
  return BeginScopedApplicationQuit(source, false);
}
void ApplicationQuitCompleted(uint64_t serial,
                              bool restart,
                              bool success) override {
  if (restart) {
    update_application_quit_serial_ = success ? serial : 0;
    if (!success)
      if (auto* updates = BrowserUpdates())
        updates->CancelRestart();
  }
}
