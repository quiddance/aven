#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_PREVIEW_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_PREVIEW_H_

#include <functional>
#include <climits>
#include <vector>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

#include "../chromium/pinned_library_bridge.h"
#include "DownloadPdfPrint.h"
#include "PdfToolbar.h"

namespace aven::winui {

// A document belongs to one selection, never to the underlying tab. Only
// the verified stream enters the renderer. There is no navigation or Save
// Page target, and no path, PDF script, annotation or link activation.
class DownloadPdfPreview
    : public std::enable_shared_from_this<DownloadPdfPreview> {
  using Document = Windows::Data::Pdf::PdfDocument;
  using Fit = DownloadPdfLayout::Fit;
  using Action = Windows::Foundation::IAsyncAction;

 public:
  DownloadPdfPreview(HWND owner,
                     uint64_t token,
                     std::function<bool()> can_print,
                     std::function<void()> reveal)
      : owner_(owner),
        can_print_(std::move(can_print)),
        reveal_(std::move(reveal)) {
    state_.document = token;
  }

  std::function<void()> print_focus_lost;

  ~DownloadPdfPreview() {
    ForgetChooser();
    selection_.reset();
    Cancel(load_);
    Cancel(render_);
    Cancel(thumbnails_);
  }

  bool Shortcut(std::string_view command) {
    if (command == "dismissFeature")
      return toolbar_ && toolbar_->CancelPageEdit();
    if (command == "savePage")
      return true;
    PdfAction action;
    if (command == "zoomIn")
      action = PdfAction::kIn;
    else if (command == "zoomOut")
      action = PdfAction::kOut;
    else if (command == "resetZoom")
      action = PdfAction::kZoom;
    else if (command == "printPage")
      action = PdfAction::kPrint;
    else
      return false;
    if (toolbar_)
      Dispatch(this, state_.document, action, 100);
    return true;
  }

  Grid Build(const Windows::Storage::Streams::IRandomAccessStream& stream,
             const hstring& title,
             bool reveal_allowed) {
    Name(root_, title);
    state_.can_download = reveal_allowed;
    RowDefinition controls;
    controls.Height({1, GridUnitType::Auto});
    root_.RowDefinitions().Append(controls);
    root_.RowDefinitions().Append(RowDefinition());
    RowDefinition feedback;
    feedback.Height({1, GridUnitType::Auto});
    root_.RowDefinitions().Append(feedback);
    Name(view_, L"PDF page");
    view_.HorizontalScrollBarVisibility(ScrollBarVisibility::Auto);
    view_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    view_.HorizontalScrollMode(ScrollMode::Enabled);
    view_.VerticalScrollMode(ScrollMode::Enabled);
    view_.MinZoomFactor(0.01f);
    view_.MaxZoomFactor(5.f);
    view_.ZoomMode(ZoomMode::Enabled);
    view_.HorizontalContentAlignment(HorizontalAlignment::Center);
    view_.VerticalContentAlignment(VerticalAlignment::Center);
    view_.Content(canvas_);
    image_.Stretch(Stretch::Fill);
    image_.RenderTransformOrigin({0.5f, 0.5f});
    image_.RenderTransform(rotation_);
    canvas_.Children().Append(image_);
    Grid body;
    ColumnDefinition rail;
    rail.Width({1, GridUnitType::Auto});
    body.ColumnDefinitions().Append(rail);
    body.ColumnDefinitions().Append(ColumnDefinition());
    rail_.Visibility(Visibility::Collapsed);
    rail_.Width(90);
    rail_.Content(tiles_);
    tiles_.Spacing(4);
    Name(rail_, L"Page thumbnails");
    body.Children().Append(rail_);
    Grid::SetColumn(view_, 1);
    body.Children().Append(view_);
    Grid::SetRow(body, 1);
    root_.Children().Append(body);
    Grid::SetRow(status_, 2);
    status_.TextWrapping(TextWrapping::Wrap);
    Automation::AutomationProperties::SetLiveSetting(
        status_, Automation::Peers::AutomationLiveSetting::Polite);
    root_.Children().Append(status_);
    status_.Text(L"Loading PDF…");
    root_.SizeChanged([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->toolbar_)
        self->toolbar_->Layout(self->root_.ActualWidth());
    });
    view_.SizeChanged([weak = weak_from_this()](auto&&, auto&&) {
      if (auto self = weak.lock(); self && self->fit_ != Fit::kManual)
        self->Layout(false);
    });
    view_.ViewChanged([weak = weak_from_this()](auto&&, auto&&) {
      auto self = weak.lock();
      if (!self || !self->toolbar_)
        return;
      const double scale = self->view_.ZoomFactor();
      if (std::abs(scale - self->zoom_) > 0.0001) {
        self->fit_ = Fit::kManual;
        self->zoom_ = scale;
        self->Update();
      }
    });
    load_ = Load(weak_from_this(), stream);
    return root_;
  }

 private:
  static void Cancel(Action& work) noexcept {
    if (auto action = std::exchange(work, nullptr)) {
      try {
        action.Cancel();
      } catch (const hresult_error&) {
        // A retired action still has to pass its weak owner and revision.
      }
    }
  }

  static Action Load(std::weak_ptr<DownloadPdfPreview> weak,
                     Windows::Storage::Streams::IRandomAccessStream stream) {
    try {
      auto cancel = co_await get_cancellation_token();
      cancel.enable_propagation();
      auto document = co_await Document::LoadFromStreamAsync(stream);
      auto self = weak.lock();
      if (!self || cancel())
        co_return;
      auto count = document.PageCount();
      if (!count || count > INT_MAX)
        throw hresult_error(E_INVALIDARG);
      self->document_ = document;
      self->state_.count = static_cast<int>(count);
      self->printable_ = count <= USHRT_MAX &&
                         !document.IsPasswordProtected() && self->can_print_();
      self->toolbar_ = std::make_shared<PdfToolbar>(self.get(), Dispatch);
      auto bar = self->toolbar_->Build(Symbol::Folder, L"Reveal in Explorer");
      self->root_.Children().InsertAt(0, bar);
      self->toolbar_->Layout(self->root_.ActualWidth());
      self->Select(1);
    } catch (const hresult_error&) {
      if (auto self = weak.lock())
        self->status_.Text(
            L"Preview Unavailable — this PDF could not be opened.");
    }
  }

  static void Dispatch(void* owner,
                       uint64_t token,
                       PdfAction action,
                       int value) {
    auto self = static_cast<DownloadPdfPreview*>(owner)->shared_from_this();
    if (self->state_.document != token)
      return;
    try {
      switch (action) {
        case PdfAction::kDownload:
          if (self->state_.can_download)
            self->reveal_();
          return;
        case PdfAction::kPrint:
          if (self->state_.can_print && self->can_print_()) {
            // A modal dialog pumps messages. Start it after the toolbar
            // dispatch returns so it cannot outlive its raw owner.
            if (self->root_.DispatcherQueue().TryEnqueue(
                    [weak = self->weak_from_this(),
                     selection = std::weak_ptr<int>(self->selection_),
                     owner_window = self->owner_, document = self->document_,
                     count = self->state_.count] {
                      if (!weak.expired())
                        Print(weak, selection, owner_window, document, count);
                    })) {
              self->printing_ = true;
              self->Update();
            }
          }
          return;
        case PdfAction::kPage:
          self->Select(value);
          return;
        case PdfAction::kRotate:
          self->turns_ = (self->turns_ + 1) % 4;
          self->Thumbnails();
          break;
        case PdfAction::kSidebar:
          self->state_.sidebar = !self->state_.sidebar;
          self->Thumbnails();
          self->Update();
          return;
        case PdfAction::kFit:
          self->fit_ = Fit::kPage;
          break;
        case PdfAction::kWidth:
          self->fit_ = Fit::kWidth;
          break;
        case PdfAction::kIn:
        case PdfAction::kOut:
        case PdfAction::kZoom:
          self->fit_ = Fit::kManual;
          self->zoom_ =
              action == PdfAction::kZoom
                  ? value / 100.
                  : self->zoom_ * (action == PdfAction::kIn ? 1.25 : 0.8);
          break;
      }
      self->Layout(false);
    } catch (const hresult_error&) {
      self->status_.Text(L"PDF action unavailable.");
    }
  }

  void Update() {
    state_.zoom = static_cast<int>(std::lround(zoom_ * 100));
    state_.can_print = printable_ && !printing_;
    toolbar_->Update(state_);
  }

  void Layout(bool reset) {
    if (!page_.valid())
      return;
    auto size = page_.Turned(turns_);
    canvas_.Width(size.width);
    canvas_.Height(size.height);
    image_.Width(page_.width);
    image_.Height(page_.height);
    Canvas::SetLeft(image_, (size.width - page_.width) / 2);
    Canvas::SetTop(image_, (size.height - page_.height) / 2);
    rotation_.Angle(-90. * turns_);
    if (view_.ActualWidth() > 0 && view_.ActualHeight() > 0) {
      zoom_ =
          size.Scale(view_.ActualWidth(), view_.ActualHeight(), fit_, zoom_);
      if (reset)
        view_.ChangeView(0., 0., static_cast<float>(zoom_), true);
      else
        view_.ChangeView(nullptr, nullptr, static_cast<float>(zoom_), true);
    }
    Update();
  }

  void Select(int page) {
    if (page < 1 || page > state_.count)
      return;
    const auto revision = ++revision_;
    Cancel(render_);
    image_.Source(nullptr);
    Name(image_, L"Loading page");
    state_.page = page;
    page_ = {};
    Update();
    Thumbnails();
    status_.Text(L"Loading page…");
    render_ =
        Render(weak_from_this(), revision, document_, page, image_, false);
  }

  void Thumbnails() {
    ++rail_revision_;
    Cancel(thumbnails_);
    rail_.Visibility(state_.sidebar ? Visibility::Visible
                                    : Visibility::Collapsed);
    if (!state_.sidebar) {
      tiles_.Children().Clear();
      return;
    }
    first_thumbnail_ = FirstDownloadThumbnail(state_.page, state_.count);
    std::vector<Image> images;
    // Keep the actual buttons mounted while paging so keyboard focus
    // stays in the rail. A thumbnail's current page follows the window.
    for (int i = 0; i < 5 && i <= state_.count - first_thumbnail_; ++i) {
      const int page = first_thumbnail_ + i;
      auto children = tiles_.Children();
      const bool create = static_cast<uint32_t>(i) == children.Size();
      Button tile = create ? Button() : children.GetAt(i).as<Button>();
      if (create) {
        tile.Click([weak = weak_from_this(), i](auto&&, auto&&) {
          if (auto self = weak.lock())
            self->Select(self->first_thumbnail_ + i);
        });
        children.Append(tile);
      }
      Name(tile, L"Go to page " + to_hstring(page));
      Automation::AutomationProperties::SetItemStatus(
          tile, page == state_.page ? L"Selected" : L"");
      StackPanel panel;
      Image image;
      image.Width(56);
      image.Height(56);
      image.Stretch(Stretch::Uniform);
      RotateTransform rotation;
      rotation.Angle(-90. * turns_);
      image.RenderTransformOrigin({0.5f, 0.5f});
      image.RenderTransform(rotation);
      images.push_back(image);
      panel.Children().Append(image);
      TextBlock caption;
      caption.Text(to_hstring(page));
      caption.HorizontalAlignment(HorizontalAlignment::Center);
      if (page == state_.page)
        caption.FontWeight(Windows::UI::Text::FontWeights::Bold());
      panel.Children().Append(caption);
      tile.Content(panel);
    }
    thumbnails_ = Rail(weak_from_this(), rail_revision_, document_,
                       first_thumbnail_, std::move(images));
  }

  static Action Rail(std::weak_ptr<DownloadPdfPreview> weak,
                     uint64_t revision,
                     Document document,
                     int first,
                     std::vector<Image> images) {
    auto cancel = co_await get_cancellation_token();
    cancel.enable_propagation();
    for (size_t i = 0; i < images.size(); ++i) {
      if (weak.expired() || cancel())
        co_return;
      co_await Render(weak, revision, document, first + static_cast<int>(i),
                      images[i], true);
    }
  }

  static Action Render(std::weak_ptr<DownloadPdfPreview> weak,
                       uint64_t revision,
                       Document document,
                       int number,
                       Image image,
                       bool thumbnail) {
    try {
      auto cancel = co_await get_cancellation_token();
      cancel.enable_propagation();
      auto page = document.GetPage(number - 1);
      const auto size = page.Size();
      auto stream = co_await RenderDownloadPdf(page, thumbnail ? 160 : 2560);
      page.Close();
      if (weak.expired() || cancel())
        co_return;
      stream.Seek(0);
      Imaging::BitmapImage bitmap;
      co_await bitmap.SetSourceAsync(stream);
      auto self = weak.lock();
      if (!self || cancel() ||
          revision != (thumbnail ? self->rail_revision_ : self->revision_))
        co_return;
      if (!thumbnail) {
        self->page_ = {size.Width, size.Height};
        self->Layout(true);
        Name(image, L"PDF Preview");
        self->status_.Text(L"");
      }
      image.Source(bitmap);
    } catch (const hresult_error&) {
      if (auto self = weak.lock();
          self && !thumbnail && revision == self->revision_)
        self->status_.Text(
            L"Preview Unavailable — this page could not be rendered.");
    }
  }

  void ForgetChooser() noexcept {
    if (chooser_ && GetPropW(owner_, kDownloadPrintDialog) == chooser_)
      RemovePropW(owner_, kDownloadPrintDialog);
    chooser_ = nullptr;
  }

  static UINT_PTR CALLBACK PrintHook(HWND dialog,
                                     UINT message,
                                     WPARAM wparam,
                                     LPARAM lparam) {
    if (message == WM_INITDIALOG && lparam) {
      const auto* options = reinterpret_cast<const PRINTDLGW*>(lparam);
      const auto* weak =
          reinterpret_cast<const std::weak_ptr<DownloadPdfPreview>*>(
              options->lCustData);
      if (weak) {
        if (auto self = weak->lock();
            self && self->owner_ == options->hwndOwner &&
            GetWindow(dialog, GW_OWNER) == self->owner_ &&
            !GetPropW(self->owner_, kDownloadPrintDialog) &&
            SetPropW(self->owner_, kDownloadPrintDialog, dialog))
          self->chooser_ = dialog;
      }
    } else if (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
      // A real owner change during the modal loop invalidates this print
      // even if activation returns before the user confirms the dialog.
      const auto owner = GetWindow(dialog, GW_OWNER);
      if (reinterpret_cast<HWND>(lparam) != owner &&
          IsDownloadPrintDialog(owner, dialog))
        RemovePropW(owner, kDownloadPrintDialog);
    }
    return 0;
  }

  static fire_and_forget Print(std::weak_ptr<DownloadPdfPreview> weak,
                               std::weak_ptr<int> selection,
                               HWND owner,
                               Document document,
                               int count) {
    apartment_context ui;
    bool success = false;
    try {
      // Recheck after the toolbar queue handoff, before any modal UI.
      if (auto active = weak.lock();
          !active || !active->can_print_() || GetForegroundWindow() != owner)
        throw hresult_error(E_ACCESSDENIED);
      DownloadPdfPrint printer;
      const bool chosen = printer.Choose(owner, count, PrintHook,
                                         reinterpret_cast<LPARAM>(&weak));
      // PrintDlgW pumps messages. Never retain the preview or use an
      // earlier policy decision across that modal boundary.
      auto current = weak.lock();
      if (!current)
        co_return;
      const bool registered = current->chooser_ != nullptr;
      const bool retained =
          registered &&
          GetPropW(owner, kDownloadPrintDialog) == current->chooser_;
      current->ForgetChooser();
      if (registered && !retained && current->print_focus_lost) {
        current->print_focus_lost();
        co_return;
      }
      if (!chosen) {
        success = true;
      } else if (retained && current->can_print_()) {
        current->status_.Text(L"Printing PDF…");
        current.reset();
        co_await resume_background();
        success = printer.Run(document, selection);
      }
    } catch (const hresult_error&) {
    }
    co_await ui;
    if (auto self = weak.lock()) {
      self->ForgetChooser();
      self->printing_ = false;
      self->status_.Text(success ? L"" : L"Could not print this PDF.");
      self->Update();
    }
  }

  HWND owner_;
  HWND chooser_ = nullptr;
  std::function<bool()> can_print_;
  std::function<void()> reveal_;
  std::shared_ptr<int> selection_ = std::make_shared<int>(0);
  std::shared_ptr<PdfToolbar> toolbar_;
  PdfDisplay state_;
  Document document_{nullptr};
  Grid root_;
  ScrollViewer view_, rail_;
  StackPanel tiles_;
  Canvas canvas_;
  Image image_;
  RotateTransform rotation_;
  TextBlock status_;
  DownloadPdfLayout page_{};
  Fit fit_ = Fit::kPage;
  double zoom_ = 1;
  int turns_ = 0;
  int first_thumbnail_ = 1;
  bool printable_ = false;
  bool printing_ = false;
  uint64_t revision_ = 0, rail_revision_ = 0;
  Action load_{nullptr}, render_{nullptr}, thumbnails_{nullptr};
};

}  // namespace aven::winui

#endif
