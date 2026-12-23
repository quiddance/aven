// Included inside WindowsWindow. Keep one result (including a negative one)
// per selected document. Toolbar refreshes must not repeatedly run extraction.
struct ReaderState {
  PinnedPageActionTarget source;
  uint64_t request;
  std::wstring title;
  std::vector<std::pair<std::wstring, bool>> blocks;
  bool showing = false;
};
std::shared_ptr<ReaderState> reader_;
uint64_t reader_request_ = 0;
SetPinnedReader set_pinned_reader_ = nullptr;

void ResetReader() {
  if (!reader_)
    return;
  reader_.reset();
  ReaderDisplay display{};
  if (set_pinned_reader_)
    set_pinned_reader_(host_, PresentationContext(), &display, nullptr);
}

bool MatchesReader(const PinnedPageActionTarget& current) const {
  return reader_ && !pinned_library_ && !pinned_quick_view_surface_ &&
         SamePinnedPageActionTarget(reader_->source, current);
}

// Split panes share one renderer HWND. Only cover the selected WebView,
// converting its widget-relative DIPs to the WinUI owner's client DIPs.
bool ReaderBounds(const PinnedPageActionTarget& source,
                  ReaderDisplay& data) const {
  const UINT dpi = GetDpiForWindow(host_);
  POINT origin{};
  if (!dpi || dpi != GetDpiForWindow(source.viewport) ||
      !ClientToScreen(source.viewport, &origin) ||
      !ScreenToClient(host_, &origin))
    return false;
  for (const auto& pane : panes_) {
    if (!pane.web || pane.web->web_contents() != source.page.get() ||
        !pane.web->IsDrawn())
      continue;
    const auto bounds =
        pane.web->ConvertRectToWidget(pane.web->GetLocalBounds());
    data.x = origin.x * 96.0 / dpi + bounds.x();
    data.y = origin.y * 96.0 / dpi + bounds.y();
    data.width = bounds.width();
    data.height = bounds.height();
    return data.width >= 140 && data.height >= 90;
  }
  return false;
}

bool DisplayReader(ReaderEvent event) {
  const auto current = CurrentPinnedPanelTarget();
  if (!set_pinned_reader_ || !current || !MatchesReader(*current))
    return false;
  // A synchronous popup or focus callback can invalidate the source. Keep
  // borrowed strings alive until WinUI has finished reading the snapshot.
  const auto reader = reader_;
  ReaderDisplay data{};
  data.event = event;
  if (event == ReaderEvent::kAvailable || event == ReaderEvent::kUnavailable)
    return set_pinned_reader_(host_, PresentationContext(), &data, nullptr);
  if (!ReaderBounds(reader->source, data))
    return false;
  if (event == ReaderEvent::kLayout)
    return set_pinned_reader_(host_, PresentationContext(), &data, nullptr);
  if (reader->blocks.empty() || GetForegroundWindow() != host_ ||
      pinned_page_action_target_ || pinned_permission_ || pinned_password_)
    return false;
  const auto host = base::UTF8ToWide(reader->source.url.host());
  std::vector<ReaderBlockDisplay> blocks;
  blocks.reserve(reader->blocks.size());
  for (const auto& [text, heading] : reader->blocks)
    blocks.push_back({text.c_str(), heading});
  data.host = host.c_str();
  data.title = reader->title.c_str();
  data.count = blocks.size();
  reader->showing = true;
  return set_pinned_reader_(host_, PresentationContext(), &data, blocks.data());
}

void LayoutReader() {
  const auto weak = weak_factory_.GetWeakPtr();
  const auto reader = reader_;
  if (reader && reader->showing && !DisplayReader(ReaderEvent::kLayout) &&
      weak && reader_ == reader)
    ResetReader();
}

void ExitReader(bool restore_focus = true) {
  const auto reader = reader_;
  if (!reader || !reader->showing)
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  reader->showing = false;
  const bool closed = DisplayReader(ReaderEvent::kAvailable);
  if (!weak || reader_ != reader)
    return;
  if (!closed) {
    ResetReader();
    return;
  }
  const auto current = CurrentPinnedPanelTarget();
  if (restore_focus && current && MatchesReader(*current) &&
      GetForegroundWindow() == host_ && !pinned_page_action_target_ &&
      !pinned_permission_ && !pinned_password_)
    RestorePageToolFocus(*current, std::nullopt);
}

void FinishReader(uint64_t request, std::optional<ReaderSnapshot> article) {
  if (!reader_ || reader_->request != request)
    return;
  const auto current = CurrentPinnedPanelTarget();
  if (!current || !MatchesReader(*current)) {
    ResetReader();
    return;
  }
  if (article) {
    reader_->title =
        article->title.empty()
            ? base::UTF16ToWide(current->page->GetTitle().substr(0, 512))
            : base::UTF8ToWide(article->title);
    for (const auto& row : article->blocks)
      reader_->blocks.emplace_back(base::UTF8ToWide(row.text), row.heading);
  }
  const auto weak = weak_factory_.GetWeakPtr();
  const auto event =
      article ? ReaderEvent::kAvailable : ReaderEvent::kUnavailable;
  if (!DisplayReader(event) && weak && reader_ && reader_->request == request)
    ResetReader();
}

void RequestReader(const PinnedPageActionTarget& target, bool open) {
  if (!set_pinned_reader_ || pinned_library_ || pinned_quick_view_surface_ ||
      !target.url.SchemeIsHTTPOrHTTPS())
    return;
  const auto weak = weak_factory_.GetWeakPtr();
  if (open) {
    const auto reader = reader_;
    if (MatchesReader(target) && !reader->blocks.empty() &&
        !DisplayReader(ReaderEvent::kShow) && weak && reader_ == reader)
      ResetReader();
    return;
  }
  if (MatchesReader(target))
    return;
  ResetReader();
  if (!weak || reader_)
    return;
  const auto current = CurrentPinnedPanelTarget();
  if (!current || !SamePinnedPageActionTarget(target, *current))
    return;
  reader_ = std::make_shared<ReaderState>();
  reader_->source = *current;
  reader_->request = ++reader_request_;
  ExtractReaderArticle(
      current->page.get(),
      base::BindOnce(&WindowsWindow::FinishReader, weak, reader_->request));
}
