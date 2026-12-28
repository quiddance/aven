#ifndef AVEN_WINDOWS_WINUI_MEDIA_PANEL_H_
#define AVEN_WINDOWS_WINUI_MEDIA_PANEL_H_

#include <ctime>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Automation.Peers.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>
#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Windows.System.h>

#include "../chromium/media_panel_bridge.h"
#include "CommandScrim.h"
#include "SidebarStyle.h"

namespace aven::winui {

// Native owns clipboard contents, privacy decisions and verified file handles.
class MediaPanel {
 public:
  explicit MediaPanel(const SidebarStyle& style) : style_(style) {
    root_.Content(content_);
    root_.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    root_.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    Name(root_, L"Media and Clipboard");
    content_.Spacing(10);
    clips_.Spacing(10);
    content_.Margin({12, 0, 12, 20});
    auto clipboard_header = Heading(L"Clipboard");
    options_ = style_.MakeButton(L"Clipboard History Options", true);
    options_.Width(28);
    options_.Height(28);
    options_.Content(NamedGlyph(L"ellipsis"));
    options_.HorizontalAlignment(HorizontalAlignment::Right);
    options_.Click([this](auto&&, auto&&) { Options(); });
    ToolTipService::SetToolTip(options_, box_value(hstring(kClipboardHelp)));
    Automation::AutomationProperties::SetHelpText(options_, kClipboardHelp);
    clipboard_header.Children().Append(options_);
    content_.Children().Append(clipboard_header);
    content_.Children().Append(paused_notice_);
    content_.Children().Append(clips_);
    clipboard_empty_ =
        EmptyBox(clipboard_empty_text_, L"Copy text, images or files");
    content_.Children().Append(clipboard_empty_);
    auto files_header = Heading(L"Recent Files");
    files_header.Margin({0, 16, 0, 0});
    refresh_ = style_.MakeButton(L"Refresh Media Folders", true);
    refresh_.Width(26);
    refresh_.Height(26);
    refresh_.Content(NamedGlyph(L"arrow.clockwise"));
    refresh_.HorizontalAlignment(HorizontalAlignment::Right);
    refresh_.Click(
        [this](auto&&, auto&&) { Send(MediaPanelAction::kRefresh); });
    const hstring folders =
        L"Refresh media from Pictures, Videos, Music and Aven Downloads. "
        L"Check up to 50,000 folder entries for 2,000 recent media files "
        L"and include up to 500 Aven downloads.";
    ToolTipService::SetToolTip(refresh_, box_value(folders));
    Automation::AutomationProperties::SetHelpText(refresh_, folders);
    files_header.Children().Append(refresh_);
    loading_.Width(16);
    loading_.Height(16);
    loading_.HorizontalAlignment(HorizontalAlignment::Right);
    loading_.Margin({0, 0, 34, 0});
    files_header.Children().Append(loading_);
    content_.Children().Append(files_header);
    content_.Children().Append(notice_);
    files_.ColumnSpacing(10);
    files_.RowSpacing(12);
    files_.SizeChanged(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            LayoutFiles();
        });
    content_.Children().Append(files_);
    files_empty_ = EmptyBox(files_empty_text_, L"No recent media");
    content_.Children().Append(files_empty_);
    for (auto text : {paused_notice_, notice_}) {
      text.FontSize(12);
      text.TextWrapping(TextWrapping::Wrap);
      text.Foreground(style_.secondary());
    }
    paused_notice_.Text(L"Clipboard history is paused.");
    root_.Unloaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            CancelDragGesture();
          if (!life.expired())
            ClosePreview(true);
        });
    preview_scene_.HorizontalAlignment(HorizontalAlignment::Left);
    preview_scene_.VerticalAlignment(VerticalAlignment::Top);
    preview_scene_.Children().Append(preview_card_);
    preview_scene_.KeyDown([this, life = std::weak_ptr<int>(lifetime_)](
                               auto&&, const Input::KeyRoutedEventArgs& args) {
      if (life.expired())
        return;
      if (args.Key() == Windows::System::VirtualKey::Escape ||
          (args.Key() == Windows::System::VirtualKey::W &&
           (GetKeyState(VK_CONTROL) & 0x8000))) {
        args.Handled(DismissPreview());
      }
    });
    preview_card_.CornerRadius(Radius(12));
    preview_card_.Child(preview_body_);
    preview_card_.HorizontalAlignment(HorizontalAlignment::Center);
    preview_card_.VerticalAlignment(VerticalAlignment::Center);
    preview_card_.RenderTransformOrigin({0.5f, 0.5f});
    TransformGroup transforms;
    transforms.Children().Append(preview_scale_);
    transforms.Children().Append(preview_offset_);
    preview_card_.RenderTransform(transforms);
    RowDefinition header;
    header.Height({48, GridUnitType::Pixel});
    preview_body_.RowDefinitions().Append(header);
    preview_body_.RowDefinitions().Append(RowDefinition());
    Grid bar;
    bar.Margin({14, 0, 14, 0});
    bar.ColumnSpacing(12);
    for (int i = 0; i < 3; ++i) {
      ColumnDefinition column;
      column.Width({1, i == 1 ? GridUnitType::Star : GridUnitType::Auto});
      bar.ColumnDefinitions().Append(column);
    }
    close_ = style_.MakeButton(L"Close Media Preview", true);
    close_.Width(28);
    close_.Height(28);
    close_.Content(NamedGlyph(L"xmark"));
    close_.Click(
        [this](auto&&, auto&&) { Send(MediaPanelAction::kClosePreview); });
    bar.Children().Append(close_);
    preview_title_.FontSize(13);
    preview_title_.FontWeight(Windows::UI::Text::FontWeight{600});
    preview_title_.TextTrimming(TextTrimming::CharacterEllipsis);
    preview_title_.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(preview_title_, 1);
    bar.Children().Append(preview_title_);
    open_ = style_.MakeButton(L"Open in Default App");
    open_.Content(box_value(L"Open in Default App"));
    open_.Click([this](auto&&, auto&&) {
      Send(MediaPanelAction::kOpen, preview_token_);
    });
    Grid::SetColumn(open_, 2);
    bar.Children().Append(open_);
    preview_body_.Children().Append(bar);
    Name(preview_card_, L"Media Preview");
  }

  ~MediaPanel() {
    CancelDragGesture(false);
    lifetime_.reset();
    ClosePreview(true);
  }
  ScrollViewer Root() const { return root_; }
  bool bound() const { return action_ != nullptr; }
  bool previewing() const { return preview_open_; }
  bool OwnsPreviewPopup(const UIElement& child) const {
    return popup_.IsOpen() && child == preview_scene_;
  }
  bool DismissPreview() {
    if (!popup_.IsOpen())
      return false;
    if (preview_open_)
      Send(MediaPanelAction::kClosePreview);
    return true;
  }

  void Bind(HWND owner, void* context, MediaPanelCallback action) {
    preview_retired_token_ = 0;
    if (owner != owner_ || context != context_ || action != action_) {
      CancelDragGesture();
      ClosePreview(true);
    }
    owner_ = owner;
    context_ = context;
    action_ = action;
    scrim_ = std::make_unique<CommandScrim>(
        owner, this,
        [](void* context) {
          static_cast<MediaPanel*>(context)->Send(
              MediaPanelAction::kClosePreview);
        },
        0.45);
  }

  bool PageClose(bool begin, uint64_t token) {
    return Send(begin ? MediaPanelAction::kPageCloseBegin
                      : MediaPanelAction::kPageCloseEnd,
                token);
  }

  void Query(std::wstring_view query, bool notify = true) {
    CancelDragGesture();
    query_ = query;
    if (notify)
      Send(MediaPanelAction::kQuery, 0, query_.c_str());
  }

  void Update(std::span<const MediaPanelRow> rows,
              bool loading,
              bool paused,
              bool has_clipboard_entries,
              bool private_window,
              const wchar_t* notice) {
    paused_ = paused && !private_window;
    const auto clipboard_help =
        private_window ? L"Clipboard history is unavailable in private windows."
                       : kClipboardHelp;
    ToolTipService::SetToolTip(options_, box_value(hstring(clipboard_help)));
    Automation::AutomationProperties::SetHelpText(options_, clipboard_help);
    paused_notice_.Visibility(paused_ ? Visibility::Visible
                                      : Visibility::Collapsed);
    options_.IsEnabled(!private_window);
    loading_.IsActive(loading);
    loading_.Visibility(loading ? Visibility::Visible : Visibility::Collapsed);
    refresh_.IsEnabled(!loading);
    notice_.Text(notice);
    notice_.Visibility(*notice ? Visibility::Visible : Visibility::Collapsed);
    std::vector<UIElement> clips, files;
    std::vector<uint64_t> live;
    for (const auto& row : rows) {
      if (private_window && row.clipboard)
        continue;
      live.push_back(row.token);
      auto found = entries_.find(row.token);
      if (found == entries_.end())
        found = entries_.emplace(row.token, MakeRow(row)).first;
      auto& item = found->second;
      item.title.Text(row.title);
      item.caption.Text((row.expires > 0 ? L"Temporary · " : L"") +
                        Relative(row.created));
      Automation::AutomationProperties::SetItemStatus(
          item.button, row.expires > 0 ? L"Temporary" : L"");
      Name(
          item.button,
          hstring(std::wstring(item.kind == L"text" ? L"Paste " : L"Preview ") +
                  row.title));
      (row.clipboard ? clips : files).push_back(item.button);
    }
    // Keep focus on a surviving control. A row's context menu owns focus
    // during Remove, so remember its source until the synchronous update.
    const auto removed = std::exchange(removing_clip_, 0);
    const auto preview = std::exchange(retired_clip_, 0);
    std::optional<uint32_t> replacement;
    for (const auto& [token, item] : entries_) {
      if (!item.clipboard || std::ranges::find(live, token) != live.end())
        continue;
      uint32_t index = 0;
      if ((token == removed || token == preview ||
           item.button.FocusState() != FocusState::Unfocused) &&
          clips_.Children().IndexOf(item.button, index))
        replacement = index;
      item.title.Text(L"");
      Name(item.button, L"");
    }
    ReconcileSidebarChildren(clips_, clips);
    ReconcileSidebarChildren(files_, files);
    std::erase_if(entries_, [&](auto& entry) {
      if (std::ranges::find(live, entry.first) != live.end())
        return false;
      if (drag_ && drag_->token == entry.first)
        CancelDragGesture();
      entry.second.SetThumbnail(nullptr);
      if (entry.first == preview_token_)
        InvalidatePreview();
      return true;
    });
    has_clips_ = has_clipboard_entries && !private_window;
    clipboard_empty_text_.Text(
        private_window ? L"Clipboard history is unavailable in private windows."
        : !query_.empty() ? L"No clipboard matches"
        : paused          ? L"No clipboard items"
                          : L"Copy text, images or files");
    clipboard_empty_.Visibility(clips.empty() ? Visibility::Visible
                                              : Visibility::Collapsed);
    const auto empty = loading ? L"Loading media…"
                       : *notice
                           ? (query_.empty() ? L"No available media"
                                             : L"No matches in available files")
                       : query_.empty() ? L"No recent media"
                                        : L"No matching files";
    files_empty_text_.Text(empty);
    files_empty_.Visibility(files.empty() ? Visibility::Visible
                                          : Visibility::Collapsed);
    LayoutFiles();
    QueueDragContinuation();
    const auto life = std::weak_ptr<int>(lifetime_);
    FinishClipboardUpdate(clips, replacement, private_window, removed != 0);
    if (!life.expired())
      UpdateFileStatus(files.size(), loading, empty, notice);
  }

  bool Contains(uint64_t token) const { return entries_.contains(token); }
  bool WantsThumbnail(uint64_t token) const {
    const auto row = entries_.find(token);
    return row != entries_.end() && row->second.visible &&
           row->second.kind != L"text";
  }
  void Clear() {
    last_clipboard_status_.clear();
    last_files_status_.clear();
    Automation::AutomationProperties::SetItemStatus(refresh_, L"");
    notice_.Text(L"");
    notice_.Visibility(Visibility::Collapsed);
    loading_.IsActive(false);
    loading_.Visibility(Visibility::Collapsed);
    refresh_.IsEnabled(true);
    removing_clip_ = 0;
    CancelDragGesture();
    InvalidatePreview();
    retired_clip_ = 0;
    for (auto& [token, row] : entries_)
      row.SetThumbnail(nullptr);
    clips_.Children().Clear();
    files_.Children().Clear();
    entries_.clear();
  }
  std::function<void()> invalidate_preview;
  void Thumbnail(uint64_t token, const ImageSource& source) {
    if (const auto item = entries_.find(token);
        item != entries_.end() && item->second.visible)
      item->second.SetThumbnail(source);
  }
  void ApplyTheme(Windows::UI::Color surface) {
    preview_card_.Background(Brush(surface));
    preview_title_.Foreground(style_.primary());
    for (auto& [token, row] : entries_)
      row.background.Color(
          Brush(style_.primary().Color(), row.clipboard ? 0.055 : 0.04)
              .Color());
  }

  void RepositionPreview() {
    if (!popup_.IsOpen())
      return;
    if (const auto xaml = root_.XamlRoot())
      LayoutPreview(xaml);
    if (scrim_ && scrim_->visible())
      scrim_->Place();
  }

  bool ShowPreview(uint64_t token,
                   const wchar_t* title,
                   const FrameworkElement& content,
                   bool available) {
    const auto row = entries_.find(token);
    const auto xaml = root_.XamlRoot();
    if (row == entries_.end() || !xaml || !scrim_)
      return false;
    preview_retired_token_ = 0;
    preview_token_ = token;
    preview_title_.Text(title);
    open_.Visibility(available && row->second.file ? Visibility::Visible
                                                   : Visibility::Collapsed);
    if (preview_content_ != content) {
      if (preview_content_) {
        uint32_t index = 0;
        if (preview_body_.Children().IndexOf(preview_content_, index))
          preview_body_.Children().RemoveAt(index);
      }
      preview_content_ = content;
      Grid::SetRow(content, 1);
      preview_body_.Children().Append(content);
    }
    LayoutPreview(xaml);
    if (preview_open_)
      return true;
    const bool was_presented = popup_.IsOpen();
    if (!scrim_->Open())
      return false;
    popup_.XamlRoot(xaml);
    popup_.Child(preview_scene_);
    popup_.IsLightDismissEnabled(false);
    preview_open_ = true;
    popup_.IsOpen(true);
    PreviewMotion(true, !was_presented);
    close_.Focus(FocusState::Programmatic);
    return true;
  }

  void ClosePreview(bool immediate) {
    if (immediate && preview_open_ &&
        (close_.FocusState() != FocusState::Unfocused ||
         open_.FocusState() != FocusState::Unfocused))
      retired_clip_ = preview_token_;
    if (immediate)
      preview_retired_token_ = 0;
    else if (preview_open_)
      preview_retired_token_ = preview_token_;
    preview_open_ = false;
    if (scrim_)
      scrim_->Close();
    preview_scene_.IsHitTestVisible(false);
    Automation::AutomationProperties::SetAccessibilityView(
        preview_scene_, Automation::Peers::AccessibilityView::Raw);
    if (immediate || !popup_.IsOpen() || !SidebarAnimationsEnabled()) {
      StopPreviewMotion();
      FinishPreview();
    } else {
      PreviewMotion(false);
    }
  }

 private:
  void LayoutPreview(const XamlRoot& xaml) {
    const auto size = xaml.Size();
    preview_scene_.Width(size.Width);
    preview_scene_.Height(size.Height);
    preview_card_.Width(size.Width * 0.75);
    preview_card_.Height(size.Height * 0.95);
    popup_.HorizontalOffset(0);
    popup_.VerticalOffset(0);
  }

  struct Entry {
    Button button{nullptr};
    Image image;
    FontIcon placeholder;
    TextBlock title, caption;
    SolidColorBrush background;
    std::wstring kind;
    bool clipboard = false, file = false, pointer_click = false,
         thumbnail_requested = false, visible = false;
    std::shared_ptr<bool> drag_started = std::make_shared<bool>(false);
    std::optional<Windows::Foundation::Point> drag_origin;
    uint32_t drag_pointer = 0;

    void SetThumbnail(const ImageSource& source) {
      image.Source(source);
      placeholder.Visibility(source ? Visibility::Collapsed
                                    : Visibility::Visible);
    }
  };

  struct DragGesture {
    uint64_t ticket = 0, token = 0;
    uint64_t pressed_at = 0;
    Input::Pointer pointer{nullptr};
    Button source{nullptr};
    HWND owner = nullptr;
    void* context = nullptr;
    MediaPanelCallback action = nullptr;
    bool preparing = false, threshold = false, queued = false;
  };

  void CancelDragGesture(bool notify = true) {
    if (!drag_)
      return;
    const auto gesture = std::move(*drag_);
    drag_.reset();
    if (const auto row = entries_.find(gesture.token);
        row != entries_.end() && row->second.button == gesture.source) {
      row->second.drag_origin.reset();
      if (gesture.threshold)
        row->second.pointer_click = false;
    }
    if (notify && gesture.preparing && gesture.owner == owner_ &&
        gesture.context == context_ && gesture.action == action_)
      Send(MediaPanelAction::kCancelDrag, gesture.token,
           std::to_wstring(gesture.ticket).c_str());
    if (gesture.source && gesture.pointer)
      gesture.source.ReleasePointerCapture(gesture.pointer);
  }

  void QueueDragContinuation() {
    if (!drag_ || !drag_->preparing || !drag_->threshold || drag_->queued)
      return;
    const auto ticket = drag_->ticket;
    drag_->queued = true;
    if (!root_.DispatcherQueue().TryEnqueue(
            [this, life = std::weak_ptr<int>(lifetime_), ticket] {
              if (life.expired() || !drag_ || drag_->ticket != ticket)
                return;
              drag_->queued = false;
              ContinueDrag(ticket);
            }))
      CancelDragGesture();
  }

  bool OwnsDragGesture(uint64_t ticket) const {
    if (!drag_ || drag_->ticket != ticket || !drag_->source || !drag_->pointer)
      return false;
    const auto found = entries_.find(drag_->token);
    bool captured = false;
    if (const auto captures = drag_->source.PointerCaptures())
      for (const auto& pointer : captures)
        captured |= pointer.PointerId() == drag_->pointer.PointerId();
    return found != entries_.end() && found->second.button == drag_->source &&
           owner_ == drag_->owner && context_ == drag_->context &&
           action_ == drag_->action && captured && drag_->source.IsLoaded() &&
           drag_->source.IsEnabled() && GetForegroundWindow() == drag_->owner &&
           (GetAsyncKeyState(VK_LBUTTON) & 0x8000);
  }

  void ContinueDrag(uint64_t ticket) {
    if (!drag_ || drag_->ticket != ticket || !drag_->threshold)
      return;
    if (!OwnsDragGesture(ticket)) {
      CancelDragGesture();
      return;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto text = std::to_wstring(ticket);
    if (drag_->preparing) {
      const bool ready =
          Send(MediaPanelAction::kDragReady, drag_->token, text.c_str());
      if (life.expired() || !drag_ || drag_->ticket != ticket)
        return;
      if (!OwnsDragGesture(ticket)) {
        CancelDragGesture();
        return;
      }
      if (!ready)
        return;
    }
    const auto gesture = std::move(*drag_);
    drag_.reset();
    auto& row = entries_.at(gesture.token);
    row.drag_origin.reset();
    row.pointer_click = false;
    const auto dragging = row.drag_started;
    *dragging = true;
    gesture.source.ReleasePointerCapture(gesture.pointer);
    if (!life.expired() && Contains(gesture.token) &&
        entries_.at(gesture.token).button == gesture.source &&
        owner_ == gesture.owner && context_ == gesture.context &&
        action_ == gesture.action && gesture.source.IsLoaded() &&
        GetForegroundWindow() == gesture.owner &&
        (GetAsyncKeyState(VK_LBUTTON) & 0x8000))
      Send(MediaPanelAction::kDrag, gesture.token,
           gesture.preparing ? text.c_str() : L"");
    *dragging = false;
    if (!life.expired() && gesture.preparing && owner_ == gesture.owner &&
        context_ == gesture.context && action_ == gesture.action)
      Send(MediaPanelAction::kCancelDrag, gesture.token, text.c_str());
  }

  static constexpr const wchar_t* kClipboardHelp =
      L"Clipboard history lasts for this Aven session. Temporary items and "
      L"copied images expire after 2 minutes. Image text recognition is "
      L"unavailable in this Windows build.";

  void FinishClipboardUpdate(const std::vector<UIElement>& clips,
                             std::optional<uint32_t> replacement,
                             bool private_window,
                             bool from_menu) {
    if (private_window)
      return;
    const auto foreground = GetForegroundWindow();
    if (!root_.IsLoaded() || !owner_ || preview_open_ ||
        (foreground != owner_ &&
         (!from_menu || GetAncestor(foreground, GA_ROOTOWNER) != owner_)))
      return;
    const auto life = std::weak_ptr<int>(lifetime_);
    if (replacement) {
      const auto button =
          clips.empty()
              ? options_
              : clips[std::min<size_t>(*replacement, clips.size() - 1)]
                    .as<Button>();
      button.Focus(FocusState::Programmatic);
    }
    if (!life.expired())
      AnnounceClipboardCount(clips.size());
  }

  void UpdateFileStatus(size_t count,
                        bool loading,
                        const wchar_t* empty,
                        const wchar_t* notice) {
    std::wstring message = empty;
    if (!loading && count) {
      message = std::to_wstring(count) +
                (count == 1 ? L" media file" : L" media files");
      if (!query_.empty())
        message += L" matching the search";
    }
    if (!loading && *notice)
      message += std::wstring(L". ") + notice;
    if (message == last_files_status_)
      return;
    // Initial binding can precede the first scan. Do not announce an empty
    // result until the refresh has had a chance to run.
    const bool announce = !loading && !last_files_status_.empty();
    last_files_status_ = message;
    Automation::AutomationProperties::SetItemStatus(refresh_, message);
    if (!announce || !root_.IsLoaded() || preview_open_ || !owner_ ||
        GetForegroundWindow() != owner_)
      return;
    using namespace Automation::Peers;
    auto peer = FrameworkElementAutomationPeer::FromElement(refresh_);
    if (!peer)
      peer = FrameworkElementAutomationPeer::CreatePeerForElement(refresh_);
    if (peer)
      peer.RaiseNotificationEvent(AutomationNotificationKind::Other,
                                  AutomationNotificationProcessing::MostRecent,
                                  message, L"Aven.MediaFiles");
  }

  void AnnounceClipboardCount(size_t count) {
    auto message = std::to_wstring(count) +
                   (count == 1 ? L" clipboard item" : L" clipboard items");
    if (!query_.empty())
      message += L" matching the search";
    if (paused_)
      message += L". Clipboard history is paused";
    if (message == last_clipboard_status_)
      return;
    last_clipboard_status_ = message;
    using namespace Automation::Peers;
    auto peer = FrameworkElementAutomationPeer::FromElement(options_);
    if (!peer)
      peer = FrameworkElementAutomationPeer::CreatePeerForElement(options_);
    if (peer)
      peer.RaiseNotificationEvent(AutomationNotificationKind::Other,
                                  AutomationNotificationProcessing::MostRecent,
                                  message, L"Aven.ClipboardCount");
  }

  Border EmptyBox(TextBlock& label, const wchar_t* text) const {
    label = Label(text, 14);
    label.VerticalAlignment(VerticalAlignment::Center);
    Border box;
    box.MinHeight(72);
    box.Padding({12, 12, 12, 12});
    box.CornerRadius(Radius(12));
    box.Background(style_.empty_essentials());
    box.IsHitTestVisible(false);
    box.Child(label);
    return box;
  }

  TextBlock Label(const wchar_t* text, double size) const {
    TextBlock label;
    label.Text(text);
    label.FontSize(size);
    label.Foreground(style_.secondary());
    label.TextWrapping(TextWrapping::Wrap);
    return label;
  }
  Grid Heading(const wchar_t* text) const {
    Grid heading;
    auto label = Label(text, 14);
    label.FontWeight(Windows::UI::Text::FontWeight{600});
    label.Foreground(style_.primary());
    label.VerticalAlignment(VerticalAlignment::Center);
    heading.MinHeight(28);
    heading.Children().Append(label);
    Automation::AutomationProperties::SetHeadingLevel(
        label, Automation::Peers::AutomationHeadingLevel::Level2);
    return heading;
  }
  static std::wstring Relative(double created) {
    const auto age =
        std::max(0.0, static_cast<double>(std::time(nullptr)) - created);
    if (age < 60)
      return L"Just now";
    if (age < 3600)
      return std::to_wstring(static_cast<int>(age / 60)) + L" min ago";
    if (age < 86400)
      return std::to_wstring(static_cast<int>(age / 3600)) + L" hr ago";
    return std::to_wstring(static_cast<int>(age / 86400)) + L" days ago";
  }
  void Options() {
    const auto life = std::weak_ptr<int>(lifetime_);
    MenuFlyout menu;
    ToggleMenuFlyoutItem pause;
    pause.Text(L"Pause Clipboard History");
    pause.IsChecked(paused_);
    pause.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Send(MediaPanelAction::kPauseClipboard, paused_ ? 0 : 1);
    });
    menu.Items().Append(pause);
    MenuFlyoutItem clear;
    clear.Text(L"Clear Clipboard History");
    clear.IsEnabled(has_clips_);
    clear.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        Send(MediaPanelAction::kClearClipboard);
    });
    menu.Items().Append(clear);
    menu.ShowAt(options_);
  }
  Entry MakeRow(const MediaPanelRow& row) {
    Entry entry;
    entry.kind = row.kind;
    entry.clipboard = row.clipboard;
    entry.background =
        Brush(style_.primary().Color(), row.clipboard ? 0.055 : 0.04);
    entry.file = row.file;
    entry.button = style_.MakeButton(L"");
    entry.button.HorizontalAlignment(HorizontalAlignment::Stretch);
    entry.button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    entry.button.Padding(row.clipboard ? Thickness{10, 10, 10, 10}
                                       : Thickness{});
    entry.button.CornerRadius(Radius(9));
    ToolTipService::SetToolTip(
        entry.button, box_value(row.clipboard && entry.kind == L"text"
                                    ? L"Double-click or press Return to paste "
                                      L"into the focused page input"
                                    : row.title));
    entry.title.FontSize(row.clipboard ? 12 : 11);
    entry.title.FontWeight(Windows::UI::Text::FontWeight{500});
    entry.title.Foreground(style_.primary());
    entry.title.TextWrapping(TextWrapping::Wrap);
    entry.title.MaxLines(row.clipboard && entry.kind == L"text" ? 3 : 2);
    entry.title.TextTrimming(TextTrimming::CharacterEllipsis);
    entry.caption.FontSize(10);
    entry.caption.Foreground(style_.secondary());
    entry.image.Stretch(Stretch::Uniform);
    Automation::AutomationProperties::SetAccessibilityView(
        entry.image, Automation::Peers::AccessibilityView::Raw);
    Grid picture;
    entry.placeholder =
        NamedGlyph(entry.kind == L"text"
                       ? (row.expires > 0 ? L"clock.badge.exclamationmark"
                                          : L"text.alignleft")
                   : entry.kind == L"audio" ? L"waveform.circle.fill"
                   : entry.kind == L"video" ? L"play.circle.fill"
                                            : L"doc",
                   18);
    entry.placeholder.Foreground(style_.secondary());
    picture.Children().Append(entry.placeholder);
    picture.Children().Append(entry.image);
    if (!row.clipboard && (entry.kind == L"audio" || entry.kind == L"video")) {
      Border badge;
      badge.Background(Brush({255, 0, 0, 0}, 0.7));
      badge.CornerRadius(Radius(11));
      badge.Margin({6, 6, 6, 6});
      badge.HorizontalAlignment(HorizontalAlignment::Right);
      badge.VerticalAlignment(VerticalAlignment::Bottom);
      auto glyph = NamedGlyph(entry.kind == L"video" ? L"play.circle.fill"
                                                     : L"waveform.circle.fill",
                              22);
      glyph.Foreground(Brush({255, 255, 255, 255}));
      badge.Child(glyph);
      picture.Children().Append(badge);
    }
    StackPanel text;
    text.Spacing(row.clipboard ? 5 : 6);
    text.Children().Append(entry.title);
    if (row.clipboard) {
      text.Children().Append(entry.caption);
      Grid body;
      body.ColumnSpacing(10);
      ColumnDefinition icon;
      icon.Width({42, GridUnitType::Pixel});
      body.ColumnDefinitions().Append(icon);
      body.ColumnDefinitions().Append(ColumnDefinition());
      picture.Width(42);
      picture.Height(42);
      picture.VerticalAlignment(VerticalAlignment::Top);
      body.Children().Append(picture);
      Grid::SetColumn(text, 1);
      body.Children().Append(text);
      entry.button.Content(body);
      entry.button.Background(entry.background);
    } else {
      StackPanel body;
      body.Spacing(6);
      Border thumbnail;
      thumbnail.Height(94);
      thumbnail.CornerRadius(Radius(9));
      thumbnail.Background(entry.background);
      thumbnail.Child(picture);
      body.Children().Append(thumbnail);
      body.Children().Append(text);
      entry.button.Content(body);
    }
    const auto token = row.token;
    const auto life = std::weak_ptr<int>(lifetime_);
    entry.button.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(Input::PointerEventHandler(
            [this, life, token](auto&& sender,
                                const Input::PointerRoutedEventArgs& args) {
              if (life.expired() || !entries_.contains(token))
                return;
              const auto source = sender.template as<Button>();
              if (entries_.at(token).button != source)
                return;
              CancelDragGesture();
              if (life.expired() || !entries_.contains(token) ||
                  entries_.at(token).button != source)
                return;
              auto& row = entries_.at(token);
              row.pointer_click = true;
              row.drag_pointer = args.Pointer().PointerId();
              *row.drag_started = false;
              row.drag_origin.reset();
              origin_ = args.GetCurrentPoint(
                                root_.XamlRoot().Content().as<UIElement>())
                            .Position();
              if (args.Pointer().PointerDeviceType() !=
                      Microsoft::UI::Input::PointerDeviceType::Mouse ||
                  args.KeyModifiers() !=
                      Windows::System::VirtualKeyModifiers::None ||
                  !args.GetCurrentPoint(source)
                       .Properties()
                       .IsLeftButtonPressed())
                return;
              bool captured = false;
              if (const auto captures = source.PointerCaptures())
                for (const auto& pointer : captures)
                  captured |= pointer.PointerId() == args.Pointer().PointerId();
              if (!captured && !source.CapturePointer(args.Pointer()))
                return;
              if (life.expired() || !entries_.contains(token) ||
                  entries_.at(token).button != source)
                return;
              auto& armed = entries_.at(token);
              armed.drag_origin = origin_;
              if (!++drag_ticket_)
                ++drag_ticket_;
              const auto ticket = drag_ticket_;
              drag_ = DragGesture{ticket,
                                  token,
                                  args.GetCurrentPoint(source).Timestamp(),
                                  args.Pointer(),
                                  source,
                                  owner_,
                                  context_,
                                  action_};
              const bool preparing = armed.kind != L"text" &&
                                     Send(MediaPanelAction::kPrepareDrag, token,
                                          std::to_wstring(ticket).c_str());
              if (!life.expired() && drag_ && drag_->ticket == ticket)
                drag_->preparing = preparing;
            })),
        true);
    entry.button.AddHandler(
        UIElement::PointerMovedEvent(),
        box_value(Input::PointerEventHandler(
            [this, life, token](auto&& sender,
                                const Input::PointerRoutedEventArgs& args) {
              if (!life.expired())
                TrackDrag(token, sender.template as<Button>(), args);
            })),
        true);
    for (const auto& event : {UIElement::PointerReleasedEvent(),
                              UIElement::PointerCaptureLostEvent(),
                              UIElement::PointerCanceledEvent()}) {
      const bool completed = event != UIElement::PointerCaptureLostEvent();
      entry.button.AddHandler(
          event,
          box_value(Input::PointerEventHandler(
              [this, life, token, completed](
                  auto&& sender, const Input::PointerRoutedEventArgs& args) {
                if (!life.expired() && entries_.contains(token)) {
                  const auto source = sender.template as<Button>();
                  if (entries_.at(token).button != source)
                    return;
                  const auto point = args.GetCurrentPoint(source);
                  if (drag_ && drag_->token == token &&
                      point.Timestamp() < drag_->pressed_at)
                    return;
                  if (entries_.at(token).drag_pointer ==
                      args.Pointer().PointerId()) {
                    if (drag_ && drag_->token == token)
                      CancelDragGesture();
                    if (life.expired() || !entries_.contains(token) ||
                        entries_.at(token).button != source)
                      return;
                    auto& row = entries_.at(token);
                    row.drag_origin.reset();
                    if (completed || *row.drag_started ||
                        point.Properties().IsLeftButtonPressed())
                      row.pointer_click = false;
                  }
                }
              })),
          true);
    }
    entry.button.Click([this, life, token](auto&&, auto&&) {
      if (life.expired() || !entries_.contains(token))
        return;
      auto& row = entries_.at(token);
      const bool pointer = std::exchange(row.pointer_click, false);
      if (*row.drag_started)
        return;
      if (row.kind != L"text")
        Send(MediaPanelAction::kPreview, token);
      else if (!pointer)
        Send(MediaPanelAction::kInsertText, token);
    });
    entry.button.DoubleTapped(
        [this, life, token](auto&&,
                            const Input::DoubleTappedRoutedEventArgs& args) {
          if (!life.expired() && entries_.contains(token) &&
              !*entries_.at(token).drag_started &&
              entries_.at(token).kind == L"text") {
            args.Handled(true);
            Send(MediaPanelAction::kInsertText, token);
          }
        });
    // Consume Return before Button can also translate the key into Click.
    entry.button.PreviewKeyDown(
        [this, life, token](auto&&, const Input::KeyRoutedEventArgs& args) {
          if (life.expired() || !entries_.contains(token))
            return;
          if (args.Key() == Windows::System::VirtualKey::Escape && drag_) {
            args.Handled(true);
            CancelDragGesture();
            return;
          }
          if (args.Key() == Windows::System::VirtualKey::Enter ||
              args.Key() == Windows::System::VirtualKey::Space) {
            CancelDragGesture();
            if (life.expired() || !entries_.contains(token))
              return;
            auto& row = entries_.at(token);
            *row.drag_started = row.pointer_click = false;
            row.drag_origin.reset();
          }
          if (args.Key() == Windows::System::VirtualKey::Enter) {
            const auto& row = entries_.at(token);
            args.Handled(true);
            if (args.KeyStatus().WasKeyDown)
              return;
            origin_.reset();
            Send(row.kind == L"text" ? MediaPanelAction::kInsertText
                                     : MediaPanelAction::kPreview,
                 token);
          }
        });
    entry.button.EffectiveViewportChanged(
        [this, life, token](const FrameworkElement& element,
                            const EffectiveViewportChangedEventArgs& args) {
          if (life.expired() || !entries_.contains(token))
            return;
          auto& row = entries_.at(token);
          const auto viewport = args.EffectiveViewport();
          row.visible = viewport.Width > 0 && viewport.Height > 0 &&
                        viewport.X < element.ActualWidth() &&
                        viewport.Y < element.ActualHeight() &&
                        viewport.X + viewport.Width > 0 &&
                        viewport.Y + viewport.Height > 0;
          if (!row.visible) {
            row.SetThumbnail(nullptr);
            row.thumbnail_requested = false;
          } else if (row.kind != L"text" &&
                     !std::exchange(row.thumbnail_requested, true))
            Send(MediaPanelAction::kThumbnail, token);
        });
    entry.button.Unloaded([this, life, token](auto&&, auto&&) {
      if (!life.expired() && entries_.contains(token)) {
        if (drag_ && drag_->token == token)
          CancelDragGesture();
        if (life.expired() || !entries_.contains(token))
          return;
        auto& row = entries_.at(token);
        row.visible = row.thumbnail_requested = false;
        row.drag_origin.reset();
        row.pointer_click = *row.drag_started = false;
        row.SetThumbnail(nullptr);
      }
    });
    MenuFlyout menu;
    MenuFlyoutItem primary;
    primary.Text(entry.kind == L"text" ? L"Paste into Page" : L"Preview");
    primary.Click([this, life, token, text = entry.kind == L"text"](auto&&,
                                                                    auto&&) {
      if (!life.expired()) {
        origin_.reset();
        Send(text ? MediaPanelAction::kInsertText : MediaPanelAction::kPreview,
             token);
      }
    });
    menu.Items().Append(primary);
    if (row.clipboard) {
      MenuFlyoutItem remove;
      remove.Text(L"Remove from History");
      remove.Click([this, life, token](auto&&, auto&&) {
        if (life.expired() || !entries_.contains(token))
          return;
        removing_clip_ = token;
        Send(MediaPanelAction::kRemoveClipboard, token);
        if (!life.expired())
          removing_clip_ = 0;
      });
      menu.Items().Append(remove);
    }
    entry.button.ContextFlyout(menu);
    return entry;
  }
  void TrackDrag(uint64_t token,
                 const Button& source,
                 const Input::PointerRoutedEventArgs& args) {
    const auto found = entries_.find(token);
    if (found == entries_.end() || found->second.button != source)
      return;
    auto& row = found->second;
    if (!row.drag_origin || row.drag_pointer != args.Pointer().PointerId())
      return;
    const auto point =
        args.GetCurrentPoint(root_.XamlRoot().Content().as<UIElement>());
    if (drag_ && point.Timestamp() < drag_->pressed_at)
      return;
    if (!point.Properties().IsLeftButtonPressed() || !source.IsEnabled() ||
        !source.IsLoaded()) {
      CancelDragGesture();
      return;
    }
    const auto position = point.Position();
    const double dx = position.X - row.drag_origin->X;
    const double dy = position.Y - row.drag_origin->Y;
    constexpr double kDragThreshold = 5;
    if (dx * dx + dy * dy < kDragThreshold * kDragThreshold)
      return;
    if (!drag_ || drag_->token != token || drag_->source != source)
      return;
    drag_->threshold = true;
    args.Handled(true);
    ContinueDrag(drag_->ticket);
  }

  void LayoutFiles() {
    const int columns =
        std::max(1, static_cast<int>((files_.ActualWidth() + 10) / 130));
    if (files_.ColumnDefinitions().Size() != static_cast<uint32_t>(columns)) {
      files_.ColumnDefinitions().Clear();
      for (int i = 0; i < columns; ++i)
        files_.ColumnDefinitions().Append(ColumnDefinition());
    }
    const auto count = files_.Children().Size();
    const auto rows = (count + columns - 1) / columns;
    while (files_.RowDefinitions().Size() < rows) {
      RowDefinition row;
      row.Height({1, GridUnitType::Auto});
      files_.RowDefinitions().Append(row);
    }
    while (files_.RowDefinitions().Size() > rows)
      files_.RowDefinitions().RemoveAtEnd();
    for (uint32_t i = 0; i < count; ++i) {
      const auto item = files_.Children().GetAt(i).as<FrameworkElement>();
      Grid::SetRow(item, i / columns);
      Grid::SetColumn(item, i % columns);
    }
  }
  bool Send(MediaPanelAction action,
            uint64_t token = 0,
            const wchar_t* text = L"") {
    if (!action_)
      return false;
    return action_(context_, action, token, text);
  }
  void StopPreviewMotion() {
    ++preview_generation_;
    if (preview_motion_)
      preview_motion_.Stop();
    preview_motion_ = nullptr;
  }
  void FinishPreview() {
    const auto life = std::weak_ptr<int>(lifetime_);
    popup_.IsOpen(false);
    popup_.Child(nullptr);
    if (preview_content_) {
      if (const auto content = preview_content_.try_as<ContentControl>())
        content.Content(nullptr);
      uint32_t index = 0;
      if (preview_body_.Children().IndexOf(preview_content_, index))
        preview_body_.Children().RemoveAt(index);
      preview_content_ = nullptr;
    }
    preview_token_ = 0;
    preview_scale_.ScaleX(1);
    preview_scale_.ScaleY(1);
    preview_offset_.X(0);
    preview_offset_.Y(0);
    preview_card_.Opacity(1);
    if (!life.expired()) {
      const auto retired = std::exchange(preview_retired_token_, 0);
      if (retired)
        Send(MediaPanelAction::kPreviewRetired, retired);
    }
  }
  void InvalidatePreview() {
    if (invalidate_preview)
      invalidate_preview();
    ClosePreview(true);
  }
  void PreviewMotion(bool shown, bool initial = false) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const double scale_x = preview_scale_.ScaleX(),
                 scale_y = preview_scale_.ScaleY();
    const double previous_x = preview_offset_.X(),
                 previous_y = preview_offset_.Y();
    const double opacity = preview_card_.Opacity();
    StopPreviewMotion();
    const auto generation = preview_generation_;
    const auto size = root_.XamlRoot().Size();
    const auto point = origin_.value_or(
        Windows::Foundation::Point{size.Width / 2, size.Height / 2});
    const double x =
        std::clamp<double>(point.X, 0, size.Width) - size.Width / 2;
    const double y =
        std::clamp<double>(point.Y, 0, size.Height) - size.Height / 2;
    preview_scene_.IsHitTestVisible(shown);
    Automation::AutomationProperties::SetAccessibilityView(
        preview_scene_, shown ? Automation::Peers::AccessibilityView::Content
                              : Automation::Peers::AccessibilityView::Raw);
    if (!SidebarAnimationsEnabled()) {
      if (!shown)
        FinishPreview();
      return;
    }
    preview_motion_ = Storyboard();
    const auto add = [&](const DependencyObject& target,
                         const wchar_t* property, double from, double to) {
      DoubleAnimationUsingKeyFrames animation;
      LinearDoubleKeyFrame start;
      start.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
      start.Value(from);
      SplineDoubleKeyFrame end;
      end.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(240)));
      end.Value(to);
      KeySpline curve;
      curve.ControlPoint1({0.22f, 1});
      curve.ControlPoint2({0.36f, 1});
      end.KeySpline(curve);
      animation.KeyFrames().Append(start);
      animation.KeyFrames().Append(end);
      Storyboard::SetTarget(animation, target);
      Storyboard::SetTargetProperty(animation, property);
      preview_motion_.Children().Append(animation);
    };
    add(preview_scale_, L"ScaleX", initial ? 0.08 : scale_x, shown ? 1 : 0.08);
    add(preview_scale_, L"ScaleY", initial ? 0.08 : scale_y, shown ? 1 : 0.08);
    add(preview_offset_, L"X", initial ? x : previous_x, shown ? 0 : x);
    add(preview_offset_, L"Y", initial ? y : previous_y, shown ? 0 : y);
    add(preview_card_, L"Opacity", initial ? 0 : opacity, shown ? 1 : 0);
    preview_motion_.Completed(
        [this, generation, life = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                 auto&&) {
          if (!life.expired() && generation == preview_generation_ &&
              !preview_open_)
            FinishPreview();
        });
    preview_motion_.Begin();
  }

  const SidebarStyle& style_;
  HWND owner_ = nullptr;
  void* context_ = nullptr;
  MediaPanelCallback action_ = nullptr;
  ScrollViewer root_;
  StackPanel content_, clips_;
  Grid files_;
  TextBlock paused_notice_, notice_, clipboard_empty_text_{nullptr},
      files_empty_text_{nullptr};
  Border clipboard_empty_{nullptr}, files_empty_{nullptr};
  Button options_{nullptr}, refresh_{nullptr};
  ProgressRing loading_;
  std::map<uint64_t, Entry> entries_;
  std::optional<DragGesture> drag_;
  uint64_t drag_ticket_ = 0;
  uint64_t removing_clip_ = 0, retired_clip_ = 0;
  std::wstring last_clipboard_status_, last_files_status_;
  std::wstring query_;
  bool paused_ = false, has_clips_ = false;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
  std::unique_ptr<CommandScrim> scrim_;
  Controls::Primitives::Popup popup_;
  Grid preview_scene_, preview_body_;
  Border preview_card_;
  FrameworkElement preview_content_{nullptr};
  TextBlock preview_title_;
  Button close_{nullptr}, open_{nullptr};
  ScaleTransform preview_scale_;
  TranslateTransform preview_offset_;
  Microsoft::UI::Xaml::Media::Animation::Storyboard preview_motion_{nullptr};
  std::optional<Windows::Foundation::Point> origin_;
  uint64_t preview_token_ = 0, preview_generation_ = 0,
           preview_retired_token_ = 0;
  bool preview_open_ = false;
};

}  // namespace aven::winui

#endif  // AVEN_WINDOWS_WINUI_MEDIA_PANEL_H_
