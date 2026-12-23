// Included in WindowsWindow. Only live regular documents in this window are
// candidates. Recheck workspace ownership, the document and capabilities on
// every action, including callbacks from controls detached during a transfer.
SetPlayback set_playback_ = nullptr;
std::vector<base::WeakPtr<content::WebContents>> playback_pages_;
bool playback_queued_ = false;
bool playback_shown_ = false;
bool playback_background_ = false;
bool playback_minimized_ = false;
base::OneShotTimer playback_settle_;
base::RepeatingTimer playback_focus_;

void QueuePlayback() {
  if (playback_queued_ || (!playback_shown_ && playback_pages_.empty()))
    return;
  playback_queued_ = true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&WindowsWindow::PublishPlayback,
                                weak_factory_.GetWeakPtr()));
}

void RememberPlayback(content::WebContents* page) {
  if (!std::ranges::any_of(playback_pages_, [&](const auto& item) {
        return page == item.get();
      }))
    playback_pages_.push_back(page->GetWeakPtr());
}

void WatchPlayback(content::WebContents* page) {
  auto* players = tools::Players::FromWebContents(page);
  // Rebinding a transferred page must not transfer a background entry
  // request or manufacture a departure from the receiving window.
  players->token = 0;
  if (players->request)
    players->request->Cancel();
  players->visit.Cancel(page);
  players->visit.blurred = false;
  players->meeting_timer.Stop();
  players->returning = false;
  players->away = true;
  if (!set_playback_ || !PlaybackDismissal())
    return;
  players->ObserveSession();
  players->changed = base::BindRepeating(
      [](base::WeakPtr<WindowsWindow> owner,
         base::WeakPtr<content::WebContents> page) {
        if (!owner)
          return;
        if (page && !page->IsBeingDestroyed() &&
            page->GetDelegate() == owner.get()) {
          auto* players = tools::Players::FromWebContents(page.get());
          if (players && players->HasSource()) {
            // Do not coalesce pause and resume before acknowledging dismissal.
            if (players->dismissal) {
              const auto advance = owner->PlaybackDismissal();
              if (advance)
                players->dismissal = advance(
                    players->dismissal, players->Eligible(),
                    players->playback.Playing(page.get()).value_or(false), 0);
            }
            owner->RememberPlayback(page.get());
          } else if (players) {
            if (players->request)
              players->request->Cancel();
            players->dismissal = 0;
            players->token = 0;
            players->away = true;
          }
        }
        owner->QueuePlayback();
      },
      weak_factory_.GetWeakPtr(), page->GetWeakPtr());
  // TabState::SetOwner runs just before WebContents::SetDelegate. Keep a
  // candidate, then verify the finished handoff in the posted publication.
  if (players->HasSource()) {
    RememberPlayback(page);
    QueuePlayback();
  }
}

bool PlaybackBackground() const {
  if (!host_ || !IsWindowVisible(host_) || IsIconic(host_))
    return true;
  const HWND front = GetForegroundWindow();
  if (!front)
    return playback_background_;
  if (front == host_)
    return false;
  DWORD process = 0;
  GetWindowThreadProcessId(front, &process);
  // A same-process flyout or the floating window itself is not a return.
  return process != GetCurrentProcessId() || playback_background_;
}

bool PlaybackMounted(content::WebContents* page) const {
  return active() == page || std::ranges::any_of(panes_, [&](const Pane& pane) {
           return pane.frame && pane.frame->GetVisible() && pane.web &&
                  pane.web->web_contents() == page;
         });
}

bool PlaybackSource(content::WebContents* page) const {
  return page && !page->IsBeingDestroyed() && !page->IsCrashed() &&
         page->GetDelegate() == this && !WindowClosePending() &&
         !ApplicationQuitPending() && CanRetainRegularPage(page) &&
         page->GetPrimaryMainFrame() &&
         page->GetPrimaryMainFrame()->IsActive() &&
         !page->GetController().GetPendingEntry();
}

// Keep native keyboard focus with the user's chosen window. Only correct
// stale renderer focus while a mounted source is behind another app.
void UpdateMeetingFocus(content::WebContents* page,
                        tools::MeetingVisit& visit,
                        bool blur) {
  if (visit.blurred == blur)
    return;
  auto* view = page->GetRenderWidgetHostView();
  auto* widget = view ? view->GetRenderWidgetHost() : nullptr;
  if (!widget || !view->HasFocus()) {
    visit.blurred = false;
    return;
  }
  visit.blurred = blur;
  if (blur) {
    widget->Blur();
    return;
  }
  const HWND viewport = views::HWNDForNativeView(view->GetNativeView());
  const HWND focus = GetFocus();
  if (GetForegroundWindow() == host_ && viewport &&
      GetParent(viewport) == host_ &&
      (focus == host_ || focus == viewport ||
       IsRendererFocusChild(focus, viewport)))
    widget->Focus();
}

content::MediaSessionImpl* AutomaticMeetingHandler(content::WebContents* page,
                                                   tools::Players& players) {
  if (RegularRestoreBusy() || players.dismissed_picture ||
      PictureInPictureWindowManager::GetInstance()->GetWebContents() ||
      !players.meeting())
    return nullptr;
  return MeetingPictureHandler(page, true);
}

void RequestMeeting(content::WebContents* page, tools::Players& players) {
  auto& visit = players.visit;
  const bool mounted = PlaybackMounted(page);
  const auto now = base::TimeTicks::Now();
  if (!PlaybackSource(page) || (mounted && !PlaybackBackground()) ||
      !AutomaticMeetingHandler(page, players) ||
      (visit.waiting_until && now >= *visit.waiting_until)) {
    visit.Cancel(page);
    return;
  }
  auto* contents = static_cast<content::WebContentsImpl*>(page);
  if (mounted && !contents->IsBeingVisiblyCaptured()) {
    const auto owner = weak_factory_.GetWeakPtr();
    const auto tab = page->GetWeakPtr();
    const auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
    UpdateMeetingFocus(page, visit, true);
    if (!owner || !tab || tab->IsBeingDestroyed() ||
        tab->GetDelegate() != this ||
        document.AsRenderFrameHostIfValid() != tab->GetPrimaryMainFrame())
      return;
    visit.SetBackground(page, true);
  }
  // Visibility and Media Session messages use different channels. Wait
  // at most one second for the hidden state, never retry a sent action.
  auto* view = static_cast<content::RenderViewHostImpl*>(
      page->GetPrimaryMainFrame()->GetRenderViewHost());
  if (!contents->IsBeingVisiblyCaptured() &&
      view->GetPageLifecycleStateManager()
              ->last_acknowledged_state()
              .visibility == blink::mojom::PageVisibilityState::kVisible) {
    if (!visit.waiting_until)
      visit.waiting_until = now + base::Seconds(1);
    players.WakeMeeting(base::Milliseconds(20));
    return;
  }
  auto* session = AutomaticMeetingHandler(page, players);
  if (!session || !PlaybackSource(page) ||
      (PlaybackMounted(page) && !PlaybackBackground())) {
    visit.Cancel(page);
    return;
  }
  visit.waiting_until.reset();
  // A meeting handler can request a child document, never a video player.
  // Retire stale video grants before handing control to the service.
  players.request.reset();
  visit.sent = now;
  visit.pending = true;
  players.WakeMeeting(base::Seconds(3));
  DispatchMeetingPicture(session, true);
}

bool FreshPictureInteraction(content::WebContents* page,
                             base::TimeTicks since) const {
  return page == active() && !PlaybackBackground() &&
         RegularWindowHasForeground() && page->HasRecentInteraction() &&
         page->GetLastInteractionTimeTicks() > since;
}

DocumentEntry AdmitDocumentPicture(content::WebContents* page) override {
  auto* players = tools::Players::FromWebContents(page);
  if (!players || !players->visit.sent)
    return Desktop::AdmitDocumentPicture(page);
  auto& visit = players->visit;
  if (!PlaybackSource(page)) {
    visit.Cancel(page);
    return DocumentEntry::kReject;
  }
  // Chromium has no request ID. A fresh interaction on the original
  // foreground page can open its own window after an unanswered request.
  if (FreshPictureInteraction(page, *visit.sent)) {
    visit.Cancel(page);
    visit.sent.reset();
    return DocumentEntry::kManual;
  }
  if (!visit.Live() || !players->away ||
      (PlaybackMounted(page) && !PlaybackBackground()) ||
      !AutomaticMeetingHandler(page, *players)) {
    visit.Cancel(page);
    return DocumentEntry::kReject;
  }
  visit.pending = false;
  return DocumentEntry::kAutomatic;
}

void AutomaticDocumentEntered(content::WebContents* page) override {
  if (auto* players = tools::Players::FromWebContents(page)) {
    players->automatic.emplace(page);
    RememberPlayback(page);
    QueuePlayback();
  }
}

// Chromium focuses a Document PiP initiator before closing its child.
// Accept that handoff only for the live foreground compact window.
bool ReturningFromDocument(content::WebContents* page) const {
  auto* manager = PictureInPictureWindowManager::GetInstance();
  if (!page->HasPictureInPictureDocument() || manager->GetWebContents() != page)
    return false;
  auto* child = manager->GetChildWebContents();
  if (!child || child->IsBeingDestroyed() || !child->GetNativeView())
    return false;
  const HWND hwnd = views::HWNDForNativeView(child->GetNativeView());
  return hwnd && GetAncestor(hwnd, GA_ROOT) == GetForegroundWindow();
}

// A background renderer can only answer a recent request for the exact
// eligible player. No general background page or meeting privilege is added.
bool RequestPlaybackPicture(content::WebContents* page,
                            tools::Players& players,
                            const content::MediaPlayerId& video,
                            bool automatic) {
  if (PictureInPictureWindowManager::GetInstance()->GetWebContents() ||
      (players.request && players.request->Live() &&
       (automatic || !players.request->automatic)) ||
      (automatic && players.request && players.request->cancelled &&
       page->GetLastInteractionTimeTicks() <= *players.request->cancelled) ||
      (automatic && !AutomaticPictureAllowed(page)))
    return false;
  const auto previous = std::exchange(
      players.request,
      tools::VideoRequest{video, base::TimeTicks::Now(), automatic});
  if (EnterPlayingVideo(page, video))
    return true;
  players.request = previous;
  return false;
}

content::PictureInPictureResult EnterPlaybackPicture(
    content::WebContents* page) {
  constexpr auto refused = content::PictureInPictureResult::kNotSupported;
  auto* players = tools::Players::FromWebContents(page);
  if (!players)
    return page == active() ? EnterVideoPicture(page) : refused;
  // The selected page can still be minimized or behind another app.
  // A meeting dispatch grants no video entry, even after expiry or return.
  // A later player-specific request uses the usual admission checks below.
  if (!players->request) {
    if (players->visit.sent) {
      if (!PlaybackSource(page) ||
          !FreshPictureInteraction(page, *players->visit.sent))
        return refused;
      players->visit.Cancel(page);
      players->visit.sent.reset();
    }
    return page == active() ? EnterVideoPicture(page) : refused;
  }
  if (!PlaybackSource(page)) {
    players->request->Cancel();
    return refused;
  }
  // A renderer can silently decline. Retain the dispatch time as a fence
  // against a late reply, but never let it consume a fresh foreground click.
  // Chromium supplies no request ID for a site's Media Session handler.
  if (FreshPictureInteraction(
          page, players->request->cancelled.value_or(players->request->sent))) {
    players->request.reset();
    return EnterVideoPicture(page);
  }
  if (!players->request->Live())
    return refused;
  // A site's handler may ask Chromium to float a different player in the
  // same document. Check the initiating frame and player, not just the
  // eligible player that happened to remain active when the callback ran.
  const auto* controller =
      content::VideoPictureInPictureWindowControllerImpl::FromWebContents(page);
  if (!controller ||
      controller->GetEnteringPlayer() != players->request->player)
    return refused;
  const auto request = *std::exchange(players->request, std::nullopt);
  if (players->dismissal || players->meeting() ||
      players->playback.Video(page) != request.player ||
      PictureInPictureWindowManager::GetInstance()->GetWebContents() ||
      (request.automatic && ((!PlaybackBackground() && PlaybackMounted(page)) ||
                             !AutomaticPictureAllowed(page))))
    return refused;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto tab = page->GetWeakPtr();
  const auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const auto result = EnterVideoPicture(page);
  if (weak && tab && request.automatic &&
      result == content::PictureInPictureResult::kSuccess &&
      document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame() &&
      PictureInPictureWindowManager::GetInstance()->GetWebContents() == page) {
    players->automatic.emplace(page);
    QueuePlayback();
  }
  return result;
}

bool CanActOnPlayback() const {
  return host_ && GetForegroundWindow() == host_ && IsWindowEnabled(host_) &&
         !IsIconic(host_) && IsPinnedRegularOwner() && !pinned_close_queued_ &&
         !pinned_retire_failed_ && !RegularRestoreBusy() &&
         !pinned_permission_ && !pinned_password_ && !web_prompt_.id();
}

bool ActivatePlayback(content::WebContents* page) override {
  auto* players = tools::Players::FromWebContents(page);
  if (!players || (!std::exchange(players->returning, false) &&
                   !ReturningFromDocument(page)))
    return false;
  if (!PlaybackSource(page))
    return true;
  const auto self = weak_factory_.GetWeakPtr();
  const auto tab = page->GetWeakPtr();
  const auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  auto current = [&] {
    return self && tab && CanActOnPlayback() && PlaybackSource(page) &&
           document.AsRenderFrameHostIfValid() == page->GetPrimaryMainFrame();
  };
  ActivateExternalWindow();
  // Library surfaces suppress RegularWindowHasForeground until dismissed.
  if (current() && PrepareSpaceSwitch() && current() &&
      RegularWindowHasForeground())
    ReturnToPlayback(page);
  return true;
}

bool PerformPlayback(uint64_t token, PlaybackCommand command) {
  if (!token || !CanActOnPlayback())
    return false;
  for (auto weak : playback_pages_) {
    auto* page = weak.get();
    if (!PlaybackSource(page))
      continue;
    auto* players = tools::Players::FromWebContents(page);
    if (!players || players->token != token || players->dismissal ||
        !players->Eligible())
      continue;
    auto& playback = players->playback;
    const bool playing = playback.Playing(page).value_or(false);
    using Cmd = PlaybackCommand;
    switch (command) {
      case Cmd::kReturn: {
        const auto self = weak_factory_.GetWeakPtr();
        return PrepareSpaceSwitch() && self && weak && CanActOnPlayback() &&
               RegularWindowHasForeground() && PlaybackSource(page) &&
               players->token == token && players->Eligible() &&
               ReturnToPlayback(page);
      }
      case Cmd::kPrevious:
      case Cmd::kNext: {
        const bool next = command == Cmd::kNext;
        if (!HasMediaAction(page, next ? MediaAction::kNextTrack
                                       : MediaAction::kPreviousTrack))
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
        return playing == (command == Cmd::kPause) &&
               playback.CanToggle(page, playing) &&
               playback.Toggle(page, playing);
      case Cmd::kMute:
      case Cmd::kUnmute:
        if (page->IsAudioMuted() == (command == Cmd::kMute))
          return false;
        page->SetAudioMuted(command == Cmd::kMute);
        return true;
      case Cmd::kDismiss: {
        const auto advance = PlaybackDismissal();
        if (!advance)
          return false;
        players->dismissal = advance(0, 1, playing, 1);
        players->token = 0;
        QueuePlayback();
        if (playing && playback.CanToggle(page, true))
          playback.Toggle(page, true);
        return true;
      }
      case Cmd::kPicture:
        return players->video && players->video == playback.Video(page) &&
               RequestPlaybackPicture(page, *players, *players->video, false);
      case Cmd::kExitPicture: {
        const auto session = players->exit;
        return session && session->Current(page) && session->Exit();
      }
    }
  }
  return false;
}

void PublishPlayback() {
  playback_queued_ = false;
  if (!host_ || !board_ || !set_playback_ || !IsPinnedRegularOwner() ||
      WindowClosePending() || ApplicationQuitPending() || parked_ ||
      pinned_close_queued_ || pinned_retire_failed_)
    return;
  // Wait out the nested minimize transition before creating another native
  // window, and never update the XAML island at minimized dimensions.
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
  if (playback_pages_.empty() && (!minimized || !playback_shown_))
    playback_focus_.Stop();
  else if (!playback_focus_.IsRunning()) {
    playback_focus_.Start(
        FROM_HERE, base::Milliseconds(200),
        base::BindRepeating(
            [](base::WeakPtr<WindowsWindow> owner) {
              if (owner && owner->host_ &&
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
  struct Candidate {
    base::WeakPtr<content::WebContents> tab;
    std::optional<content::MediaPlayerId> video;
  };
  const auto pages = playback_pages_;
  std::vector<Candidate> departures;
  std::vector<Source> storage;
  std::vector<PlaybackRow> rows;
  storage.reserve(pages.size());
  const auto self = weak_factory_.GetWeakPtr();
  for (auto weak : pages) {
    auto* page = weak.get();
    if (!page || page->IsBeingDestroyed() || page->GetDelegate() != this)
      continue;
    auto* players = tools::Players::FromWebContents(page);
    if (!players)
      continue;
    if (!PlaybackSource(page)) {
      players->token = 0;
      players->away = true;
      players->visit.Cancel(page);
      players->meeting_timer.Stop();
      if (players->request)
        players->request->Cancel();
      continue;
    }
    const bool mounted = PlaybackMounted(page);
    const bool away = playback_background_ || !mounted;
    const bool floating =
        page->HasPictureInPictureVideo() || page->HasPictureInPictureDocument();
    const bool owned = players->automatic && players->automatic->Current(page);
    if (!owned)
      players->automatic.reset();
    const bool eligible = players->Eligible() && !players->dismissal;
    const auto change = PictureChange(players->away, away, floating, owned,
                                      players->dismissed_picture);
    players->away = away;
    if (!away)
      players->dismissed_picture = false;
    auto& visit = players->visit;
    if (!mounted)
      visit.blurred = false;
    else if (visit.blurred && !away) {
      UpdateMeetingFocus(page, visit, false);
      if (!self || !weak || page->GetDelegate() != this ||
          !PlaybackSource(page))
        return;
    }
    if (visit.Active()) {
      if (!away || (visit.pending && (!visit.Live() || !AutomaticMeetingHandler(
                                                           page, *players)))) {
        visit.Cancel(page);
        players->meeting_timer.Stop();
      } else if (visit.background) {
        visit.SetBackground(
            page, mounted && (owned || visit.Live() || visit.waiting_until));
      }
    }
    if (change == PictureTransition::kExit) {
      const auto session = std::exchange(players->automatic, std::nullopt);
      session->Exit();
      if (!self)
        return;
      QueuePlayback();
      return;
    }
    if (visit.waiting_until ||
        (change == PictureTransition::kEnter && players->meeting())) {
      if (away && AutomaticMeetingHandler(page, *players))
        departures.push_back({weak, std::nullopt});
      else
        visit.Cancel(page);
    }
    if (!eligible) {
      players->token = 0;
      continue;
    }
    const auto& playback = players->playback;
    players->video = playback.Video(page);
    if (change == PictureTransition::kEnter && players->video &&
        !RegularRestoreBusy())
      departures.push_back({weak, *players->video});
    if (minimized)
      continue;
    static uint64_t serial = 0;
    if (!players->token)
      players->token = ++serial;
    players->exit.reset();
    if (floating) {
      players->exit.emplace(page);
      if (!players->exit->Current(page))
        players->exit.reset();
    }
    auto& source = storage.emplace_back(base::UTF16ToWide(page->GetTitle()),
                                        LivePageFavicon(page));
    if (source.title.empty())
      source.title = L"Media";
    const bool playing = playback.Playing(page).value_or(false);
    rows.push_back({players->token, source.title.c_str(), source.icon.data(),
                    source.icon.size(), playing,
                    HasMediaAction(page, MediaAction::kPreviousTrack),
                    HasMediaAction(page, MediaAction::kNextTrack),
                    playback.CanToggle(page, playing), page->IsAudioMuted(),
                    players->video.has_value(), players->exit.has_value()});
  }
  if (departures.size() == 1 && departures.front().tab) {
    const auto& source = departures.front();
    auto* page = source.tab.get();
    if (auto* players = tools::Players::FromWebContents(page)) {
      if (source.video)
        RequestPlaybackPicture(page, *players, *source.video, true);
      else
        RequestMeeting(page, *players);
    }
  } else if (departures.size() > 1) {
    for (const auto& source : departures) {
      if (source.tab && !source.video) {
        if (auto* players = tools::Players::FromWebContents(source.tab.get()))
          players->visit.Cancel(source.tab.get());
      }
    }
  }
  if (!self || minimized || IsIconic(host_) ||
      (!playback_shown_ && rows.empty()))
    return;
  auto* context = PresentationContext();
  if (set_playback_(
          host_, context, context,
          [](void* context, uint64_t token, PlaybackCommand command) {
            auto* owner = CallbackWindow<WindowPresentationContext>(context);
            return owner && owner->PresentationContext() == context &&
                   owner->PerformPlayback(token, command);
          },
          rows.data(), rows.size()) &&
      self)
    playback_shown_ = !rows.empty();
}
