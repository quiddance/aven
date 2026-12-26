// Included inside WindowsWindow. Cache one extraction, including a negative
// result, per selected document in each browsing context. No disk state.
struct ReaderFocus {
  HWND window;
  uint64_t input;
  std::optional<uint64_t> activation;
  bool operator==(const ReaderFocus&) const = default;
};

struct ReaderState {
  PinnedPageActionTarget source;
  PrivateWindowKey owner{};
  uint64_t request;
  std::wstring title;
  std::vector<std::pair<std::wstring, bool>> blocks;
  bool pending = true;
  bool showing = false;
  std::optional<ReaderFocus> shortcut_focus;
  std::optional<PinnedRendererFocusTarget> return_focus;
};
std::shared_ptr<ReaderState> reader_, private_reader_;
uint64_t reader_request_ = 0;
uint64_t regular_activation_epoch_ = 0;
SetPinnedReader set_pinned_reader_ = nullptr;
SetPrivateReader set_private_reader_ = nullptr;

// Different XAML controls can share a focus HWND. The existing input counter
// and activation notifications also catch switching away and back.
std::optional<ReaderFocus> CurrentReaderFocus(bool is_private) const {
  const HWND focus = GetFocus();
  if (!focus || (is_private && !private_page_))
    return std::nullopt;
  return ReaderFocus{focus, pinned_split_input_,
                     is_private ? private_page_->LibraryActivationEpoch()
                                : std::optional(regular_activation_epoch_)};
}

std::shared_ptr<ReaderState>& ReaderSlot(bool is_private) {
  return is_private ? private_reader_ : reader_;
}

bool ReaderCoversPage(content::WebContents* page,
                      bool is_private = false) const {
  const auto& reader = is_private ? private_reader_ : reader_;
  return page && reader && reader->showing &&
         reader->source.page.get() == page &&
         (!is_private || reader->owner == private_key_);
}

std::optional<PinnedPageActionTarget> ReaderTarget(bool is_private) const {
  if (is_private && (!private_page_ || !private_page_->ReaderPageView()))
    return std::nullopt;
  return is_private ? CurrentPrivatePageActionTarget()
                    : CurrentPinnedPanelTarget();
}

bool PublishReader(bool is_private,
                   const ReaderDisplay& display,
                   const ReaderBlockDisplay* blocks = nullptr) {
  if (is_private)
    return set_private_reader_ && private_tab_context_ &&
           set_private_reader_(private_key_.window, private_key_.generation,
                               private_tab_context_.get(), &display, blocks);
  return set_pinned_reader_ &&
         set_pinned_reader_(host_, PresentationContext(), &display, blocks);
}

void ResetReader(bool is_private = false) {
  auto& slot = ReaderSlot(is_private);
  if (!slot)
    return;
  const auto reader = std::exchange(slot, nullptr);
  const auto weak = weak_factory_.GetWeakPtr();
  if (!is_private && reader->showing)
    RefreshFullPageVisibility();
  if (weak && !ReaderSlot(is_private) &&
      (!is_private || reader->owner == private_key_))
    PublishReader(is_private, ReaderDisplay{});
}

bool MatchesReader(const PinnedPageActionTarget& current,
                   bool is_private = false) const {
  const auto& reader = is_private ? private_reader_ : reader_;
  return reader &&
         (is_private ? reader->owner == private_key_ && private_page_ &&
                           private_page_->ReaderPageView()
                     : !pinned_library_ && !pinned_quick_view_surface_) &&
         SamePinnedPageActionTarget(reader->source, current);
}

bool ReaderCanOpen(bool is_private) const {
  if (GetCapture())
    return false;
  if (is_private)
    return private_key_.window &&
           GetForegroundWindow() == private_key_.window &&
           !private_page_action_target_;
  return GetForegroundWindow() == host_ && !pinned_page_action_target_ &&
         !pinned_permission_ && !pinned_password_;
}

// WinUI admits Find only while its editor is not composing. Check before
// dismissal, since hiding the field clears the composition flag.
bool ReaderInputAllowed(bool is_private) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto route = CurrentShortcutRoute();
  return weak && route && route->scope == (is_private ? 1 : 0) &&
         pinned_settings_shortcut_icon_ &&
         pinned_settings_shortcut_icon_->can_route(*route, "reader") && weak;
}

// Split panes share one renderer HWND. Only cover the selected WebView,
// converting its widget-relative DIPs to the WinUI owner's client DIPs.
bool ReaderBounds(const PinnedPageActionTarget& source,
                  ReaderDisplay& data,
                  bool is_private) const {
  const HWND owner = is_private ? private_key_.window : host_;
  const UINT dpi = GetDpiForWindow(owner);
  POINT origin{};
  if (!dpi || dpi != GetDpiForWindow(source.viewport) ||
      !ClientToScreen(source.viewport, &origin) ||
      !ScreenToClient(owner, &origin))
    return false;
  const auto place = [&](const auto& web) {
    if (!web || web->web_contents() != source.page.get() || !web->IsDrawn())
      return false;
    const auto bounds = web->ConvertRectToWidget(web->GetLocalBounds());
    data.x = origin.x * 96.0 / dpi + bounds.x();
    data.y = origin.y * 96.0 / dpi + bounds.y();
    data.width = bounds.width();
    data.height = bounds.height();
    return data.width >= 140 && data.height >= 90;
  };
  if (is_private)
    return private_page_ && place(private_page_->ReaderPageView());
  for (const auto& pane : panes_) {
    if (place(pane.web))
      return true;
  }
  return false;
}

bool DisplayReader(ReaderEvent event, bool is_private = false) {
  const auto current = ReaderTarget(is_private);
  if (!current || !MatchesReader(*current, is_private))
    return false;
  // A synchronous popup or focus callback can invalidate the source. Keep
  // borrowed strings alive until WinUI has finished reading the snapshot.
  const auto reader = ReaderSlot(is_private);
  ReaderDisplay data{};
  data.event = event;
  if (event == ReaderEvent::kAvailable || event == ReaderEvent::kUnavailable)
    return PublishReader(is_private, data);
  if (!ReaderBounds(reader->source, data, is_private))
    return false;
  if (event == ReaderEvent::kLayout)
    return PublishReader(is_private, data);
  if (reader->blocks.empty() || !ReaderCanOpen(is_private))
    return false;
  const auto host = base::UTF8ToWide(reader->source.url.host());
  std::vector<ReaderBlockDisplay> blocks;
  blocks.reserve(reader->blocks.size());
  for (const auto& [text, heading] : reader->blocks)
    blocks.push_back({text.c_str(), heading});
  data.host = host.c_str();
  data.title = reader->title.c_str();
  data.count = blocks.size();
  if (!is_private) {
    // The toolbar or panel may already own focus. Resolve the mounted
    // document's own renderer before WinUI moves focus to the article.
    page_focus_handoff_.Cancel();
    reader->return_focus = CapturePinnedRendererFocusTarget(
        *current->page, current->viewport,
        UniquePinnedRendererFocusChild(*current->page, current->viewport));
  }
  reader->showing = true;
  const auto weak = weak_factory_.GetWeakPtr();
  if (!is_private)
    RefreshFullPageVisibility();
  if (!weak || ReaderSlot(is_private) != reader || !reader->showing)
    return false;
  ReconcileDock(is_private);
  return PublishReader(is_private, data, blocks.data());
}

void LayoutReader(bool is_private = false) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto reader = ReaderSlot(is_private);
  if (reader && reader->showing &&
      !DisplayReader(ReaderEvent::kLayout, is_private) && weak &&
      ReaderSlot(is_private) == reader)
    ResetReader(is_private);
}

void RestoreReaderFocus(const ReaderState& reader,
                        std::optional<PinnedRendererFocusTarget> target,
                        ReaderFocus origin) {
  if (!origin.window || origin.input != pinned_split_input_ ||
      origin.activation != regular_activation_epoch_)
    return;
  if (split_layout_) {
    FocusPinnedSplitAfterCommand();
    return;
  }
  if (!target || !can_use_page_history_)
    return;
  // Recheck after the native callback and again after SetFocus. A new
  // renderer, input or presentation must not inherit this return.
  auto current = base::BindRepeating(
      [](base::WeakPtr<WindowsWindow> window, uint64_t request,
         ReaderFocus origin, const PinnedRendererFocusTarget& target) {
        if (!window || !window->reader_ ||
            window->reader_->request != request || window->reader_->showing ||
            !window->ReaderCanOpen(false) || window->split_layout_ ||
            origin.input != window->pinned_split_input_ ||
            origin.activation != window->regular_activation_epoch_)
          return false;
        const auto source = window->ReaderTarget(false);
        const HWND focus = GetFocus();
        return source && window->MatchesReader(*source) &&
               (focus == origin.window || focus == source->viewport ||
                focus == target.hwnd) &&
               window->MatchesPinnedRendererFocusTarget(target, *source->page,
                                                        source->viewport) &&
               window->UniquePinnedRendererFocusChild(
                   *source->page, source->viewport) == target.hwnd;
      },
      weak_factory_.GetWeakPtr(), reader.request, origin, *target);
  QueuePinnedPageFocus(*reader.source.page, std::move(target), std::nullopt,
                       std::nullopt, false, IsRegularChild(),
                       std::move(current));
}

void ExitReader(bool restore_focus = true, bool is_private = false) {
  const auto reader = ReaderSlot(is_private);
  if (!reader || !reader->showing)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  const auto input = pinned_split_input_;
  const auto activation = regular_activation_epoch_;
  auto target = std::exchange(reader->return_focus, std::nullopt);
  reader->showing = false;
  if (!is_private)
    RefreshFullPageVisibility();
  if (!weak || ReaderSlot(is_private) != reader || reader->showing)
    return;
  const bool closed = DisplayReader(ReaderEvent::kAvailable, is_private);
  if (!weak || ReaderSlot(is_private) != reader || reader->showing)
    return;
  if (!closed) {
    ResetReader(is_private);
    return;
  }
  // A split returns focus immediately, outside the single-page handoff.
  // Ask WinUI after closing Reader so an open Find retains the keyboard.
  if (!restore_focus ||
      (!is_private && split_layout_ &&
       (!can_use_page_history_ || !can_use_page_history_(host_) || !weak ||
        ReaderSlot(false) != reader || reader->showing || !split_layout_)))
    return;
  const auto current = ReaderTarget(is_private);
  if (!current || !MatchesReader(*current, is_private) ||
      !ReaderCanOpen(is_private))
    return;
  if (is_private) {
    if (!private_page_->FindOpen())
      RestorePrivatePageActionFocus(private_key_, *current);
  } else
    RestoreReaderFocus(*reader, std::move(target),
                       ReaderFocus{GetFocus(), input, activation});
}

void ShowReader(bool is_private, bool dismiss_find = false) {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto reader = ReaderSlot(is_private);
  if (!reader || reader->blocks.empty() || reader->showing)
    return;
  if (dismiss_find) {
    if (is_private) {
      if (!private_page_ || private_key_ != reader->owner)
        return;
      private_page_->DismissFind(false);
    } else {
      DismissFind(false);
    }
    if (!weak || ReaderSlot(is_private) != reader || reader->showing ||
        !ReaderCanOpen(is_private))
      return;
  }
  if (!DisplayReader(ReaderEvent::kShow, is_private) && weak &&
      ReaderSlot(is_private) == reader)
    ResetReader(is_private);
}

void FinishReader(bool is_private,
                  uint64_t request,
                  std::optional<ReaderSnapshot> article) {
  const auto reader = ReaderSlot(is_private);
  if (!reader || reader->request != request || !reader->pending)
    return;
  const auto current = ReaderTarget(is_private);
  if (!current || !MatchesReader(*current, is_private)) {
    ResetReader(is_private);
    return;
  }
  reader->pending = false;
  if (article) {
    reader->title =
        article->title.empty()
            ? base::UTF16ToWide(current->page->GetTitle().substr(0, 512))
            : base::UTF8ToWide(article->title);
    for (const auto& row : article->blocks)
      reader->blocks.emplace_back(base::UTF8ToWide(row.text), row.heading);
  }
  const auto weak = weak_factory_.GetWeakPtr();
  const auto focus = std::exchange(reader->shortcut_focus, std::nullopt);
  const auto event = reader->blocks.empty() ? ReaderEvent::kUnavailable
                                            : ReaderEvent::kAvailable;
  const bool published = DisplayReader(event, is_private);
  if (!weak || ReaderSlot(is_private) != reader)
    return;
  if (!published) {
    ResetReader(is_private);
    return;
  }
  // Passive probes and panel retries never transfer focus. The shortcut
  // loses its right to open if another input surface took over meanwhile.
  if (!focus || focus != CurrentReaderFocus(is_private) ||
      !ReaderCanOpen(is_private) || reader->showing)
    return;
  if (!ReaderInputAllowed(is_private) || ReaderSlot(is_private) != reader ||
      focus != CurrentReaderFocus(is_private))
    return;
  const auto ready = ReaderTarget(is_private);
  if (!ready || !MatchesReader(*ready, is_private) ||
      !ReaderCanOpen(is_private))
    return;
  if (!reader->blocks.empty())
    ShowReader(is_private, /*dismiss_find=*/true);
  else if (!is_private && show_pinned_toast_)
    show_pinned_toast_(host_, PresentationContext(), L"Reader Mode unavailable",
                       PinnedToastSymbol::kPage);
  else if (is_private) {
    ReaderDisplay data{};
    data.title = L"Reader Mode unavailable";
    PublishReader(true, data);
  }
}

enum class ReaderTrigger { kProbe, kPanel, kShortcut };

bool RequestReader(const PinnedPageActionTarget& target,
                   ReaderTrigger trigger,
                   bool is_private = false) {
  if ((is_private ? !set_private_reader_
                  : !set_pinned_reader_ || pinned_library_ ||
                        pinned_quick_view_surface_) ||
      !target.url.SchemeIsHTTPOrHTTPS())
    return false;
  const auto weak = weak_factory_.GetWeakPtr();
  const bool shortcut = trigger == ReaderTrigger::kShortcut;
  const auto focus = shortcut ? CurrentReaderFocus(is_private) : std::nullopt;
  const auto reader = ReaderSlot(is_private);
  if (MatchesReader(target, is_private)) {
    if (reader->pending) {
      if (shortcut)
        reader->shortcut_focus = focus;
      return true;
    }
    if (!reader->blocks.empty() || trigger == ReaderTrigger::kProbe)
      return true;
  }
  // A dynamic article may become readable after an initial negative probe.
  // Retry only on explicit user intent, never on routine toolbar refreshes.
  const auto owner = private_key_;
  ResetReader(is_private);
  if (!weak || ReaderSlot(is_private) || (is_private && owner != private_key_))
    return false;
  const auto current = ReaderTarget(is_private);
  if (!current || !SamePinnedPageActionTarget(target, *current) ||
      (shortcut && !ReaderCanOpen(is_private)))
    return false;
  auto next = std::make_shared<ReaderState>();
  next->source = *current;
  if (is_private)
    next->owner = owner;
  next->shortcut_focus = focus;
  next->request = ++reader_request_;
  ReaderSlot(is_private) = next;
  ExtractReaderArticle(current->page.get(),
                       base::BindOnce(&WindowsWindow::FinishReader, weak,
                                      is_private, next->request));
  return true;
}

bool ToggleReader(const PinnedPageActionTarget& target,
                  bool is_private,
                  bool shortcut) {
  if (!ReaderCanOpen(is_private) || !target.url.SchemeIsHTTPOrHTTPS())
    return false;
  const auto reader = ReaderSlot(is_private);
  const bool extracted =
      MatchesReader(target, is_private) && !reader->blocks.empty();
  if (!extracted)
    return shortcut &&
           RequestReader(target, ReaderTrigger::kShortcut, is_private);
  const bool showing = reader->showing;
  if (!shortcut && (is_private || showing) &&
      (!ReaderInputAllowed(is_private) || ReaderSlot(is_private) != reader ||
       reader->showing != showing || !ReaderCanOpen(is_private)))
    return false;
  const auto current = ReaderTarget(is_private);
  if (!current || !MatchesReader(*current, is_private))
    return false;
  if (showing) {
    ExitReader(true, is_private);
    return true;
  }
  if (!shortcut && !is_private) {
    // History excludes Find. Only Reader's own admission can authorize
    // dismissing a noncomposing Find before checking the bare page again.
    const auto weak = weak_factory_.GetWeakPtr();
    if (!can_use_page_history_)
      return false;
    const bool available = can_use_page_history_(host_);
    if (!weak || ReaderSlot(false) != reader)
      return false;
    if (!available) {
      if (!ReaderInputAllowed(false) || ReaderSlot(false) != reader ||
          !ReaderCanOpen(false))
        return false;
      const auto ready = ReaderTarget(false);
      if (!ready || !MatchesReader(*ready) || !DismissFind(false) || !weak ||
          ReaderSlot(false) != reader || !can_use_page_history_(host_) || !weak)
        return false;
    }
    if (ReaderSlot(false) != reader || !ReaderCanOpen(false))
      return false;
    ShowReader(false);
    return true;
  }
  ShowReader(is_private, /*dismiss_find=*/true);
  return true;
}
