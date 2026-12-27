#ifndef AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_PRINT_H_
#define AVEN_WINDOWS_WINUI_DOWNLOAD_PDF_PRINT_H_

#include <commdlg.h>
#undef FindText
#undef ReplaceText
#include <memory>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Storage.Streams.h>

#include "DownloadPdfLayout.h"

namespace aven::winui {

inline winrt::Windows::Data::Pdf::PdfPageRenderOptions DownloadPdfRaster(
    const winrt::Windows::Data::Pdf::PdfPage& page,
    double edge) {
  auto size = page.Size();
  const DownloadPdfLayout layout{size.Width, size.Height};
  if (!layout.valid())
    throw winrt::hresult_error(E_INVALIDARG);
  const auto raster = layout.Raster(edge);
  winrt::Windows::Data::Pdf::PdfPageRenderOptions options;
  options.DestinationWidth(static_cast<uint32_t>(raster.width));
  options.DestinationHeight(static_cast<uint32_t>(raster.height));
  return options;
}

// PdfPage applies the display scale to the requested dimensions. Measure
// that scale on a small render instead of assuming a window's monitor DPI
// matches the PDF renderer (including on a background print thread).
inline winrt::Windows::Foundation::IAsyncOperation<
    winrt::Windows::Storage::Streams::IRandomAccessStream>
RenderDownloadPdf(winrt::Windows::Data::Pdf::PdfPage page,
                  uint32_t edge,
                  bool printing = false) {
  using namespace winrt::Windows::Graphics::Imaging;
  using namespace winrt::Windows::Storage::Streams;
  auto cancel = co_await winrt::get_cancellation_token();
  cancel.enable_propagation();
  constexpr double sample = 96;
  double request = sample;
  for (int pass = 0; pass < 2; ++pass) {
    auto options = DownloadPdfRaster(page, request);
    if (printing)
      options.IsIgnoringHighContrast(true);
    InMemoryRandomAccessStream stream;
    co_await page.RenderToStreamAsync(stream, options);
    stream.Seek(0);
    auto decoder = co_await BitmapDecoder::CreateAsync(stream);
    const auto width = decoder.PixelWidth();
    const auto height = decoder.PixelHeight();
    if (!width || !height)
      throw winrt::hresult_error(E_FAIL);
    const auto actual = std::max(width, height);
    if (pass == 0) {
      // Allow for rounding in both the probe and the requested dimensions.
      request = std::max(1., std::floor((edge - 1.) * sample / (actual + 1.)));
    } else if (actual <= edge) {
      stream.Seek(0);
      co_return stream;
    }
  }
  // A display change between passes must not bypass the pixel ceiling.
  throw winrt::hresult_error(E_FAIL);
}

// Never hand the Shell a path or spool the original bytes. Use a printer
// chosen by the user and rasterize one page at a time on a worker thread.
class DownloadPdfPrint {
 public:
  DownloadPdfPrint() = default;
  DownloadPdfPrint(const DownloadPdfPrint&) = delete;
  DownloadPdfPrint& operator=(const DownloadPdfPrint&) = delete;
  ~DownloadPdfPrint() {
    if (started_)
      AbortDoc(dialog_.hDC);
    if (dialog_.hDC)
      DeleteDC(dialog_.hDC);
    if (dialog_.hDevMode)
      GlobalFree(dialog_.hDevMode);
    if (dialog_.hDevNames)
      GlobalFree(dialog_.hDevNames);
  }

  bool Choose(HWND owner,
              int count,
              LPPRINTHOOKPROC hook = nullptr,
              LPARAM context = 0) {
    dialog_.lStructSize = sizeof(dialog_);
    dialog_.hwndOwner = owner;
    dialog_.Flags = PD_RETURNDC | PD_USEDEVMODECOPIESANDCOLLATE |
                    PD_NOSELECTION | PD_HIDEPRINTTOFILE;
    if (hook) {
      dialog_.lpfnPrintHook = hook;
      dialog_.lCustData = context;
      dialog_.Flags |= PD_ENABLEPRINTHOOK;
    }
    dialog_.nCopies = 1;
    dialog_.nMinPage = dialog_.nFromPage = 1;
    dialog_.nMaxPage = dialog_.nToPage = static_cast<WORD>(count);
    if (!PrintDlgW(&dialog_)) {
      if (CommDlgExtendedError())
        throw winrt::hresult_error(E_FAIL);
      return false;
    }
    if (!(dialog_.Flags & PD_PAGENUMS)) {
      dialog_.nFromPage = 1;
      dialog_.nToPage = static_cast<WORD>(count);
    }
    if (!dialog_.hDC || !dialog_.nFromPage ||
        dialog_.nFromPage > dialog_.nToPage || dialog_.nToPage > count)
      throw winrt::hresult_error(E_FAIL);
    return true;
  }

  bool Run(const winrt::Windows::Data::Pdf::PdfDocument& document,
           std::weak_ptr<int> selection) {
    using namespace winrt::Windows::Graphics::Imaging;
    const auto dc = dialog_.hDC;
    DOCINFOW job{};
    job.cbSize = sizeof(job);
    job.lpszDocName = L"Aven PDF";
    if (selection.expired() || StartDocW(dc, &job) <= 0)
      return false;
    started_ = true;
    const int width = GetDeviceCaps(dc, HORZRES);
    const int height = GetDeviceCaps(dc, VERTRES);
    if (width <= 0 || height <= 0)
      return false;
    for (int number = dialog_.nFromPage; number <= dialog_.nToPage; ++number) {
      if (selection.expired())
        return false;
      auto page = document.GetPage(number - 1);
      auto stream = RenderDownloadPdf(page, 3072, true).get();
      page.Close();
      if (selection.expired())
        return false;
      stream.Seek(0);
      auto decoder = BitmapDecoder::CreateAsync(stream).get();
      const int w = static_cast<int>(decoder.PixelWidth());
      const int h = static_cast<int>(decoder.PixelHeight());
      if (w <= 0 || w > 3072 || h <= 0 || h > 3072)
        return false;
      auto pixels =
          decoder
              .GetPixelDataAsync(BitmapPixelFormat::Bgra8,
                                 BitmapAlphaMode::Ignore, BitmapTransform(),
                                 ExifOrientationMode::IgnoreExifOrientation,
                                 ColorManagementMode::DoNotColorManage)
              .get()
              .DetachPixelData();
      if (pixels.size() != static_cast<uint32_t>(w * h * 4) ||
          selection.expired() || StartPage(dc) <= 0)
        return false;
      BITMAPINFO info{};
      auto& header = info.bmiHeader;
      header.biSize = sizeof(header);
      header.biWidth = w;
      header.biHeight = -h;
      header.biPlanes = 1;
      header.biBitCount = 32;
      header.biCompression = BI_RGB;
      const auto scale = std::min(double(width) / w, double(height) / h);
      const int x = std::max(1, int(w * scale));
      const int y = std::max(1, int(h * scale));
      if (StretchDIBits(dc, (width - x) / 2, (height - y) / 2, x, y, 0, 0, w, h,
                        pixels.data(), &info, DIB_RGB_COLORS, SRCCOPY) <= 0 ||
          selection.expired() || EndPage(dc) <= 0)
        return false;
    }
    if (selection.expired() || EndDoc(dc) <= 0)
      return false;
    started_ = false;
    return true;
  }

 private:
  PRINTDLGW dialog_{};
  bool started_ = false;
};

}  // namespace aven::winui

#endif
