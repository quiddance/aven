// Included in WindowsWindow. The toolbar belongs to the selected tab or
// selected split pane. Hidden panes retain their own independent PDF streams.
using SetPdf = bool (*)(HWND, void*, const PdfDisplay*, PdfCommand);
SetPdf set_pdf_ = nullptr;
bool pdf_queued_ = false;
bool pdf_shown_ = false;

void BindPdf(content::WebContents* page) {
  windows::PdfDocument::Attach(page,
                               base::BindRepeating(&WindowsWindow::QueuePdf,
                                                   weak_factory_.GetWeakPtr()));
}

void QueuePdf() {
  if (!set_pdf_ || !pinned_page_actions_bound_ || pdf_queued_)
    return;
  pdf_queued_ = true;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&WindowsWindow::PublishPdf, weak_factory_.GetWeakPtr()));
}

windows::PdfDocument* SelectedPdf() const {
  auto* page = active();
  auto* pdf = windows::ActivePdf(page);
  if (!pdf || !pdf->Available() || !IsPinnedRegularOwner() ||
      !InActiveSpace(page) || !IsWorkspacePageAccessible(page) ||
      !RegularPageMounted(page) ||
      (split_layout_ && !SelectedSplitPaneMounted(page)) || page->IsCrashed() ||
      !windows::IsCurrentOutputDocument(*page))
    return nullptr;
  return pdf;
}

void PublishPdf() {
  pdf_queued_ = false;
  if (!set_pdf_ || !pinned_page_actions_bound_ || pinned_close_queued_)
    return;
  auto* pdf = SelectedPdf();
  if (!pdf) {
    if (std::exchange(pdf_shown_, false))
      set_pdf_(host_, PresentationContext(), nullptr, nullptr);
    return;
  }
  auto* page = active();
  auto display = pdf->display();
  display.pane_width = page->GetContainerBounds().width();
  display.can_download = windows::CanExportPage(*page, false);
  display.can_print = windows::CanExportPage(*page, true);
  pdf_shown_ = true;
  set_pdf_(host_, PresentationContext(), &display,
           [](void* context, uint64_t document, PdfAction action, int value) {
             auto* owner = CallbackWindow<WindowsWindow>(context);
             if (owner && owner->PresentationContext() == context)
               owner->RunPdf(document, action, value);
           });
}

void RunPdf(uint64_t document, PdfAction action, int value) {
  const auto weak = weak_factory_.GetWeakPtr();
  if (!can_use_page_history_ || !can_use_page_history_(host_) || !weak ||
      !pinned_page_actions_bound_ || !RegularBrowsingContainerAvailable() ||
      pinned_close_queued_ || command_open_ || !IsWindowEnabled(host_) ||
      GetForegroundWindow() != host_ || GetCapture() ||
      javascript_dialogs::AppModalDialogQueue::GetInstance()->HasActiveDialog())
    return;
  auto* pdf = SelectedPdf();
  if (!pdf || pdf->display().document != document)
    return;
  switch (action) {
    case PdfAction::kPage:
      if (value >= 1 && value <= pdf->display().count)
        pdf->Send("page", value);
      return;
    case PdfAction::kZoom:
      if (value >= 25 && value <= 500)
        pdf->Send("zoom", value);
      return;
    case PdfAction::kIn:
      pdf->Send("in");
      return;
    case PdfAction::kOut:
      pdf->Send("out");
      return;
    case PdfAction::kFit:
      pdf->Send("fit");
      return;
    case PdfAction::kWidth:
      pdf->Send("width");
      return;
    case PdfAction::kRotate:
      pdf->Send("rotate");
      return;
    case PdfAction::kSidebar:
      pdf->Send("sidebar");
      return;
    case PdfAction::kDownload:
      windows::PerformShortcutPageAction(*active(), "savePage");
      return;
    case PdfAction::kPrint:
      windows::PerformShortcutPageAction(*active(), "printPage");
      return;
  }
}
