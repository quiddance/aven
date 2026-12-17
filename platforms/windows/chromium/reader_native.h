// Included inside WindowsWindow. Keep one detection (including a negative
// result) for the selected document. Toolbar refreshes must not re-run JS.
struct ReaderState {
  PinnedPageActionTarget source;
  uint64_t request;
  std::wstring title;
  std::vector<std::pair<std::wstring, bool>> blocks;
  bool showing = false;
  bool pending = true;
};
std::unique_ptr<ReaderState> reader_;
uint64_t reader_request_ = 0;
SetPinnedReader set_pinned_reader_ = nullptr;

void ResetReader() {
  if (!reader_)
    return;
  reader_.reset();
  ReaderDisplay display{};
  set_pinned_reader_(host_, PresentationContext(), &display, nullptr);
}

bool MatchesReader(const PinnedPageActionTarget& current) const {
  return reader_ && !pinned_library_ && !pinned_quick_view_surface_ &&
         !capture_ && SamePinnedPageActionTarget(reader_->source, current);
}

bool DisplayReader(ReaderEvent event) {
  ReaderDisplay data{};
  data.event = event;
  if (event == ReaderEvent::kAvailable)
    return set_pinned_reader_(host_, PresentationContext(), &data, nullptr);
  const auto bounds = CaptureViewport(reader_->source.page.get());
  if (bounds.width < 140 || bounds.height < 90)
    return false;
  data.x = bounds.x;
  data.y = bounds.y;
  data.width = bounds.width;
  data.height = bounds.height;
  if (event == ReaderEvent::kLayout)
    return set_pinned_reader_(host_, PresentationContext(), &data, nullptr);
  const auto host = base::UTF8ToWide(reader_->source.url.host());
  std::vector<ReaderBlockDisplay> blocks;
  for (const auto& [text, heading] : reader_->blocks)
    blocks.push_back({text.c_str(), heading});
  data.host = host.c_str();
  data.title = reader_->title.c_str();
  data.count = blocks.size();
  reader_->showing = true;
  return set_pinned_reader_(host_, PresentationContext(), &data, blocks.data());
}

void LayoutReader() {
  if (reader_ && reader_->showing &&
      (!reader_->source.page || !DisplayReader(ReaderEvent::kLayout)))
    ResetReader();
}

void ExitReader() {
  if (!reader_ || !reader_->showing)
    return;
  const auto target = reader_->source;
  const auto weak = weak_factory_.GetWeakPtr();
  reader_->showing = false;
  if (!DisplayReader(ReaderEvent::kAvailable) && weak)
    ResetReader();
  if (weak && GetForegroundWindow() == host_)
    RestorePageActionFocus(target, std::nullopt);
}

void FinishReader(uint64_t request, bool open, base::Value value) {
  if (!reader_ || reader_->request != request)
    return;
  const auto current = CurrentPinnedPageActionTarget();
  if (!current || !MatchesReader(*current)) {
    ResetReader();
    return;
  }
  // Losing activation can cancel an explicit open, but passive detection
  // must never depend on menu lifetime or steal focus.
  reader_->pending = false;
  open = open && GetForegroundWindow() == host_ && !pinned_page_action_target_;
  const auto* result = value.GetIfDict();
  const auto* title = result ? result->FindString("title") : nullptr;
  const auto* blocks = result ? result->FindList("blocks") : nullptr;
  if (!title || title->size() > 2048 || !blocks || blocks->empty() ||
      blocks->size() > 400) {
    if (open && show_pinned_toast_)
      show_pinned_toast_(host_, PresentationContext(),
                         L"Reader Mode unavailable", PinnedToastSymbol::kPage);
    ReaderDisplay unavailable{};
    set_pinned_reader_(host_, PresentationContext(), &unavailable, nullptr);
    return;
  }
  size_t bytes = 0;
  for (const auto& block : *blocks) {
    const auto* row = block.GetIfDict();
    const auto* text = row ? row->FindString("text") : nullptr;
    if (!text || text->empty() || text->size() > 16000 ||
        (bytes += text->size()) > 640000) {
      ResetReader();
      return;
    }
    reader_->blocks.emplace_back(base::UTF8ToWide(*text),
                                 row->FindBool("heading").value_or(false));
  }
  reader_->title =
      title->empty()
          ? base::UTF16ToWide(current->page->GetTitle().substr(0, 512))
          : base::UTF8ToWide(*title);
  const auto weak = weak_factory_.GetWeakPtr();
  if (!DisplayReader(open ? ReaderEvent::kShow : ReaderEvent::kAvailable) &&
      weak)
    ResetReader();
}

bool RequestReader(const PinnedPageActionTarget& target, bool open) {
  if (!set_pinned_reader_ || pinned_library_ || pinned_quick_view_surface_ ||
      capture_ || !target.document.AsRenderFrameHostIfValid())
    return false;
  if (MatchesReader(target)) {
    if (!open && (reader_->pending || !reader_->blocks.empty()))
      return true;
    if (reader_->showing) {
      ExitReader();
      return true;
    }
    if (open && !reader_->blocks.empty()) {
      const auto weak = weak_factory_.GetWeakPtr();
      if (DisplayReader(ReaderEvent::kShow))
        return true;
      if (weak)
        ResetReader();
      return false;
    }
  }
  const auto weak = weak_factory_.GetWeakPtr();
  ResetReader();
  if (!weak || !target.document.AsRenderFrameHostIfValid() ||
      !ui::ResourceBundle::GetSharedInstance().HasDataResource(
          IDR_READABILITY_DISTILLER_JS))
    return false;
  reader_ = std::make_unique<ReaderState>();
  reader_->source = target;
  reader_->request = ++reader_request_;
  // Match Aven's macOS extractor. Only text and heading flags cross into UI.
  const std::string script = "(() => { const article = " +
                             dom_distiller::GetReadabilityDistillerScript({}) +
                             R"JS(
    if (!article?.content || article.content.length > 2000000) return null;
    const fragment = document.createElement('template');
    fragment.innerHTML = article.content;
    const blocks = [];
    let remaining = 160000;
    const selector = 'p,h1,h2,h3,h4,h5,h6,li,pre,blockquote';
    for (const node of fragment.content.querySelectorAll(selector)) {
      if (node.querySelector(selector)) continue;
      const text = node.textContent.trim().slice(0, Math.min(remaining, 4000));
      if (!text || (node.tagName === 'H1' && text === article.title)) continue;
      blocks.push({text, heading: /^H[1-6]$/.test(node.tagName)});
      remaining -= text.length;
      if (!remaining || blocks.length >= 400) break;
    }
    if (!blocks.length && article.textContent?.trim()) {
      blocks.push({text: article.textContent.trim().slice(0, 4000), heading: false});
    }
    return {title: article.title?.slice(0, 512) ?? '', blocks};
  })()
  )JS";
  target.document.AsRenderFrameHostIfValid()->ExecuteJavaScriptInIsolatedWorld(
      base::UTF8ToUTF16(script),
      base::BindOnce(&WindowsWindow::FinishReader, weak, reader_->request,
                     open),
      ISOLATED_WORLD_ID_CHROME_INTERNAL);
  return true;
}
