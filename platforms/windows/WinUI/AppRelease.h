#ifndef AVEN_WINDOWS_WINUI_APP_RELEASE_H_
#define AVEN_WINDOWS_WINUI_APP_RELEASE_H_

#include <fstream>
#include <memory>
#include <span>

#include <microsoft.ui.xaml.window.h>
#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>

#include "../chromium/update_ready_bridge.h"
#include "AppIcon.h"
#include "SidebarStyle.h"

namespace aven::winui {

inline TextBlock ReleaseText(const hstring& text, int level = 0) {
  TextBlock label;
  label.Text(text);
  label.IsTextSelectionEnabled(true);
  label.TextWrapping(TextWrapping::Wrap);
  label.FontSize(level == 1 ? 26 : level == 2 ? 21 : level == 3 ? 17 : 15);
  if (level) {
    using Heading = Automation::Peers::AutomationHeadingLevel;
    Automation::AutomationProperties::SetHeadingLevel(
        label, level == 1   ? Heading::Level1
               : level == 2 ? Heading::Level2
                            : Heading::Level3);
    label.FontWeight({600});
  }
  return label;
}

inline Image ReleaseArtwork() {
  Image image;
  image.Width(72);
  image.Height(72);
  // The artwork slot has fixed dimensions even when a preview is missing.
  auto refresh =
      ObserveApplicationIcon([weak = make_weak(image)](std::string_view name) {
        const auto current = weak.get();
        if (!current)
          return;
        try {
          const auto path = ApplicationIconPath(name, true);
          if (!path.empty() && std::filesystem::is_regular_file(path)) {
            Imaging::BitmapImage source;
            source.DecodePixelWidth(216);
            source.UriSource(
                Windows::Foundation::Uri(L"file:///" + path.generic_wstring()));
            current.Source(source);
            Name(current, L"Aven icon");
            return;
          }
        } catch (...) {
        }
        current.Source(nullptr);
        Name(current, L"Aven icon unavailable");
      });
  image.ImageFailed([weak = make_weak(image)](auto&&, auto&&) {
    if (const auto current = weak.get())
      Name(current, L"Aven icon unavailable");
  });
  image.Loaded(
      [refresh](auto&&, auto&&) { (*refresh)(ApplicationIcons().selected); });
  return image;
}

// Only the primary regular presentation owns this auxiliary window. Never
// attach a tab or a workspace to it.
class AboutAven {
  friend struct SidebarSpacesTest;

 public:
  ~AboutAven() {
    lifetime_.reset();
    try {
      if (window_)
        window_.Close();
    } catch (...) {
    }
  }

  void Show(HWND owner, const hstring& version, const hstring& engine) {
    if (window_) {
      window_.Activate();
      return;
    }
    Window window;
    window.Title(L"About Aven");
    SetAppIcon(window.AppWindow());
    HWND hwnd = nullptr;
    check_hresult(window.as<::IWindowNative>()->get_WindowHandle(&hwnd));
    SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
    ScrollViewer scroll;
    StackPanel content;
    content.MaxWidth(640);
    content.Padding({28, 22, 28, 24});
    content.Spacing(12);
    content.Children().Append(ReleaseArtwork());
    auto title = ReleaseText(L"Aven", 1);
    title.HorizontalAlignment(HorizontalAlignment::Center);
    content.Children().Append(title);
    const hstring build =
        version.empty() ? hstring(L"Development preview") : version;
    auto info = ReleaseText(L"Aven " + build + L"\nChromium " + engine +
#if defined(_M_ARM64)
                            L"\nWindows ARM64"
#else
                            L"\nWindows x64"
#endif
    );
    info.HorizontalAlignment(HorizontalAlignment::Center);
    info.TextAlignment(TextAlignment::Center);
    content.Children().Append(info);
    Button copy;
    copy.HorizontalAlignment(HorizontalAlignment::Center);
    copy.Content(box_value(L"Copy version information"));
    auto status = ReleaseText(L"");
    Automation::AutomationProperties::SetLiveSetting(
        status, Automation::Peers::AutomationLiveSetting::Polite);
    copy.Click([info, status](auto&&, auto&&) {
      try {
        info.SelectAll();
        info.CopySelectionToClipboard();
        status.Text(L"Version information copied.");
      } catch (...) {
        status.Text(
            L"Couldn’t copy. Select the version text and press Ctrl+C.");
      }
    });
    content.Children().Append(copy);
    status.HorizontalAlignment(HorizontalAlignment::Center);
    content.Children().Append(status);
    content.Children().Append(
        ReleaseText(L"Copyright © 2026 Quiddance, LLC. All rights reserved."));
    Expander licenses;
    licenses.Header(box_value(L"Open Source Acknowledgments"));
    licenses.HorizontalAlignment(HorizontalAlignment::Stretch);
    licenses.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    licenses.Expanding([](const Expander& sender, auto&&) {
      if (!sender.Content())
        sender.Content(Notices());
    });
    content.Children().Append(licenses);
    scroll.Content(content);
    scroll.KeyDown([weak = make_weak(window)](
                       auto&&, const Input::KeyRoutedEventArgs& args) {
      if (args.Key() == Windows::System::VirtualKey::Escape) {
        args.Handled(true);
        if (const auto current = weak.get())
          current.Close();
      }
    });
    window.Content(scroll);
    window.Closed([this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (!life.expired())
        window_ = nullptr;
    });
    window_ = window;
    RECT rect{};
    if (GetWindowRect(owner, &rect)) {
      const auto dpi = GetDpiForWindow(owner);
      const int width = MulDiv(560, dpi, 96), height = MulDiv(500, dpi, 96);
      window.AppWindow().MoveAndResize({(rect.left + rect.right - width) / 2,
                                        (rect.top + rect.bottom - height) / 2,
                                        width, height});
    }
    window.Activate();
  }

 private:
  static StackPanel Notices() {
    StackPanel body;
    body.Spacing(10);
    body.Children().Append(ReleaseText(L"Aven and Aven Core", 2));
    body.Children().Append(ReleaseText(
        L"Aven source is available under the Apache License 2.0. Aven uses "
        L"Chromium, Swift, SQLite, Custos and the Windows App SDK."));
    HyperlinkButton source;
    source.Content(box_value(L"Aven source and notices"));
    source.NavigateUri(
        Windows::Foundation::Uri(L"https://github.com/quiddance/aven"));
    body.Children().Append(source);
    const auto root = ApplicationIconPath("ivory").parent_path().parent_path();
    for (auto name : {L"AvenUpdaterNotices.txt", L"WindowsAppSDK-NOTICE.txt",
                      L"WindowsAppSDK-LICENSE.txt", L"AvenIcons-LICENSE.txt",
                      L"Arc-Import-LICENSE.txt", L"ContentBlockingNotices.txt",
                      L"ContentBlockingEngine-LICENSE.txt",
                      L"ZenInternetStyles-LICENSE.txt"}) {
      if (root.empty())
        break;
      const auto path = root / name;
      const auto flags = GetFileAttributesW(path.c_str());
      if (flags == INVALID_FILE_ATTRIBUTES ||
          (flags & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)))
        continue;
      Expander item;
      item.Header(box_value(hstring(name)));
      item.Expanding([path](const Expander& sender, auto&&) {
        if (sender.Content())
          return;
        try {
          std::ifstream file(path, std::ios::ate | std::ios::binary);
          const auto length = file.tellg();
          if (length > 0 && length <= 2 * 1024 * 1024) {
            std::string bytes(static_cast<size_t>(length), '\0');
            if (file.seekg(0).read(
                    bytes.data(), static_cast<std::streamsize>(bytes.size()))) {
              sender.Content(ReleaseText(to_hstring(bytes)));
              return;
            }
          }
        } catch (...) {
        }
        sender.Content(ReleaseText(L"This bundled notice couldn’t be read."));
      });
      body.Children().Append(item);
    }
    return body;
  }

  Window window_{nullptr};
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

// Presentation state only. No tab, URL, workspace entry or archive action is
// created by showing, hiding or closing this row.
class AppRelease {
  friend struct SidebarSpacesTest;

 public:
  AppRelease() {
    row_.Visibility(Visibility::Collapsed);
    reader_.Visibility(Visibility::Collapsed);
    reader_.IsTabStop(true);
    reader_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    Name(reader_, L"What’s New in Aven");
    Automation::AutomationProperties::SetLandmarkType(
        reader_, Automation::Peers::AutomationLandmarkType::Main);
  }

  Grid Row() const { return row_; }
  ScrollViewer Reader() const { return reader_; }
  bool selected() const { return selected_; }
  bool available() const { return !!reader_.Content(); }

  void Bind(const SidebarStyle& style, std::function<void()> layout) {
    layout_ = std::move(layout);
    highlight_ = style.selected();
    const auto life = std::weak_ptr<int>(lifetime_);
    row_.Margin({8, 2, 8, 2});
    row_.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition trailing;
    trailing.Width({0, GridUnitType::Auto});
    row_.ColumnDefinitions().Append(trailing);
    select_ = style.MakeButton(L"What’s New");
    select_.Content(box_value(L"What’s New"));
    select_.HorizontalAlignment(HorizontalAlignment::Stretch);
    select_.HorizontalContentAlignment(HorizontalAlignment::Left);
    select_.Height(37);
    select_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Select();
    });
    row_.Children().Append(select_);
    close_ = style.MakeButton(L"Close What’s New");
    close_.Content(Glyph(L"\uE711", 12));
    Grid::SetColumn(close_, 1);
    close_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Close();
    });
    row_.Children().Append(close_);
    close_.Opacity(0.78);
    row_.PointerEntered([this, life](auto&&, auto&&) {
      if (!life.expired())
        SidebarOpacity(close_, 1);
    });
    row_.PointerExited([this, life](auto&&, auto&&) {
      if (!life.expired())
        SidebarOpacity(close_, 0.78);
    });
  }

  void Install(const hstring& version,
               std::span<const ReleaseBlockDisplay> blocks,
               void* context,
               OpenReleaseLink open,
               bool first_delivery,
               bool select) {
    if (blocks.empty() || available() || version.empty())
      return;
    StackPanel page;
    page.MaxWidth(750);
    page.HorizontalAlignment(HorizontalAlignment::Stretch);
    page.Spacing(14);
    page.Padding({28, 24, 28, 48});
    auto art = ReleaseArtwork();
    page.Children().Append(art);
    page.Children().Append(ReleaseText(L"Aven " + version));
    const auto life = std::weak_ptr<int>(lifetime_);
    for (const auto& block : blocks) {
      if (block.kind == 7) {
        if (!open || !block.url || !*block.url)
          continue;
        HyperlinkButton link;
        link.Content(box_value(hstring(block.text)));
        const hstring url(block.url);
        ToolTipService::SetToolTip(link, box_value(url));
        link.Click([this, life, context, open, url](auto&&, auto&&) {
          if (!life.expired() && selected_ && open(context, url.c_str()) &&
              !life.expired())
            Browse();
        });
        page.Children().Append(link);
        continue;
      }
      const auto level = block.kind == 0   ? 1
                         : block.kind == 2 ? 2
                         : block.kind == 3 ? 3
                                           : 0;
      auto label = ReleaseText(block.text, level);
      if (block.kind == 0) {
        const auto show_art = art.Visibility() == Visibility::Visible;
        page.SizeChanged(
            [art, label, show_art](auto&&, const SizeChangedEventArgs& event) {
              const bool wide = event.NewSize().Width >= 510;
              label.FontSize(wide ? 32 : 23);
              art.Visibility(wide && show_art ? Visibility::Visible
                                              : Visibility::Collapsed);
            });
      } else if (block.kind == 4) {
        label.Text(L"•  " + label.Text());
      } else if (block.kind == 5) {
        label.Margin({16, 4, 8, 4});
        label.FontWeight({600});
      } else if (block.kind == 6) {
        label.FontFamily(FontFamily(L"Consolas"));
        label.TextWrapping(TextWrapping::NoWrap);
        ScrollViewer code;
        code.HorizontalScrollMode(ScrollMode::Enabled);
        code.VerticalScrollMode(ScrollMode::Disabled);
        code.HorizontalScrollBarVisibility(ScrollBarVisibility::Auto);
        code.Content(label);
        page.Children().Append(code);
        continue;
      }
      page.Children().Append(label);
    }
    reader_.Content(page);
    // Replacement views retain the Help action without reopening a closed
    // row or taking focus from the restored browser.
    if (!first_delivery)
      return;
    // A delayed receipt may arrive while the user is already navigating.
    // Keep the row discoverable without changing focus or the active page.
    if (select && !switched_space_) {
      Select();
    } else {
      release_space_ = space_;
      row_open_ = true;
      row_.Visibility(Visibility::Visible);
    }
  }

  void SetSpace(std::string_view id) {
    if (space_ == id)
      return;
    const bool first = space_.empty();
    space_ = id;
    if (first && row_open_)
      release_space_ = space_;
    row_.Visibility(row_open_ && space_ == release_space_
                        ? Visibility::Visible
                        : Visibility::Collapsed);
    if (!first) {
      switched_space_ = true;
      Browse();
    }
  }

  void Select() {
    if (!available())
      return;
    release_space_ = space_;
    row_open_ = true;
    row_.Visibility(Visibility::Visible);
    selected_ = true;
    row_.Background(highlight_);
    Automation::AutomationProperties::SetItemStatus(select_, L"Selected");
    const auto life = std::weak_ptr<int>(lifetime_);
    reader_.DispatcherQueue().TryEnqueue([this, life] {
      if (!life.expired() && selected_ && reader_.IsLoaded() &&
          reader_.Visibility() == Visibility::Visible)
        reader_.Focus(FocusState::Programmatic);
    });
    layout_();
  }

  void Browse(bool relayout = true) {
    if (!std::exchange(selected_, false))
      return;
    row_.Background(nullptr);
    Automation::AutomationProperties::SetItemStatus(select_, L"");
    if (relayout)
      layout_();
  }

  void Close() {
    row_open_ = false;
    row_.Visibility(Visibility::Collapsed);
    Browse();
  }

 private:
  SolidColorBrush highlight_{nullptr};
  Grid row_;
  ScrollViewer reader_;
  Button select_{nullptr}, close_{nullptr};
  std::string space_, release_space_;
  bool selected_ = false, row_open_ = false, switched_space_ = false;
  std::function<void()> layout_;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif
