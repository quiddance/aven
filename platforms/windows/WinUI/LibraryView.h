#ifndef AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_
#define AVEN_WINDOWS_WINUI_LIBRARY_VIEW_H_

#include <algorithm>
#include <array>
#include <ctime>
#include <functional>
#include <initializer_list>
#include <map>
#include <memory>
#include <optional>
#include <utility>
#include <unordered_map>
#include <cmath>
#include <shcore.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Media.Core.h>
#include <winrt/Windows.Media.Playback.h>
#include <winrt/Microsoft.UI.Xaml.Media.Imaging.h>
#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <string>
#include <string_view>
#include <span>
#include <vector>

#include <winrt/Microsoft.UI.Xaml.Input.h>
#include <winrt/Microsoft.UI.Dispatching.h>
#include <winrt/Microsoft.UI.Xaml.Markup.h>
#include <winrt/Windows.Globalization.DateTimeFormatting.h>
#include <winrt/Windows.Globalization.h>
#include <winrt/Windows.System.h>

#include "../chromium/pinned_library_bridge.h"
#include "../chromium/ui_bridge.h"
#include "DownloadDrag.h"
#include "DownloadPdfPreview.h"
#include "FolioPanel.h"
#include "MediaPanel.h"
#include "RelativeAge.h"
#include "SidebarIcons.h"
#include "SpacesManager.h"
#include "SpaceSwipe.h"
#include "SidebarStyle.h"

namespace aven::winui {

class LibraryView {
 public:
  explicit LibraryView(const SidebarStyle& style)
      : style_(style), media_panel_(style), spaces_manager_(style) {
    media_panel_.invalidate_preview = [this] { ClearPreview(); };
    root_.KeyboardAcceleratorPlacementMode(
        Input::KeyboardAcceleratorPlacementMode::Hidden);
    root_.Visibility(Visibility::Collapsed);
    Name(root_, L"Library");
    rail_column_.Width({80, GridUnitType::Pixel});
    root_.ColumnDefinitions().Append(rail_column_);
    root_.ColumnDefinitions().Append(archive_column_);
    root_.ColumnDefinitions().Append(ColumnDefinition());

    Grid rail;
    rail.Background(style_.address());
    rail.Padding({8, 8, 8, 8});
    StackPanel sections;
    sections.Spacing(14);
    downloads_section_ =
        MakeSection(LibrarySection::kDownloads, L"Downloads",
                    aven::icons::FontGlyph(L"arrow.down.circle"));
    media_section_ = MakeSection(LibrarySection::kMedia, L"Media", L"\uEB9F");
    spaces_section_ =
        MakeSection(LibrarySection::kSpaces, L"Spaces",
                    aven::icons::FontGlyph(L"rectangle.on.rectangle"));
    archive_section_ =
        MakeSection(LibrarySection::kArchive, L"Archived Tabs", L"\uE7B8");
    sections.Children().Append(media_section_);
    sections.Children().Append(downloads_section_);
    sections.Children().Append(spaces_section_);
    folios_section_ =
        MakeSection(LibrarySection::kFolios, L"Folios", L"\uE8A5");
    sections.Children().Append(folios_section_);
    sections.Children().Append(archive_section_);
    ScrollViewer rail_scroll;
    rail_scroll.Content(sections);
    rail_scroll.Margin({0, 0, 0, 40});
    rail_scroll.VerticalAlignment(VerticalAlignment::Center);
    rail_scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    rail_scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Hidden);
    rail_scroll.IsTabStop(false);
    rail.Children().Append(rail_scroll);
    UpdateRail();
    auto back = style_.MakeButton(L"Back to Browser", true);
    back.Width(32);
    back.Height(32);
    back.Background(style_.address());
    back.Content(Glyph(L"\uE72B", 16));
    back.HorizontalAlignment(HorizontalAlignment::Center);
    back.VerticalAlignment(VerticalAlignment::Bottom);
    back.Click([this](auto&&, auto&&) { Dismiss(); });
    rail.Children().Append(back);
    root_.Children().Append(rail);

    using namespace Microsoft::UI::Xaml::Input;
    KeyboardAccelerator escape;
    escape.Key(Windows::System::VirtualKey::Escape);
    escape.Invoked([this](auto&&, const auto& args) {
      if (!open() || composing() || FolderEditor() || InlineTabRenameActive() ||
          SpacesPickerOpen())
        return;
      if (section_ == LibrarySection::kFolios && folios_ && folios_->Escape()) {
        args.Handled(true);
        return;
      }
      args.Handled(true);
      Dismiss();
    });
    root_.KeyboardAccelerators().Append(escape);
    while (root_.ColumnDefinitions().Size()) {
      const auto column = root_.ColumnDefinitions().GetAt(0);
      root_.ColumnDefinitions().RemoveAt(0);
      surface_.ColumnDefinitions().Append(column);
    }
    while (root_.Children().Size()) {
      const auto child = root_.Children().GetAt(0);
      root_.Children().RemoveAt(0);
      surface_.Children().Append(child);
    }
    input_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    input_.VerticalContentAlignment(VerticalAlignment::Stretch);
    Grid::SetColumn(panel_, 1);
    surface_.Children().Append(panel_);
    RowDefinition header_row;
    header_row.Height({1, GridUnitType::Auto});
    panel_.RowDefinitions().Append(header_row);
    panel_.RowDefinitions().Append(RowDefinition());
    InitializeSearchHeader();
    MakeSectionContent();
    input_.Content(surface_);
    root_.Children().Append(input_);
    root_.LayoutUpdated(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired() && open_ && motion_)
            MaskBrowsing();
          if (!life.expired() && MediaPresented()) {
            const auto footprint = 80 + panel_.Width() + 6;
            root_.Width(footprint);
            const auto opacity = root_.Opacity();
            if (!media_preparing_ && (footprint != media_last_footprint_ ||
                                      opacity != media_last_opacity_)) {
              media_last_footprint_ = footprint;
              media_last_opacity_ = opacity;
              if (media_layout_)
                media_layout_();
            }
          }
        });
    media_resize_.Minimum(280);
    media_resize_.Maximum(560);
    media_resize_.Value(420);
    media_resize_.SmallChange(20);
    media_resize_.LargeChange(20);
    media_resize_.Width(6);
    media_resize_.MinWidth(0);
    media_resize_.MinHeight(0);
    media_resize_.HorizontalAlignment(HorizontalAlignment::Right);
    media_resize_.Visibility(Visibility::Collapsed);
    Name(media_resize_, L"Media Panel Width");
    Automation::AutomationProperties::SetHelpText(
        media_resize_,
        L"Drag or use Left and Right to adjust the Media panel width.");
    // Keep the native Slider range/keyboard peer behind the narrow drag band.
    media_resize_.Template(
        Markup::XamlReader::Load(
            LR"(<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Slider"><Grid Background="Transparent"/></ControlTemplate>)")
            .as<ControlTemplate>());
    media_resize_.ValueChanged(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (life.expired() || syncing_media_width_ || !media_open() ||
              layout_width_ < 0)
            return;
          media_width_ = media_resize_.Value();
          Layout(layout_width_, layout_top_, true);
          if (!life.expired() && media_layout_)
            media_layout_();
        });
    media_resize_.IsHitTestVisible(false);
    media_resize_drag_.Width(6);
    media_resize_drag_.MinWidth(0);
    media_resize_drag_.MinHeight(0);
    media_resize_drag_.HorizontalAlignment(HorizontalAlignment::Right);
    media_resize_drag_.Visibility(Visibility::Collapsed);
    media_resize_drag_.IsTabStop(false);
    Automation::AutomationProperties::SetAccessibilityView(
        media_resize_drag_, Automation::Peers::AccessibilityView::Raw);
    media_resize_drag_.Template(
        Markup::XamlReader::Load(
            LR"(<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Thumb"><Grid Background="Transparent"/></ControlTemplate>)")
            .as<ControlTemplate>());
    media_resize_drag_.DragStarted(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            BeginMediaResize();
        });
    media_resize_drag_.DragDelta(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, const auto& args) {
          if (!life.expired())
            DragMediaResize(args.HorizontalChange());
        });
    media_resize_drag_.DragCompleted(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired())
            media_resize_start_.reset();
        });
    root_.Children().Append(media_resize_);
    root_.Children().Append(media_resize_drag_);
    root_.Unloaded(
        [this, life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
          if (!life.expired()) {
            media_resize_start_.reset();
            CancelSearchFocus();
            CloseFilterMenu();
            if (!life.expired())
              SettleMotion();
          }
        });
  }

  ~LibraryView() {
    CancelSearchFocus();
    lifetime_.reset();
    CloseFilterMenu();
    SettleMotion();
    RestoreBrowsingInput();
    ClearPreview();
  }

  Grid Root() const { return root_; }
  bool composing() const {
    return (open() &&
            (composing_ || (ShowingFolios() && folios_->composing()))) ||
           spaces_manager_.EditorComposing();
  }

  bool SidebarEditorPresented() const {
    return !open_ && spaces_manager_.SidebarEditorPresented();
  }
  bool SpacesPickerOpen() const { return spaces_manager_.PickerOpen(); }
  bool SpacesModalPresented() const { return spaces_manager_.ModalPresented(); }
  bool FinishSpaceEdit() { return spaces_manager_.FinishSpaceEdit(); }
  bool SpaceAutosavePresented() const {
    return spaces_manager_.SpaceAutosavePresented();
  }
  void DeactivateSpaceEditor() { spaces_manager_.DeactivateSpaceEditor(); }
  Grid SpaceEditorHost() const { return space_editor_host_; }
  bool OwnsSpaceEditorPopup(const UIElement& child) const {
    return spaces_manager_.OwnsSpaceEditorPopup(child);
  }
  void SetEditorDock(double width, bool left) {
    spaces_manager_.SetEditorDock(width, left);
  }
  void SetFirstIconLength(const SpaceEditor::FirstIconLength& length) {
    spaces_manager_.SetFirstIconLength(length);
  }

  bool open() const { return open_; }
  LibrarySection section() const { return section_; }
  void FocusAfterOwnerLayout(LibrarySection section) {
    if (open() && section_ == section && !composing())
      FocusSearchWhenReady();
  }
  bool RequestShortcutSection(LibrarySection section) {
    if (!open() || !rail_action_)
      return false;
    if (section == section_) {
      FocusSearchWhenReady();
      return true;
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    rail_action_(rail_context_, section);
    return !life.expired() && section_ == section;
  }
  bool presented() const { return root_.Visibility() == Visibility::Visible; }
  bool media_open() const {
    return open_ && section_ == LibrarySection::kMedia && media_panel_.bound();
  }
  bool takeover() const {
    return media_close_accepted_ || (open_ && !media_open()) ||
           spaces_manager_.InlineEditorPresented();
  }
  bool MediaPresented() const {
    return presented() && section_ == LibrarySection::kMedia &&
           media_panel_.bound();
  }
  bool blocks_page() const {
    return media_close_accepted_ ||
           (open_ && (!media_open() || media_panel_.previewing()));
  }
  void BindSwipeBack(std::function<double()> width,
                     std::function<void()> accepted = {},
                     std::function<void(bool)> preview = {}) {
    return_preview_ = std::move(preview);
    return_width_ = std::move(width);
    return_accepted_ = std::move(accepted);
    const auto life = std::weak_ptr<int>(lifetime_);
    root_.AddHandler(
        UIElement::PointerWheelChangedEvent(),
        box_value(Input::PointerEventHandler(
            [this, life](auto&&, const Input::PointerRoutedEventArgs& args) {
              if (!life.expired())
                TrackReturn(args);
            })),
        true);
    root_.AddHandler(
        UIElement::PointerPressedEvent(),
        box_value(Input::PointerEventHandler([this, life](auto&&, auto&&) {
          if (!life.expired())
            CancelReturn();
        })),
        true);
    root_.PreviewKeyDown([this, life](auto&&,
                                      const Input::KeyRoutedEventArgs& args) {
      if (!life.expired() && !FolderEditor() && !InlineTabRenameActive() &&
          CancelReturn() && args.Key() == Windows::System::VirtualKey::Escape)
        args.Handled(true);
    });
  }

  bool CancelReturn(bool animate = false, bool interrupted = true) {
    if (!return_swipe_)
      return false;
    StopReturn(interrupted);
    if (open_) {
      if (animate && root_.Opacity() < 1)
        PresentMotion(root_.Opacity(), panel_.Width(), true, BrowserOpacity());
      else
        SettleMotion(false);
    }
    return true;
  }

  double DownloadsWidth(double width) const {
    return media_action_ ? std::min(540.0, std::max(280.0, width - 240.0))
                         : StandardWidth(width);
  }

  static Microsoft::UI::Xaml::Media::Animation::Storyboard
  DrawerReturn(const Border& cue, const Grid& browser, double sidebar) {
    Microsoft::UI::Xaml::Media::Animation::Storyboard motion;
    auto size = LayoutAnimation(cue, L"Width", cue.Width(), sidebar);
    size.EnableDependentAnimation(true);
    motion.Children().Append(size);
    motion.Children().Append(
        LayoutAnimation(cue, L"Opacity", cue.Opacity(), 0));
    motion.Children().Append(
        LayoutAnimation(browser, L"Opacity", browser.Opacity(), 1));
    return motion;
  }

  bool CanSwipeBack() const {
    if (ShowingFolios() && folios_->editing())
      return false;
    return open_ && !composing_ && spaces_manager_.CanSwipeBack() &&
           !media_resize_start_ && !media_panel_.previewing() && !motion_ &&
           !section_motion_;
  }
  bool DismissMediaPreview() { return media_panel_.DismissPreview(); }
  bool OwnsMediaPreviewPopup(const UIElement& child) const {
    return media_panel_.OwnsPreviewPopup(child);
  }
  std::pair<double, double> PageInsets(double left, double right) const {
    if (media_close_accepted_ || !MediaPresented())
      return {left, right};
    const double fraction = std::clamp(root_.Opacity(), 0.0, 1.0);
    return {fraction * (80 + panel_.Width() + 6) + (1 - fraction) * left,
            (1 - fraction) * right};
  }
  using IdleSplitPopup =
      std::function<bool(HWND, const Controls::Primitives::Popup&)>;
  void BindMediaPanel(HWND owner,
                      void* context,
                      MediaPanelCallback action,
                      std::function<void()> layout,
                      IdleSplitPopup idle_split = {}) {
    media_panel_.Bind(owner, context, action);
    media_layout_ = std::move(layout);
    idle_split_popup_ = std::move(idle_split);
    UpdateRail();
  }
  bool SetApplicationQuit(PreparedCloseKey key, bool pending) {
    return spaces_manager_.SetApplicationQuit(key, pending);
  }
  bool SnapshotApplicationQuit(PreparedCloseKey key,
                               void* context,
                               void (*visit)(void*,
                                             const SpaceStyleDisplay*,
                                             const SpaceStyleDisplay*)) const {
    return spaces_manager_.SnapshotApplicationQuit(key, context, visit);
  }
  bool SpacesManagerBound() const { return spaces_manager_.bound(); }
  bool PrivateWindowAvailable() const {
    return !spaces_manager_.bound() ||
           spaces_manager_.HasEligiblePrivateProfile();
  }
  bool CanInvokeSpacesManager(uint64_t request) const {
    return spaces_manager_.CanInvoke(request);
  }
  const FolderPreview* FolderEditor() const {
    return open() && section_ == LibrarySection::kSpaces
               ? spaces_manager_.FolderEditor()
               : nullptr;
  }
  bool InlineTabRenameActive() const {
    return open() && section_ == LibrarySection::kSpaces &&
           spaces_manager_.InlineTabRenameActive();
  }
  bool CancelSpacesDrag() { return spaces_manager_.CancelDrag(); }
  bool DismissSpacesModal() { return spaces_manager_.DismissModal(); }
  bool HandleLockedSpaceEscape() { return spaces_manager_.HandleLockEscape(); }
  void AppendTabActions(const MenuFlyout& menu,
                        const Button& anchor,
                        const std::string& id,
                        std::optional<size_t> pane,
                        std::function<bool()> current) {
    spaces_manager_.AppendTabActions(menu, anchor, id, pane, {},
                                     std::move(current));
  }
  void EditSidebarSpace(const SidebarSpaces& sidebar,
                        const Button& anchor,
                        SpaceEditor::Entry entry,
                        bool hidden_sidebar) {
    if (!open_)
      spaces_manager_.EditSidebarSpace(sidebar, anchor, entry, hidden_sidebar);
  }
  MenuFlyout SpacesSettingsMenu(const std::string& space,
                                const Button& anchor,
                                std::function<bool()> current) {
    return spaces_manager_.SettingsMenu(space, anchor, std::move(current));
  }
  void NewSpace(const std::string& space) { spaces_manager_.NewSpace(space); }
  bool PreviewingSpace(std::string_view id) const {
    return spaces_manager_.PreviewingSpace(id);
  }
  void SetSpacesPreview(std::function<void(const SpaceStyleDisplay&)> preview) {
    spaces_manager_.SetPreview(std::move(preview));
  }
  Grid LockedSpaceRoot() const { return spaces_manager_.LockedRoot(); }
  void FocusLockedSpace() { spaces_manager_.FocusLockedSpace(); }
  bool CanPreview(const std::string& id) const {
    return spaces_manager_.CanPreview(id);
  }

  const SpaceStyleDisplay* SwipeTheme(const std::string& id) const {
    return spaces_manager_.SwipeTheme(id);
  }

  UIElement PreviewSpace(const std::string& id, const SidebarSpaces& source) {
    return spaces_manager_.PreviewSpace(id, source);
  }

  std::vector<std::string> LockedSpaces() const {
    return spaces_manager_.LockedSpaces();
  }
  std::vector<std::string> ProtectedSpaces() const {
    return spaces_manager_.ProtectedSpaces();
  }
  void BindIntegrations(integrations::Query query) {
    spaces_manager_.BindIntegrations(std::move(query));
  }

  void BindSpacesManager(HWND owner,
                         void* context,
                         SpacesManagerCallback action,
                         SpacesManagerCommitStyle save,
                         std::function<void()> layout = {}) {
    spaces_manager_.Bind(owner, context, action, save, std::move(layout),
                         space_editor_host_);
    spaces_manager_.SetManageSpaces([this] {
      if (rail_action_)
        rail_action_(rail_context_, LibrarySection::kSpaces);
    });
    UpdateRail();
  }
  bool UpdateSpacesManager(const SpacesManagerColumn* columns,
                           size_t count,
                           const SpacesManagerProfile* profiles,
                           size_t profile_count,
                           const SpacesManagerProtectionState& protection,
                           const SpacesManagerResult& result,
                           const wchar_t* status) {
    if (!spaces_manager_.bound() || (!columns && count) ||
        (!profiles && profile_count))
      return false;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto locked = spaces_manager_.LockedSpaces();
    const auto protected_spaces = spaces_manager_.ProtectedSpaces();
    const std::span<const SpacesManagerColumn> incoming(columns, count);
    const bool withdrawn =
        std::ranges::any_of(protected_spaces, [&](const std::string& id) {
          const auto next = std::ranges::find_if(
              incoming,
              [&](const auto& value) { return value.id && id == value.id; });
          return next == incoming.end() || !next->protected_space ||
                 (next->locked &&
                  std::ranges::find(locked, id) == locked.end());
        });
    if (withdrawn) {
      ClearOutgoingSection();
      if (life.expired())
        return false;
    }
    const bool updated =
        spaces_manager_.Update({columns, count}, {profiles, profile_count},
                               protection, result, status);
    if (!life.expired() && manager_transitions_suspended_)
      SuspendManagerTransitions();
    return updated;
  }

  bool MediaPanelBound() const { return media_panel_.bound(); }
  void ApplyTheme(Windows::UI::Color surface,
                  ElementTheme theme = ElementTheme::Default) {
    spaces_manager_.ApplyTheme(surface, theme);
    media_panel_.ApplyTheme(surface);
  }
  void RepositionPreview() {
    spaces_manager_.RepositionSpaceEditor();
    media_panel_.RepositionPreview();
  }
  void UpdateMediaPanel(const MediaPanelRow* rows,
                        size_t count,
                        bool loading,
                        bool paused,
                        bool has_clipboard_entries,
                        bool private_window,
                        const wchar_t* notice) {
    if (!media_open())
      return;
    media_tokens_.clear();
    for (size_t i = 0; i < count; ++i) {
      if (!private_window || !rows[i].clipboard)
        media_tokens_.push_back(rows[i].token);
    }
    std::erase_if(thumbnail_sources_, [this](const auto& entry) {
      return !CurrentMediaToken(entry.first);
    });
    media_panel_.Update({rows, count}, loading, paused, has_clipboard_entries,
                        private_window, notice);
  }
  bool PreviewMediaPanel(uint64_t token,
                         MediaPreviewState state,
                         const wchar_t* name,
                         const wchar_t* detail,
                         const wchar_t* mime,
                         IStream* stream,
                         bool thumbnail,
                         bool immediate) {
    if (state == MediaPreviewState::kNone && !thumbnail) {
      media_panel_.ClosePreview(immediate);
      ClearPreview(!immediate);
      return true;
    }
    if (!media_open() || !CurrentMediaToken(token))
      return false;
    if (!thumbnail) {
      ClearPreview();
      preview_token_ = token;
      uint32_t index = 0;
      if (preview_.Children().IndexOf(preview_scroll_, index))
        preview_.Children().RemoveAt(index);
      if (!media_panel_.ShowPreview(
              token, name, preview_scroll_,
              state == MediaPreviewState::kFile && stream))
        return false;
      if (state != MediaPreviewState::kFile) {
        ShowPreviewMessage(state == MediaPreviewState::kLoading
                               ? L"Loading preview…"
                               : L"File Unavailable",
                           detail);
        return true;
      }
    }
    if (!stream)
      return false;
    Windows::Storage::Streams::IRandomAccessStream random{nullptr};
    check_hresult(CreateRandomAccessStreamOverStream(
        stream, BSOS_DEFAULT,
        guid_of<Windows::Storage::Streams::IRandomAccessStream>(),
        put_abi(random)));
    DecodePreview(lifetime_, this, content_generation_, preview_revision_,
                  token, hstring(mime), random, thumbnail);
    return true;
  }
  void BindBrowsing(std::initializer_list<UIElement> visuals) {
    browser_visuals_.clear();
    for (const auto& visual : visuals)
      browser_visuals_.push_back({make_weak(visual), visual.Visibility()});
  }

  void UpdateBrowsingVisibility(const UIElement& element) {
    for (auto& visual : browser_visuals_) {
      if (visual.element.get() == element)
        visual.visibility = element.Visibility();
    }
  }
  bool downloads_open() const { return open() && downloads_; }
  bool archive_restoring() const {
    return open() && section_ == LibrarySection::kArchive && archive_restoring_;
  }

  void Bind(void* context, ArchiveActionCallback action) {
    context_ = context;
    action_ = action;
  }

  void BindDownloads(void* context, DownloadLibraryCallback action) {
    download_context_ = context;
    download_action_ = action;
  }

  bool BindFolios(HWND owner,
                  void* context,
                  HMODULE module,
                  FolioOwner resolve) {
    if (!owner || !context || !resolve || folios_owner_)
      return false;
    const auto api = ResolveFolioApi(module);
    if (!api)
      return false;
    folio_api_ = api;
    folios_owner_ = owner;
    folios_context_ = context;
    resolve_folios_ = resolve;
    return true;
  }

  bool CanPresentFolios() const {
    void* workspace = nullptr;
    void* child = nullptr;
    return resolve_folios_ &&
           resolve_folios_(folios_context_, &workspace, &child) && workspace;
  }

  bool ShowingFolios() const {
    return open_ && section_ == LibrarySection::kFolios && folios_;
  }

  bool FlushFolios() { return !folios_ || folios_->Flush(); }

  void ActivateFolios(bool active) {
    if (!ShowingFolios())
      return;
    if (!active || !CanPresentFolios() || !folios_->Refresh())
      folios_->Hide();
  }

  void BindRail(void* context, LibrarySectionCallback action) {
    rail_context_ = context;
    rail_action_ = action;
    UpdateRail();
  }

  void SetDownloadsAvailable(bool available) {
    downloads_available_ = available;
    UpdateRail();
  }

  bool Open(bool downloads = false,
            double sidebar_width = 0,
            HWND owner = nullptr,
            std::optional<LibrarySection> initial = {},
            double progress = 0) {
    const auto life = std::weak_ptr<int>(lifetime_);
    struct Preparation {
      LibraryView& library;
      std::weak_ptr<int> life;
      ~Preparation() {
        if (!life.expired())
          --library.media_preparing_;
      }
    };
    ++media_preparing_;
    const Preparation preparation{*this, life};
    focus_owner_ = owner ? owner : media_owner_;
    const bool was_presented = root_.Visibility() == Visibility::Visible;
    const double from = was_presented ? root_.Opacity() : progress;
    const bool media =
        initial == LibrarySection::kMedia && media_panel_.bound();
    const double width = was_presented
                             ? panel_.Width()
                             : std::max(0.0, sidebar_width - (media ? 86 : 80));
    const double browser_from = was_presented ? BrowserOpacity() : 1 - progress;
    if (!was_presented) {
      for (auto& visual : browser_visuals_) {
        if (const auto element = visual.element.get())
          visual.visibility = element.Visibility();
      }
    }
    const auto request = content_generation_;
    SettleMotion();
    if (life.expired() || request != content_generation_)
      return false;
    CancelSearchFocus();
    ClearPreview();
    MakeSectionContent();
    ApplySection(initial.value_or(downloads ? LibrarySection::kDownloads
                                            : LibrarySection::kArchive),
                 L"");
    if (layout_width_ >= 0)
      Layout(layout_width_, layout_top_);
    open_ = true;
    MaskBrowsing();
    closed_pane_width_ = std::max(0.0, sidebar_width - 80);
    SetInput(true);
    root_.Visibility(Visibility::Visible);
    if (!was_presented && SidebarAnimationsEnabled()) {
      const auto content = content_generation_;
      const auto motion = motion_generation_;
      const auto width = layout_width_;
      const auto top = layout_top_;
      root_.UpdateLayout();
      if (life.expired())
        return false;
      if (!open_ || content != content_generation_ ||
          motion != motion_generation_)
        return !life.expired() && open_;
      if (width != layout_width_ || top != layout_top_) {
        SettleMotion();
        FocusSearchWhenReady();
        return !life.expired() && open_;
      }
    }
    const double start =
        !was_presented && downloads && progress > 0
            ? SpaceSwipe::DrawerWidth(sidebar_width, pane_width_, progress)
            : width;
    PresentMotion(from, start, true, browser_from);
    FocusSearchWhenReady();
    return !life.expired() && open_;
  }

  void AbortOpen() noexcept {
    media_resize_start_.reset();
    open_ = false;
    composing_ = false;
    setting_section_ = false;
    ++content_generation_;
    CancelSearchFocus();
    RestoreBrowsingInput();
    try {
      if (folios_)
        folios_->Hide();
      root_.IsHitTestVisible(false);
      root_.Visibility(Visibility::Collapsed);
      CloseFilterMenu();
      if (input_.IsEnabled())
        SetInput(false);
      SettleMotion();
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
  }

  bool UpdateDownloadsQuery(const wchar_t* query) {
    if (!open() || section_ != LibrarySection::kDownloads || composing() ||
        !search_.IsLoaded() || !query)
      return false;
    if (search_.Text() != query) {
      // This is a filter publication, not a user edit or rail selection.
      // Do not request focus or replay the change into the native adapter.
      last_search_text_ = query;
      search_.Text(query);
      ++media_revision_;
      rows_.Children().Clear();
      ClearPreview();
      SetStatus(L"Loading downloads…");
    }
    return true;
  }

  void SelectSection(LibrarySection section, const wchar_t* query) {
    CancelReturn();
    const auto life = std::weak_ptr<int>(lifetime_);
    const hstring requested_query(query);
    const bool changed = section_ != section;
    std::array<double, 3> from{}, x{12, 12, 12};
    if (open_ && changed) {
      RetireSection();
      if (life.expired())
        return;
    } else {
      SettleMotion();
      if (life.expired())
        return;
    }
    ApplySection(section, requested_query.c_str());
    if (layout_width_ >= 0)
      Layout(layout_width_, layout_top_);
    if (open_ && changed)
      PresentSection(from, x);
    FocusSearchWhenReady();
  }

  void Dismiss() {
    if (!open() || composing() || DismissSpacesModal() || DismissMediaPreview())
      return;
    if (ShowingFolios() && !FlushFolios())
      return;
    if (open() && section_ == LibrarySection::kSpaces) {
      if (download_action_)
        download_action_(download_context_, DownloadLibraryAction::kClose, L"");
    } else if (downloads_open()) {
      SendDownload(DownloadLibraryAction::kClose);
    } else if (open()) {
      Send(ArchiveAction::kClose);
    }
  }

  void Close() {
    if (!open_)
      return;
    if (ShowingFolios()) {
      // Forced access loss must conceal the document even on a save veto.
      if (!folios_->Close())
        folios_->Hide();
      folios_->root().Visibility(Visibility::Collapsed);
    }
    media_resize_start_.reset();
    const auto life = std::weak_ptr<int>(lifetime_);
    CancelSearchFocus();
    const double from = root_.Opacity();
    const double width = panel_.Width();
    const double browser_from = BrowserOpacity();
    const auto generation = ++content_generation_;
    CloseFilterMenu();
    SettleMotion();
    if (life.expired() || generation != content_generation_ || !open_)
      return;
    if (media_open()) {
      const auto token = media_close_ = ++media_close_serial_;
      const bool accepted = media_panel_.PageClose(true, token);
      if (life.expired())
        return;
      if (!open_ || generation != content_generation_ || media_close_ != token)
        return;
      media_close_accepted_ = accepted;
      if (!accepted)
        media_close_ = 0;
    }
    open_ = false;
    RestoreBrowsingInput();
    composing_ = false;
    spaces_manager_.DismissForms();
    archive_restoring_ = false;
    archive_icons_.Clear();
    ++archive_rows_revision_;
    ++media_revision_;
    SetInput(false);
    thumbnails_.clear();
    thumbnail_sources_.clear();
    media_tokens_.clear();
    ClearPreview(true);
    media_panel_.ClosePreview(true);
    if (media_close_accepted_ && media_layout_)
      media_layout_();
    if (life.expired() || generation != content_generation_ || open_)
      return;
    PresentMotion(from, width, false, browser_from);
  }

  void BeginMediaResize() {
    if (media_open() && !blocks_page())
      media_resize_start_ = media_resize_.Value();
  }

  void DragMediaResize(double delta) {
    if (!media_resize_start_ || !media_open() || blocks_page())
      return;
    *media_resize_start_ =
        std::clamp(*media_resize_start_ + delta, media_resize_.Minimum(),
                   media_resize_.Maximum());
    media_resize_.Value(*media_resize_start_);
  }

  double MediaWidth(double width) {
    // Expose the same range and value to keyboard, pointer and UI Automation.
    // A temporary window constraint must not replace the user's preference.
    const double maximum = std::clamp(width - 286.0, 240.0, 560.0);
    const double minimum = std::min(280.0, maximum);
    const double pane = std::clamp(media_width_, minimum, maximum);
    syncing_media_width_ = true;
    if (maximum < media_resize_.Minimum())
      media_resize_.Minimum(minimum);
    media_resize_.Maximum(maximum);
    media_resize_.Minimum(minimum);
    media_resize_.Value(pane);
    syncing_media_width_ = false;
    Automation::AutomationProperties::SetItemStatus(
        media_resize_, std::to_wstring(static_cast<int>(std::round(pane))) +
                           L" effective pixels wide");
    return pane;
  }

  void Layout(double width, double top, bool resizing_media = false) {
    spaces_manager_.Layout(width, root_.ActualHeight());
    media_panel_.RepositionPreview();
    const bool geometry = layout_width_ != width || layout_top_ != top;
    if (geometry)
      media_resize_start_.reset();
    layout_width_ = width;
    layout_top_ = top;
    root_.Margin({0, top, 0, 0});
    const bool compact = width < 620;
    const double pane =
        section_ == LibrarySection::kSpaces && spaces_manager_.bound() ? width
        : section_ == LibrarySection::kMedia && media_panel_.bound()
            ? MediaWidth(width)
        : downloads_ ? DownloadsWidth(width)
                     : StandardWidth(width);
    const double next_pane = std::max(0.0, pane - 80);
    const bool changed_pane = next_pane != pane_width_;
    const double from = root_.Opacity(), previous = panel_.Width();
    const double browser_from = BrowserOpacity();
    pane_width_ = next_pane;
    if (return_swipe_ && (geometry || changed_pane))
      CancelReturn();
    if (geometry && (motion_ || section_motion_ || outgoing_motion_)) {
      SettleMotion();
    } else if (resizing_media && motion_) {
      SettleMotion(false);
    } else if (changed_pane && open_ && !resizing_media &&
               !(geometry && media_open())) {
      SettleMotion(false);
      PresentMotion(from, previous, true, browser_from);
    }
    archive_column_.Width({1, GridUnitType::Auto});
    if (!return_swipe_)
      panel_.Width(pane_width_);
    if (MediaPresented()) {
      root_.HorizontalAlignment(HorizontalAlignment::Left);
      root_.Width(80 + panel_.Width() + 6);
    } else {
      root_.HorizontalAlignment(HorizontalAlignment::Stretch);
      root_.ClearValue(FrameworkElement::WidthProperty());
    }
    media_resize_.Visibility(media_open() ? Visibility::Visible
                                          : Visibility::Collapsed);
    media_resize_drag_.Visibility(media_resize_.Visibility());
    prompt_.Visibility(compact || downloads_ ||
                               section_ == LibrarySection::kFolios ||
                               section_ == LibrarySection::kSpaces
                           ? Visibility::Collapsed
                           : Visibility::Visible);
    preview_.Visibility(section_ != LibrarySection::kSpaces && downloads_ &&
                                media_action_ && !media_open()
                            ? Visibility::Visible
                            : Visibility::Collapsed);
    tile_columns_ = std::max(1, static_cast<int>((pane - 120) / 174));
    media_grid_.MaximumRowsOrColumns(tile_columns_);
  }

  void AnnounceArchiveResults(const std::wstring& status) {
    Automation::AutomationProperties::SetItemStatus(list_, status);
    using namespace Automation::Peers;
    auto peer = FrameworkElementAutomationPeer::FromElement(list_);
    if (!peer)
      peer = FrameworkElementAutomationPeer::CreatePeerForElement(list_);
    if (peer)
      peer.RaiseNotificationEvent(AutomationNotificationKind::Other,
                                  AutomationNotificationProcessing::MostRecent,
                                  status, L"Aven.ArchiveCount");
  }

  void Update(const ArchiveRowDisplay* rows,
              size_t count,
              const wchar_t* message,
              bool restoring,
              const SidebarFaviconDisplay* icons = nullptr,
              const double* closed = nullptr) {
    if (!open() || downloads_)
      return;
    archive_restoring_ = restoring;
    const auto revision = ++archive_rows_revision_;
    const std::wstring_view status(message);
    const bool empty =
        !count && !restoring &&
        (status.empty() || status == L"No archived tabs match this search.");
    SetStatus(empty ? L"" : message);
    list_.ClearValue(Control::HorizontalContentAlignmentProperty());
    const auto focused =
        Microsoft::UI::Xaml::Input::FocusManager::GetFocusedElement(
            root_.XamlRoot())
            .try_as<Button>();
    const auto focused_id =
        focused ? unbox_value_or<hstring>(focused.Tag(), hstring()) : hstring();
    archive_icons_.Clear();
    rows_.Children().Clear();
    const auto result =
        !empty && !status.empty()
            ? std::wstring(status)
            : std::to_wstring(count) +
                  (count == 1 ? L" archived tab" : L" archived tabs");
    if (!count) {
      const bool searching = !search_.Text().empty();
      if (empty) {
        auto message = LibraryMessage(
            searching ? L"No Matches" : L"No Archived Tabs",
            searching ? L"Try another search."
                      : L"Closed tabs appear here. Select one to restore it.",
            L"\uE7B8");
        message.Margin({0, 80, 0, 0});
        Automation::AutomationProperties::SetLiveSetting(
            message.Children().GetAt(1),
            Automation::Peers::AutomationLiveSetting::Polite);
        list_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
        rows_.Children().Append(message);
      }
      if (!focused_id.empty())
        search_.Focus(FocusState::Programmatic);
      AnnounceArchiveResults(result);
      return;
    }
    if (icons) {
      size_t index = 0;
      archive_icons_.Replace({icons, count}, [&](const auto& image) {
        return !image.live_size && !image.tab_token &&
               to_string(hstring(rows[index++].id)) == image.id;
      });
    }
    Button restore_focus{nullptr};
    for (size_t i = 0; i < count; ++i) {
      const auto& row = rows[i];
      const std::wstring title = row.title;
      auto button = style_.MakeButton(hstring(L"Restore " + title));
      button.Tag(box_value(hstring(row.id)));
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.MinHeight(52);
      button.IsEnabled(row.enabled && !restoring);
      ToolTipService::SetToolTip(button, box_value(title));
      if (!row.enabled) {
        Automation::AutomationProperties::SetItemStatus(button, L"Unavailable");
        Automation::AutomationProperties::SetHelpText(
            button, L"This address or profile is unavailable.");
      }
      Grid item;
      item.ColumnSpacing(9);
      ColumnDefinition leading;
      leading.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(leading);
      item.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(trailing);
      auto symbol = archive_icons_.Make(to_string(hstring(row.id)), 0, 0, {},
                                        16, style_.secondary());
      symbol.VerticalAlignment(VerticalAlignment::Center);
      item.Children().Append(symbol);
      StackPanel content;
      content.Spacing(3);
      content.Children().Append(Label(row.title, 13, false));
      std::wstring detail = row.origin;
      const auto age = closed ? RelativeAge(closed[i]) : std::wstring(row.date);
      if (!age.empty()) {
        if (!detail.empty())
          detail.append(L"  ·  ");
        detail.append(age);
      }
      if (!row.enabled)
        detail.append(detail.empty() ? L"Unavailable" : L"  ·  Unavailable");
      Automation::AutomationProperties::SetItemStatus(button, detail);
      content.Children().Append(Label(detail.c_str(), 11, true));
      Grid::SetColumn(content, 1);
      item.Children().Append(content);
      auto restore = Glyph(L"\uE777", 14);
      restore.Foreground(style_.secondary());
      restore.VerticalAlignment(VerticalAlignment::Center);
      Grid::SetColumn(restore, 2);
      item.Children().Append(restore);
      button.Content(item);
      button.Click([this, generation = content_generation_,
                    life = std::weak_ptr<int>(lifetime_), id = hstring(row.id),
                    revision](auto&&, auto&&) {
        if (life.expired() || generation != content_generation_)
          return;
        if (open() && !downloads_ && revision == archive_rows_revision_)
          Send(ArchiveAction::kRestore, id.c_str());
      });
      rows_.Children().Append(button);
      if (row.enabled && !restoring && focused_id == row.id)
        restore_focus = button;
    }
    if (restore_focus)
      restore_focus.Focus(FocusState::Programmatic);
    else if (restoring || !focused_id.empty())
      search_.Focus(FocusState::Programmatic);
    AnnounceArchiveResults(result);
  }

  void UpdateDownloads(const CompletedDownloadDisplay* rows,
                       size_t count,
                       const wchar_t* message,
                       bool more,
                       const uint64_t* reveal_tokens = nullptr,
                       const double* started = nullptr) {
    if (!downloads_open())
      return;
    const bool more_focused = more_.FocusState() != FocusState::Unfocused;
    const auto focused =
        Input::FocusManager::GetFocusedElement(root_.XamlRoot())
            .try_as<Button>();
    const auto focused_token =
        focused ? unbox_value_or<hstring>(focused.Tag(), hstring()) : hstring();
    const auto headings = DownloadDayHeadings(started, count);
    bool focus_restored = false;
    rows_.Children().Clear();
    SetDownloadResultsMessage(count, message);
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      if (!headings.empty() && !headings[index].empty()) {
        auto heading = Label(headings[index].c_str(), 12, true);
        heading.FontWeight(Windows::UI::Text::FontWeight{600});
        heading.Margin({10, 14, 0, 4});
        Automation::AutomationProperties::SetHeadingLevel(
            heading, Automation::Peers::AutomationHeadingLevel::Level2);
        rows_.Children().Append(heading);
      }
      Grid item;
      item.MinHeight(52);
      item.Padding({10, 7, 8, 7});
      item.ColumnSpacing(8);
      item.ColumnDefinitions().Append(ColumnDefinition());
      ColumnDefinition trailing;
      trailing.Width({1, GridUnitType::Auto});
      item.ColumnDefinitions().Append(trailing);
      StackPanel text;
      text.Spacing(3);
      text.Children().Append(Label(row.name, 13, false));
      std::wstring detail = row.host;
      if (headings.empty() && *row.date) {
        if (!detail.empty())
          detail.append(L"  ·  ");
        detail.append(row.date);
      }
      if (!detail.empty())
        detail.append(L"  ·  ");
      detail.append(L"Completed");
      text.Children().Append(Label(detail.c_str(), 11, true));
      item.Children().Append(text);
      Button reveal{nullptr};
      hstring token;
      if (reveal_tokens && reveal_tokens[index]) {
        token = hstring(std::to_wstring(reveal_tokens[index]));
        reveal = style_.MakeButton(L"Show in File Explorer", true);
        Name(reveal,
             hstring(std::wstring(L"Show ") + row.name + L" in File Explorer"));
        reveal.Tag(box_value(token));
        reveal.Content(Glyph(L"\uE838", 15));
        reveal.VerticalAlignment(VerticalAlignment::Center);
        reveal.Click([this, generation = content_generation_,
                      life = std::weak_ptr<int>(lifetime_),
                      token](auto&&, auto&&) {
          if (life.expired() || generation != content_generation_)
            return;
          SendDownload(DownloadLibraryAction::kReveal, token.c_str());
        });
        Grid::SetColumn(reveal, 1);
        item.Children().Append(reveal);
      }
      rows_.Children().Append(item);
      if (reveal && token == focused_token)
        focus_restored = reveal.Focus(FocusState::Programmatic);
    }
    if (more)
      rows_.Children().Append(more_);
    if (more_focused)
      (more ? more_.as<Control>() : search_.as<Control>())
          .Focus(FocusState::Programmatic);
    else if (!focused_token.empty() && !focus_restored)
      search_.Focus(FocusState::Programmatic);
  }

  std::function<void()> print_focus_lost;

  bool DownloadPdfShortcut(std::string_view command) {
    return download_pdf_ && downloads_open() &&
           section_ == LibrarySection::kDownloads &&
           selected_token_ == preview_token_ &&
           CurrentMediaToken(preview_token_) &&
           download_pdf_->Shortcut(command);
  }

  void BindMedia(void* context, MediaLibraryCallback action, HWND owner) {
    media_owner_ = owner;
    media_context_ = context;
    media_action_ = action;
    UpdateRail();
  }

  void UpdateMedia(LibrarySection section,
                   const MediaLibraryRow* rows,
                   size_t count,
                   const MediaLibraryProfile* profiles,
                   size_t profile_count,
                   const wchar_t* kind,
                   int32_t state,
                   const wchar_t* message,
                   bool more) {
    if (!downloads_open() || section == LibrarySection::kArchive ||
        (section == LibrarySection::kMedia && media_panel_.bound()))
      return;
    if (section_ != section)
      SelectSection(section, search_.Text().c_str());
    media_profiles_.clear();
    for (size_t index = 0; index < profile_count; ++index)
      media_profiles_.push_back({profiles[index].token,
                                 hstring(profiles[index].title),
                                 profiles[index].selected});
    media_kind_ = kind;
    media_state_ = state;
    media_more_ = more;
    filter_button_.Visibility(Visibility::Visible);
    search_header_.ColumnSpacing(8);
    const auto focused =
        Input::FocusManager::GetFocusedElement(root_.XamlRoot())
            .try_as<Button>();
    const auto focus_token =
        focused ? unbox_value_or<hstring>(focused.Tag(), hstring()) : hstring();
    const bool more_focused = focused && focused == more_;
    bool focus_restored = false;
    const auto may_restore = [this] {
      return media_owner_ && GetForegroundWindow() == media_owner_ &&
             IsWindowVisible(media_owner_) && IsWindowEnabled(media_owner_);
    };
    media_tokens_.clear();
    selected_actions_ = 0;
    selected_token_ = 0;
    for (size_t index = 0; index < count; ++index) {
      media_tokens_.push_back(rows[index].token);
      if (rows[index].selected) {
        selected_token_ = rows[index].token;
        selected_actions_ = rows[index].actions;
      }
    }
    if (download_pdf_ && selected_token_ != preview_token_)
      ClearPreview();
    const bool media = section == LibrarySection::kMedia;
    std::vector<double> starts;
    for (size_t index = 0; index < count; ++index)
      starts.push_back(rows[index].started);
    const auto headings = DownloadDayHeadings(starts.data(), count);
    const auto times =
        media ? std::vector<DownloadTime>() : DownloadTimes(starts);
    std::vector<MediaRowContent> content;
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      const auto time = times.empty() ? DownloadTime() : times[index];
      content.push_back({row.token, row.name, time.local + row.detail, row.kind,
                         headings.empty() ? L"" : headings[index].c_str(),
                         row.started, row.progress, row.state, row.actions,
                         time.timestamp});
    }
    // Keep the gesture target alive across selection-only refreshes.
    if (!media && rows_.Children().Size() && content == media_row_content_ &&
        more == media_row_more_ && media_row_buttons_.size() == count) {
      for (size_t index = 0; index < count; ++index) {
        const auto& button = media_row_buttons_[index];
        button.Background(rows[index].selected ? style_.selected() : clear_);
        Automation::AutomationProperties::SetItemStatus(
            button, rows[index].selected ? L"Selected" : L"");
      }
      SetDownloadResultsMessage(count, message);
      return;
    }
    const auto row_revision = ++media_revision_;
    media_row_content_ = std::move(content);
    media_row_more_ = more;
    media_row_buttons_.clear();
    thumbnails_.clear();
    std::erase_if(thumbnail_sources_, [this](const auto& entry) {
      return !CurrentMediaToken(entry.first);
    });
    rows_.Children().Clear();
    media_grid_.Children().Clear();
    media_grid_.Orientation(Orientation::Horizontal);
    media_grid_.ItemWidth(174);
    media_grid_.ItemHeight(172);
    media_grid_.MaximumRowsOrColumns(tile_columns_);
    if (media)
      list_.Content(media_grid_);
    else
      list_.Content(rows_);
    SetDownloadResultsMessage(count, message);
    for (size_t index = 0; index < count; ++index) {
      const auto& row = rows[index];
      if (!media && !headings.empty() && !headings[index].empty()) {
        auto heading = Label(headings[index].c_str(), 12, true);
        heading.Margin({10, 14, 0, 4});
        heading.FontWeight(Windows::UI::Text::FontWeight{600});
        Automation::AutomationProperties::SetHeadingLevel(
            heading, Automation::Peers::AutomationHeadingLevel::Level2);
        rows_.Children().Append(heading);
      }
      const auto& displayed = media_row_content_[index];
      const hstring description(std::wstring(row.name) + L", " + row.detail +
                                displayed.timestamp);
      auto button = style_.MakeButton(description);
      if (!media)
        ToolTipService::SetToolTip(button, box_value(description));
      button.Tag(box_value(hstring(std::to_wstring(row.token))));
      button.HorizontalAlignment(HorizontalAlignment::Stretch);
      button.HorizontalContentAlignment(HorizontalAlignment::Stretch);
      button.CornerRadius(Radius(9));
      button.Background(row.selected ? style_.selected() : clear_);
      Automation::AutomationProperties::SetItemStatus(
          button, row.selected ? L"Selected" : L"");
      StackPanel content;
      content.Spacing(5);
      if (media) {
        button.Width(160);
        button.Height(160);
        Grid picture;
        picture.Height(116);
        picture.Background(style_.address());
        auto icon = Glyph(std::wstring(row.kind) == L"video"   ? L"\uE945"
                          : std::wstring(row.kind) == L"audio" ? L"\uE8D6"
                                                               : L"\uEB9F",
                          26);
        icon.Foreground(style_.secondary());
        icon.HorizontalAlignment(HorizontalAlignment::Center);
        icon.VerticalAlignment(VerticalAlignment::Center);
        picture.Children().Append(icon);
        Image image;
        image.Stretch(Stretch::UniformToFill);
        picture.Children().Append(image);
        thumbnails_[row.token] = image;
        if (thumbnail_sources_.contains(row.token))
          image.Source(thumbnail_sources_.at(row.token));
        else if (row.state == 1 && std::wstring(row.kind) == L"image") {
          image.Loaded([this, generation = content_generation_, row_revision,
                        life = std::weak_ptr<int>(lifetime_),
                        token = row.token](auto&&, auto&&) {
            if (life.expired() || generation != content_generation_ ||
                row_revision != media_revision_)
              return;
            if (CurrentMediaToken(token))
              SendMedia(MediaLibraryAction::kThumbnail, token);
          });
        }
        content.Children().Append(picture);
      }
      auto name = Label(row.name, 13, false);
      content.Children().Append(name);
      if (!media) {
        content.Children().Append(Label(displayed.detail.c_str(), 11, true));
        button.MinHeight(row.state == 0 ? 65 : 55);
        if (row.state == 0) {
          ProgressBar progress;
          progress.Height(3);
          progress.IsIndeterminate(row.progress < 0);
          if (row.progress >= 0)
            progress.Value(row.progress * 100);
          content.Children().Append(progress);
        }
      }
      button.Content(content);
      std::shared_ptr<DownloadDrag> drag;
      if (!media && (row.actions & 1)) {
        const auto life = std::weak_ptr<int>(lifetime_);
        drag = DownloadDrag::Attach(
            button, media_owner_, row.token,
            [this, generation = content_generation_, row_revision, life,
             token = row.token]() -> uint64_t {
              return !life.expired() && generation == content_generation_ &&
                             row_revision == media_revision_ &&
                             section_ == LibrarySection::kDownloads &&
                             CurrentMediaToken(token)
                         ? token
                         : 0;
            },
            [this, life, token = row.token] {
              if (!life.expired())
                SendMedia(MediaLibraryAction::kDrag, token);
            });
      }
      button.Click([this, generation = content_generation_, row_revision, drag,
                    life = std::weak_ptr<int>(lifetime_),
                    token = row.token](auto&&, auto&&) {
        if (life.expired() || generation != content_generation_ ||
            row_revision != media_revision_)
          return;
        if ((!drag || !drag->consumed()) && CurrentMediaToken(token))
          SendMedia(MediaLibraryAction::kSelect, token);
      });
      media_row_buttons_.push_back(button);
      if (!media && (row.actions & 1)) {
        button.DoubleTapped(
            [this, generation = content_generation_, row_revision, drag,
             life = std::weak_ptr<int>(lifetime_), token = row.token](
                auto&&, const Input::DoubleTappedRoutedEventArgs& args) {
              if (drag->consumed() || life.expired() ||
                  generation != content_generation_ ||
                  row_revision != media_revision_ || !CurrentMediaToken(token))
                return;
              args.Handled(true);
              SendMedia(MediaLibraryAction::kOpen, token);
            });
      }
      MenuFlyout menu;
      constexpr MediaLibraryAction actions[] = {
          MediaLibraryAction::kOpen,   MediaLibraryAction::kReveal,
          MediaLibraryAction::kPause,  MediaLibraryAction::kResume,
          MediaLibraryAction::kCancel, MediaLibraryAction::kCopyLink,
          MediaLibraryAction::kRemove, MediaLibraryAction::kCopyFile};
      const wchar_t* titles[] = {L"Open",
                                 L"Show in File Explorer",
                                 L"Pause",
                                 L"Resume",
                                 L"Cancel Download",
                                 L"Copy Download Link",
                                 L"Hide from Aven",
                                 L"Copy File"};
      for (const size_t action : {0u, 7u, 1u, 2u, 3u, 4u, 5u, 6u}) {
        if (!(row.actions & (1u << action)))
          continue;
        if (actions[action] == MediaLibraryAction::kRemove &&
            menu.Items().Size())
          menu.Items().Append(MenuFlyoutSeparator());
        MenuFlyoutItem item;
        item.Text(titles[action]);
        item.Click([this, generation = content_generation_, row_revision,
                    life = std::weak_ptr<int>(lifetime_), token = row.token,
                    action = actions[action]](auto&&, auto&&) {
          if (life.expired() || generation != content_generation_ ||
              row_revision != media_revision_)
            return;
          if (CurrentMediaToken(token))
            SendMedia(action, token);
        });
        menu.Items().Append(item);
      }
      button.ContextFlyout(menu);
      if (media) {
        media_grid_.Children().Append(button);
      } else {
        Grid line;
        line.ColumnDefinitions().Append(ColumnDefinition());
        ColumnDefinition trailing;
        trailing.Width({1, GridUnitType::Auto});
        line.ColumnDefinitions().Append(trailing);
        ColumnDefinition options;
        options.Width({1, GridUnitType::Auto});
        line.ColumnDefinitions().Append(options);
        line.Children().Append(button);
        auto more_actions = style_.MakeButton(
            hstring(std::wstring(L"Actions for ") + row.name), true);
        more_actions.Content(Glyph(L"\uE712", 14));
        more_actions.VerticalAlignment(VerticalAlignment::Center);
        const hstring menu_tag(std::to_wstring(row.token) + L":menu");
        more_actions.Tag(box_value(menu_tag));
        more_actions.Flyout(menu);
        more_actions.IsEnabled(menu.Items().Size() != 0);
        Grid::SetColumn(more_actions, 2);
        line.Children().Append(more_actions);
        const int control = row.actions & (1u << 2)   ? 2
                            : row.actions & (1u << 3) ? 3
                            : row.actions & (1u << 1) ? 1
                                                      : -1;
        if (control >= 0) {
          auto action = style_.MakeButton(
              hstring(std::wstring(control == 1   ? L"Show "
                                   : control == 2 ? L"Pause "
                                                  : L"Resume ") +
                      row.name + (control == 1 ? L" in File Explorer" : L"")),
              true);
          action.Content(Glyph(control == 1   ? L"\uE838"
                               : control == 2 ? L"\uE769"
                                              : L"\uE768",
                               15));
          const auto action_tag = hstring(std::to_wstring(row.token) + L":" +
                                          std::to_wstring(control));
          action.Tag(box_value(action_tag));
          action.VerticalAlignment(VerticalAlignment::Center);
          action.Click([this, generation = content_generation_, row_revision,
                        life = std::weak_ptr<int>(lifetime_), token = row.token,
                        control](auto&&, auto&&) {
            if (life.expired() || generation != content_generation_ ||
                row_revision != media_revision_)
              return;
            if (CurrentMediaToken(token))
              SendMedia(control == 1   ? MediaLibraryAction::kReveal
                        : control == 2 ? MediaLibraryAction::kPause
                                       : MediaLibraryAction::kResume,
                        token);
          });
          Grid::SetColumn(action, 1);
          line.Children().Append(action);
          rows_.Children().Append(line);
          if (focus_token == action_tag && may_restore())
            focus_restored = action.Focus(FocusState::Programmatic);
        } else {
          rows_.Children().Append(line);
        }
        if (focus_token == menu_tag && may_restore())
          focus_restored = more_actions.Focus(FocusState::Programmatic);
      }
      if (focus_token == std::to_wstring(row.token) && may_restore())
        focus_restored = button.Focus(FocusState::Programmatic);
    }
    if (!media && more)
      rows_.Children().Append(more_);
    if (may_restore()) {
      if (more_focused)
        (more && !media ? more_.as<Control>() : search_.as<Control>())
            .Focus(FocusState::Programmatic);
      else if (!focus_token.empty() && !focus_restored)
        search_.Focus(FocusState::Programmatic);
    }
  }

  void PreviewMedia(uint64_t token,
                    MediaPreviewState state,
                    const wchar_t* name,
                    const wchar_t* detail,
                    const wchar_t* mime,
                    IStream* stream,
                    bool thumbnail) {
    if (!downloads_open() || (token && !CurrentMediaToken(token)))
      return;
    const bool download_pdf = !thumbnail &&
                              section_ == LibrarySection::kDownloads &&
                              state == MediaPreviewState::kFile &&
                              std::wstring_view(mime) == L"application/pdf";
    if (download_pdf && (!token || token != selected_token_))
      return;
    if (!thumbnail) {
      ClearPreview();
      preview_token_ = token;
      preview_title_.Text(name);
      Name(preview_title_, name);
      preview_header_.Visibility(*name ? Visibility::Visible
                                       : Visibility::Collapsed);
      preview_reveal_.Visibility(state == MediaPreviewState::kFile &&
                                         (selected_actions_ & 2)
                                     ? Visibility::Visible
                                     : Visibility::Collapsed);
      if (state != MediaPreviewState::kFile) {
        const wchar_t* text =
            state == MediaPreviewState::kNone
                ? (section_ == LibrarySection::kMedia ? L"Select Media"
                                                      : L"Select a Download")
            : state == MediaPreviewState::kLoading ? L"Loading preview…"
            : state == MediaPreviewState::kBlocked
                ? L"Preview Unavailable — blocked by download protection"
            : state == MediaPreviewState::kProgress ? L"Download in progress"
            : state == MediaPreviewState::kPaused   ? L"Download paused"
            : state == MediaPreviewState::kMissing
                ? L"Preview Unavailable — file is missing or could not be "
                  L"verified"
                : L"Preview Unavailable — download is incomplete";
        ShowPreviewMessage(text, detail);
        return;
      }
    }
    if (!stream)
      return;
    Windows::Storage::Streams::IRandomAccessStream random{nullptr};
    try {
      check_hresult(CreateRandomAccessStreamOverStream(
          stream, BSOS_DEFAULT,
          guid_of<Windows::Storage::Streams::IRandomAccessStream>(),
          put_abi(random)));
      if (download_pdf) {
        const auto current = [this, token, life = std::weak_ptr<int>(lifetime_),
                              generation = content_generation_,
                              revision = preview_revision_] {
          return !life.expired() && generation == content_generation_ &&
                 section_ == LibrarySection::kDownloads &&
                 CurrentMediaToken(token) &&
                 DownloadPdfCurrent(token, selected_token_, preview_token_,
                                    revision, preview_revision_);
        };
        download_pdf_ = std::make_shared<DownloadPdfPreview>(
            media_owner_, token,
            [this, current, token] {
              return current() && media_action_ &&
                     media_action_(media_context_,
                                   MediaLibraryAction::kCanPrintPreview, token,
                                   L"");
            },
            [this, current, token] {
              if (current() && (selected_actions_ & 2))
                SendMedia(MediaLibraryAction::kReveal, token);
            });
        download_pdf_->print_focus_lost = print_focus_lost;
        preview_header_.Visibility(Visibility::Collapsed);
        preview_scroll_.VerticalScrollBarVisibility(
            ScrollBarVisibility::Disabled);
        preview_scroll_.VerticalScrollMode(ScrollMode::Disabled);
        preview_scroll_.HorizontalContentAlignment(
            HorizontalAlignment::Stretch);
        preview_scroll_.VerticalContentAlignment(VerticalAlignment::Stretch);
        preview_scroll_.Content(
            download_pdf_->Build(random, name, selected_actions_ & 2));
        return;
      }
      DecodePreview(lifetime_, this, content_generation_, preview_revision_,
                    token, hstring(mime), random, thumbnail);
    } catch (const hresult_error&) {
      if (!thumbnail)
        ShowPreviewMessage(L"Preview Unavailable");
    }
  }

 private:
  static double StandardWidth(double width) {
    return std::min(540.0, width < 620 ? width : std::max(360.0, width - 280));
  }

  void StopReturn(bool interrupted = true) {
    if (return_swipe_)
      return_axis_.Finish(interrupted);
    if (return_swipe_ && return_preview_)
      return_preview_(false);
    return_swipe_.reset();
    if (return_timer_) {
      return_timer_.Stop();
      return_timer_ = nullptr;
    }
  }

  void TrackReturn(const Input::PointerRoutedEventArgs& args) {
    const auto point = args.GetCurrentPoint(root_);
    const bool across = point.Properties().IsHorizontalMouseWheel();
    const int delta = point.Properties().MouseWheelDelta();
    const auto now = SpaceSwipe::Clock::now();
    const double width = return_width_();
    if (args.KeyModifiers() != Windows::System::VirtualKeyModifiers::None ||
        !CanSwipeBack() || width <= 0) {
      return_axis_.Reject(now);
      CancelReturn();
      return;
    }
    if (!return_axis_.Accept(across, delta, now, return_swipe_.has_value())) {
      if (return_axis_.blocked)
        CancelReturn();
      else if (return_swipe_)
        args.Handled(true);
      return;
    }
    if (!return_swipe_) {
      // Leave nested horizontal scrolling (particularly the Spaces manager)
      // and text selection with the controls that own the pointer.
      for (auto node = args.OriginalSource().try_as<DependencyObject>();
           node && node != root_;
           node = Media::VisualTreeHelper::GetParent(node)) {
        const auto scroll = node.try_as<ScrollViewer>();
        if (node.try_as<TextBox>() ||
            (scroll && scroll.HorizontalScrollMode() != ScrollMode::Disabled &&
             scroll.ScrollableWidth() > 0)) {
          return_axis_.Reject(now);
          return;
        }
      }
      if (delta <= 0)
        return;
      return_timer_ = root_.DispatcherQueue().CreateTimer();
      return_timer_.IsRepeating(false);
      return_timer_.Interval(SpaceSwipe::idle);
      return_timer_.Tick([this, life = std::weak_ptr<int>(lifetime_),
                          section = section_](const auto& timer, auto&&) {
        if (life.expired() || timer != return_timer_ || !return_swipe_)
          return;
        const double width = return_width_();
        if (section != section_ || !CanSwipeBack() || width <= 0 ||
            !return_swipe_->ShouldCommit(return_sample_)) {
          CancelReturn(true, false);
          return;
        }
        // Keep the tracked width through an owner's temporary sidebar
        // reveal. Its layout pass still belongs to this gesture.
        if (return_accepted_)
          return_accepted_();
        if (life.expired() || !open_ || !return_swipe_)
          return;
        StopReturn(false);
        if (return_accepted_)
          closed_pane_width_ = std::max(0.0, width - 80);
        Dismiss();
        // A declined close must not leave a partly hidden Library.
        if (!life.expired() && open_ && !motion_)
          SettleMotion(false);
      });
      return_swipe_.emplace(SpaceSwipe{{}, width});
    }
    args.Handled(true);
    if (!across || return_swipe_->AtLimit(delta))
      return;
    return_sample_ = now;
    return_swipe_->Track(delta, now);
    if (return_swipe_->distance <= 0) {
      CancelReturn(false, false);
      return;
    }
    return_timer_.Stop();
    return_timer_.Start();
    if (!SidebarAnimationsEnabled())
      return;
    if (return_preview_)
      return_preview_(true);
    const double progress = return_swipe_->Progress();
    root_.Opacity(1 - progress);
    panel_.Width(SpaceSwipe::DrawerWidth(width, pane_width_, 1 - progress));
    for (const auto& visual : browser_visuals_) {
      if (const auto element = visual.element.get()) {
        element.Visibility(visual.visibility);
        element.Opacity(progress);
      }
    }
    MaskBrowsing();
  }

  std::function<double()> return_width_;
  std::function<void()> return_accepted_;
  std::function<void(bool)> return_preview_;
  SpaceSwipeAxis return_axis_;
  SpaceSwipe::Clock::time_point return_sample_{};
  std::optional<SpaceSwipe> return_swipe_;
  Microsoft::UI::Dispatching::DispatcherQueueTimer return_timer_{nullptr};

  friend struct SidebarSpacesTest;

  void InitializeSearchHeader() {
    const auto life = std::weak_ptr<int>(lifetime_);
    search_.TextCompositionStarted([this, life](auto&&, auto&&) {
      if (!life.expired())
        composing_ = true;
    });
    search_.TextCompositionEnded([this, life](auto&&, auto&&) {
      if (!life.expired())
        composing_ = false;
    });
    search_.FontSize(14);
    search_.FontWeight(Windows::UI::Text::FontWeight{500});
    search_.MinHeight(42);
    search_.CornerRadius(Radius(13));
    search_.Padding({13, 10, 13, 10});
    search_.Background(Brush(style_.primary().Color(), 0.075));
    search_.TextChanged([this, life](auto&&, auto&&) {
      if (life.expired() || setting_section_)
        return;
      // A programmatic TextChanged notification can arrive after ApplySection.
      const auto text = search_.Text();
      if (text == last_search_text_)
        return;
      last_search_text_ = text;
      if (media_open())
        media_panel_.Query(text);
      else if (downloads_open())
        SendDownload(DownloadLibraryAction::kSearch, text.c_str());
      else if (open() && section_ == LibrarySection::kArchive)
        Send(ArchiveAction::kSearch, text.c_str());
    });
    search_header_.ColumnSpacing(0);
    search_header_.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition filter;
    filter.Width({1, GridUnitType::Auto});
    search_header_.ColumnDefinitions().Append(filter);
    search_header_.Children().Append(search_);
    filter_button_ = style_.MakeButton(L"Filter Downloads", true);
    filter_button_.Content(NamedGlyph(L"line.3.horizontal.decrease.circle"));
    filter_button_.Visibility(Visibility::Collapsed);
    filter_button_.Click([this, life](auto&&, auto&&) {
      if (!life.expired())
        ShowFilters();
    });
    Grid::SetColumn(filter_button_, 1);
    search_header_.Children().Append(filter_button_);
    panel_.Children().Append(search_header_);
  }

  void MakeSectionContent() {
    if (section_ == LibrarySection::kSpaces)
      SuspendManagerTransitions();
    DetachMediaPanel();
    const auto generation = content_generation_ + 1;
    Grid panel;
    TextBox search = search_;
    TextBlock status;
    ScrollViewer list;
    StackPanel rows;
    Button filter_button = filter_button_;
    Button more;
    StackPanel prompt{nullptr};
    Grid preview;
    Grid preview_header;
    TextBlock preview_title;
    Button preview_reveal;
    ScrollViewer preview_scroll;
    VariableSizedWrapGrid media_grid;
    std::vector<TranslateTransform> section_offsets;
    TranslateTransform prompt_offset;
    panel.Padding({12, 0, 12, 12});
    for (int i = 0; i < 3; ++i) {
      RowDefinition row;
      if (i != 2)
        row.Height({1, GridUnitType::Auto});
      panel.RowDefinitions().Append(row);
    }

    status.Foreground(style_.secondary());
    status.TextWrapping(TextWrapping::Wrap);
    status.Margin({0, 10, 0, 0});
    status.Visibility(Visibility::Collapsed);
    Automation::AutomationProperties::SetLiveSetting(
        status, Automation::Peers::AutomationLiveSetting::Polite);
    Grid::SetRow(status, 1);
    panel.Children().Append(status);
    list.Margin({0, 12, 0, 0});
    list.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    list.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    rows.Spacing(4);
    list.Content(rows);
    list.ViewChanged([this, generation, life = std::weak_ptr<int>(lifetime_)](
                         auto&&, const ScrollViewerViewChangedEventArgs& args) {
      if (!life.expired() && generation == content_generation_ &&
          !setting_section_ && !args.IsIntermediate() && media_action_ &&
          downloads_open() && media_more_ &&
          this->list_.ScrollableHeight() - this->list_.VerticalOffset() < 240) {
        media_more_ = false;
        SendMedia(MediaLibraryAction::kMore);
      }
    });
    Name(list, L"Archived tab results");
    Grid::SetRow(list, 2);
    panel.Children().Append(list);
    more = style_.MakeButton(L"Load More Downloads");
    more.Content(box_value(L"Load More"));
    more.MinHeight(36);
    more.Click([this, generation, life = std::weak_ptr<int>(lifetime_)](
                   auto&&, auto&&) {
      if (life.expired() || generation != content_generation_)
        return;
      if (media_action_)
        SendMedia(MediaLibraryAction::kMore);
      else
        SendDownload(DownloadLibraryAction::kMore);
    });

    prompt =
        LibraryMessage(L"Restore an archived tab",
                       L"Select a tab from the list to restore it.", L"\uE7B8");
    prompt.Margin({14, 12, 18, 16});
    prompt.VerticalAlignment(VerticalAlignment::Center);
    Grid::SetColumn(prompt, 2);
    preview.Margin({14, 12, 18, 16});
    preview.Visibility(Visibility::Collapsed);
    RowDefinition preview_row;
    preview_row.Height({1, GridUnitType::Auto});
    preview.RowDefinitions().Append(preview_row);
    preview.RowDefinitions().Append(RowDefinition());
    preview_title.FontSize(14);
    preview_title.Foreground(style_.primary());
    preview_title.TextTrimming(TextTrimming::CharacterEllipsis);
    preview_title.Margin({4, 6, 4, 12});
    preview_header.ColumnSpacing(8);
    ColumnDefinition preview_icon_column;
    preview_icon_column.Width({1, GridUnitType::Auto});
    preview_header.ColumnDefinitions().Append(preview_icon_column);
    preview_header.ColumnDefinitions().Append(ColumnDefinition());
    ColumnDefinition preview_action_column;
    preview_action_column.Width({1, GridUnitType::Auto});
    preview_header.ColumnDefinitions().Append(preview_action_column);
    auto file_icon = Glyph(L"\uE8A5", 22);
    file_icon.Foreground(style_.secondary());
    file_icon.VerticalAlignment(VerticalAlignment::Center);
    preview_header.Children().Append(file_icon);
    Grid::SetColumn(preview_title, 1);
    preview_header.Children().Append(preview_title);
    preview_reveal = style_.MakeButton(L"Show Preview in File Explorer", true);
    preview_reveal.Content(Glyph(L"\uE838", 16));
    preview_reveal.VerticalAlignment(VerticalAlignment::Center);
    preview_reveal.Visibility(Visibility::Collapsed);
    preview_reveal.Click(
        [this, generation, life = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                 auto&&) {
          if (!life.expired() && generation == content_generation_ &&
              CurrentMediaToken(preview_token_))
            SendMedia(MediaLibraryAction::kReveal, preview_token_);
        });
    Grid::SetColumn(preview_reveal, 2);
    preview_header.Children().Append(preview_reveal);
    preview.Children().Append(preview_header);
    preview_scroll.HorizontalScrollBarVisibility(ScrollBarVisibility::Disabled);
    preview_scroll.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
    Grid::SetRow(preview_scroll, 1);
    preview.Children().Append(preview_scroll);
    Grid::SetColumn(preview, 2);
    for (const auto& item : {panel, preview}) {
      TranslateTransform offset;
      item.RenderTransform(offset);
      section_offsets.push_back(offset);
    }
    prompt.RenderTransform(prompt_offset);

    uint32_t previous = 0;
    if (this->panel_.Children().IndexOf(section_panel_, previous))
      this->panel_.Children().RemoveAt(previous);
    for (const auto& item :
         {this->preview_.as<UIElement>(), this->prompt_.as<UIElement>()}) {
      if (surface_.Children().IndexOf(item, previous))
        surface_.Children().RemoveAt(previous);
    }
    this->section_panel_ = panel;
    this->search_ = search;
    this->status_ = status;
    this->list_ = list;
    this->rows_ = rows;
    media_row_content_.clear();
    media_row_buttons_.clear();
    this->filter_button_ = filter_button;
    this->more_ = more;
    this->prompt_ = prompt;
    this->preview_ = preview;
    this->preview_header_ = preview_header;
    this->preview_title_ = preview_title;
    this->preview_reveal_ = preview_reveal;
    this->preview_scroll_ = preview_scroll;
    this->media_grid_ = media_grid;
    section_offsets_ = std::move(section_offsets);
    prompt_offset_ = prompt_offset;
    content_generation_ = generation;
    Grid::SetRow(section_panel_, 1);
    this->panel_.Children().Append(section_panel_);
    surface_.Children().Append(this->prompt_);
    surface_.Children().Append(this->preview_);
  }

  bool CurrentMediaToken(uint64_t token) const {
    return downloads_open() &&
           std::ranges::find(media_tokens_, token) != media_tokens_.end();
  }

  void SendMedia(MediaLibraryAction action,
                 uint64_t token = 0,
                 const wchar_t* text = L"") {
    if (downloads_open() && media_action_)
      media_action_(media_context_, action, token, text);
  }

  void ShowFilters() {
    if (!downloads_open() || !media_action_)
      return;
    MenuFlyout menu;
    MenuFlyoutItem reset;
    reset.Text(L"All Downloads");
    reset.Click([this, generation = content_generation_,
                 life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
      if (life.expired() || generation != content_generation_)
        return;
      SendMedia(MediaLibraryAction::kReset);
    });
    menu.Items().Append(reset);
    MenuFlyoutSubItem profiles;
    profiles.Text(L"Profile");
    for (const auto& profile : media_profiles_) {
      ToggleMenuFlyoutItem item;
      item.Text(profile.title);
      item.IsChecked(profile.selected);
      item.Click([this, generation = content_generation_,
                  life = std::weak_ptr<int>(lifetime_),
                  token = profile.token](auto&&, auto&&) {
        if (life.expired() || generation != content_generation_)
          return;
        SendMedia(MediaLibraryAction::kProfile, token);
      });
      profiles.Items().Append(item);
    }
    if (!media_profiles_.empty())
      menu.Items().Append(profiles);
    MenuFlyoutSubItem states;
    states.Text(L"Status");
    const wchar_t* state_titles[] = {L"All States", L"In Progress",
                                     L"Completed", L"Cancelled",
                                     L"Interrupted"};
    for (int state = -1; state < 4; ++state) {
      ToggleMenuFlyoutItem item;
      item.Text(state_titles[state + 1]);
      item.IsChecked(media_state_ == state);
      item.Click([this, generation = content_generation_,
                  life = std::weak_ptr<int>(lifetime_), state](auto&&, auto&&) {
        if (life.expired() || generation != content_generation_)
          return;
        SendMedia(MediaLibraryAction::kState, 0,
                  std::to_wstring(state).c_str());
      });
      states.Items().Append(item);
    }
    menu.Items().Append(states);
    MenuFlyoutSubItem kinds;
    kinds.Text(L"File Type");
    const wchar_t* ids[] = {L"all",      L"image",   L"video", L"audio",
                            L"document", L"archive", L"other"};
    const wchar_t* titles[] = {L"All Types", L"Images",   L"Video", L"Audio",
                               L"Documents", L"Archives", L"Other"};
    const size_t count =
        section_ == LibrarySection::kMedia ? 4 : std::size(ids);
    for (size_t kind = 0; kind < count; ++kind) {
      ToggleMenuFlyoutItem item;
      item.Text(titles[kind]);
      item.IsChecked(media_kind_ == ids[kind]);
      item.Click([this, generation = content_generation_,
                  life = std::weak_ptr<int>(lifetime_),
                  id = hstring(ids[kind])](auto&&, auto&&) {
        if (life.expired() || generation != content_generation_)
          return;
        SendMedia(MediaLibraryAction::kKind, 0, id.c_str());
      });
      kinds.Items().Append(item);
    }
    menu.Items().Append(kinds);
    filter_menu_ = menu;
    menu.ShowAt(filter_button_);
  }

  void ClearPreview(bool keep_visual = false) {
    ++preview_revision_;
    preview_token_ = 0;
    if (download_pdf_) {
      download_pdf_.reset();
      keep_visual = false;
    }
    if (!keep_visual) {
      preview_title_.Text(L"");
      preview_header_.Visibility(Visibility::Collapsed);
      preview_reveal_.Visibility(Visibility::Collapsed);
    }
    if (player_) {
      const auto player = std::exchange(player_, nullptr);
      try {
        player.Pause();
        player.Source(nullptr);
        if (player_element_)
          player_element_.SetMediaPlayer(nullptr);
      } catch (const hresult_error&) {
        // A failed decoder may already be closed; still release it below.
      }
      try {
        player.Close();
      } catch (const hresult_error&) {
      }
    }
    player_element_ = nullptr;
    pdf_ = nullptr;
    if (!keep_visual) {
      preview_scroll_.VerticalScrollBarVisibility(ScrollBarVisibility::Auto);
      preview_scroll_.VerticalScrollMode(ScrollMode::Auto);
      preview_scroll_.ClearValue(Control::HorizontalContentAlignmentProperty());
      preview_scroll_.ClearValue(Control::VerticalContentAlignmentProperty());
      preview_scroll_.ClearValue(FrameworkElement::VerticalAlignmentProperty());
      Grid::SetRow(preview_scroll_, 1);
      Grid::SetRowSpan(preview_scroll_, 1);
      preview_scroll_.Content(nullptr);
    }
  }

  void ShowPreviewMessage(const wchar_t* title, const wchar_t* detail = L"") {
    const std::wstring_view text(title);
    const bool selection =
        text == L"Select Media" || text == L"Select a Download";
    auto message = LibraryMessage(
        title,
        !*detail && selection ? L"Choose an item to preview it here." : detail,
        section_ == LibrarySection::kMedia ? L"\uEB9F" : L"\uE8A5");
    message.Margin({20, 20, 20, 20});
    Grid::SetRow(preview_scroll_, selection ? 0 : 1);
    Grid::SetRowSpan(preview_scroll_, selection ? 2 : 1);
    if (selection)
      preview_scroll_.VerticalAlignment(VerticalAlignment::Center);
    else
      preview_scroll_.ClearValue(FrameworkElement::VerticalAlignmentProperty());
    preview_scroll_.VerticalContentAlignment(VerticalAlignment::Center);
    preview_scroll_.Content(message);
  }

  static fire_and_forget DecodePreview(
      std::weak_ptr<int> lifetime,
      LibraryView* owner,
      uint64_t generation,
      uint64_t revision,
      uint64_t token,
      hstring mime,
      Windows::Storage::Streams::IRandomAccessStream stream,
      bool thumbnail) {
    const auto current = [&] {
      return !lifetime.expired() && generation == owner->content_generation_ &&
             owner->downloads_open() &&
             (thumbnail ? (owner->CurrentMediaToken(token) &&
                           (!owner->media_open() ||
                            owner->media_panel_.WantsThumbnail(token)))
                        : owner->preview_revision_ == revision);
    };
    try {
      if (!current())
        co_return;
      const std::wstring type(mime);
      if (type.starts_with(L"image/")) {
        const auto decoder =
            co_await Windows::Graphics::Imaging::BitmapDecoder::CreateAsync(
                stream.CloneStream());
        if (!current())
          co_return;
        const auto width = decoder.PixelWidth(), height = decoder.PixelHeight();
        if (!width || !height)
          throw hresult_error(E_INVALIDARG);
        const double bound = thumbnail ? 320 : 1600;
        const auto scale = std::min({1.0, bound / width, bound / height});
        Microsoft::UI::Xaml::Media::Imaging::BitmapImage bitmap;
        bitmap.AutoPlay(false);
        bitmap.DecodePixelWidth(
            std::max(1u, static_cast<uint32_t>(width * scale)));
        bitmap.DecodePixelHeight(
            std::max(1u, static_cast<uint32_t>(height * scale)));
        co_await bitmap.SetSourceAsync(stream);
        if (!current())
          co_return;
        if (thumbnail) {
          if (owner->media_open())
            owner->media_panel_.Thumbnail(token, bitmap);
          else {
            owner->thumbnail_sources_[token] = bitmap;
            if (owner->thumbnails_.contains(token))
              owner->thumbnails_.at(token).Source(bitmap);
          }
        } else {
          Image image;
          image.Source(bitmap);
          Name(image,
               owner->media_open() ? L"Media Preview" : L"Download Preview");
          image.Stretch(Stretch::Uniform);
          if (owner->media_open()) {
            Grid fit;
            image.Margin({16, 16, 16, 16});
            image.HorizontalAlignment(HorizontalAlignment::Center);
            image.VerticalAlignment(VerticalAlignment::Center);
            fit.Children().Append(image);
            fit.SizeChanged([weak = make_weak(image)](
                                auto&&, const SizeChangedEventArgs& args) {
              if (const auto current = weak.get()) {
                current.MaxWidth(std::max(0.0, args.NewSize().Width - 32.0));
                current.MaxHeight(std::max(0.0, args.NewSize().Height - 32.0));
              }
            });
            owner->preview_scroll_.VerticalScrollBarVisibility(
                ScrollBarVisibility::Disabled);
            owner->preview_scroll_.VerticalScrollMode(ScrollMode::Disabled);
            owner->preview_scroll_.HorizontalContentAlignment(
                HorizontalAlignment::Stretch);
            owner->preview_scroll_.VerticalContentAlignment(
                VerticalAlignment::Stretch);
            owner->preview_scroll_.Content(fit);
          } else {
            owner->preview_scroll_.Content(image);
          }
        }
      } else if (!thumbnail &&
                 (type.starts_with(L"audio/") || type.starts_with(L"video/"))) {
        auto source =
            Windows::Media::Core::MediaSource::CreateFromStream(stream, mime);
        owner->player_ = Windows::Media::Playback::MediaPlayer();
        owner->player_.AutoPlay(false);
        owner->player_.Source(source);
        const auto dispatcher = owner->root_.DispatcherQueue();
        owner->player_.MediaFailed(
            [lifetime, owner, revision, dispatcher](auto&&, auto&&) {
              dispatcher.TryEnqueue([lifetime, owner, revision] {
                if (!lifetime.expired() && owner->preview_revision_ == revision)
                  owner->ShowPreviewMessage(
                      L"Preview Unavailable",
                      L"Windows could not decode this media file.");
              });
            });
        owner->player_element_ = MediaPlayerElement();
        Name(owner->player_element_, L"Media Preview");
        owner->player_element_.AutoPlay(false);
        owner->player_element_.AreTransportControlsEnabled(true);
        owner->player_element_.MinHeight(220);
        owner->player_element_.SetMediaPlayer(owner->player_);
        owner->preview_scroll_.Content(owner->player_element_);
      } else if (!thumbnail && type == L"application/pdf") {
        auto document =
            co_await Windows::Data::Pdf::PdfDocument::LoadFromStreamAsync(
                stream);
        if (!current())
          co_return;
        owner->pdf_ = document;
        owner->pdf_page_ = 0;
        RenderPdf(lifetime, owner, revision);
      } else if (!thumbnail && type.starts_with(L"text/")) {
        Windows::Storage::Streams::DataReader reader(
            stream.GetInputStreamAt(0));
        const auto size = static_cast<uint32_t>(
            std::min<uint64_t>(stream.Size(), 1024 * 1024));
        const auto loaded = co_await reader.LoadAsync(size);
        std::vector<uint8_t> bytes(loaded);
        reader.ReadBytes(bytes);
        reader.DetachStream();
        if (!current())
          co_return;
        const bool truncated = stream.Size() > size;
        int characters = 0;
        size_t length = bytes.size();
        for (int trim = 0; trim <= (truncated ? 3 : 0) && length;
             ++trim, --length) {
          characters =
              MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                  reinterpret_cast<const char*>(bytes.data()),
                                  static_cast<int>(length), nullptr, 0);
          if (characters)
            break;
        }
        if (!bytes.empty() && !characters) {
          owner->ShowPreviewMessage(L"Preview Unavailable",
                                    L"This text file is not valid UTF-8. Use "
                                    L"Open from the file menu.");
          co_return;
        }
        std::wstring text(characters, L'\0');
        if (characters)
          MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                              reinterpret_cast<const char*>(bytes.data()),
                              static_cast<int>(length), text.data(),
                              characters);
        if (truncated)
          text.append(
              L"\n\nPreview truncated after 1 MiB. Open the file to read the "
              L"rest.");
        if (bytes.empty())
          text = L"This file is empty.";
        TextBlock content;
        content.Text(text);
        content.IsTextSelectionEnabled(true);
        content.TextWrapping(TextWrapping::Wrap);
        content.Foreground(owner->style_.primary());
        content.Margin({12, 12, 12, 12});
        owner->preview_scroll_.Content(content);
      } else if (!thumbnail) {
        owner->ShowPreviewMessage(L"Preview Unavailable",
                                  L"This file type has no built-in preview. "
                                  L"Use Open from the file menu.");
      }
    } catch (const hresult_error&) {
      if (current() && !thumbnail)
        owner->ShowPreviewMessage(L"Preview Unavailable",
                                  L"This file could not be decoded.");
    }
  }

  static fire_and_forget RenderPdf(std::weak_ptr<int> lifetime,
                                   LibraryView* owner,
                                   uint64_t revision) {
    try {
      if (lifetime.expired() || owner->preview_revision_ != revision ||
          !owner->pdf_ || !owner->pdf_.PageCount())
        co_return;
      auto page = owner->pdf_.GetPage(owner->pdf_page_);
      Windows::Storage::Streams::InMemoryRandomAccessStream rendered;
      const auto size = page.Size();
      if (!std::isfinite(size.Width) || !std::isfinite(size.Height) ||
          size.Width <= 0 || size.Height <= 0)
        throw hresult_error(E_INVALIDARG);
      const auto scale =
          std::min({1.0, 1600.0 / size.Width, 1600.0 / size.Height});
      Windows::Data::Pdf::PdfPageRenderOptions options;
      options.DestinationWidth(
          std::max(1u, static_cast<uint32_t>(size.Width * scale)));
      options.DestinationHeight(
          std::max(1u, static_cast<uint32_t>(size.Height * scale)));
      co_await page.RenderToStreamAsync(rendered, options);
      page.Close();
      Microsoft::UI::Xaml::Media::Imaging::BitmapImage bitmap;
      co_await bitmap.SetSourceAsync(rendered);
      if (lifetime.expired() || owner->preview_revision_ != revision)
        co_return;
      StackPanel panel;
      panel.Spacing(8);
      StackPanel navigation;
      navigation.Orientation(Orientation::Horizontal);
      navigation.HorizontalAlignment(HorizontalAlignment::Center);
      auto previous = owner->style_.MakeButton(L"Previous PDF Page", true);
      previous.Content(Glyph(L"\uE76B", 14));
      previous.IsEnabled(owner->pdf_page_ > 0);
      previous.Click([owner, lifetime, generation = owner->content_generation_](
                         auto&&, auto&&) {
        if (lifetime.expired() || generation != owner->content_generation_ ||
            !owner->pdf_ || !owner->pdf_page_)
          return;
        --owner->pdf_page_;
        RenderPdf(lifetime, owner, ++owner->preview_revision_);
      });
      navigation.Children().Append(previous);
      navigation.Children().Append(
          owner->Label((std::to_wstring(owner->pdf_page_ + 1) + L" / " +
                        std::to_wstring(owner->pdf_.PageCount()))
                           .c_str(),
                       12, true));
      auto next = owner->style_.MakeButton(L"Next PDF Page", true);
      next.Content(Glyph(L"\uE76C", 14));
      next.IsEnabled(owner->pdf_page_ + 1 < owner->pdf_.PageCount());
      next.Click([owner, lifetime, generation = owner->content_generation_](
                     auto&&, auto&&) {
        if (lifetime.expired() || generation != owner->content_generation_ ||
            !owner->pdf_ || owner->pdf_page_ + 1 >= owner->pdf_.PageCount())
          return;
        ++owner->pdf_page_;
        RenderPdf(lifetime, owner, ++owner->preview_revision_);
      });
      navigation.Children().Append(next);
      panel.Children().Append(navigation);
      Image image;
      image.Source(bitmap);
      Name(image, L"PDF Preview");
      image.Stretch(Stretch::Uniform);
      panel.Children().Append(image);
      owner->preview_scroll_.Content(panel);
    } catch (const hresult_error&) {
      if (!lifetime.expired() && owner->preview_revision_ == revision)
        owner->ShowPreviewMessage(L"Preview Unavailable");
    }
  }

  Button MakeSection(LibrarySection section,
                     const wchar_t* name,
                     const wchar_t* symbol) {
    const bool downloads = section == LibrarySection::kDownloads ||
                           section == LibrarySection::kMedia;
    auto button = style_.MakeButton(name);
    ToolTipService::SetToolTip(button, nullptr);
    button.HorizontalAlignment(HorizontalAlignment::Stretch);
    button.Height(74);
    button.CornerRadius(Radius(12));
    button.Padding(downloads ? Thickness{4, 0, 4, 0} : Thickness{10, 0, 10, 0});
    StackPanel icon;
    icon.Spacing(7);
    icon.Children().Append(Glyph(symbol, 22));
    auto caption = Label(name, 10, false);
    caption.TextWrapping(downloads ? TextWrapping::NoWrap : TextWrapping::Wrap);
    caption.TextAlignment(TextAlignment::Center);
    icon.Children().Append(caption);
    button.Content(icon);
    button.Click([this, section](auto&&, auto&&) {
      if (!open())
        return;
      if (section == section_)
        FocusSearchWhenReady();
      else if (rail_action_)
        rail_action_(rail_context_, section);
    });
    return button;
  }

  void UpdateRail() {
    folios_section_.Visibility(CanPresentFolios() ? Visibility::Visible
                                                  : Visibility::Collapsed);
    const bool selected = section_ == LibrarySection::kFolios;
    folios_section_.Background(selected ? style_.selected() : clear_);
    Automation::AutomationProperties::SetItemStatus(
        folios_section_, selected ? L"Selected" : L"");
    spaces_section_.Visibility(spaces_manager_.bound() ? Visibility::Visible
                                                       : Visibility::Collapsed);
    spaces_section_.Background(
        section_ == LibrarySection::kSpaces ? style_.selected() : clear_);
    Automation::AutomationProperties::SetItemStatus(
        spaces_section_,
        section_ == LibrarySection::kSpaces ? L"Selected" : L"");
    media_section_.Visibility(media_panel_.bound() ||
                                      (media_action_ && downloads_available_)
                                  ? Visibility::Visible
                                  : Visibility::Collapsed);
    media_section_.Background(
        section_ == LibrarySection::kMedia ? style_.selected() : clear_);
    Automation::AutomationProperties::SetItemStatus(
        media_section_, section_ == LibrarySection::kMedia ? L"Selected" : L"");
    downloads_section_.Visibility(
        downloads_ || (rail_action_ && download_action_ && downloads_available_)
            ? Visibility::Visible
            : Visibility::Collapsed);
    archive_section_.Visibility(!downloads_ || (rail_action_ && action_)
                                    ? Visibility::Visible
                                    : Visibility::Collapsed);
    downloads_section_.Background(
        section_ == LibrarySection::kDownloads ? style_.selected() : clear_);
    archive_section_.Background(
        section_ == LibrarySection::kArchive ? style_.selected() : clear_);
    Automation::AutomationProperties::SetItemStatus(
        downloads_section_,
        section_ == LibrarySection::kDownloads ? L"Selected" : L"");
    Automation::AutomationProperties::SetItemStatus(
        archive_section_,
        section_ == LibrarySection::kArchive ? L"Selected" : L"");
  }

  void ApplySection(LibrarySection section, const wchar_t* query) {
    const auto spaces_root = spaces_manager_.Root();
    if (section == LibrarySection::kSpaces) {
      if (spaces_parent_ != section_panel_) {
        SuspendManagerTransitions();
        if (const auto parent = std::exchange(spaces_parent_, nullptr)) {
          uint32_t index;
          if (parent.Children().IndexOf(spaces_root, index))
            parent.Children().RemoveAt(index);
        }
      }
    } else if (section_ == LibrarySection::kSpaces) {
      spaces_manager_.DismissForms();
    }
    if (section != LibrarySection::kMedia || media_parent_ != section_panel_)
      DetachMediaPanel();
    if (section_ == LibrarySection::kMedia && section != section_) {
      media_panel_.Clear();
      DetachMediaPanel();
    }
    if (section_ == LibrarySection::kFolios && folios_) {
      if (!folios_->Close())
        folios_->Hide();
      folios_->root().Visibility(Visibility::Collapsed);
    }
    panel_.Visibility(section == LibrarySection::kFolios ? Visibility::Collapsed
                                                         : Visibility::Visible);
    const bool downloads = section == LibrarySection::kDownloads ||
                           section == LibrarySection::kMedia;
    section_ = section;
    thumbnails_.clear();
    thumbnail_sources_.clear();
    media_tokens_.clear();
    ClearPreview();
    setting_section_ = true;
    archive_restoring_ = false;
    archive_icons_.Clear();
    ++archive_rows_revision_;
    downloads_ = downloads;
    const bool media =
        section == LibrarySection::kMedia && media_panel_.bound();
    filter_button_.Visibility(downloads && media_action_ && !media
                                  ? Visibility::Visible
                                  : Visibility::Collapsed);
    search_header_.ColumnSpacing(
        filter_button_.Visibility() == Visibility::Visible ? 8 : 0);
    preview_.Visibility(downloads && media_action_ && !media
                            ? Visibility::Visible
                            : Visibility::Collapsed);
    list_.Content(rows_);
    UpdateRail();
    rows_.Children().Clear();
    list_.ChangeView(nullptr, 0.0, nullptr, true);
    SetStatus(L"");
    if (section == LibrarySection::kFolios) {
      setting_section_ = false;
      void* workspace = nullptr;
      void* child = nullptr;
      if (!resolve_folios_ ||
          !resolve_folios_(folios_context_, &workspace, &child) || !workspace)
        throw hresult_access_denied();
      if (!folios_) {
        folios_ = std::make_unique<FolioPanel>(style_);
        auto body = folios_->root();
        Grid::SetColumn(body, 1);
        Grid::SetColumnSpan(body, 2);
        surface_.Children().Append(body);
      }
      folios_->root().Visibility(Visibility::Visible);
      if (!folios_->Open(folios_owner_, folio_api_, workspace,
                         static_cast<AvenCoreRegularWindowHandle>(child)))
        throw hresult_access_denied();
      return;
    }
    const bool spaces =
        section == LibrarySection::kSpaces && spaces_manager_.bound();
    search_header_.Visibility(spaces ? Visibility::Collapsed
                                     : Visibility::Visible);
    const auto search = section == LibrarySection::kMedia
                            ? L"Search Media & Clipboard"
                        : downloads ? L"Search Downloads"
                                    : L"Search Archived Tabs";
    Name(search_, search);
    search_.PlaceholderText(std::wstring(search) + L"…");
    Name(list_, downloads ? L"Download results" : L"Archived tab results");
    section_panel_.Padding({12, 0, 12, 12});
    search_header_.Margin({12, 12, 12, 0});
    list_.Visibility(Visibility::Visible);
    if (!spaces && search_.Text() != query)
      search_.Text(query);
    if (spaces) {
      section_panel_.Padding({0, 0, 0, 0});
      list_.Visibility(Visibility::Collapsed);
      status_.Visibility(Visibility::Collapsed);
      Grid::SetRow(spaces_root, 2);
      spaces_root.Margin({0, 12, 0, 0});
      if (spaces_parent_ != section_panel_) {
        section_panel_.Children().Append(spaces_root);
        spaces_parent_ = section_panel_;
      }
    }
    if (media) {
      media_panel_.Query(query, false);
      section_panel_.Padding({0, 0, 0, 0});
      search_.MinHeight(42);
      search_.CornerRadius(Radius(13));
      search_.Padding({13, 10, 13, 10});
      search_.Background(Brush(style_.primary().Color(), 0.075));
      status_.Margin({12, 10, 12, 0});
      list_.Visibility(Visibility::Collapsed);
      const auto root = media_panel_.Root();
      Grid::SetRow(root, 2);
      root.Margin({0, 12, 0, 0});
      if (media_parent_ != section_panel_) {
        section_panel_.Children().Append(root);
        media_parent_ = section_panel_;
      }
    }
    last_search_text_ = search_.Text();
    setting_section_ = false;
    if (downloads && media_action_ && !media)
      ShowPreviewMessage(section == LibrarySection::kMedia
                             ? L"Select Media"
                             : L"Select a Download");
  }

  struct DownloadTime {
    std::wstring local, timestamp;
  };

  static std::vector<DownloadTime> DownloadTimes(
      const std::vector<double>& starts) {
    try {
      using Windows::Globalization::DateTimeFormatting::DateTimeFormatter;
      const DateTimeFormatter date(L"shortdate"), time(L"shorttime");
      const auto zone = Windows::Globalization::Calendar().GetTimeZone();
      std::vector<DownloadTime> times(starts.size());
      for (size_t i = 0; i < starts.size(); ++i) {
        if (!(starts[i] >= 0 && starts[i] <= 253402300799.0))
          continue;
        const auto timestamp =
            winrt::clock::from_time_t(static_cast<std::time_t>(starts[i]));
        const auto local = time.Format(timestamp, zone);
        times[i].local = std::wstring(local.c_str()) + L" · ";
        times[i].timestamp = std::wstring(L", ") +
                             date.Format(timestamp, zone).c_str() + L" " +
                             local.c_str();
      }
      return times;
    } catch (const hresult_error&) {
      return {};
    }
  }

  static std::vector<hstring> DownloadDayHeadings(const double* started,
                                                  size_t count) {
    if (!started || !count)
      return {};
    try {
      Windows::Globalization::Calendar calendar;
      const auto day = [&] {
        return std::array{calendar.Era(), calendar.Year(), calendar.Month(),
                          calendar.Day()};
      };
      const auto time_zone = calendar.GetTimeZone();
      const auto today = day();
      calendar.AddDays(-1);
      const auto yesterday = day();
      const Windows::Globalization::DateTimeFormatting::DateTimeFormatter
          formatter(L"year.full month.abbreviated day");
      std::vector<hstring> headings(count);
      auto previous = today;
      for (size_t index = 0; index < count; ++index) {
        if (!(started[index] >= 0 && started[index] <= 253402300799.0))
          return {};
        const auto timestamp =
            winrt::clock::from_time_t(static_cast<std::time_t>(started[index]));
        calendar.SetDateTime(timestamp);
        const auto current = day();
        if (index && current == previous)
          continue;
        if (current == today)
          headings[index] = L"Today";
        else if (current == yesterday)
          headings[index] = L"Yesterday";
        else {
          headings[index] = formatter.Format(timestamp, time_zone);
          if (headings[index].empty())
            return {};
        }
        previous = current;
      }
      return headings;
    } catch (const hresult_error&) {
      return {};
    }
  }

  TextBlock Label(const wchar_t* text, double size, bool secondary) const {
    TextBlock label;
    label.Text(text);
    label.Foreground(secondary ? style_.secondary() : style_.primary());
    label.FontSize(size);
    label.TextTrimming(TextTrimming::CharacterEllipsis);
    return label;
  }

  StackPanel LibraryMessage(const wchar_t* title,
                            const wchar_t* detail,
                            const wchar_t* symbol) const {
    StackPanel message;
    message.Spacing(8);
    auto icon = Glyph(symbol, 30);
    icon.Foreground(style_.secondary());
    icon.HorizontalAlignment(HorizontalAlignment::Center);
    Automation::AutomationProperties::SetAccessibilityView(
        icon, Automation::Peers::AccessibilityView::Raw);
    message.Children().Append(icon);
    auto heading = Label(title, 16, false);
    heading.FontWeight(Windows::UI::Text::FontWeight{600});
    heading.TextWrapping(TextWrapping::Wrap);
    heading.TextTrimming(TextTrimming::None);
    heading.TextAlignment(TextAlignment::Center);
    message.Children().Append(heading);
    if (*detail) {
      auto secondary = Label(detail, 12, true);
      secondary.TextWrapping(TextWrapping::Wrap);
      secondary.TextTrimming(TextTrimming::None);
      secondary.TextAlignment(TextAlignment::Center);
      message.Children().Append(secondary);
    }
    return message;
  }

  void SetDownloadResultsMessage(size_t count, const wchar_t* message) {
    const std::wstring_view text(message);
    list_.ClearValue(Control::HorizontalContentAlignmentProperty());
    const bool empty =
        !count && (text == L"No Downloads Yet" || text == L"No Media Yet" ||
                   text == L"No Matches" || text == L"No Downloads");
    SetStatus(empty ? L"" : message);
    if (!empty)
      return;
    auto content = LibraryMessage(
        text == L"No Downloads" ? L"No Downloads Yet" : message,
        text == L"No Matches" ? L"Try another name, source, or filter."
                              : L"Your downloaded files will appear here.",
        section_ == LibrarySection::kMedia
            ? L"\uEB9F"
            : aven::icons::FontGlyph(L"arrow.down.circle"));
    content.Margin({0, 80, 0, 0});
    Automation::AutomationProperties::SetLiveSetting(
        content.Children().GetAt(1),
        Automation::Peers::AutomationLiveSetting::Polite);
    list_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    rows_.Children().Append(content);
    list_.Content(rows_);
  }

  void Send(ArchiveAction action, const wchar_t* value = L"") {
    if (action_)
      action_(context_, action, value);
  }

  void SendDownload(DownloadLibraryAction action, const wchar_t* value = L"") {
    if (downloads_open() && download_action_)
      download_action_(download_context_, action, value);
  }

  void SetStatus(const wchar_t* message) {
    status_.Text(message);
    status_.Visibility(*message ? Visibility::Visible : Visibility::Collapsed);
  }

  void CancelSearchFocus() {
    search_focus_ticket_.reset();
    search_loaded_.revoke();
  }

  void FocusSearchWhenReady() {
    CancelSearchFocus();
    if (ShowingFolios()) {
      folios_->Focus();
      return;
    }
    const auto root = root_.XamlRoot();
    if (!open_ || !root)
      return;
    const bool spaces =
        section_ == LibrarySection::kSpaces && spaces_manager_.bound();
    if (!focus_owner_) {
      if (spaces)
        spaces_manager_.Focus();
      else
        search_.Focus(FocusState::Programmatic);
      return;
    }
    const auto target = spaces ? spaces_manager_.Root().as<FrameworkElement>()
                               : search_.as<FrameworkElement>();
    using Input::FocusManager;
    const auto focused = FocusManager::GetFocusedElement(root);
    const auto previous = focused
                              ? make_weak(focused)
                              : weak_ref<Windows::Foundation::IInspectable>{};
    const auto selected = section_;
    const auto trigger =
        make_weak(spaces                                   ? spaces_section_
                  : selected == LibrarySection::kMedia     ? media_section_
                  : selected == LibrarySection::kDownloads ? downloads_section_
                                                           : archive_section_);
    search_focus_ticket_ = std::make_shared<int>(0);
    const auto ticket = std::weak_ptr<int>(search_focus_ticket_);
    const auto focus = [this, ticket, life = std::weak_ptr<int>(lifetime_),
                        field = make_weak(target), root, previous, trigger,
                        spaces, native_focus = GetFocus(), selected,
                        had_focus = static_cast<bool>(focused),
                        owner = focus_owner_] {
      if (life.expired() || ticket.expired())
        return;
      try {
        const auto target = field.get();
        const auto eligible = [&] {
          return !life.expired() && !ticket.expired() && open_ &&
                 section_ == selected && !composing() && target &&
                 target.IsLoaded() && target.XamlRoot() == root &&
                 focus_owner_ == owner && GetForegroundWindow() == owner &&
                 IsWindowVisible(owner) && IsWindowEnabled(owner) &&
                 !IsIconic(owner) && !GetCapture();
        };
        if (!eligible())
          return;
        target.UpdateLayout();
        if (!eligible())
          return;
        const auto popups =
            Media::VisualTreeHelper::GetOpenPopupsForXamlRoot(root);
        if (life.expired() || ticket.expired())
          return;
        // Live split pages keep their divider popups mounted. Only the
        // presenting window can identify its own idle controls.
        const auto idle_split = media_open() && !blocks_page()
                                    ? idle_split_popup_
                                    : IdleSplitPopup{};
        for (const auto& popup : popups) {
          const bool idle = idle_split && idle_split(owner, popup);
          if (!eligible())
            return;
          if (idle)
            continue;
          const auto tooltip = popup.Child().try_as<ToolTip>();
          if (life.expired() || ticket.expired() || !tooltip)
            return;
          const bool hit = tooltip.IsHitTestVisible();
          if (life.expired() || ticket.expired() || hit)
            return;
          const bool tab_stop = tooltip.IsTabStop();
          if (life.expired() || ticket.expired() || tab_stop)
            return;
        }
        const auto current = FocusManager::GetFocusedElement(root);
        if (!eligible() ||
            (media_open() && GetFocus() != native_focus &&
             current != trigger.get()) ||
            (current != target && current != trigger.get() &&
             (static_cast<bool>(current) != had_focus ||
              current != previous.get()) &&
             (current || !takeover())))
          return;
        // Disabling the invoking control can leave keyboard focus on the
        // Island's input site with no focused XAML control.
        if (takeover()) {
          if (const auto island = root.ContentIsland()) {
            const auto controller =
                Microsoft::UI::Input::InputFocusController::GetForIsland(
                    island);
            if (!controller || !eligible() || !controller.TrySetFocus() ||
                !eligible())
              return;
          }
        }
        CancelSearchFocus();
        if (spaces) {
          spaces_manager_.Focus();
          return;
        }
        const auto search = search_;
        if (current != search || search.FocusState() == FocusState::Unfocused) {
          const auto text = search.Text();
          const auto start = search.SelectionStart();
          const auto length = search.SelectionLength();
          const auto revision = content_generation_;
          if (search.Focus(FocusState::Programmatic) && !life.expired() &&
              open_ && section_ == selected &&
              content_generation_ == revision && !composing() &&
              search.Text() == text &&
              FocusManager::GetFocusedElement(root) == search &&
              (search.SelectionStart() != start ||
               search.SelectionLength() != length))
            search.Select(start, length);
        }
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    };
    const auto queue = [this, ticket, life = std::weak_ptr<int>(lifetime_),
                        dispatcher = root_.DispatcherQueue(), focus] {
      if (life.expired() || ticket.expired())
        return;
      search_loaded_.revoke();
      const bool queued = dispatcher.TryEnqueue(
          Microsoft::UI::Dispatching::DispatcherQueuePriority::Low, focus);
      if (life.expired())
        return;
      if (!queued)
        CancelSearchFocus();
    };
    if (target.IsLoaded())
      queue();
    else
      search_loaded_ =
          target.Loaded(auto_revoke, [queue](auto&&, auto&&) { queue(); });
  }

  void SetInput(bool enabled) {
    root_.IsHitTestVisible(enabled);
    input_.IsEnabled(enabled);
    if (enabled) {
      for (const auto& state : input_accessibility_) {
        if (const auto element = state.first.get())
          Automation::AutomationProperties::SetAccessibilityView(element,
                                                                 state.second);
      }
      input_accessibility_.clear();
    } else {
      const auto hide = [&](auto&& self,
                            const DependencyObject& current) -> void {
        if (const auto element = current.try_as<UIElement>()) {
          input_accessibility_.push_back(
              {make_weak(element),
               Automation::AutomationProperties::GetAccessibilityView(
                   element)});
          Automation::AutomationProperties::SetAccessibilityView(
              element, Automation::Peers::AccessibilityView::Raw);
          if (const auto menu = element.ContextFlyout()) {
            try {
              menu.Hide();
            } catch (const hresult_error& error) {
              OutputDebugStringW(error.message().c_str());
            }
          }
        }
        for (int i = 0; i < Media::VisualTreeHelper::GetChildrenCount(current);
             ++i)
          self(self, Media::VisualTreeHelper::GetChild(current, i));
      };
      hide(hide, root_);
    }
  }

  void MaskBrowsing() {
    if (masking_browser_)
      return;
    masking_browser_ = true;
    const auto mask = [&](auto&& self,
                          const DependencyObject& current) -> void {
      if (const auto element = current.try_as<UIElement>()) {
        const auto control = element.try_as<Control>();
        if (std::ranges::none_of(browser_input_,
                                 [&](const BrowserInput& state) {
                                   return state.element.get() == element;
                                 }))
          browser_input_.push_back(
              {make_weak(element),
               Automation::AutomationProperties::GetAccessibilityView(element),
               control ? std::optional<bool>(control.IsTabStop())
                       : std::nullopt});
        Automation::AutomationProperties::SetAccessibilityView(
            element, Automation::Peers::AccessibilityView::Raw);
        if (control)
          control.IsTabStop(false);
      }
      for (int i = 0; i < VisualTreeHelper::GetChildrenCount(current); ++i)
        self(self, VisualTreeHelper::GetChild(current, i));
    };
    for (const auto& visual : browser_visuals_) {
      if (const auto element = visual.element.get())
        mask(mask, element);
    }
    masking_browser_ = false;
  }

  void RestoreBrowsingInput() noexcept {
    for (const auto& state : browser_input_) {
      try {
        if (const auto element = state.element.get()) {
          Automation::AutomationProperties::SetAccessibilityView(element,
                                                                 state.view);
          if (state.tab_stop)
            element.as<Control>().IsTabStop(*state.tab_stop);
        }
      } catch (const hresult_error& error) {
        OutputDebugStringW(error.message().c_str());
      }
    }
    browser_input_.clear();
  }

  double BrowserOpacity() const {
    double opacity = open_ ? 0 : 1;
    if (!browser_visuals_.empty()) {
      if (const auto element = browser_visuals_.front().element.get())
        opacity = element.Opacity();
    }
    return opacity;
  }

  void SettleMotion(bool stop_section = true) {
    StopReturn();
    const bool media = MediaPresented();
    ++motion_generation_;
    root_.Opacity(open_ ? 1 : 0);
    for (const auto& visual : browser_visuals_) {
      if (const auto element = visual.element.get())
        element.Opacity(open_ ? 0 : 1);
    }
    panel_.Width(pane_width_);
    if (motion_)
      motion_.Stop();
    motion_ = nullptr;
    if (stop_section) {
      ClearOutgoingSection();
      ++section_generation_;
      if (section_motion_)
        section_motion_.Stop();
      section_motion_ = nullptr;
      for (const auto& offset : section_offsets_)
        offset.X(0);
      prompt_offset_.X(0);
      section_panel_.Opacity(1);
      preview_.Opacity(1);
      prompt_.Opacity(1);
      RestoreManagerTransitions();
    }
    for (const auto& visual : browser_visuals_) {
      if (const auto element = visual.element.get())
        element.Visibility(open_ ? Visibility::Collapsed : visual.visibility);
    }
    if (!open_) {
      root_.Visibility(Visibility::Collapsed);
      rows_.Children().Clear();
      ClearPreview();
      media_panel_.Clear();
    }
    if (media_close_) {
      const auto life = std::weak_ptr<int>(lifetime_);
      const auto token = std::exchange(media_close_, 0);
      media_close_accepted_ = false;
      media_panel_.PageClose(false, token);
      if (life.expired())
        return;
    }
    if (media && !open_ && !media_preparing_ && media_layout_)
      media_layout_();
  }

  static Microsoft::UI::Xaml::Media::Animation::DoubleAnimationUsingKeyFrames
  LayoutAnimation(const DependencyObject& target,
                  const wchar_t* property,
                  double from,
                  double to) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    DoubleAnimationUsingKeyFrames animation;
    LinearDoubleKeyFrame start;
    start.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(0)));
    start.Value(from);
    SplineDoubleKeyFrame end;
    end.KeyTime(KeyTimeHelper::FromTimeSpan(std::chrono::milliseconds(260)));
    end.Value(to);
    KeySpline curve;
    curve.ControlPoint1({0.32f, 0.72f});
    curve.ControlPoint2({0, 1});
    end.KeySpline(curve);
    animation.KeyFrames().Append(start);
    animation.KeyFrames().Append(end);
    Storyboard::SetTarget(animation, target);
    Storyboard::SetTargetProperty(animation, property);
    return animation;
  }

  void PresentMotion(double from,
                     double width,
                     bool shown,
                     double browser_from) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const auto life = std::weak_ptr<int>(lifetime_);
    const auto generation = ++motion_generation_;
    root_.Opacity(from);
    for (const auto& visual : browser_visuals_) {
      if (const auto element = visual.element.get()) {
        element.Visibility(visual.visibility);
        element.Opacity(browser_from);
      }
    }
    if (std::isfinite(width))
      panel_.Width(width);
    if (!SidebarAnimationsEnabled()) {
      SettleMotion(false);
      if (!life.expired())
        RestoreManagerTransitions();
      return;
    }
    try {
      motion_ = Storyboard();
      motion_.FillBehavior(FillBehavior::HoldEnd);
      motion_.Children().Append(
          LayoutAnimation(root_, L"Opacity", from, shown ? 1 : 0));
      for (const auto& visual : browser_visuals_) {
        if (const auto element = visual.element.get())
          motion_.Children().Append(LayoutAnimation(
              element, L"Opacity", browser_from, shown ? 0 : 1));
      }
      if (std::isfinite(width)) {
        auto size = LayoutAnimation(panel_, L"Width", width,
                                    shown ? pane_width_ : closed_pane_width_);
        size.EnableDependentAnimation(true);
        motion_.Children().Append(size);
      }
      motion_.Completed([this, generation,
                         life = std::weak_ptr<int>(lifetime_)](auto&&, auto&&) {
        if (!life.expired() && generation == motion_generation_) {
          SettleMotion(false);
          if (!life.expired())
            RestoreManagerTransitions();
        }
      });
      motion_.Begin();
    } catch (const hresult_error&) {
      if (!life.expired())
        SettleMotion();
    }
  }

  void CloseFilterMenu() {
    if (!filter_menu_)
      return;
    const auto menu = std::exchange(filter_menu_, nullptr);
    try {
      menu.Hide();
    } catch (const hresult_error& error) {
      OutputDebugStringW(error.message().c_str());
    }
  }

  template <typename Visit>
  static void VisitSectionTree(const DependencyObject& root,
                               const Visit& visit) {
    std::unordered_map<void*, DependencyObject> visited;
    const auto walk = [&](auto&& self,
                          const DependencyObject& current) -> void {
      const auto identity = current.as<::IUnknown>();
      if (!visited.emplace(identity.get(), current).second || !visit(current))
        return;
      if (const auto panel = current.try_as<Panel>()) {
        for (const auto& child : panel.Children())
          self(self, child);
      }
      if (const auto content = current.try_as<ContentControl>()) {
        if (const auto child = content.Content().try_as<DependencyObject>())
          self(self, child);
      }
      if (const auto border = current.try_as<Border>()) {
        if (const auto child = border.Child())
          self(self, child);
      }
      for (int i = 0; i < VisualTreeHelper::GetChildrenCount(current); ++i)
        self(self, VisualTreeHelper::GetChild(current, i));
    };
    walk(walk, root);
  }

  void SuspendManagerTransitions() {
    manager_transitions_suspended_ = true;
    const auto suspend = [&](const DependencyObject& current) {
      if (const auto panel = current.try_as<Panel>()) {
        const auto transitions = panel.ChildrenTransitions();
        const auto saved = std::ranges::find_if(
            manager_transitions_,
            [&](const auto& entry) { return entry.panel.get() == panel; });
        if (saved != manager_transitions_.end()) {
          if (transitions != saved->suspended) {
            saved->intended = transitions;
            saved->suspended =
                Microsoft::UI::Xaml::Media::Animation::TransitionCollection();
            panel.ChildrenTransitions(saved->suspended);
          }
        } else if (transitions && transitions.Size()) {
          const auto suspended =
              Microsoft::UI::Xaml::Media::Animation::TransitionCollection();
          manager_transitions_.push_back(
              {make_weak(panel), transitions, suspended});
          panel.ChildrenTransitions(suspended);
        }
      }
      return true;
    };
    VisitSectionTree(spaces_manager_.Root(), suspend);
  }

  void RestoreManagerTransitions() noexcept {
    if (motion_ || section_motion_ || outgoing_motion_)
      return;
    manager_transitions_suspended_ = false;
    auto saved = std::move(manager_transitions_);
    manager_transitions_.clear();
    for (const auto& entry : saved) {
      try {
        if (const auto panel = entry.panel.get();
            panel && panel.ChildrenTransitions() == entry.suspended)
          panel.ChildrenTransitions(entry.intended);
      } catch (const hresult_error&) {
        OutputDebugStringW(L"Aven Library row transition restore failed.\n");
      }
    }
  }

  void ClearOutgoingSection() {
    ++outgoing_generation_;
    if (outgoing_motion_)
      outgoing_motion_.Stop();
    outgoing_motion_ = nullptr;
    if (!outgoing_)
      return;
    uint32_t index = 0;
    if (surface_.Children().IndexOf(outgoing_, index))
      surface_.Children().RemoveAt(index);
    outgoing_.Content(nullptr);
    outgoing_ = nullptr;
    RestoreManagerTransitions();
  }

  void RetireSection() {
    if (media_open()) {
      media_resize_start_.reset();
      media_panel_.Clear();
      DetachMediaPanel();
    }
    const auto life = std::weak_ptr<int>(lifetime_);
    using namespace Microsoft::UI::Xaml::Media::Animation;
    CancelSearchFocus();
    ClearOutgoingSection();
    if (section_ == LibrarySection::kSpaces)
      SuspendManagerTransitions();
    const std::array<UIElement, 3> previous{section_panel_, preview_, prompt_};
    const std::array<TranslateTransform, 3> offsets{
        section_offsets_[0], section_offsets_[1], prompt_offset_};
    std::array<double, 3> opacity{}, x{};
    for (size_t i = 0; i < previous.size(); ++i) {
      opacity[i] = previous[i].Opacity();
      x[i] = offsets[i].X();
    }
    const double width = panel_.Width();
    const double header_height =
        panel_.RowDefinitions().GetAt(0).ActualHeight();
    ++content_generation_;
    const auto hide = [&](const DependencyObject& current) {
      // The outgoing ancestor already blocks input/AX and animates opacity.
      // Keep retained manager children intact for their next presentation.
      if (current == spaces_manager_.Root())
        return false;
      if (const auto element = current.try_as<UIElement>()) {
        element.IsHitTestVisible(false);
        Automation::AutomationProperties::SetAccessibilityView(
            element, Automation::Peers::AccessibilityView::Raw);
        if (const auto control = element.try_as<Control>())
          control.IsTabStop(false);
        if (const auto menu = element.ContextFlyout()) {
          try {
            menu.Hide();
          } catch (const hresult_error& error) {
            OutputDebugStringW(error.message().c_str());
          }
        }
      }
      return true;
    };
    for (const auto& item : previous)
      VisitSectionTree(item, hide);
    if (life.expired())
      return;
    CloseFilterMenu();
    if (life.expired())
      return;
    ClearPreview(true);
    setting_section_ = true;
    MakeSectionContent();
    archive_restoring_ = false;
    archive_icons_.Clear();
    ++archive_rows_revision_;
    ++media_revision_;
    thumbnails_.clear();
    thumbnail_sources_.clear();
    media_tokens_.clear();
    composing_ = false;
    ++section_generation_;
    if (section_motion_)
      section_motion_.Stop();
    section_motion_ = nullptr;
    Grid outgoing;
    ColumnDefinition list;
    list.Width({width, GridUnitType::Pixel});
    outgoing.ColumnDefinitions().Append(list);
    outgoing.ColumnDefinitions().Append(ColumnDefinition());
    for (size_t i = 0; i < previous.size(); ++i) {
      uint32_t index = 0;
      const auto parent = i == 0 ? panel_ : surface_;
      if (parent.Children().IndexOf(previous[i], index))
        parent.Children().RemoveAt(index);
      Grid::SetColumn(previous[i].as<FrameworkElement>(), i == 0 ? 0 : 1);
      if (i == 0) {
        const auto panel = previous[i].as<FrameworkElement>();
        auto margin = panel.Margin();
        margin.Top += header_height;
        panel.Margin(margin);
      }
      previous[i].Opacity(opacity[i]);
      offsets[i].X(x[i]);
      outgoing.Children().Append(previous[i]);
    }
    outgoing_ = ContentControl();
    outgoing_.Opacity(0);
    outgoing_.HorizontalContentAlignment(HorizontalAlignment::Stretch);
    outgoing_.VerticalContentAlignment(VerticalAlignment::Stretch);
    outgoing_.IsTabStop(false);
    outgoing_.IsHitTestVisible(false);
    outgoing_.Content(outgoing);
    Automation::AutomationProperties::SetAccessibilityView(
        outgoing_, Automation::Peers::AccessibilityView::Raw);
    Grid::SetColumn(outgoing_, 1);
    Grid::SetColumnSpan(outgoing_, 2);
    surface_.Children().InsertAt(1, outgoing_);
    TranslateTransform offset;
    outgoing_.RenderTransform(offset);
    if (!SidebarAnimationsEnabled()) {
      ClearOutgoingSection();
      return;
    }
    const auto generation = ++outgoing_generation_;
    try {
      outgoing_motion_ = Storyboard();
      outgoing_motion_.FillBehavior(FillBehavior::Stop);
      outgoing_motion_.Children().Append(
          LayoutAnimation(outgoing_, L"Opacity", 1, 0));
      outgoing_motion_.Children().Append(LayoutAnimation(offset, L"X", 0, 12));
      outgoing_motion_.Completed(
          [this, generation, life = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                   auto&&) {
            if (!life.expired() && generation == outgoing_generation_)
              ClearOutgoingSection();
          });
      outgoing_motion_.Begin();
    } catch (const hresult_error&) {
      ClearOutgoingSection();
    }
  }

  void PresentSection(const std::array<double, 3>& from,
                      const std::array<double, 3>& x) {
    using namespace Microsoft::UI::Xaml::Media::Animation;
    const std::array<UIElement, 3> items{section_panel_, preview_, prompt_};
    const std::array<TranslateTransform, 3> offsets{
        section_offsets_[0], section_offsets_[1], prompt_offset_};
    const auto generation = ++section_generation_;
    if (section_motion_)
      section_motion_.Stop();
    section_motion_ = nullptr;
    if (!SidebarAnimationsEnabled()) {
      for (size_t i = 0; i < items.size(); ++i) {
        items[i].Opacity(1);
        offsets[i].X(0);
      }
      RestoreManagerTransitions();
      return;
    }
    section_motion_ = Storyboard();
    section_motion_.FillBehavior(FillBehavior::Stop);
    for (size_t i = 0; i < items.size(); ++i) {
      section_motion_.Children().Append(
          LayoutAnimation(items[i], L"Opacity", from[i], 1));
      section_motion_.Children().Append(
          LayoutAnimation(offsets[i], L"X", x[i], 0));
    }
    section_motion_.Completed(
        [this, generation, life = std::weak_ptr<int>(lifetime_)](auto&&,
                                                                 auto&&) {
          if (!life.expired() && generation == section_generation_) {
            section_motion_ = nullptr;
            RestoreManagerTransitions();
          }
        });
    try {
      section_motion_.Begin();
    } catch (const hresult_error&) {
      section_motion_.Stop();
      section_motion_ = nullptr;
      RestoreManagerTransitions();
    }
  }

  void DetachMediaPanel() {
    const auto root = media_panel_.Root();
    if (const auto parent = std::exchange(media_parent_, nullptr)) {
      uint32_t index = 0;
      if (parent.Children().IndexOf(root, index))
        parent.Children().RemoveAt(index);
    }
  }

  const SidebarStyle& style_;
  MediaPanel media_panel_;
  SpacesManager spaces_manager_;
  Button folios_section_{nullptr};
  HWND folios_owner_ = nullptr;
  void* folios_context_ = nullptr;
  FolioOwner resolve_folios_ = nullptr;
  FolioApi folio_api_;
  std::unique_ptr<FolioPanel> folios_;
  Button spaces_section_{nullptr};
  Grid search_header_;
  struct ManagerTransition {
    weak_ref<Panel> panel;
    Microsoft::UI::Xaml::Media::Animation::TransitionCollection intended{
        nullptr};
    Microsoft::UI::Xaml::Media::Animation::TransitionCollection suspended{
        nullptr};
  };
  std::vector<ManagerTransition> manager_transitions_;
  bool manager_transitions_suspended_ = false;
  Slider media_resize_;
  Controls::Primitives::Thumb media_resize_drag_;
  double media_width_ = 420, media_last_footprint_ = -1,
         media_last_opacity_ = -1;
  std::optional<double> media_resize_start_;
  bool syncing_media_width_ = false;
  std::function<void()> media_layout_;
  IdleSplitPopup idle_split_popup_;
  uint64_t media_close_serial_ = 0, media_close_ = 0;
  bool media_close_accepted_ = false;
  unsigned media_preparing_ = 0;
  Grid root_, surface_, panel_, section_panel_;
  Grid space_editor_host_;
  Grid spaces_parent_{nullptr}, media_parent_{nullptr};
  ContentControl input_, outgoing_{nullptr};
  HWND focus_owner_ = nullptr;
  std::shared_ptr<int> search_focus_ticket_;
  FrameworkElement::Loaded_revoker search_loaded_;
  MenuFlyout filter_menu_{nullptr};
  bool open_ = false;
  struct BrowserVisual {
    weak_ref<UIElement> element;
    Visibility visibility;
  };
  std::vector<BrowserVisual> browser_visuals_;
  struct BrowserInput {
    weak_ref<UIElement> element;
    Automation::Peers::AccessibilityView view;
    std::optional<bool> tab_stop;
  };
  std::vector<BrowserInput> browser_input_;
  bool masking_browser_ = false;
  double pane_width_ = 0, closed_pane_width_ = 0;
  double layout_width_ = -1, layout_top_ = -1;
  uint64_t motion_generation_ = 0, section_generation_ = 0,
           content_generation_ = 0, outgoing_generation_ = 0;
  Microsoft::UI::Xaml::Media::Animation::Storyboard motion_{nullptr},
      section_motion_{nullptr}, outgoing_motion_{nullptr};
  std::vector<TranslateTransform> section_offsets_;
  TranslateTransform prompt_offset_;
  std::vector<
      std::pair<weak_ref<UIElement>, Automation::Peers::AccessibilityView>>
      input_accessibility_;
  ColumnDefinition rail_column_, archive_column_;
  Button downloads_section_{nullptr}, media_section_{nullptr},
      archive_section_{nullptr}, more_{nullptr}, filter_button_{nullptr};
  SolidColorBrush clear_ = Brush(Windows::UI::Color{}, 0);
  TextBox search_;
  hstring last_search_text_;
  bool composing_ = false;
  ScrollViewer list_;
  TextBlock status_;
  StackPanel rows_, prompt_;
  void* context_ = nullptr;
  ArchiveActionCallback action_ = nullptr;
  void* download_context_ = nullptr;
  DownloadLibraryCallback download_action_ = nullptr;
  void* rail_context_ = nullptr;
  LibrarySectionCallback rail_action_ = nullptr;
  SidebarIcons archive_icons_;
  uint64_t archive_rows_revision_ = 0;
  bool archive_restoring_ = false;
  bool downloads_ = false;
  bool downloads_available_ = false;
  bool setting_section_ = false;
  LibrarySection section_ = LibrarySection::kArchive;
  HWND media_owner_ = nullptr;
  void* media_context_ = nullptr;
  MediaLibraryCallback media_action_ = nullptr;
  struct ProfileChoice {
    uint64_t token;
    hstring title;
    bool selected;
  };
  std::vector<ProfileChoice> media_profiles_;
  hstring media_kind_ = L"all";
  int32_t media_state_ = -1;
  bool media_more_ = false;
  uint64_t media_revision_ = 0, preview_revision_ = 0;
  struct MediaRowContent {
    uint64_t token;
    std::wstring name, detail, kind, heading;
    double started, progress;
    int32_t state;
    uint32_t actions;
    std::wstring timestamp;
    bool operator==(const MediaRowContent&) const = default;
  };
  std::vector<MediaRowContent> media_row_content_;
  std::vector<Button> media_row_buttons_;
  bool media_row_more_ = false;
  std::vector<uint64_t> media_tokens_;
  std::map<uint64_t, Image> thumbnails_;
  std::map<uint64_t, Microsoft::UI::Xaml::Media::Imaging::BitmapImage>
      thumbnail_sources_;
  VariableSizedWrapGrid media_grid_;
  int tile_columns_ = 2;
  Grid preview_, preview_header_;
  Button preview_reveal_{nullptr};
  uint64_t preview_token_ = 0;
  uint64_t selected_token_ = 0;
  std::shared_ptr<DownloadPdfPreview> download_pdf_;
  uint32_t selected_actions_ = 0;
  TextBlock preview_title_;
  ScrollViewer preview_scroll_;
  Windows::Media::Playback::MediaPlayer player_{nullptr};
  MediaPlayerElement player_element_{nullptr};
  Windows::Data::Pdf::PdfDocument pdf_{nullptr};
  uint32_t pdf_page_ = 0;
  std::shared_ptr<int> lifetime_ = std::make_shared<int>(0);
};

}  // namespace aven::winui

#endif
