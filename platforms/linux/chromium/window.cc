#include "aven_desktop/desktop.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <memory>
#include <optional>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/aven_menu_mark.h"
#include "aven_desktop/aven_store.h"
#include "aven_desktop/split_frames.h"
#include "aven_desktop/space_backdrop.h"
#include "aven_desktop/space_editor.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/javascript_dialogs/chrome_javascript_app_modal_dialog_view_factory.h"
#include "chrome/browser/ui/simple_message_box.h"
#include "components/vector_icons/vector_icons.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/accessibility/ax_enums.mojom.h"
#include "ui/aura/client/capture_client.h"
#include "ui/aura/scoped_window_event_targeting_blocker.h"
#include "ui/aura/scoped_window_targeter.h"
#include "ui/aura/window.h"
#include "ui/aura/window_targeter.h"
#include "ui/base/accelerators/accelerator.h"
#include "ui/base/cursor/cursor.h"
#include "ui/base/hit_test.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/base/models/image_model.h"
#include "ui/base/models/simple_combobox_model.h"
#include "ui/base/mojom/menu_source_type.mojom-shared.h"
#include "ui/base/ui_base_types.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/color/color_provider_key.h"
#include "ui/compositor/layer.h"
#include "ui/compositor/layer_animator.h"
#include "ui/display/screen.h"
#include "ui/events/event.h"
#include "ui/events/event_handler.h"
#include "ui/events/event_target.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/geometry/insets.h"
#include "ui/gfx/geometry/point.h"
#include "ui/gfx/geometry/rounded_corners_f.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/menus/simple_menu_model.h"
#include "ui/native_theme/native_theme.h"
#include "ui/ozone/public/ozone_platform.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/animation/animation_builder.h"
#include "ui/views/animation/ink_drop.h"
#include "ui/views/animation/ink_drop_host.h"
#include "ui/views/background.h"
#include "ui/views/border.h"
#include "ui/views/context_menu_controller.h"
#include "ui/views/controls/button/image_button.h"
#include "ui/views/controls/button/md_text_button.h"
#include "ui/views/controls/button/menu_button.h"
#include "ui/views/controls/combobox/combobox.h"
#include "ui/views/controls/highlight_path_generator.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/menu/menu_runner.h"
#include "ui/views/controls/scroll_view.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/controls/textfield/textfield_controller.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/focus/focus_manager.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/view.h"
#include "ui/views/view_observer.h"
#include "ui/views/view_tracker.h"
#include "ui/views/widget/widget.h"
#include "ui/views/widget/widget_delegate.h"
#include "ui/views/widget/widget_observer.h"
#include "ui/views/window/native_frame_view.h"

namespace aven {

BEGIN_METADATA(SpaceEditor)
END_METADATA

namespace {

namespace appearance = desktop::appearance;
constexpr int kMinimumPageWidth = 240;
constexpr int kTitleHeight = 40;
constexpr int kTitleButtonWidth = 28;
constexpr int kTitleLogoWidth = 44;
constexpr int kTitleResizeInset = 5;
constexpr int kPageActionsWidth = 304;
constexpr int kPageActionsInset = 14;
constexpr int kSidebarRevealEdge = 8;
constexpr auto kSidebarRevealDelay = base::Milliseconds(100);
constexpr auto kSidebarHideDelay = base::Milliseconds(220);
constexpr int kEssentialColumns = 4;
constexpr int kEssentialTileHeight = 52;
constexpr int kEssentialGap = 8;
constexpr int kEssentialIconSize = 24;
constexpr int kPinSectionHeaderHeight = 28;
constexpr int kFolderTabIndent = 16;
constexpr int kPinIconWidth = 30;
constexpr int kFindWidth = 360;
constexpr int kFindHeight = 44;
constexpr int kFindInset = 12;
constexpr int kCommandEntranceOffset = -6;
constexpr int kSplitOutline = 2;
constexpr auto kSpaceEditSaveDelay = base::Milliseconds(160);
constexpr int kSpaceEditorWidth = 354;
constexpr int kSpaceEditorInset = 14;
constexpr int kSpaceEditorMinSideInset = 12;
constexpr int kEditSpaceButtonWidth = 86;

enum AppMenuItem {
  kMenuNewTab = 1,
  kMenuNewWindow,
  kMenuCloseWindow,
  kMenuSpaces,
  kMenuTabs,
  kMenuMoveTabUp,
  kMenuMoveTabDown,
  kMenuShowTabInNewWindow,
  kMenuPinTab,
  kMenuRemovePin,
  kMenuRenameTab,
  kFirstMenuDestination,
};

ui::ImageModel MenuMark(SkColor color) {
  constexpr int size = desktop::kAvenMenuMarkSize;
  constexpr int width = size + 10;
  SkBitmap bitmap;
  bitmap.allocN32Pixels(width, size);
  bitmap.eraseColor(SK_ColorTRANSPARENT);
  const auto paint = [&](int x, int y, SkAlpha alpha) {
    *bitmap.getAddr32(x, y) = SkPreMultiplyColor(SkColorSetA(color, alpha));
  };
  for (int y = 0; y < size; ++y) {
    for (int x = 0; x < size; ++x)
      paint(x, y, desktop::kAvenMenuMarkAlpha[y * size + x]);
  }
  for (int x = 0; x < 7; ++x) {
    const int y = size / 2 - 2 + std::min(x, 6 - x);
    paint(size + 2 + x, y, 224);
    paint(size + 2 + x, y + 1, 112);
  }
  bitmap.setImmutable();
  return ui::ImageModel::FromImageSkia(
      gfx::ImageSkia::CreateFrom1xBitmap(bitmap));
}

ui::ImageModel PageActionsIcon(SkColor color) {
  constexpr int size = 16;
  constexpr std::array thumbs = {5, 10, 4};
  SkBitmap bitmap;
  bitmap.allocN32Pixels(size, size);
  bitmap.eraseColor(SK_ColorTRANSPARENT);
  const auto pixel = SkPreMultiplyColor(color);
  for (int line = 0; line < static_cast<int>(thumbs.size()); ++line) {
    const int y = 3 + 4 * line;
    std::fill_n(bitmap.getAddr32(2, y), 12, pixel);
    for (int offset : {-1, 1})
      std::fill_n(bitmap.getAddr32(thumbs[line] - 1, y + offset), 3, pixel);
  }
  bitmap.setImmutable();
  return ui::ImageModel::FromImageSkia(
      gfx::ImageSkia::CreateFrom1xBitmap(bitmap));
}

bool KeepNativeBackdrop(views::View* view) {
  const auto* widget = view->GetWidget();
  const auto* theme = widget ? widget->GetNativeTheme() : nullptr;
  return theme &&
         (theme->forced_colors() != ui::ColorProviderKey::ForcedColors::kNone ||
          theme->preferred_contrast() ==
              ui::NativeTheme::PreferredContrast::kMore);
}

SkColor SidebarHighlight(const ui::ColorProvider& colors, double opacity) {
  return SkColorSetA(colors.GetColor(ui::kColorSysOnSurface),
                     static_cast<SkAlpha>(std::lround(opacity * 255)));
}

std::u16string UnavailableTabLabel(std::u16string_view title,
                                   bool in_other_window) {
  std::u16string label(title.empty() ? u"New Tab" : title);
  label += in_other_window ? u" · In another window"
                           : u" · Unavailable in this window";
  return label;
}

void SetSidebarForeground(views::MdTextButton* button, ui::ColorId foreground) {
  button->SetEnabledTextColors(
      KeepNativeBackdrop(button) ? std::nullopt
                                 : std::optional<ui::ColorVariant>(foreground));
}

void ConfigureSidebarButton(views::MdTextButton* button,
                            ui::ColorId foreground) {
  button->SetStyle(ui::ButtonStyle::kText);
  SetSidebarForeground(button, foreground);
  views::InkDrop::Get(button)->SetBaseColorCallback(base::BindRepeating(
      [](views::MdTextButton* view) -> SkColor {
        const auto* colors = view->GetColorProvider();
        if (!colors)
          return SK_ColorTRANSPARENT;
        if (KeepNativeBackdrop(view))
          return colors->GetColor(ui::kColorSysStateHoverOnSubtle);
        if (view->GetBgColorOverrideDeprecated().value_or(
                SK_ColorTRANSPARENT) != SK_ColorTRANSPARENT) {
          return SK_ColorTRANSPARENT;
        }
        return SidebarHighlight(*colors, appearance::kTabRowHoverOpacity);
      },
      base::Unretained(button)));
}

class SpaceBackground final : public views::Background {
 public:
  SpaceBackground(SpaceBackdropStyle style, bool opaque)
      : style_(std::move(style)), opaque_(opaque) {
    if (style_.tint.size() == 7 && style_.tint.front() == '#') {
      unsigned rgb;
      if (base::HexStringToUInt(std::string_view(style_.tint).substr(1), &rgb))
        tint_ = SkColorSetA(rgb, 255);
    }
  }

  void Paint(gfx::Canvas* canvas, views::View* view) const override {
    const auto* palette = view->GetColorProvider();
    const SkColor native = palette->GetColor(ui::kColorWindowBackground);
    if (KeepNativeBackdrop(view)) {
      canvas->FillRect(view->GetLocalBounds(),
                       SkColorSetA(native, SK_AlphaOPAQUE));
      return;
    }
    const auto* widget = view->GetWidget();
    const bool reduce_transparency =
        widget && widget->GetNativeTheme()->prefers_reduced_transparency();
    const double opacity =
        reduce_transparency ? 1 : std::clamp(style_.opacity, 0.0, 1.0);
    const bool translucent = !opaque_ && widget &&
                             views::Widget::IsWindowCompositingSupported() &&
                             widget->ShouldWindowContentsBeTransparent();
    const SkAlpha base_alpha =
        translucent
            ? static_cast<SkAlpha>(std::lround(opacity * SK_AlphaOPAQUE))
            : SK_AlphaOPAQUE;
    const bool native_dark = SkColorGetR(native) < 128;
    const bool dark = style_.dark.value_or(native_dark);
    const SkColor base =
        dark ? BackdropColor(appearance::kDarkBackground, 1).toSkColor()
             : (native_dark ? SK_ColorWHITE : native);
    const auto colors =
        style_.gradient
            ? std::optional(appearance::SpaceGradientColors(
                  style_.gradient->hues, style_.gradient->saturation, dark,
                  style_.gradient->third))
            : std::nullopt;
    PaintSpaceBackdrop(canvas, view->GetLocalBounds(), base, tint_, colors,
                       appearance::SpaceBackdropAlphas(opacity), base_alpha);
  }

  void OnViewThemeChanged(views::View* view) override {
    if (auto* widget = view->GetWidget()) {
      const auto dark = KeepNativeBackdrop(view) ? std::nullopt : style_.dark;
      using Mode = ui::ColorProviderKey::ColorMode;
      widget->SetColorModeOverride(
          dark ? std::optional(*dark ? Mode::kDark : Mode::kLight)
               : std::nullopt);
    }
    view->SchedulePaint();
  }

 private:
  const SpaceBackdropStyle style_;
  const bool opaque_;
  std::optional<SkColor> tint_;
};

class SpaceSidebarBackground final : public views::Background {
 public:
  explicit SpaceSidebarBackground(std::optional<bool> dark) : dark_(dark) {}

  void Paint(gfx::Canvas* canvas, views::View* view) const override {
    const auto* palette = view->GetColorProvider();
    const bool dark = dark_.value_or(
        SkColorGetR(palette->GetColor(ui::kColorWindowBackground)) < 128);
    canvas->FillRect(view->GetLocalBounds(),
                     KeepNativeBackdrop(view)
                         ? palette->GetColor(ui::kColorSysSurface)
                         : SpaceSidebarWash(dark));
  }

  void OnViewThemeChanged(views::View* view) override { view->SchedulePaint(); }

 private:
  const std::optional<bool> dark_;
};

class Scrim final : public views::View {
  METADATA_HEADER(Scrim, views::View)

 public:
  explicit Scrim(base::RepeatingClosure dismiss,
                 double opacity = appearance::kCommandBarScrimOpacity)
      : dismiss_(std::move(dismiss)) {
    SetPaintToLayer();
    layer()->SetFillsBoundsOpaquely(false);
    GetViewAccessibility().SetIsIgnored(true);
    SetBackground(views::CreateSolidBackground(
        SkColorSetARGB(std::lround(255 * opacity), 0, 0, 0)));
  }

  bool OnMousePressed(const ui::MouseEvent&) override { return true; }
  void OnMouseReleased(const ui::MouseEvent&) override { dismiss_.Run(); }
  bool OnMouseWheel(const ui::MouseWheelEvent&) override { return true; }
  void OnGestureEvent(ui::GestureEvent* event) override {
    event->SetHandled();
    if (event->type() == ui::EventType::kGestureTap)
      dismiss_.Run();
  }

 private:
  base::RepeatingClosure dismiss_;
};

BEGIN_METADATA(Scrim)
END_METADATA

class LinuxWindow;
class Surface;

class SidebarTabButton final : public views::MdTextButton {
  METADATA_HEADER(SidebarTabButton, views::MdTextButton)

 public:
  SidebarTabButton(Surface& owner, PressedCallback select);
  void SetReorderAvailable(bool available);
  bool reorder_available() const { return reorder_available_; }

 private:
  bool OnMousePressed(const ui::MouseEvent& event) override;
  bool OnMouseDragged(const ui::MouseEvent& event) override;
  void OnMouseReleased(const ui::MouseEvent& event) override;
  void OnMouseCaptureLost() override;
  gfx::Point PositionInSurface(const ui::MouseEvent& event) const;

  const base::WeakPtr<Surface> owner_;
  std::optional<gfx::Point> pressed_;
  bool dragging_ = false;
  bool reorder_available_ = false;
};

BEGIN_METADATA(SidebarTabButton)
END_METADATA

class SidebarDivider final : public views::View {
  METADATA_HEADER(SidebarDivider, views::View)

 public:
  using Resize = base::RepeatingCallback<void(int)>;

  explicit SidebarDivider(Resize resize) : resize_(std::move(resize)) {}

  ui::Cursor GetCursor(const ui::MouseEvent&) override {
    return ui::Cursor(ui::mojom::CursorType::kEastWestResize);
  }

  bool OnMousePressed(const ui::MouseEvent& event) override {
    if (!event.IsOnlyLeftMouseButton())
      return false;
    last_position_ = ScreenX(event);
    return true;
  }

  bool OnMouseDragged(const ui::MouseEvent& event) override {
    if (!last_position_)
      return false;
    const int position = ScreenX(event);
    resize_.Run(position - *last_position_);
    last_position_ = position;
    return true;
  }

  void OnMouseReleased(const ui::MouseEvent&) override { CancelDrag(); }
  void OnMouseCaptureLost() override { CancelDrag(); }
  void CancelDrag() { last_position_.reset(); }

 private:
  int ScreenX(const ui::MouseEvent& event) const {
    auto location = event.location();
    View::ConvertPointToScreen(this, &location);
    return location.x();
  }

  const Resize resize_;
  std::optional<int> last_position_;
};

BEGIN_METADATA(SidebarDivider)
END_METADATA

class EssentialsGrid final : public views::View {
  METADATA_HEADER(EssentialsGrid, views::View)

 public:
  gfx::Size CalculatePreferredSize(const views::SizeBounds&) const override {
    const int tiles = static_cast<int>(children().size());
    if (tiles == 0)
      return gfx::Size();
    const int columns = std::min(kEssentialColumns, tiles);
    const int rows = (tiles + columns - 1) / columns;
    return gfx::Size(1,
                     rows * kEssentialTileHeight + (rows - 1) * kEssentialGap);
  }

  void Layout(PassKey) override {
    const int tiles = static_cast<int>(children().size());
    if (tiles == 0)
      return;
    const int columns = std::min(kEssentialColumns, tiles);
    const int available = std::max(0, width() - (columns - 1) * kEssentialGap);
    for (int index = 0; index < tiles; ++index) {
      const int column = index % columns;
      const int start = available * column / columns;
      const int end = available * (column + 1) / columns;
      children()[index]->SetBounds(
          start + column * kEssentialGap,
          index / columns * (kEssentialTileHeight + kEssentialGap), end - start,
          kEssentialTileHeight);
    }
  }
};

BEGIN_METADATA(EssentialsGrid)
END_METADATA

class Surface final : public views::View,
                      public views::TextfieldController,
                      public ui::SimpleMenuModel::Delegate,
                      public views::ContextMenuController,
                      private views::ViewObserver,
                      private content::WebContentsObserver {
  METADATA_HEADER(Surface, views::View)

 public:
  Surface(LinuxWindow& window, Profile* profile);
  ~Surface() override;
  void Update();
  void UpdateSpacePicker();
  void UpdateSpaceBackdrop();
  void FocusEmptyPage();
  bool IsCommandBarOpen() const { return command_open_; }
  void OpenCommandBar(bool new_tab);
  void DismissPageActions(bool restore_focus);
  void RestoreInspectorFocus();
  bool CloseSpaceEditor(bool restore_focus);
  void AbandonSpaceEditor(bool restore_focus);
  bool ShowFind(bool focus);
  void HideFind();
  void UpdateFindCount(int total, int ordinal, bool final);
  bool HandlePlatformShortcut(int key, bool shift);
  void CancelSidebarDrag();
  void DismissTabRename(bool focus_row = false);
  bool CancelTabReorder();
  void TrackSidebarPointer(std::optional<gfx::Point> position,
                           bool real_movement);
  void StopSidebarTracking();
  void ResetSidebarReveal();
  void SetParked(bool parked);
  void RestoreBrowsingFocus();
  bool HasRegularTabHost() const;
  void FocusRegularTab(content::WebContents* page);
  bool SidebarOwnsPointer(gfx::Point widget_point) const;
  int TitleHitTest(const gfx::Point& point) const;
  void Dismiss(bool restore_focus = true);
  void Layout(PassKey) override;
  void OnThemeChanged() override;
  gfx::Size GetMinimumSize() const override {
    return {appearance::kMinimumWindowWidth, appearance::kMinimumWindowHeight};
  }
  bool AcceleratorPressed(const ui::Accelerator&) override;
  void ContentsChanged(views::Textfield*, const std::u16string&) override;
  bool HandleKeyEvent(views::Textfield*, const ui::KeyEvent&) override;

 private:
  friend class SidebarTabButton;
  void Submit(std::optional<size_t> row, bool provider_only);
  void RefreshCommandRows();
  void UpdatePanes(const SplitGroup* split);
  void UpdateSidebar(const std::vector<SplitGroup>& groups,
                     bool complete_split_projection);
  void UpdateSidebarPaint(bool theme_changed = false);
  void UpdateEssentials(const std::vector<EssentialTab>& essentials);
  void SetDisclosure(views::MdTextButton* button,
                     std::u16string title,
                     std::u16string label,
                     bool collapsed);
  void QueueDisclosure(const std::string& space_id,
                       const std::string& folder_id);
  void OnPaneFocused(views::WebView* view);
  void ConfirmPaneFocus(base::WeakPtr<content::WebContents> page);
  bool HasModalOverlay() const {
    return command_open_ || space_editor_ || page_action_target_;
  }
  struct PageActionTarget {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    int entry_id;
    std::u16string origin;
  };
  std::optional<PageActionTarget> CurrentPageActionTarget() const;
  bool MatchesPageActionTarget(const PageActionTarget& target) const;
  void OpenPageActions();
  void OpenInspector();
  void DidStartNavigation(content::NavigationHandle* handle) override;
  void PrimaryPageChanged(content::Page& page) override;
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override;
  void WebContentsDestroyed() override;
  void BlockPageEvents();
  void SetBrowsingModal(bool modal);
  void OpenSpaceEditor();
  void SpaceEditorChanged();
  bool SaveSpaceEditor();
  void AnimateCommandBar();
  void HideCommandBarLayers();
  void Find(bool forward, bool next);
  void ResizeSidebar(int delta);
  int SidebarWidth() const;
  void ApplySidebarReveal();
  void SetSidebarRevealed(bool revealed);
  void PickSpace(size_t index);
  void LayoutTitleBar(int width, int left_sidebar_width);
  void ShowAppMenu(const ui::Event& event);
  void OnAppMenuClosed();
  void ExecuteCommand(int command_id, int event_flags) override;
  bool IsCommandIdEnabled(int command_id) const override;
  bool IsCommandIdChecked(int command_id) const override;
  bool GetAcceleratorForCommandId(int command_id,
                                  ui::Accelerator* accelerator) const override;

  struct MenuDestination {
    bool selected;
    base::RepeatingClosure action;
  };

  struct TabRow {
    base::WeakPtr<content::WebContents> page;
    raw_ptr<SidebarTabButton> select;
    raw_ptr<views::MdTextButton> close;
    raw_ptr<views::MdTextButton> pin_return;
    std::optional<SidebarPinAction> pin_action = std::nullopt;
    std::optional<SidebarEntry::Kind> pin_placement = std::nullopt;
    std::string pin_action_space = {};
  };
  struct SidebarRow {
    base::WeakPtr<content::WebContents> anchor;
    raw_ptr<views::View> row;
    std::vector<TabRow> segments;
    bool folder_tab = false;
  };
  struct TabDrop {
    base::WeakPtr<content::WebContents> anchor;
    bool after;
    gfx::Rect bounds = {};
  };
  struct TabReorderDrag {
    base::WeakPtr<content::WebContents> source;
    std::string space_id;
    gfx::Point start;
    gfx::Point position;
    gfx::Rect preview_bounds;
  };
  struct TabMenuTarget {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    int entry_id;
    std::optional<int64_t> rename_navigation_id;
    std::string space_id;
    SidebarEntry::Kind kind;
    unsigned menu_generation;
    bool focus_row;
  };
  struct TabRenameEdit {
    TabMenuTarget target;
    raw_ptr<SidebarTabButton> select;
    raw_ptr<views::MdTextButton> close;
    raw_ptr<views::MdTextButton> pin_return;
    bool restore_pin_icon;
    raw_ptr<views::Textfield> field;
    std::u16string original_title;
  };
  struct TabPinReturnTarget {
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
    std::string space_id;
    SidebarEntry::Kind kind;
    SidebarPinReturn action;
    unsigned generation;
  };
  const SidebarRow* ReorderRow(content::WebContents* page) const;
  const SidebarRow* ReorderRowForView(const views::View* view) const;
  bool CanInteractWithReorder() const;
  void BeginTabReorder(const SidebarTabButton& source, gfx::Point start);
  void TrackTabReorder(gfx::Point point);
  void DropTabReorder(gfx::Point point);
  std::optional<TabDrop> ResolveTabDrop(gfx::Point point) const;
  void LayoutTabReorder();
  void ShowContextMenuForViewImpl(
      views::View* source,
      const gfx::Point& point,
      ui::mojom::MenuSourceType source_type) override;
  std::optional<TabDrop> NeighborForReorder(content::WebContents* source,
                                            bool after) const;
  void CommitTabReorder(const std::string& space_id,
                        base::WeakPtr<content::WebContents> source,
                        TabDrop target,
                        bool focus_row);
  void CommitTabPin(TabMenuTarget target);
  void QueueTabPinReturn(TabPinReturnTarget target);
  void CommitTabPinReturn(TabPinReturnTarget target);
  bool MatchesTabRenameTarget(const TabMenuTarget& target) const;
  void BeginTabRename(TabMenuTarget target);
  void OnViewBlurred(views::View* view) override;
  void QueueTabRename(bool save, bool focus_row);
  void FinishTabRename(unsigned generation, bool save, bool focus_row);
  void SetSidebarStatus(const std::u16string& status);

  const raw_ref<LinuxWindow> window_;
  raw_ptr<views::View> browsing_;
  raw_ptr<views::View> sidebar_;
  raw_ptr<views::View> toolbar_;
  raw_ptr<views::MenuButton> app_menu_;
  raw_ptr<views::MdTextButton> minimize_;
  raw_ptr<views::MdTextButton> maximize_;
  raw_ptr<views::MdTextButton> close_;
  raw_ptr<views::MdTextButton> toggle_sidebar_;
  raw_ptr<views::MdTextButton> address_;
  raw_ptr<views::ImageButton> page_actions_button_;
  raw_ptr<views::MdTextButton> back_;
  raw_ptr<views::MdTextButton> forward_;
  raw_ptr<views::MdTextButton> reload_;
  raw_ptr<views::ScrollView> scroll_;
  raw_ptr<views::View> rows_;
  raw_ptr<views::View> tab_reorder_layer_;
  raw_ptr<views::View> tab_reorder_line_;
  raw_ptr<views::Label> tab_reorder_preview_;
  raw_ptr<views::Label> sidebar_status_;
  std::string sidebar_space_;
  std::string tab_reorder_space_;
  std::optional<TabReorderDrag> tab_reorder_drag_;
  base::WeakPtr<content::WebContents> tab_reorder_menu_source_;
  std::string tab_reorder_menu_space_;
  std::optional<PageActionTarget> tab_window_menu_target_;
  std::optional<TabMenuTarget> tab_edit_menu_target_;
  views::ViewTracker tab_pin_previous_focus_;
  unsigned tab_context_menu_generation_ = 0;
  std::optional<TabRenameEdit> tab_rename_;
  base::ScopedObservation<views::View, views::ViewObserver>
      tab_rename_observation_{this};
  ui::SimpleMenuModel tab_reorder_menu_{this};
  std::unique_ptr<views::MenuRunner> tab_reorder_menu_runner_;
  raw_ptr<EssentialsGrid> essentials_;
  std::vector<base::WeakPtr<content::WebContents>> essential_pages_;
  raw_ptr<views::MdTextButton> pins_header_;
  raw_ptr<views::View> pins_divider_;
  raw_ptr<views::MdTextButton> new_tab_button_;
  raw_ptr<views::Combobox> space_picker_;
  raw_ptr<views::MdTextButton> edit_space_button_;
  std::vector<SpaceDisplay> spaces_;
  std::optional<size_t> selected_space_;
  struct Pane {
    raw_ptr<views::View> frame;
    raw_ptr<views::WebView> web;
    base::CallbackListSubscription focus;
  };
  std::array<Pane, kSplitLimit> panes_;
  std::optional<SplitLayout> split_layout_;
  raw_ptr<views::WebView> page_ = nullptr;
  raw_ptr<SidebarDivider> divider_;
  raw_ptr<views::MdTextButton> empty_;
  raw_ptr<views::View> find_bar_;
  raw_ptr<views::Textfield> find_input_;
  raw_ptr<views::Label> find_count_;
  raw_ptr<views::MdTextButton> find_previous_;
  raw_ptr<views::MdTextButton> find_next_;
  raw_ptr<Scrim> scrim_;
  raw_ptr<Scrim> page_actions_scrim_;
  raw_ptr<views::View> page_actions_panel_;
  raw_ptr<views::Label> page_actions_origin_;
  raw_ptr<views::MdTextButton> inspector_button_;
  std::optional<PageActionTarget> page_action_target_;
  std::optional<PageActionTarget> inspector_target_;
  raw_ptr<Scrim> space_editor_scrim_;
  raw_ptr<SpaceEditor> space_editor_ = nullptr;
  std::optional<SpaceEditorDraft> space_editor_draft_;
  base::OneShotTimer space_editor_save_timer_;
  bool space_editor_dirty_ = false;
  raw_ptr<views::View> panel_;
  raw_ptr<views::Textfield> input_;
  raw_ptr<views::MdTextButton> result_;
  raw_ptr<views::Label> command_provider_;
  raw_ptr<views::ScrollView> command_scroll_;
  raw_ptr<views::View> command_rows_;
  std::vector<raw_ptr<views::MdTextButton>> command_buttons_;
  std::optional<size_t> command_selection_;
  SidebarRow CreateSidebarRow(
      content::WebContents* anchor,
      const std::vector<raw_ptr<content::WebContents>>& pages,
      bool folder_tab);
  std::vector<SidebarRow> tab_rows_;
  std::map<std::string, raw_ptr<views::MdTextButton>> folder_rows_;
  std::map<std::string, raw_ptr<views::MdTextButton>> unavailable_rows_;
  Destination destination_;
  desktop::AvenStore store_;
  base::OneShotTimer sidebar_hover_timer_;
  bool sidebar_hovered_ = false;
  bool new_tab_ = true;
  bool ranked_command_ = false;
  bool command_open_ = false;
  std::vector<std::unique_ptr<aura::ScopedWindowEventTargetingBlocker>>
      page_event_blockers_;
  std::vector<MenuDestination> menu_destinations_;
  ui::SimpleMenuModel menu_spaces_{this};
  ui::SimpleMenuModel menu_tabs_{this};
  ui::SimpleMenuModel app_menu_model_{this};
  std::unique_ptr<views::MenuRunner> app_menu_runner_;
  views::ViewTracker app_menu_focus_;
  bool app_menu_dispatched_ = false;
  base::WeakPtrFactory<Surface> weak_factory_{this};
};

BEGIN_METADATA(Surface)
END_METADATA

SidebarTabButton::SidebarTabButton(Surface& owner, PressedCallback select)
    : views::MdTextButton(std::move(select), u"New Tab"),
      owner_(owner.weak_factory_.GetWeakPtr()) {}

void SidebarTabButton::SetReorderAvailable(bool available) {
  if (available == reorder_available_)
    return;
  reorder_available_ = available;
  if (!available)
    pressed_.reset();
}

gfx::Point SidebarTabButton::PositionInSurface(
    const ui::MouseEvent& event) const {
  auto point = event.location();
  ConvertPointToTarget(this, owner_.get(), &point);
  return point;
}

bool SidebarTabButton::OnMousePressed(const ui::MouseEvent& event) {
  const bool handled = views::MdTextButton::OnMousePressed(event);
  if (handled && owner_ && reorder_available_ &&
      event.IsOnlyLeftMouseButton() && owner_->CanInteractWithReorder()) {
    pressed_ = PositionInSurface(event);
  }
  return handled;
}

bool SidebarTabButton::OnMouseDragged(const ui::MouseEvent& event) {
  if (!owner_)
    return views::MdTextButton::OnMouseDragged(event);
  if (!dragging_ && pressed_) {
    const auto point = PositionInSurface(event);
    if (ExceededDragThreshold(point - *pressed_)) {
      dragging_ = true;
      views::MdTextButton::OnMouseCaptureLost();
      owner_->BeginTabReorder(*this, *pressed_);
    }
  }
  if (!dragging_)
    return views::MdTextButton::OnMouseDragged(event);
  owner_->TrackTabReorder(PositionInSurface(event));
  return true;
}

void SidebarTabButton::OnMouseReleased(const ui::MouseEvent& event) {
  if (dragging_) {
    if (event.changed_button_flags() & ui::EF_LEFT_MOUSE_BUTTON) {
      dragging_ = false;
      pressed_.reset();
      if (owner_)
        owner_->DropTabReorder(PositionInSurface(event));
    }
    return;
  }
  pressed_.reset();
  views::MdTextButton::OnMouseReleased(event);
}

void SidebarTabButton::OnMouseCaptureLost() {
  if (std::exchange(dragging_, false) && owner_)
    owner_->CancelTabReorder();
  pressed_.reset();
  views::MdTextButton::OnMouseCaptureLost();
}

class SidebarTargeter final : public aura::WindowTargeter {
 public:
  explicit SidebarTargeter(const Surface& surface) : surface_(surface) {}

 private:
  aura::Window* FindTargetForLocatedEvent(aura::Window* window,
                                          ui::LocatedEvent* event) override {
    // Views paint order does not determine which Aura child receives input.
    // Only bypass the renderer while the pointer is over the revealed Sidebar.
    if (surface_->SidebarOwnsPointer(event->location()) &&
        static_cast<ui::EventTarget*>(window)->CanAcceptEvent(*event)) {
      return window;
    }
    return aura::WindowTargeter::FindTargetForLocatedEvent(window, event);
  }

  const raw_ref<const Surface> surface_;
};

class LinuxWindow final : public Desktop,
                          public views::WidgetObserver,
                          public ui::EventHandler {
 public:
  LinuxWindow(Profile* profile, base::OnceClosure closed)
      : Desktop(profile), profile_(profile), closed_(std::move(closed)) {}

  ~LinuxWindow() override {
    if (widget_)
      widget_->CloseNow();
  }

  bool Show() override {
    PrepareWindow();
    widget_->Show();
    Update();
    return true;
  }

  bool IsPageAwaitingClose(content::WebContents* page) const {
    return IsPendingWindowCloseCheck(page) || IsPendingTabCloseCheck(page);
  }

 private:
  void PrepareWindow() {
    delegate_.SetTitle(IsRegularChild() ? u"Aven — New Window" : u"Aven");
    delegate_.SetHasWindowSizeControls(true);
    surface_ =
        delegate_.SetContentsView(std::make_unique<Surface>(*this, profile_));
    widget_ = std::make_unique<views::Widget>();
    views::Widget::InitParams params(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET);
    gfx::Size size(appearance::kInitialWindowWidth,
                   appearance::kInitialWindowHeight);
    restore_logical_size_ =
        !IsRegularChild() && !ui::OzonePlatform::GetInstance()
                                  ->GetPlatformProperties()
                                  .supports_global_screen_coordinates;
    if (restore_logical_size_) {
      if (auto saved = GetPrimaryWindowSize()) {
        const auto* screen = display::Screen::Get();
        const auto work_area =
            screen ? screen->GetPrimaryDisplay().work_area().size() : size;
        saved->SetToMin(work_area.IsEmpty() ? size : work_area);
        saved->SetToMax(surface_->GetMinimumSize());
        size = *saved;
      }
    }
    params.bounds = gfx::Rect(gfx::Point(100, 100), size);
    params.delegate = &delegate_;
    params.remove_standard_frame = true;
    if (views::Widget::IsWindowCompositingSupported() &&
        GetActiveSpaceBackdrop())
      params.opacity = views::Widget::InitParams::WindowOpacity::kTranslucent;
    widget_->Init(std::move(params));
    widget_->AddObserver(this);
    auto* native = widget_->GetNativeWindow();
    if (!static_cast<ui::EventTarget*>(native)->GetEventTargeter()) {
      sidebar_targeter_ = std::make_unique<aura::ScopedWindowTargeter>(
          native, std::make_unique<SidebarTargeter>(*surface_));
    }
    native->AddPreTargetHandler(this);
    surface_->UpdateSpaceBackdrop();
    if (IsRegularChild())
      surface_->UpdateSpacePicker();
    if (!IsRegularChild()) {
      SetChromeBeforeUnloadParentResolver(base::BindRepeating(
          [](base::WeakPtr<LinuxWindow> primary,
             content::WebContents* page) -> aura::Window* {
            if (!primary)
              return nullptr;
            auto* owner = static_cast<LinuxWindow*>(
                primary->FindPendingBeforeUnloadWindow(page));
            if (!owner || !owner->surface_ || !owner->widget_ ||
                owner->widget_->IsClosed() || !owner->widget_->IsVisible()) {
              return nullptr;
            }
            auto* native = owner->widget_->GetNativeWindow();
            return native && native->GetRootWindow() && native->IsVisible()
                       ? native
                       : nullptr;
          },
          weak_factory_.GetWeakPtr()));
    }
  }

  bool PrepareRegularTabHost() override {
    if (!widget_ && IsRegularChild())
      PrepareWindow();
    return surface_ && widget_ && !widget_->IsClosed() &&
           widget_->GetNativeView()->GetRootWindow() &&
           surface_->HasRegularTabHost();
  }

  void PresentPreparedRegularTab() override { widget_->Show(); }

  void FocusRegularTabWhenActive(content::WebContents* page) override {
    if (widget_->IsActive())
      surface_->FocusRegularTab(page);
    else
      regular_tab_to_focus_ = page->GetWeakPtr();
  }

  class Delegate final : public views::WidgetDelegate {
   public:
    explicit Delegate(LinuxWindow& window) : window_(window) {}
    bool OnCloseRequested(views::Widget::ClosedReason) override {
      if (window_->surface_)
        window_->surface_->DismissPageActions(false);
      if ((window_->surface_ && !window_->surface_->CloseSpaceEditor(false)) ||
          window_->HandleRegularChildOnPrimaryClose() ||
          !window_->RequestClose()) {
        return false;
      }
      window_->SaveApprovedWindowSize();
      return true;
    }
    std::unique_ptr<views::FrameView> CreateFrameView(
        views::Widget* widget) override {
      auto frame = std::make_unique<views::NativeFrameView>(widget);
      frame->set_non_client_hit_test_callback(base::BindRepeating(
          [](LinuxWindow* owner, views::NativeFrameView* frame,
             const gfx::Point& point) -> int {
            auto* widget = frame->GetWidget();
            if (!widget->IsMaximized() && !widget->IsFullscreen()) {
              const int edge = frame->GetHTComponentForFrame(
                  point, gfx::Insets(kTitleResizeInset), kTitleResizeInset, 12,
                  owner->delegate_.CanResize());
              if (edge != HTNOWHERE)
                return edge;
            }
            if (!owner->surface_)
              return HTNOWHERE;
            auto surface_point = point;
            views::View::ConvertPointToTarget(frame, owner->surface_,
                                              &surface_point);
            return owner->surface_->TitleHitTest(surface_point);
          },
          base::Unretained(&*window_), base::Unretained(frame.get())));
      return frame;
    }

   private:
    const raw_ref<LinuxWindow> window_;
  };

  void Update() override {
    if (surface_)
      surface_->Update();
  }

  void OpenCommandBar(bool new_tab) override {
    if (surface_)
      surface_->OpenCommandBar(new_tab);
  }

  void CloseWindow() override { widget_->Close(); }

  void ShowRegularWindowWarning(std::u16string title,
                                std::u16string message) override {
    regular_window_warning_ =
        std::make_pair(std::move(title), std::move(message));
    QueueRegularWindowWarning();
  }

  void ShowRegularTabCloseError(std::u16string message) override {
    message += u"\n\nThe tab is still open. Try closing it again.";
    ShowRegularWindowWarning(u"Could not close tab", std::move(message));
  }

  void QueueRegularWindowWarning() {
    if (!regular_window_warning_)
      return;
    // Wait for Chromium's beforeunload dialog to relinquish its native owner.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&LinuxWindow::PresentRegularWindowWarning,
                                  weak_factory_.GetWeakPtr()));
  }

  void PresentRegularWindowWarning() {
    if (!surface_ || !widget_->IsActive() || widget_->IsClosed() ||
        !regular_window_warning_) {
      return;
    }
    auto [title, message] = std::move(*regular_window_warning_);
    regular_window_warning_.reset();
    auto focus = std::make_unique<views::ViewTracker>();
    focus->SetView(widget_->GetFocusManager()->GetFocusedView());
    chrome::ShowWarningMessageBoxAsync(
        widget_->GetNativeWindow(), title, message,
        base::BindOnce(
            [](base::WeakPtr<LinuxWindow> owner,
               std::unique_ptr<views::ViewTracker> focus,
               chrome::MessageBoxResult) {
              if (!owner || !owner->surface_ || !owner->widget_->IsActive())
                return;
              if (auto* view = focus->view(); view && view->IsDrawn())
                view->RequestFocus();
              else
                owner->surface_->RestoreBrowsingFocus();
            },
            weak_factory_.GetWeakPtr(), std::move(focus)));
  }

  void ActivateRegularWindow() override {
    if (!surface_ || widget_->IsClosed())
      return;
    if (std::exchange(parked_, false)) {
      restore_parked_focus_ = true;
      surface_->SetParked(false);
      widget_->Show();
    }
    if (widget_->IsMinimized())
      widget_->Restore();
    widget_->Activate();
  }

  void ParkRegularWindow() override {
    if (!surface_ || widget_->IsClosed() || parked_)
      return;
    parked_ = true;
    restore_parked_focus_ = false;
    surface_->SetParked(true);
    widget_->Hide();
  }

  void RememberNormalSize(const gfx::Rect& bounds) {
    if (restore_logical_size_ && widget_->IsVisible() &&
        !widget_->IsMaximized() && !widget_->IsMinimized() &&
        !widget_->IsFullscreen() && !bounds.IsEmpty()) {
      normal_size_ = bounds.size();
    }
  }

  void SaveApprovedWindowSize() {
    if (IsRegularChild())
      return;
    RememberNormalSize(widget_->GetWindowBoundsInScreen());
    if (normal_size_)
      SavePrimaryWindowSize(*normal_size_);
  }

  bool SupportsCommandHistory() const override { return true; }

  bool SupportsSplitView() const override { return true; }

  bool ShowFind(bool focus) override {
    return surface_ && surface_->ShowFind(focus);
  }

  void HideFind() override {
    if (surface_)
      surface_->HideFind();
  }

  void UpdateFindCount(int total, int ordinal, bool final) override {
    if (surface_)
      surface_->UpdateFindCount(total, ordinal, final);
  }

  bool HandlePlatformShortcut(int key, bool shift) override {
    return surface_ && surface_->HandlePlatformShortcut(key, shift);
  }

  bool IsCommandBarOpen() const override {
    return surface_ && surface_->IsCommandBarOpen();
  }

  bool CanFocusAfterSpaceSwitch() const override {
    return surface_ && widget_->IsActive();
  }

  bool PrepareSpaceSwitch() override {
    if (surface_) {
      surface_->DismissTabRename();
      surface_->CancelSidebarDrag();
      surface_->DismissPageActions(false);
    }
    return !surface_ || surface_->CloseSpaceEditor(true);
  }

  void FocusEmptyPage() override {
    if (surface_)
      surface_->FocusEmptyPage();
  }

  void SpaceChanged() override {
    if (surface_) {
      surface_->AbandonSpaceEditor(false);
      surface_->ResetSidebarReveal();
      surface_->UpdateSpacePicker();
      surface_->UpdateSpaceBackdrop();
    }
  }

  void OnWidgetDestroying(views::Widget* widget) override {
    widget->GetNativeWindow()->RemovePreTargetHandler(this);
    sidebar_targeter_.reset();
    surface_->CancelSidebarDrag();
    surface_->StopSidebarTracking();
    widget->RemoveObserver(this);
    EndCommandBar();
    surface_ = nullptr;
    if (closed_) {
      // Releasing the last browser keepalive can synchronously close widgets.
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::move(closed_));
    }
  }

  void OnWidgetActivationChanged(views::Widget*, bool active) override {
    if (!surface_)
      return;
    if (active) {
      if (std::exchange(restore_parked_focus_, false))
        surface_->RestoreBrowsingFocus();
      if (auto page = std::exchange(regular_tab_to_focus_, {}))
        surface_->FocusRegularTab(page.get());
      surface_->RestoreInspectorFocus();
      QueueRegularWindowWarning();
    } else {
      surface_->DismissTabRename();
      surface_->DismissPageActions(false);
      surface_->CloseSpaceEditor(false);
      surface_->CancelSidebarDrag();
      surface_->ResetSidebarReveal();
    }
  }

  void OnWidgetShowStateChanged(views::Widget*) override {
    if (surface_)
      surface_->InvalidateLayout();
  }

  void OnWidgetBoundsChanged(views::Widget*, const gfx::Rect& bounds) override {
    RememberNormalSize(bounds);
  }

  void OnMouseEvent(ui::MouseEvent* event) override {
    if (!surface_ || !sidebar_targeter_)
      return;
    if (event->type() == ui::EventType::kMouseExited) {
      // The same Aura exit also precedes a move between child windows.
      // That move updates the corridor before the delayed hide can run.
      surface_->TrackSidebarPointer(std::nullopt, false);
      return;
    }
    if (event->type() != ui::EventType::kMouseEntered &&
        event->type() != ui::EventType::kMouseMoved &&
        event->type() != ui::EventType::kMousePressed &&
        event->type() != ui::EventType::kMouseReleased) {
      return;
    }
    auto* native = widget_->GetNativeWindow();
    auto point = event->root_location();
    aura::Window::ConvertPointToTarget(native->GetRootWindow(), native, &point);
    views::View::ConvertPointFromWidget(surface_, &point);
    const bool real_movement =
        (event->type() == ui::EventType::kMouseMoved ||
         event->type() == ui::EventType::kMouseEntered) &&
        !(event->flags() & ui::EF_IS_SYNTHESIZED);
    surface_->TrackSidebarPointer(point, real_movement);
  }

  void OnKeyEvent(ui::KeyEvent* event) override {
    if (surface_ && event->type() == ui::EventType::kKeyPressed &&
        event->key_code() == ui::VKEY_ESCAPE && surface_->CancelTabReorder()) {
      event->SetHandled();
      event->StopPropagation();
    }
  }

  raw_ptr<Profile> profile_;
  base::OnceClosure closed_;
  Delegate delegate_{*this};
  std::unique_ptr<views::Widget> widget_;
  raw_ptr<Surface> surface_ = nullptr;
  std::unique_ptr<aura::ScopedWindowTargeter> sidebar_targeter_;
  std::optional<std::pair<std::u16string, std::u16string>>
      regular_window_warning_;
  base::WeakPtr<content::WebContents> regular_tab_to_focus_;
  bool parked_ = false;
  bool restore_parked_focus_ = false;
  bool restore_logical_size_ = false;
  std::optional<gfx::Size> normal_size_;
  base::WeakPtrFactory<LinuxWindow> weak_factory_{this};
};

Surface::Surface(LinuxWindow& window, Profile* profile) : window_(window) {
  if (const auto preferences = window_->GetSidebarPreferences()) {
    if (!preferences->visible)
      store_.ToggleSidebar();
    if (preferences->right)
      store_.SetSidebarPosition(desktop::SidebarPosition::kRight);
  }
  auto button = [](views::View* parent, std::u16string text,
                   base::RepeatingClosure callback) {
    auto* view = parent->AddChildView(
        std::make_unique<views::MdTextButton>(std::move(callback), text));
    view->SetStyle(ui::ButtonStyle::kText);
    view->SetCornerRadius(8);
    return view;
  };
  auto command = [this](Command value) {
    return base::BindRepeating(&Desktop::Run, base::Unretained(&*window_),
                               value);
  };

  browsing_ = AddChildView(std::make_unique<views::View>());
  toolbar_ = browsing_->AddChildView(std::make_unique<views::View>());
  toolbar_->GetViewAccessibility().SetRole(ax::mojom::Role::kToolbar);
  toolbar_->GetViewAccessibility().SetName(u"Browser Toolbar");
  app_menu_ = toolbar_->AddChildView(std::make_unique<views::MenuButton>(
      base::BindRepeating(&Surface::ShowAppMenu, base::Unretained(this))));
  app_menu_->SetHorizontalAlignment(gfx::ALIGN_CENTER);
  app_menu_->SetFocusBehavior(FocusBehavior::ALWAYS);
  app_menu_->GetViewAccessibility().SetName(u"Aven Menu");
  app_menu_->GetViewAccessibility().SetHasPopup(ax::mojom::HasPopup::kMenu);
  app_menu_->GetViewAccessibility().SetIsCollapsed();
  app_menu_->SetTooltipText(u"Aven Menu");

  sidebar_ = browsing_->AddChildView(std::make_unique<views::View>());
  sidebar_->SetPaintToLayer();
  sidebar_->SetBackground(views::CreateSolidBackground(ui::kColorSysSurface));
  sidebar_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  sidebar_->GetViewAccessibility().SetName(u"Sidebar");

  toggle_sidebar_ =
      button(toolbar_, u"▥",
             base::BindRepeating(
                 [](Surface* surface) {
                   surface->HandlePlatformShortcut(ui::VKEY_S, false);
                 },
                 base::Unretained(this)));
  toggle_sidebar_->GetViewAccessibility().SetName(u"Show or Hide Sidebar");
  toggle_sidebar_->SetTooltipText(u"Show or Hide Sidebar (Ctrl+S)");

  back_ = button(toolbar_, u"←", command(Command::kBack));
  back_->GetViewAccessibility().SetName(u"Back");
  back_->SetTooltipText(u"Back");
  forward_ = button(toolbar_, u"→", command(Command::kForward));
  forward_->GetViewAccessibility().SetName(u"Forward");
  forward_->SetTooltipText(u"Forward");
  reload_ = button(toolbar_, u"↻", command(Command::kReload));
  address_ =
      button(toolbar_, u"Search or Enter URL…", command(Command::kLocation));
  address_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  address_->SetElideBehavior(gfx::ELIDE_MIDDLE);
  address_->SetBackground(views::CreateRoundedRectBackground(
      ui::kColorSysSurfaceVariant, appearance::kAddressCornerRadius));
  address_->SetTooltipText(u"Open Location (Ctrl+L)");
  page_actions_button_ = toolbar_->AddChildView(
      std::make_unique<views::ImageButton>(base::BindRepeating(
          &Surface::OpenPageActions, base::Unretained(this))));
  page_actions_button_->SetImageHorizontalAlignment(
      views::ImageButton::ALIGN_CENTER);
  page_actions_button_->SetImageVerticalAlignment(
      views::ImageButton::ALIGN_MIDDLE);
  page_actions_button_->SetFocusBehavior(FocusBehavior::ALWAYS);
  page_actions_button_->GetViewAccessibility().SetName(u"Page Actions");
  page_actions_button_->GetViewAccessibility().SetHasPopup(
      ax::mojom::HasPopup::kDialog);
  page_actions_button_->GetViewAccessibility().SetIsCollapsed();
  page_actions_button_->SetTooltipText(u"Page Actions");
  views::InstallRoundRectHighlightPathGenerator(page_actions_button_,
                                                gfx::Insets(), 8);
  views::InkDrop::Get(page_actions_button_)
      ->SetMode(views::InkDropHost::InkDropMode::ON);
  views::InkDrop::Get(page_actions_button_)
      ->SetBaseColor(ui::kColorSysOnSurfaceSubtle);
  minimize_ =
      button(toolbar_, u"−",
             base::BindRepeating(
                 [](Surface* surface) { surface->GetWidget()->Minimize(); },
                 base::Unretained(this)));
  minimize_->GetViewAccessibility().SetName(u"Minimize");
  minimize_->SetTooltipText(u"Minimize");
  maximize_ = button(toolbar_, u"□",
                     base::BindRepeating(
                         [](Surface* surface) {
                           auto* widget = surface->GetWidget();
                           if (widget->IsMaximized())
                             widget->Restore();
                           else
                             widget->Maximize();
                         },
                         base::Unretained(this)));
  close_ = button(toolbar_, u"×",
                  base::BindRepeating(
                      [](Surface* surface) { surface->GetWidget()->Close(); },
                      base::Unretained(this)));
  close_->GetViewAccessibility().SetName(u"Close Window");
  close_->SetTooltipText(u"Close Window");
  for (auto* icon :
       {toggle_sidebar_.get(), back_.get(), forward_.get(), reload_.get(),
        minimize_.get(), maximize_.get(), close_.get()}) {
    icon->SetCustomPadding(gfx::Insets::VH(0, 2));
    icon->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
    icon->SetEnabledTextColors(ui::kColorSysOnSurface);
    icon->SetTextColor(views::Button::STATE_DISABLED,
                       ui::kColorSysStateDisabled);
  }

  scroll_ = sidebar_->AddChildView(std::make_unique<views::ScrollView>(
      views::ScrollView::ScrollWithLayers::kEnabled));
  scroll_->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  scroll_->SetUseContentsPreferredSize(true);
  rows_ = scroll_->SetContents(std::make_unique<views::View>());
  rows_->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(), 2));
  sidebar_status_ = sidebar_->AddChildView(std::make_unique<views::Label>());
  sidebar_status_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  sidebar_status_->SetMultiLine(true);
  sidebar_status_->SetVisible(false);
  essentials_ = rows_->AddChildView(std::make_unique<EssentialsGrid>());
  essentials_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  essentials_->GetViewAccessibility().SetName(u"Essentials");
  essentials_->SetVisible(false);
  pins_header_ = button(rows_, u"", base::RepeatingClosure());
  pins_header_->SetPreferredSize(gfx::Size(1, kPinSectionHeaderHeight));
  pins_header_->SetVisible(false);
  pins_divider_ = rows_->AddChildView(std::make_unique<views::View>());
  pins_divider_->SetPreferredSize(gfx::Size(1, 1));
  pins_divider_->SetBackground(
      views::CreateSolidBackground(ui::kColorSysNeutralOutline));
  pins_divider_->GetViewAccessibility().SetIsIgnored(true);
  pins_divider_->SetCanProcessEventsWithinSubtree(false);
  pins_divider_->SetVisible(false);
  new_tab_button_ = button(rows_, u"New Tab", command(Command::kNewTab));
  new_tab_button_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  new_tab_button_->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
  ConfigureSidebarButton(new_tab_button_, ui::kColorSysOnSurface);
  space_picker_ = sidebar_->AddChildView(std::make_unique<views::Combobox>());
  space_picker_->SetTooltipTextAndAccessibleName(u"Switch Space");
  space_picker_->SetForegroundColorId(ui::kColorSysOnSurface);
  space_picker_->SetVisible(false);
  space_picker_->SetMenuSelectionAtCallback(base::BindRepeating(
      [](Surface* surface, size_t index) {
        surface->PickSpace(index);
        return true;
      },
      base::Unretained(this)));
  space_picker_->SetCallback(base::BindRepeating(
      [](Surface* surface) {
        const auto index = surface->space_picker_->GetSelectedIndex();
        surface->space_picker_->SetSelectedIndex(surface->selected_space_);
        if (index)
          surface->PickSpace(*index);
      },
      base::Unretained(this)));
  edit_space_button_ = button(
      sidebar_, u"Edit Space",
      base::BindRepeating(&Surface::OpenSpaceEditor, base::Unretained(this)));
  ConfigureSidebarButton(edit_space_button_, ui::kColorSysOnSurface);
  edit_space_button_->SetCustomPadding(gfx::Insets::VH(0, 3));
  edit_space_button_->SetFocusBehavior(FocusBehavior::ALWAYS);
  edit_space_button_->SetVisible(false);
  for (auto& pane : panes_) {
    pane.frame = browsing_->AddChildView(std::make_unique<views::View>());
    pane.frame->SetPaintToLayer();
    pane.frame->layer()->SetFillsBoundsOpaquely(false);
    pane.frame->SetVisible(false);
    pane.web =
        pane.frame->AddChildView(std::make_unique<views::WebView>(profile));
    pane.web->SetPaintToLayer();
    pane.web->layer()->SetFillsBoundsOpaquely(false);
    pane.focus = pane.web->AddWebContentsFocusedCallback(base::BindRepeating(
        &Surface::OnPaneFocused, weak_factory_.GetWeakPtr()));
  }
  divider_ = browsing_->AddChildView(std::make_unique<SidebarDivider>(
      base::BindRepeating(&Surface::ResizeSidebar, base::Unretained(this))));
  empty_ =
      button(browsing_, u"Search or Enter URL…", command(Command::kNewTab));
  browsing_->SetBackground(
      views::CreateSolidBackground(ui::kColorWindowBackground));

  find_bar_ = browsing_->AddChildView(std::make_unique<views::View>());
  find_bar_->SetPaintToLayer();
  find_bar_->layer()->SetFillsBoundsOpaquely(false);
  find_bar_->SetBackground(
      views::CreateRoundedRectBackground(ui::kColorBubbleBackground, 12));
  find_bar_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  find_bar_->GetViewAccessibility().SetName(u"Find in page");
  auto* find_layout =
      find_bar_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal, gfx::Insets::VH(8, 12),
          6));
  find_layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kCenter);
  find_input_ = find_bar_->AddChildView(std::make_unique<views::Textfield>());
  find_input_->SetController(this);
  find_input_->SetPlaceholderText(u"Find in page");
  find_input_->GetViewAccessibility().SetName(u"Find in page");
  find_layout->SetFlexForView(find_input_, 1);
  find_count_ = find_bar_->AddChildView(std::make_unique<views::Label>());
  find_count_->SetEnabledColor(ui::kColorLabelForegroundSecondary);
  find_previous_ = button(
      find_bar_, u"⌃",
      base::BindRepeating(&Surface::Find, base::Unretained(this), false, true));
  find_next_ = button(
      find_bar_, u"⌄",
      base::BindRepeating(&Surface::Find, base::Unretained(this), true, true));
  auto* close_find =
      button(find_bar_, u"×",
             base::BindRepeating(
                 [](Surface* surface) { surface->window_->DismissFind(true); },
                 base::Unretained(this)));
  for (auto [control, label] :
       {std::pair{find_previous_.get(), u"Find Previous"},
        std::pair{find_next_.get(), u"Find Next"},
        std::pair{close_find, u"Close Find"}}) {
    control->GetViewAccessibility().SetName(label);
    control->SetTooltipText(label);
    control->SetPreferredSize(gfx::Size(24, 24));
    control->SetCustomPadding(gfx::Insets::VH(0, 2));
  }
  find_bar_->SetVisible(false);
  browsing_->ReorderChildView(sidebar_, browsing_->children().size() - 1);

  tab_reorder_layer_ = AddChildView(std::make_unique<views::View>());
  tab_reorder_layer_->SetPaintToLayer();
  tab_reorder_layer_->layer()->SetFillsBoundsOpaquely(false);
  tab_reorder_layer_->layer()->SetMasksToBounds(true);
  tab_reorder_layer_->GetViewAccessibility().SetIsIgnored(true);
  tab_reorder_layer_->GetViewAccessibility().SetIsLeaf(true);
  tab_reorder_layer_->SetCanProcessEventsWithinSubtree(false);
  tab_reorder_layer_->SetVisible(false);
  tab_reorder_preview_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::Label>());
  tab_reorder_preview_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  tab_reorder_preview_->SetElideBehavior(gfx::ELIDE_TAIL);
  tab_reorder_preview_->SetBorder(
      views::CreateEmptyBorder(gfx::Insets::VH(0, 8)));
  tab_reorder_preview_->SetSubpixelRenderingEnabled(false);
  tab_reorder_preview_->SetAutoColorReadabilityEnabled(false);
  tab_reorder_preview_->SetEnabledColor(ui::kColorSysOnTonalContainer);
  tab_reorder_preview_->SetBackground(views::CreateRoundedRectBackground(
      ui::kColorSysTonalContainer, appearance::kTabRowCornerRadius));
  tab_reorder_line_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::View>());
  tab_reorder_line_->SetBackground(
      views::CreateSolidBackground(ui::kColorSysPrimary));

  // Keep these layered siblings above browsing_'s embedded Aura WebView.
  scrim_ = AddChildView(std::make_unique<Scrim>(
      base::BindRepeating(&Surface::Dismiss, base::Unretained(this), true)));
  page_actions_scrim_ = AddChildView(
      std::make_unique<Scrim>(base::BindRepeating(&Surface::DismissPageActions,
                                                  base::Unretained(this), true),
                              /*opacity=*/0));
  page_actions_scrim_->SetVisible(false);
  page_actions_panel_ = AddChildView(std::make_unique<views::View>());
  page_actions_panel_->SetPaintToLayer();
  page_actions_panel_->layer()->SetFillsBoundsOpaquely(false);
  page_actions_panel_->SetBackground(views::CreateRoundedRectBackground(
      ui::kColorSysSurface, appearance::kPageCornerRadius));
  page_actions_panel_->SetBorder(views::CreateRoundedRectBorder(
      1, appearance::kPageCornerRadius, ui::kColorSysNeutralOutline));
  page_actions_panel_->GetViewAccessibility().SetRole(ax::mojom::Role::kDialog);
  page_actions_panel_->GetViewAccessibility().SetName(u"Page Actions");
  page_actions_panel_->SetFocusBehavior(FocusBehavior::ALWAYS);
  auto* page_actions_layout =
      page_actions_panel_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical,
          gfx::Insets(kPageActionsInset), 6));
  page_actions_layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kStretch);
  page_actions_origin_ =
      page_actions_panel_->AddChildView(std::make_unique<views::Label>());
  page_actions_origin_->SetFocusBehavior(FocusBehavior::ACCESSIBLE_ONLY);
  page_actions_origin_->SetSubpixelRenderingEnabled(false);
  page_actions_origin_->SetAutoColorReadabilityEnabled(false);
  page_actions_origin_->SetEnabledColor(ui::kColorSysOnSurface);
  page_actions_origin_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  page_actions_origin_->SetElideBehavior(gfx::ELIDE_MIDDLE);
  inspector_button_ = button(
      page_actions_panel_, u"Developer Tools",
      base::BindRepeating(&Surface::OpenInspector, base::Unretained(this)));
  inspector_button_->SetTextSubpixelRenderingEnabled(false);
  inspector_button_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  page_actions_panel_->SetVisible(false);
  space_editor_scrim_ = AddChildView(std::make_unique<Scrim>(
      base::BindRepeating(
          [](Surface* surface) { surface->CloseSpaceEditor(true); },
          base::Unretained(this)),
      /*opacity=*/0));
  space_editor_scrim_->SetVisible(false);
  panel_ = AddChildView(std::make_unique<views::View>());
  panel_->SetPaintToLayer();
  panel_->layer()->SetFillsBoundsOpaquely(false);
  panel_->SetBackground(views::CreateRoundedRectBackground(
      ui::kColorBubbleBackground, appearance::kCommandBarCornerRadius));
  panel_->GetViewAccessibility().SetRole(ax::mojom::Role::kDialog);
  panel_->GetViewAccessibility().SetName(u"Command bar");
  input_ = panel_->AddChildView(std::make_unique<views::Textfield>());
  input_->SetController(this);
  input_->SetPlaceholderText(u"Search or Enter URL…");
  input_->GetViewAccessibility().SetName(u"Search or Enter URL");
  result_ = button(panel_, u"Enter a web address or search.",
                   base::BindRepeating(&Surface::Submit, base::Unretained(this),
                                       std::optional<size_t>(), false));
  result_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  result_->SetStyle(ui::ButtonStyle::kTonal);
  command_provider_ = panel_->AddChildView(std::make_unique<views::Label>());
  command_provider_->SetEnabledColor(ui::kColorLabelForegroundSecondary);
  command_provider_->SetElideBehavior(gfx::ELIDE_TAIL);
  command_provider_->SetVisible(false);
  command_scroll_ = panel_->AddChildView(std::make_unique<views::ScrollView>(
      views::ScrollView::ScrollWithLayers::kEnabled));
  command_scroll_->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  command_scroll_->SetUseContentsPreferredSize(true);
  command_rows_ = command_scroll_->SetContents(std::make_unique<views::View>());
  auto* command_layout =
      command_rows_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical, gfx::Insets(),
          appearance::kCommandBarRowSpacing));
  command_layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kStretch);
  command_scroll_->SetVisible(false);
  panel_->SetVisible(false);
  scrim_->SetVisible(false);

  for (auto key : {ui::VKEY_T, ui::VKEY_L, ui::VKEY_W, ui::VKEY_R})
    AddAccelerator(ui::Accelerator(key, ui::EF_CONTROL_DOWN));
  if (window_->CanOpenRegularWindow())
    AddAccelerator(ui::Accelerator(ui::VKEY_N, ui::EF_CONTROL_DOWN));
  AddAccelerator(ui::Accelerator(ui::VKEY_F12, ui::EF_NONE));
  AddAccelerator(ui::Accelerator(ui::VKEY_F, ui::EF_CONTROL_DOWN));
  AddAccelerator(ui::Accelerator(ui::VKEY_G, ui::EF_CONTROL_DOWN));
  AddAccelerator(
      ui::Accelerator(ui::VKEY_G, ui::EF_CONTROL_DOWN | ui::EF_SHIFT_DOWN));
  AddAccelerator(ui::Accelerator(ui::VKEY_ESCAPE, ui::EF_NONE));
  AddAccelerator(ui::Accelerator(ui::VKEY_S, ui::EF_CONTROL_DOWN));
  AddAccelerator(
      ui::Accelerator(ui::VKEY_S, ui::EF_CONTROL_DOWN | ui::EF_SHIFT_DOWN));
  for (int key = ui::VKEY_1; key <= ui::VKEY_9; ++key)
    AddAccelerator(
        ui::Accelerator(static_cast<ui::KeyboardCode>(key), ui::EF_ALT_DOWN));
  for (auto key : {ui::VKEY_LEFT, ui::VKEY_RIGHT}) {
    AddAccelerator(ui::Accelerator(key, ui::EF_CONTROL_DOWN | ui::EF_ALT_DOWN));
  }
}

Surface::~Surface() {
  if (space_editor_)
    RemoveChildViewT(space_editor_.ExtractAsDangling());
}

void Surface::UpdateSpacePicker() {
  auto spaces = window_->Spaces();
  const bool changed = !std::ranges::equal(
      spaces_, spaces, [](const auto& first, const auto& second) {
        return first.id == second.id && first.title == second.title;
      });
  spaces_ = std::move(spaces);
  selected_space_.reset();
  for (size_t index = 0; index < spaces_.size(); ++index) {
    if (spaces_[index].selected)
      selected_space_ = index;
  }
  if (changed) {
    std::vector<ui::SimpleComboboxModel::Item> entries;
    for (const auto& space : spaces_)
      entries.emplace_back(space.title);
    space_picker_->SetOwnedModel(
        std::make_unique<ui::SimpleComboboxModel>(std::move(entries)));
  }
  space_picker_->SetSelectedIndex(selected_space_);
  space_picker_->SetVisible(!spaces_.empty());
  edit_space_button_->SetVisible(window_->GetActiveSpaceEdit().has_value());
  InvalidateLayout();
}

void Surface::OnThemeChanged() {
  views::View::OnThemeChanged();
  if (const auto* colors = GetColorProvider()) {
    app_menu_->SetImageModel(
        views::Button::STATE_NORMAL,
        MenuMark(colors->GetColor(ui::kColorSysOnSurface)));
    page_actions_button_->SetImageModel(
        views::Button::STATE_NORMAL,
        PageActionsIcon(colors->GetColor(ui::kColorSysOnSurface)));
    page_actions_button_->SetImageModel(
        views::Button::STATE_DISABLED,
        PageActionsIcon(colors->GetColor(ui::kColorSysStateDisabled)));
    SetSidebarForeground(inspector_button_, ui::kColorSysOnSurface);
    inspector_button_->SetBgColorOverrideDeprecated(
        KeepNativeBackdrop(this) ? std::nullopt
                                 : std::optional(SK_ColorTRANSPARENT));
    UpdateSidebarPaint(/*theme_changed=*/true);
  }
}

void Surface::ShowAppMenu(const ui::Event& event) {
  if (HasModalOverlay() || (app_menu_runner_ && app_menu_runner_->IsRunning()))
    return;

  CancelTabReorder();
  app_menu_runner_.reset();
  app_menu_model_.Clear();
  menu_spaces_.Clear();
  menu_tabs_.Clear();
  menu_destinations_.clear();
  app_menu_model_.AddItem(kMenuNewTab, u"New Tab");
  if (window_->CanOpenRegularWindow())
    app_menu_model_.AddItem(kMenuNewWindow, u"New Window");
  const auto spaces = window_->Spaces();
  const auto tabs = window_->tabs();
  const auto add = [&](ui::SimpleMenuModel& menu, std::u16string title,
                       bool selected, base::RepeatingClosure action) {
    const int command = kFirstMenuDestination + menu_destinations_.size();
    menu_destinations_.push_back({selected, std::move(action)});
    menu.AddCheckItem(command, title);
  };
  if (!spaces.empty() || !tabs.empty())
    app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
  if (!spaces.empty()) {
    for (const auto& space : spaces) {
      add(menu_spaces_, space.title, space.selected,
          base::BindRepeating(&Desktop::SelectSpace,
                              base::Unretained(&*window_), space.id, true));
    }
    app_menu_model_.AddSubMenu(kMenuSpaces, u"Spaces", &menu_spaces_);
  }
  if (!tabs.empty()) {
    for (const auto& page : tabs) {
      std::u16string title = page->GetTitle();
      if (title.empty())
        title = base::UTF8ToUTF16(page->GetVisibleURL().host());
      add(menu_tabs_, title.empty() ? u"New Tab" : std::move(title),
          page == window_->active(),
          base::BindRepeating(&Desktop::SelectSidebarPage,
                              base::Unretained(&*window_), page->GetWeakPtr()));
    }
    app_menu_model_.AddSubMenu(kMenuTabs, u"Tabs", &menu_tabs_);
  }
  app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
  app_menu_model_.AddItem(kMenuCloseWindow, u"Close Window");
  app_menu_runner_ = std::make_unique<views::MenuRunner>(
      &app_menu_model_, views::MenuRunner::HAS_MNEMONICS,
      base::BindRepeating(&Surface::OnAppMenuClosed,
                          weak_factory_.GetWeakPtr()));
  app_menu_focus_.SetView(GetFocusManager()->GetFocusedView());
  app_menu_dispatched_ = false;
  app_menu_->GetViewAccessibility().SetIsExpanded();
  app_menu_runner_->RunMenuAt(
      GetWidget(), app_menu_->button_controller(),
      app_menu_->GetBoundsInScreen(), views::MenuAnchorPosition::kTopLeft,
      event.IsKeyEvent() ? ui::mojom::MenuSourceType::kKeyboard
                         : ui::mojom::MenuSourceType::kMouse);
}

void Surface::OnAppMenuClosed() {
  app_menu_->GetViewAccessibility().SetIsCollapsed();
  // Chromium reports menu selection after closure on some native paths.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Surface> surface) {
                       if (!surface || surface->app_menu_runner_->IsRunning())
                         return;
                       auto* previous = surface->app_menu_focus_.view();
                       surface->app_menu_focus_.SetView(nullptr);
                       if (!surface->app_menu_dispatched_ && previous &&
                           surface->GetWidget()->IsActive() &&
                           previous->IsDrawn() && previous->GetEnabled()) {
                         previous->RequestFocus();
                       }
                     },
                     weak_factory_.GetWeakPtr()));
}

void Surface::ExecuteCommand(int command_id, int event_flags) {
  if (command_id == kMenuRenameTab) {
    if (IsCommandIdEnabled(command_id)) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Surface::BeginTabRename, weak_factory_.GetWeakPtr(),
                         *tab_edit_menu_target_));
    }
    return;
  }
  if (command_id == kMenuShowTabInNewWindow) {
    if (tab_window_menu_target_) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(
              [](base::WeakPtr<Surface> surface, PageActionTarget target) {
                if (surface && !surface->HasModalOverlay() &&
                    surface->MatchesPageActionTarget(target)) {
                  surface->window_->ShowTabInNewWindow(target.page.get());
                }
              },
              weak_factory_.GetWeakPtr(), *tab_window_menu_target_));
    }
    return;
  }
  if (command_id == kMenuMoveTabUp || command_id == kMenuMoveTabDown) {
    auto target = NeighborForReorder(tab_reorder_menu_source_.get(),
                                     command_id == kMenuMoveTabDown);
    if (target) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Surface::CommitTabReorder, weak_factory_.GetWeakPtr(),
                         tab_reorder_menu_space_, tab_reorder_menu_source_,
                         *target, true));
    }
    return;
  }
  if (command_id == kMenuPinTab || command_id == kMenuRemovePin) {
    if (IsCommandIdEnabled(command_id)) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Surface::CommitTabPin, weak_factory_.GetWeakPtr(),
                         *tab_edit_menu_target_));
    }
    return;
  }
  base::RepeatingClosure action;
  if (command_id == kMenuNewTab) {
    action = base::BindRepeating(&Desktop::Run, base::Unretained(&*window_),
                                 Command::kNewTab);
  } else if (command_id == kMenuNewWindow) {
    action = base::BindRepeating(&Desktop::OpenRegularWindow,
                                 base::Unretained(&*window_));
  } else if (command_id == kMenuCloseWindow) {
    action = base::BindRepeating(
        [](Surface* surface) { surface->GetWidget()->Close(); },
        base::Unretained(this));
  } else if (command_id >= kFirstMenuDestination &&
             static_cast<size_t>(command_id - kFirstMenuDestination) <
                 menu_destinations_.size()) {
    action = menu_destinations_[command_id - kFirstMenuDestination].action;
  }
  if (action) {
    app_menu_dispatched_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Surface> owner, base::RepeatingClosure action) {
              if (owner)
                action.Run();
            },
            weak_factory_.GetWeakPtr(), std::move(action)));
  }
}

bool Surface::IsCommandIdEnabled(int command_id) const {
  if (command_id == kMenuNewWindow)
    return window_->CanOpenRegularWindow();
  if (command_id == kMenuShowTabInNewWindow)
    return tab_window_menu_target_ &&
           window_->CanShowTabInNewWindow(tab_window_menu_target_->page.get());
  if (command_id == kMenuRenameTab) {
    return tab_edit_menu_target_ &&
           MatchesTabRenameTarget(*tab_edit_menu_target_);
  }
  if (command_id == kMenuPinTab || command_id == kMenuRemovePin) {
    return tab_edit_menu_target_ &&
           ((command_id == kMenuPinTab) ==
            (tab_edit_menu_target_->kind == SidebarEntry::Kind::kTab)) &&
           window_->CanChangeSidebarPin(tab_edit_menu_target_->page.get());
  }
  return (command_id != kMenuMoveTabUp && command_id != kMenuMoveTabDown) ||
         NeighborForReorder(tab_reorder_menu_source_.get(),
                            command_id == kMenuMoveTabDown)
             .has_value();
}

bool Surface::IsCommandIdChecked(int command_id) const {
  return command_id >= kFirstMenuDestination &&
         static_cast<size_t>(command_id - kFirstMenuDestination) <
             menu_destinations_.size() &&
         menu_destinations_[command_id - kFirstMenuDestination].selected;
}

bool Surface::GetAcceleratorForCommandId(int command_id,
                                         ui::Accelerator* accelerator) const {
  if (command_id != kMenuNewTab && command_id != kMenuNewWindow)
    return false;
  *accelerator = ui::Accelerator(
      command_id == kMenuNewTab ? ui::VKEY_T : ui::VKEY_N, ui::EF_CONTROL_DOWN);
  return true;
}

void Surface::UpdateSpaceBackdrop() {
  auto style = space_editor_draft_ ? space_editor_draft_->backdrop
                                   : window_->GetActiveSpaceBackdrop();
  sidebar_->layer()->SetFillsBoundsOpaquely(!style);
  if (!style) {
    browsing_->SetBackground(
        views::CreateSolidBackground(ui::kColorWindowBackground));
    sidebar_->SetBackground(views::CreateSolidBackground(ui::kColorSysSurface));
    GetWidget()->SetColorModeOverride(std::nullopt);
    scroll_->SetBackgroundColor(ui::kColorDialogBackground);
    return;
  }

  sidebar_->SetBackground(
      std::make_unique<SpaceSidebarBackground>(style->dark));
  // shortcut: give regular children a solid base until Ozone supplies blur.
  browsing_->SetBackground(std::make_unique<SpaceBackground>(
      std::move(*style), window_->IsRegularChild()));
  scroll_->SetBackgroundColor(std::nullopt);
}

void Surface::PickSpace(size_t index) {
  if (index >= spaces_.size())
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Surface> surface, std::string id) {
                       if (surface)
                         surface->window_->SelectSpace(std::move(id), true);
                     },
                     weak_factory_.GetWeakPtr(), spaces_[index].id));
}

void Surface::FocusEmptyPage() {
  empty_->RequestFocus();
}

void Surface::UpdatePanes(const SplitGroup* split) {
  auto* active = window_->active();
  split_layout_ = split ? std::optional(split->layout) : std::nullopt;
  const auto page_for = [&](size_t index) -> content::WebContents* {
    if (split)
      return index < split->pages.size() ? split->pages[index].get() : nullptr;
    return index == 0 ? active : nullptr;
  };
  bool changed = false;
  for (size_t index = 0; index < panes_.size(); ++index)
    changed |= panes_[index].web->web_contents() != page_for(index);
  if (changed)
    page_event_blockers_.clear();
  // Detach first so a page moving between slots has only one native host.
  for (size_t index = 0; index < panes_.size(); ++index) {
    auto* web = panes_[index].web.get();
    if (web->web_contents() != page_for(index))
      web->SetWebContents(nullptr);
  }
  page_ = nullptr;
  for (size_t index = 0; index < panes_.size(); ++index) {
    auto& pane = panes_[index];
    auto* contents = page_for(index);
    if (pane.web->web_contents() != contents)
      pane.web->SetWebContents(contents);
    pane.frame->SetVisible(contents != nullptr);
    const bool selected = contents && contents == active;
    if (selected)
      page_ = pane.web;
    const bool outline = split && selected;
    if (outline && !pane.frame->GetBorder()) {
      pane.frame->SetBorder(views::CreateRoundedRectBorder(
          kSplitOutline, appearance::kPageCornerRadius, ui::kColorSysPrimary));
    } else if (!outline && pane.frame->GetBorder()) {
      pane.frame->SetBorder(nullptr);
    }
  }
  if (changed && HasModalOverlay())
    BlockPageEvents();
}

void Surface::OnPaneFocused(views::WebView* view) {
  if (!view->web_contents() || !split_layout_ || HasModalOverlay())
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Surface::ConfirmPaneFocus, weak_factory_.GetWeakPtr(),
                     view->web_contents()->GetWeakPtr()));
}

void Surface::ConfirmPaneFocus(base::WeakPtr<content::WebContents> page) {
  auto* widget = GetWidget();
  if (!page || !split_layout_ || HasModalOverlay() || !widget ||
      !widget->IsActive())
    return;
  auto* focus_manager = widget->GetFocusManager();
  if (!focus_manager)
    return;
  auto* focused = focus_manager->GetFocusedView();
  for (const auto& pane : panes_) {
    if (pane.web == focused && pane.frame->IsDrawn() &&
        pane.web->web_contents() == page.get()) {
      window_->SelectFocusedPane(page.get());
      return;
    }
  }
}

void Surface::Update() {
  auto* active = window_->active();
  if (page_action_target_ && page_action_target_->page.get() != active)
    DismissPageActions(false);
  if (inspector_target_ && inspector_target_->page.get() != active) {
    inspector_target_.reset();
    Observe(nullptr);
  }
  bool complete_split_projection = false;
  const auto groups = window_->GetSplitGroups(&complete_split_projection);
  const auto split = std::ranges::find(groups, active, &SplitGroup::selected);
  UpdatePanes(active && split != groups.end() ? &*split : nullptr);
  if (page_action_target_ && !MatchesPageActionTarget(*page_action_target_))
    DismissPageActions(false);
  page_actions_button_->SetEnabled(CurrentPageActionTarget().has_value());
  empty_->SetVisible(!active);
  const GURL url = active ? active->GetVisibleURL() : GURL();
  address_->SetText(url.has_host() ? base::UTF8ToUTF16(url.host())
                                   : u"Search or Enter URL…");
  if (url.SchemeIs("http"))
    address_->SetText(u"Not secure  ·  " + base::UTF8ToUTF16(url.host()));
  back_->SetEnabled(active && active->GetController().CanGoBack());
  forward_->SetEnabled(active && active->GetController().CanGoForward());
  reload_->SetEnabled(active);
  const bool loading = active && active->IsLoading();
  reload_->SetText(loading ? u"×" : u"↻");
  reload_->GetViewAccessibility().SetName(loading ? u"Stop Loading"
                                                  : u"Reload");
  reload_->SetTooltipText(loading ? u"Stop Loading" : u"Reload");

  UpdateSidebar(groups, complete_split_projection);
  InvalidateLayout();
}

void Surface::UpdateSidebar(const std::vector<SplitGroup>& groups,
                            bool complete_split_projection) {
  std::map<content::WebContents*, const SplitGroup*> member_groups;
  for (const auto& group : groups) {
    for (auto pane : group.pages)
      member_groups.emplace(pane.get(), &group);
  }
  const auto tabs = window_->tabs();
  auto* active = window_->active();
  auto* focus = GetFocusManager();
  auto* focused = focus ? focus->GetFocusedView() : nullptr;
  const bool restore_sidebar_focus = focused && rows_->Contains(focused);
  const auto sidebar = window_->Sidebar();
  if (sidebar_space_ != sidebar.space_id) {
    sidebar_space_ = sidebar.space_id;
    ++tab_context_menu_generation_;
    tab_edit_menu_target_.reset();
    tab_pin_previous_focus_.SetView(nullptr);
    sidebar_status_->SetVisible(false);
  }
  UpdateEssentials(sidebar.essentials);
  using Kind = SidebarEntry::Kind;
  const bool child = window_->IsRegularChild();
  const bool ordered =
      complete_split_projection && !sidebar.space_id.empty() &&
      std::ranges::find(sidebar.entries, Kind::kNewTab, &SidebarEntry::kind) !=
          sidebar.entries.end() &&
      std::ranges::all_of(sidebar.entries,
                          [child](const auto& row) {
                            return !row.IsTab() || row.page ||
                                   row.in_other_window || child;
                          }) &&
      std::ranges::all_of(groups, [&](const auto& group) {
        return std::ranges::any_of(sidebar.entries, [&](const auto& row) {
          return row.kind == Kind::kTab && row.page.get() == group.anchor;
        });
      });
  if (tab_rename_) {
    const auto& target = tab_rename_->target;
    if (!ordered || !MatchesTabRenameTarget(target) ||
        member_groups.contains(target.page.get()) ||
        std::ranges::none_of(sidebar.entries, [&](const auto& entry) {
          return entry.page.get() == target.page.get() &&
                 entry.kind == target.kind;
        })) {
      DismissTabRename();
    }
  }
  const bool all_tab_rows_local = std::ranges::none_of(
      sidebar.entries,
      [](const auto& row) { return row.IsTab() && !row.page; });
  const auto reorder_space = ordered && !child && all_tab_rows_local
                                 ? sidebar.space_id
                                 : std::string();
  if (tab_reorder_space_ != reorder_space) {
    CancelTabReorder();
    tab_reorder_space_ = reorder_space;
    sidebar_status_->SetVisible(false);
  }
  auto existing = std::move(tab_rows_);
  auto existing_folders = std::move(folder_rows_);
  auto existing_unavailable = std::move(unavailable_rows_);
  tab_rows_.clear();
  folder_rows_.clear();
  unavailable_rows_.clear();
  tab_rows_.reserve(tabs.size());
  size_t position =
      1;  // The Essentials grid stays at the start of the viewport.
  const auto append_unavailable = [&](const SidebarEntry& entry) {
    auto previous = existing_unavailable.extract(entry.id);
    auto* row =
        previous.empty()
            ? rows_->AddChildView(std::make_unique<views::MdTextButton>())
            : previous.mapped().get();
    unavailable_rows_.emplace(entry.id, row);
    const auto label = UnavailableTabLabel(entry.title, entry.in_other_window);
    row->SetText(label);
    row->SetTooltipText(label);
    row->GetViewAccessibility().SetName(label);
    row->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    row->SetElideBehavior(gfx::ELIDE_TAIL);
    row->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
    row->SetStyle(ui::ButtonStyle::kText);
    row->SetEnabled(false);
    rows_->ReorderChildView(row, position++);
  };
  const auto append_tab = [&](content::WebContents* anchor,
                              const SidebarEntry* entry) {
    const auto found = member_groups.find(anchor);
    const auto* group = found == member_groups.end() ? nullptr : found->second;
    if (group && group->anchor != anchor)
      return;
    const bool folder_tab = !group && entry && entry->kind == Kind::kFolderTab;
    const auto pages = group
                           ? group->pages
                           : std::vector<raw_ptr<content::WebContents>>{anchor};
    auto reuse = std::ranges::find_if(existing, [&](const auto& row) {
      return row.row && row.anchor.get() == anchor &&
             row.folder_tab == folder_tab &&
             std::ranges::equal(
                 row.segments, pages, {},
                 [](const auto& segment) { return segment.page.get(); },
                 [](auto page) { return page.get(); });
    });
    if (reuse == existing.end()) {
      tab_rows_.push_back(CreateSidebarRow(anchor, pages, folder_tab));
    } else {
      tab_rows_.push_back(std::move(*reuse));
      reuse->row = nullptr;
    }
    auto& row = tab_rows_.back();
    rows_->ReorderChildView(row.row, position++);
    for (size_t index = 0; index < row.segments.size(); ++index) {
      auto& segment = row.segments[index];
      auto* page = pages[index].get();
      const bool pin =
          !group && entry && (entry->kind == Kind::kPin || folder_tab);
      const bool ordinary = !group && entry && entry->kind == Kind::kTab;
      const bool reorder = ordinary && !reorder_space.empty() &&
                           window_->CanReorderOrdinarySidebarTab(page);
      segment.select->SetReorderAvailable(reorder);
      const bool show_in_window =
          ordinary && window_->CanShowTabInNewWindow(page);
      segment.pin_placement =
          ordinary || pin ? std::optional(entry->kind) : std::nullopt;
      const bool change_pin =
          segment.pin_placement && window_->CanChangeSidebarPin(page);
      segment.select->set_context_menu_controller(
          reorder || show_in_window || change_pin ? this : nullptr);
      auto title = (ordinary || pin) && !entry->title.empty()
                       ? entry->title
                       : page->GetTitle();
      if (title.empty())
        title = base::UTF8ToUTF16(page->GetVisibleURL().host());
      if (title.empty())
        title = u"New Tab";
      auto name = title;
      if (group) {
        name += u", pane " + base::NumberToString16(index + 1) + u" of " +
                base::NumberToString16(pages.size());
      }
      const bool editing =
          tab_rename_ && tab_rename_->target.page.get() == page;
      const bool show_pin_return =
          pin && entry->pin_return.has_value() && !editing;
      if (auto* pin_icon = segment.pin_return.get()) {
        pin_icon->SetVisible(show_pin_return);
        pin_icon->SetEnabled(show_pin_return);
        pin_icon->GetViewAccessibility().SetIsIgnored(!show_pin_return);
        if (show_pin_return) {
          pin_icon->SetText(entry->icon.empty() ? u"↶" : entry->icon);
          pin_icon->SetTooltipText(u"Back to pinned URL");
          pin_icon->SetCallback(base::BindRepeating(
              &Surface::QueueTabPinReturn, weak_factory_.GetWeakPtr(),
              TabPinReturnTarget{
                  segment.page,
                  page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
                  sidebar.space_id, entry->kind, *entry->pin_return, 0}));
          pin_icon->GetViewAccessibility().SetName(u"Back to pinned URL for " +
                                                   name);
        } else {
          pin_icon->SetCallback(views::Button::PressedCallback());
        }
      }
      auto label = title;
      if (pin && entry->pin_away)
        label = u"/  " + label;
      if (pin && !show_pin_return && !entry->icon.empty())
        label = entry->icon + u"  " + label;
      segment.select->SetText(label);
      segment.select->SetTooltipText(title);
      segment.select->GetViewAccessibility().SetName(name);
      segment.select->GetViewAccessibility().SetIsSelected(page == active);
      const auto pin_action = pin ? entry->pin_action : std::nullopt;
      const std::string pin_action_space =
          pin ? sidebar.space_id : std::string();
      if (segment.pin_action != pin_action ||
          segment.pin_action_space != pin_action_space) {
        segment.pin_action = pin_action;
        segment.pin_action_space = pin_action_space;
        if (pin_action) {
          segment.close->SetCallback(base::BindRepeating(
              &Desktop::RunSidebarPinAction, base::Unretained(&*window_),
              segment.page, segment.pin_action_space, *pin_action));
        } else if (pin) {
          segment.close->SetCallback(views::Button::PressedCallback());
        } else {
          segment.close->SetCallback(
              base::BindRepeating(&Desktop::CloseSidebarPage,
                                  base::Unretained(&*window_), segment.page));
        }
      }
      const bool close_unloaded =
          pin_action == SidebarPinAction::kCloseUnloaded;
      segment.close->SetText(close_unloaded ? u"−" : u"×");
      segment.close->SetEnabled(window_->CanCloseSidebarTab(page) &&
                                (!pin || pin_action.has_value()));
      std::u16string close_name = u"Close " + name;
      if (pin_action == SidebarPinAction::kReset)
        close_name = u"Reset Pin " + name;
      else if (close_unloaded)
        close_name = u"Close Pinned Tab " + name;
      else if (pin)
        close_name = u"Pin action unavailable for " + name;
      segment.close->SetTooltipText(close_name);
      segment.close->GetViewAccessibility().SetName(close_name);
    }
  };
  pins_header_->SetVisible(ordered);
  pins_header_->SetEnabled(!child);
  pins_divider_->SetVisible(
      ordered &&
      std::ranges::find(sidebar.entries, Kind::kDivider, &SidebarEntry::kind) !=
          sidebar.entries.end());
  if (ordered) {
    pins_header_->SetCallback(base::BindRepeating(
        &Surface::QueueDisclosure, weak_factory_.GetWeakPtr(), sidebar.space_id,
        std::string()));
    SetDisclosure(pins_header_, sidebar.space_title,
                  u"Pinned tabs in " + sidebar.space_title,
                  sidebar.pins_collapsed);
    rows_->ReorderChildView(pins_header_, position++);
    for (const auto& entry : sidebar.entries) {
      switch (entry.kind) {
        case Kind::kPin:
        case Kind::kFolderTab:
        case Kind::kTab:
          if (entry.page)
            append_tab(entry.page.get(), &entry);
          else
            append_unavailable(entry);
          break;
        case Kind::kFolder: {
          auto previous = existing_folders.extract(entry.id);
          auto* folder =
              previous.empty()
                  ? rows_->AddChildView(std::make_unique<views::MdTextButton>())
                  : previous.mapped().get();
          folder_rows_.emplace(entry.id, folder);
          folder->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
          folder->SetCallback(base::BindRepeating(&Surface::QueueDisclosure,
                                                  weak_factory_.GetWeakPtr(),
                                                  sidebar.space_id, entry.id));
          SetDisclosure(folder,
                        entry.icon.empty() ? entry.title
                                           : entry.icon + u"  " + entry.title,
                        u"Folder " + entry.title, entry.collapsed);
          folder->SetEnabled(!child);
          rows_->ReorderChildView(folder, position++);
          break;
        }
        case Kind::kDivider:
          rows_->ReorderChildView(pins_divider_, position++);
          break;
        case Kind::kNewTab:
          rows_->ReorderChildView(new_tab_button_, position++);
          break;
      }
    }
  } else {
    // TAB-only workspaces cannot distinguish hidden pins from omitted panes.
    rows_->ReorderChildView(new_tab_button_, position++);
    for (const auto& tab : tabs) {
      if (!std::ranges::any_of(sidebar.essentials, [&](const auto& essential) {
            return essential.page.get() == tab.get();
          })) {
        append_tab(tab.get(), nullptr);
      }
    }
  }
  for (auto& row : existing) {
    if (row.row) {
      row.row->SetVisible(false);
      // Keep the native row alive until its recorded view pointers are cleared.
      auto retired = rows_->RemoveChildViewT(row.row.get());
      row = {};
    }
  }
  for (auto& [id, folder] : existing_folders) {
    folder->SetVisible(false);
    auto retired = rows_->RemoveChildViewT(folder.get());
    folder = nullptr;
  }
  for (auto& [id, row] : existing_unavailable) {
    auto retired = rows_->RemoveChildViewT(row.get());
    row = nullptr;
  }
  if (tab_reorder_drag_ && !ReorderRow(tab_reorder_drag_->source.get()))
    CancelTabReorder();
  UpdateSidebarPaint();
  if (restore_sidebar_focus && !focus->GetFocusedView()) {
    if (page_)
      page_->RequestFocus();
    else if (store_.sidebar_visible())
      address_->RequestFocus();
    else
      empty_->RequestFocus();
  }
}

void Surface::CancelSidebarDrag() {
  divider_->CancelDrag();
  CancelTabReorder();
}

void Surface::SetParked(bool parked) {
  if (parked) {
    DismissTabRename();
    if (app_menu_runner_ && app_menu_runner_->IsRunning())
      app_menu_runner_->Cancel();
    if (tab_reorder_menu_runner_ && tab_reorder_menu_runner_->IsRunning())
      tab_reorder_menu_runner_->Cancel();
    DismissPageActions(false);
    Dismiss(false);
    window_->DismissFind(false);
    CancelSidebarDrag();
    ResetSidebarReveal();
    StopSidebarTracking();
  }
  SetBrowsingModal(parked);
  SetVisible(!parked);
}

const Surface::SidebarRow* Surface::ReorderRow(
    content::WebContents* page) const {
  if (!window_->CanReorderOrdinarySidebarTab(page))
    return nullptr;
  const auto row =
      std::ranges::find_if(tab_rows_, [page](const SidebarRow& row) {
        return row.anchor.get() == page &&
               row.segments.front().select->reorder_available();
      });
  return row == tab_rows_.end() ? nullptr : &*row;
}

const Surface::SidebarRow* Surface::ReorderRowForView(
    const views::View* view) const {
  const auto row =
      std::ranges::find_if(tab_rows_, [view](const SidebarRow& row) {
        return row.segments.front().select.get() == view;
      });
  return row == tab_rows_.end() ? nullptr : ReorderRow(row->anchor.get());
}

bool Surface::CanInteractWithReorder() const {
  return GetWidget() && GetWidget()->IsActive() && store_.sidebar_visible() &&
         !HasModalOverlay() && !tab_reorder_space_.empty() &&
         (!app_menu_runner_ || !app_menu_runner_->IsRunning());
}

void Surface::BeginTabReorder(const SidebarTabButton& source,
                              gfx::Point start) {
  if (!CanInteractWithReorder())
    return;
  const auto* row = ReorderRowForView(&source);
  if (!row)
    return;
  tab_reorder_drag_ = TabReorderDrag{
      row->anchor, tab_reorder_space_, start, start,
      ConvertRectToTarget(&source, this, source.GetLocalBounds())};
  tab_reorder_preview_->SetText(source.GetText());
}

void Surface::TrackTabReorder(gfx::Point point) {
  if (!tab_reorder_drag_)
    return;
  if (!CanInteractWithReorder() ||
      !ReorderRow(tab_reorder_drag_->source.get())) {
    CancelTabReorder();
    return;
  }
  tab_reorder_drag_->position = point;
  LayoutTabReorder();
}

std::optional<Surface::TabDrop> Surface::ResolveTabDrop(
    gfx::Point point) const {
  if (!CanInteractWithReorder() || !tab_reorder_drag_ ||
      !ConvertRectToTarget(rows_, this, scroll_->GetVisibleRect())
           .Contains(point)) {
    return std::nullopt;
  }
  for (const auto& row : tab_rows_) {
    if (row.anchor.get() == tab_reorder_drag_->source.get() ||
        !row.segments.front().select->reorder_available() ||
        !window_->CanReorderOrdinarySidebarTab(row.anchor.get())) {
      continue;
    }
    const auto bounds =
        ConvertRectToTarget(row.row, this, row.row->GetLocalBounds());
    if (bounds.Contains(point))
      return TabDrop{row.anchor, point.y() >= bounds.CenterPoint().y(), bounds};
  }
  return std::nullopt;
}

void Surface::LayoutTabReorder() {
  if (!tab_reorder_drag_)
    return;
  const auto& drag = *tab_reorder_drag_;
  const auto viewport =
      ConvertRectToTarget(rows_, this, scroll_->GetVisibleRect());
  tab_reorder_layer_->SetBoundsRect(viewport);
  const bool inside = viewport.Contains(drag.position);
  tab_reorder_layer_->SetVisible(inside);
  if (!inside)
    return;
  auto preview = drag.preview_bounds;
  preview.Offset(drag.position - drag.start);
  preview.AdjustToFit(viewport);
  preview.Offset(-viewport.OffsetFromOrigin());
  tab_reorder_preview_->SetBoundsRect(preview);
  const auto target = ResolveTabDrop(drag.position);
  tab_reorder_line_->SetVisible(target.has_value());
  if (target) {
    const auto& rect = target->bounds;
    tab_reorder_line_->SetBounds(
        rect.x() - viewport.x(),
        (target->after ? rect.bottom() : rect.y()) - viewport.y() - 1,
        rect.width(), 2);
  }
}

bool Surface::CancelTabReorder() {
  if (!tab_reorder_drag_)
    return false;
  tab_reorder_drag_.reset();
  tab_reorder_layer_->SetVisible(false);
  return true;
}

void Surface::DropTabReorder(gfx::Point point) {
  const auto target = ResolveTabDrop(point);
  auto drag = std::exchange(tab_reorder_drag_, std::nullopt);
  tab_reorder_layer_->SetVisible(false);
  if (drag && target) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&Surface::CommitTabReorder, weak_factory_.GetWeakPtr(),
                       std::move(drag->space_id), drag->source, *target,
                       false));
  }
}

std::optional<Surface::TabDrop> Surface::NeighborForReorder(
    content::WebContents* source,
    bool after) const {
  const auto* row = ReorderRow(source);
  if (!row)
    return std::nullopt;
  const auto index = row - tab_rows_.data() + (after ? 1 : -1);
  if (index < 0 || static_cast<size_t>(index) >= tab_rows_.size())
    return std::nullopt;
  const auto* target = ReorderRow(tab_rows_[index].anchor.get());
  if (!target)
    return std::nullopt;
  return TabDrop{target->anchor, after};
}

void Surface::ShowContextMenuForViewImpl(
    views::View* source,
    const gfx::Point& point,
    ui::mojom::MenuSourceType source_type) {
  if (!GetWidget()->IsActive() || !store_.sidebar_visible() ||
      HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      (tab_reorder_menu_runner_ && tab_reorder_menu_runner_->IsRunning())) {
    return;
  }
  const auto row = std::ranges::find_if(tab_rows_, [source](const auto& row) {
    return row.segments.front().select.get() == source;
  });
  if (row == tab_rows_.end())
    return;
  const bool reorder =
      CanInteractWithReorder() && ReorderRow(row->anchor.get());
  auto target = CurrentPageActionTarget();
  if (!target || target->page.get() != row->anchor.get() ||
      !window_->CanShowTabInNewWindow(target->page.get())) {
    target.reset();
  }
  auto* page = row->anchor.get();
  const auto pin_placement = row->segments.front().pin_placement;
  const bool can_change_pin =
      pin_placement && window_->CanChangeSidebarPin(page);
  if (!reorder && !target && !can_change_pin)
    return;

  CancelTabReorder();
  ++tab_context_menu_generation_;
  tab_reorder_menu_source_ = row->anchor;
  tab_reorder_menu_space_ = tab_reorder_space_;
  tab_window_menu_target_ = std::move(target);
  tab_edit_menu_target_.reset();
  tab_pin_previous_focus_.SetView(nullptr);
  tab_reorder_menu_runner_.reset();
  tab_reorder_menu_.Clear();
  if (reorder) {
    tab_reorder_menu_.AddItem(kMenuMoveTabUp, u"Move Up");
    tab_reorder_menu_.AddItem(kMenuMoveTabDown, u"Move Down");
  }
  if (tab_window_menu_target_) {
    tab_reorder_menu_.AddItem(kMenuShowTabInNewWindow, u"Show in New Window");
  }
  if (can_change_pin) {
    auto* focused = GetFocusManager()->GetFocusedView();
    tab_pin_previous_focus_.SetView(focused);
    tab_edit_menu_target_ = TabMenuTarget{
        row->anchor,
        page->GetPrimaryMainFrame()->GetWeakDocumentPtr(),
        page->GetController().GetLastCommittedEntry()->GetUniqueID(),
        window_->SidebarRenameNavigationID(page),
        sidebar_space_,
        *pin_placement,
        tab_context_menu_generation_,
        source_type == ui::mojom::MenuSourceType::kKeyboard ||
            focused == source};
    const bool pin = *pin_placement == SidebarEntry::Kind::kTab;
    if (reorder || tab_window_menu_target_)
      tab_reorder_menu_.AddSeparator(ui::NORMAL_SEPARATOR);
    tab_reorder_menu_.AddItem(pin ? kMenuPinTab : kMenuRemovePin,
                              pin ? u"Pin" : u"Remove Pin");
    if (tab_edit_menu_target_->rename_navigation_id)
      tab_reorder_menu_.AddItem(kMenuRenameTab, u"Rename…");
  }
  tab_reorder_menu_runner_ = std::make_unique<views::MenuRunner>(
      &tab_reorder_menu_, views::MenuRunner::CONTEXT_MENU);
  tab_reorder_menu_runner_->RunMenuAt(
      GetWidget(), nullptr, gfx::Rect(point, gfx::Size(1, 1)),
      views::MenuAnchorPosition::kTopLeft, source_type);
}

void Surface::CommitTabReorder(const std::string& space_id,
                               base::WeakPtr<content::WebContents> source,
                               TabDrop target,
                               bool focus_row) {
  if (!CanInteractWithReorder() || space_id != tab_reorder_space_ ||
      !ReorderRow(source.get()) || !ReorderRow(target.anchor.get())) {
    return;
  }
  const auto error = window_->ReorderOrdinarySidebarTab(
      space_id, source, target.anchor, target.after);
  SetSidebarStatus(error);
  if (focus_row) {
    if (const auto* row = ReorderRow(source.get()))
      row->segments.front().select->RequestFocus();
  }
}

void Surface::CommitTabPin(TabMenuTarget target) {
  auto* widget = GetWidget();
  if (target.menu_generation != tab_context_menu_generation_ || !widget ||
      !widget->IsActive() || !store_.sidebar_visible() || HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      !tab_reorder_menu_runner_ || tab_reorder_menu_runner_->IsRunning() ||
      !window_->CanChangeSidebarPin(target.page.get()) ||
      target.document.AsRenderFrameHostIfValid() !=
          target.page->GetPrimaryMainFrame() ||
      target.page->GetController().GetLastCommittedEntry()->GetUniqueID() !=
          target.entry_id) {
    return;
  }
  const auto result =
      window_->ChangeSidebarPin(target.space_id, target.page, target.kind);
  if (!result || !widget->IsActive())
    return;
  SetSidebarStatus(*result);

  if (target.focus_row) {
    const auto row = std::ranges::find_if(tab_rows_, [&](const auto& entry) {
      return entry.anchor.get() == target.page.get();
    });
    if (row != tab_rows_.end()) {
      row->segments.front().select->RequestFocus();
      return;
    }
    if (pins_header_->IsDrawn()) {
      pins_header_->RequestFocus();
      return;
    }
  }
  if (auto* previous = tab_pin_previous_focus_.view();
      previous && previous->IsDrawn() && previous->GetEnabled()) {
    previous->RequestFocus();
  } else {
    RestoreBrowsingFocus();
  }
}

void Surface::SetSidebarStatus(const std::u16string& status) {
  sidebar_status_->SetText(status);
  sidebar_status_->SetVisible(!status.empty());
  if (!status.empty())
    sidebar_status_->GetViewAccessibility().AnnouncePolitely(status);
  InvalidateLayout();
}

void Surface::QueueTabPinReturn(TabPinReturnTarget target) {
  target.generation = tab_context_menu_generation_;
  // Loading can update the row and its leading button.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&Surface::CommitTabPinReturn,
                                weak_factory_.GetWeakPtr(), std::move(target)));
}

void Surface::CommitTabPinReturn(TabPinReturnTarget target) {
  auto* widget = GetWidget();
  auto* page = target.page.get();
  if (!widget || !widget->IsActive() || !sidebar_->IsDrawn() ||
      HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      (tab_reorder_menu_runner_ && tab_reorder_menu_runner_->IsRunning()) ||
      target.generation != tab_context_menu_generation_ ||
      target.space_id != sidebar_space_ || !page ||
      target.document.AsRenderFrameHostIfValid() !=
          page->GetPrimaryMainFrame()) {
    return;
  }
  const auto row = std::ranges::find_if(tab_rows_, [&](const auto& row) {
    const auto& segment = row.segments.front();
    return row.anchor.get() == page && row.segments.size() == 1 &&
           segment.pin_placement == target.kind && segment.pin_return &&
           segment.pin_return->IsDrawn() && segment.pin_return->GetEnabled();
  });
  if (row != tab_rows_.end())
    window_->ReturnToSidebarPin(target.space_id, target.page, target.kind,
                                target.action);
}

bool Surface::MatchesTabRenameTarget(const TabMenuTarget& target) const {
  auto* page = target.page.get();
  return target.space_id == sidebar_space_ && target.rename_navigation_id &&
         target.rename_navigation_id ==
             window_->SidebarRenameNavigationID(page) &&
         target.document.AsRenderFrameHostIfValid() ==
             page->GetPrimaryMainFrame() &&
         page->GetController().GetLastCommittedEntry()->GetUniqueID() ==
             target.entry_id;
}

void Surface::BeginTabRename(TabMenuTarget target) {
  auto* widget = GetWidget();
  if (tab_rename_ || target.menu_generation != tab_context_menu_generation_ ||
      !widget || !widget->IsActive() || !store_.sidebar_visible() ||
      HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      !tab_reorder_menu_runner_ || tab_reorder_menu_runner_->IsRunning() ||
      !MatchesTabRenameTarget(target)) {
    return;
  }
  const auto row = std::ranges::find_if(tab_rows_, [&](const auto& row) {
    return row.anchor.get() == target.page.get() && row.segments.size() == 1 &&
           row.segments.front().pin_placement == target.kind &&
           row.segments.front().select->IsDrawn();
  });
  if (row == tab_rows_.end())
    return;

  auto& segment = row->segments.front();
  const auto title = segment.select->GetTooltipText();
  auto* field = row->row->AddChildView(std::make_unique<views::Textfield>());
  field->SetController(this);
  field->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
  field->GetViewAccessibility().SetName(u"Rename " + title);
  field->SetText(title);
  static_cast<views::BoxLayout*>(row->row->GetLayoutManager())
      ->SetFlexForView(field, 1);
  tab_rename_ = TabRenameEdit{std::move(target),
                              segment.select,
                              segment.close,
                              segment.pin_return,
                              segment.pin_return->GetVisible(),
                              field,
                              title};
  tab_rename_observation_.Observe(field);
  field->RequestFocus();
  segment.select->SetVisible(false);
  segment.close->SetVisible(false);
  segment.pin_return->SetVisible(false);
  SetSidebarStatus({});
}

void Surface::OnViewBlurred(views::View* view) {
  if (tab_rename_ && view == tab_rename_->field)
    QueueTabRename(!tab_rename_->field->IsIMEComposing(), false);
}

void Surface::QueueTabRename(bool save, bool focus_row) {
  // The textfield must outlive the native key and focus callbacks.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Surface::FinishTabRename, weak_factory_.GetWeakPtr(),
                     tab_rename_->target.menu_generation, save, focus_row));
}

void Surface::FinishTabRename(unsigned generation, bool save, bool focus_row) {
  if (!tab_rename_ || tab_rename_->target.menu_generation != generation ||
      (!focus_row && tab_rename_->field->HasFocus())) {
    return;
  }
  const auto target = tab_rename_->target;
  const auto original = tab_rename_->original_title;
  const std::u16string draft(tab_rename_->field->GetText());
  const bool current = GetWidget()->IsActive() && store_.sidebar_visible() &&
                       !HasModalOverlay() && MatchesTabRenameTarget(target);
  DismissTabRename(current && focus_row);
  if (save && current) {
    const auto result = window_->RenameSidebarTab(
        target.space_id, target.page.get(), target.kind, original, draft);
    if (result)
      SetSidebarStatus(*result);
  }
}

void Surface::DismissTabRename(bool focus_row) {
  if (!tab_rename_)
    return;
  auto edit = std::exchange(tab_rename_, std::nullopt);
  tab_rename_observation_.Reset();
  edit->select->SetVisible(true);
  edit->close->SetVisible(true);
  edit->pin_return->SetVisible(edit->restore_pin_icon);
  if (focus_row && edit->field->HasFocus())
    edit->select->RequestFocus();
  edit->field->parent()->RemoveChildViewT(edit->field.ExtractAsDangling());
}

void Surface::UpdateSidebarPaint(bool theme_changed) {
  const auto* colors = GetColorProvider();
  if (!colors)
    return;
  const bool native_contrast = KeepNativeBackdrop(this);
  const std::optional<SkColor> idle =
      native_contrast ? std::nullopt : std::optional(SK_ColorTRANSPARENT);
  const SkColor selected_fill =
      SidebarHighlight(*colors, appearance::kTabRowSelectedOpacity);
  const std::optional<SkColor> selected =
      native_contrast ? std::nullopt : std::optional(selected_fill);
  new_tab_button_->SetBgColorOverrideDeprecated(idle);
  edit_space_button_->SetBgColorOverrideDeprecated(idle);
  if (theme_changed) {
    SetSidebarForeground(new_tab_button_, ui::kColorSysOnSurface);
    SetSidebarForeground(edit_space_button_, ui::kColorSysOnSurface);
  }
  const auto* active = window_->active();
  for (const auto& row : tab_rows_) {
    bool selected_group = false;
    for (const auto& segment : row.segments) {
      const bool is_selected = active && segment.page.get() == active;
      selected_group |= is_selected;
      segment.select->SetStyle(native_contrast && is_selected
                                   ? ui::ButtonStyle::kTonal
                                   : ui::ButtonStyle::kText);
      const bool was_idle =
          segment.select->GetBgColorOverrideDeprecated().value_or(
              SK_ColorTRANSPARENT) == SK_ColorTRANSPARENT;
      segment.select->SetBgColorOverrideDeprecated(is_selected ? selected
                                                               : idle);
      if (is_selected && was_idle && !native_contrast) {
        auto* ink_drop = views::InkDrop::Get(segment.select.get());
        if (ink_drop->HasInkDrop())
          ink_drop->GetInkDrop()->SetHovered(false);
      }
      segment.close->SetBgColorOverrideDeprecated(idle);
      if (segment.pin_return) {
        segment.pin_return->SetBgColorOverrideDeprecated(is_selected ? selected
                                                                     : idle);
      }
      if (theme_changed) {
        SetSidebarForeground(segment.select, ui::kColorSysOnSurface);
        SetSidebarForeground(segment.close, ui::kColorSysOnSurfaceVariant);
        if (segment.pin_return)
          SetSidebarForeground(segment.pin_return, ui::kColorSysOnSurface);
      }
    }
    if (row.segments.size() > 1) {
      const ui::ColorVariant group_fill =
          native_contrast
              ? ui::ColorVariant(selected_group ? ui::kColorSysSurfaceVariant
                                                : ui::kColorSysSurface)
              : ui::ColorVariant(selected_group ? selected_fill
                                                : SK_ColorTRANSPARENT);
      const auto* background = row.row->GetBackground();
      if (!background || background->color() != group_fill) {
        row.row->SetBackground(views::CreateRoundedRectBackground(
            group_fill, appearance::kTabRowCornerRadius, 1));
      }
    }
  }
}

void Surface::SetDisclosure(views::MdTextButton* button,
                            std::u16string title,
                            std::u16string label,
                            bool collapsed) {
  button->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  button->SetFocusBehavior(FocusBehavior::ALWAYS);
  button->SetElideBehavior(gfx::ELIDE_TAIL);
  button->SetStyle(ui::ButtonStyle::kText);
  button->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
  button->SetEnabledTextColors(ui::kColorSysOnSurface);
  const auto text = (collapsed ? u"›  " : u"⌄  ") + title;
  if (button->GetText() != text)
    button->SetText(text);
  button->SetTooltipText(label);
  auto& accessibility = button->GetViewAccessibility();
  accessibility.SetName(label);
  if (collapsed)
    accessibility.SetIsCollapsed();
  else
    accessibility.SetIsExpanded();
}

void Surface::QueueDisclosure(const std::string& space_id,
                              const std::string& folder_id) {
  // Refresh the row after the button finishes dispatching its callback.
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, std::string space,
             std::string folder) {
            if (surface && surface->pins_header_->IsDrawn() &&
                (folder.empty() || surface->folder_rows_.contains(folder))) {
              surface->window_->ToggleSidebarDisclosure(space, folder);
            }
          },
          weak_factory_.GetWeakPtr(), space_id, folder_id));
}

void Surface::UpdateEssentials(const std::vector<EssentialTab>& essentials) {
  if (!std::ranges::equal(essential_pages_, essentials,
                          [](const auto& page, const auto& essential) {
                            return page.get() == essential.page.get();
                          })) {
    essentials_->RemoveAllChildViews();
    essential_pages_.clear();
    for (const auto& essential : essentials) {
      auto* tile = essentials_->AddChildView(
          std::make_unique<views::MdTextButton>(base::BindRepeating(
              &Desktop::SelectSidebarPage, base::Unretained(&*window_),
              essential.page)));
      tile->SetFocusBehavior(FocusBehavior::ALWAYS);
      tile->SetCustomPadding(gfx::Insets());
      tile->SetCornerRadius(12);
      tile->SetStyle(ui::ButtonStyle::kText);
      tile->SetEnabledTextColors(ui::kColorSysOnSurface);
      tile->SetTextColor(views::Button::STATE_DISABLED,
                         ui::kColorSysStateDisabled);
      essential_pages_.push_back(essential.page);
    }
    essentials_->SetVisible(!essentials.empty());
    essentials_->InvalidateLayout();
  }
  for (size_t index = 0; index < essentials.size(); ++index) {
    const auto& essential = essentials[index];
    auto* tile =
        static_cast<views::MdTextButton*>(essentials_->children()[index].get());
    const bool selected =
        essential.page && essential.page.get() == window_->active();
    const std::u16string title =
        essential.title.empty() ? u"New Tab" : essential.title;
    tile->SetBgColorIdOverride(selected ? ui::kColorSysTonalContainer
                                        : ui::kColorSysSurfaceVariant);
    if (tile->GetText() != essential.icon)
      tile->SetText(essential.icon);
    const bool has_globe =
        tile->GetImageModel(views::Button::STATE_NORMAL).has_value();
    if (essential.icon.empty() && !has_globe) {
      tile->SetImageModel(views::Button::STATE_NORMAL,
                          ui::ImageModel::FromVectorIcon(
                              vector_icons::kGlobeIcon, ui::kColorSysOnSurface,
                              kEssentialIconSize));
      tile->SetImageModel(views::Button::STATE_DISABLED,
                          ui::ImageModel::FromVectorIcon(
                              vector_icons::kGlobeIcon,
                              ui::kColorSysStateDisabled, kEssentialIconSize));
    } else if (!essential.icon.empty() && has_globe) {
      tile->SetImageModel(views::Button::STATE_NORMAL, std::nullopt);
      tile->SetImageModel(views::Button::STATE_DISABLED, std::nullopt);
    }
    const auto label =
        essential.page ? title
                       : UnavailableTabLabel(title, essential.in_other_window);
    tile->SetEnabled(!!essential.page);
    tile->SetTooltipText(label);
    tile->GetViewAccessibility().SetName(label);
    tile->GetViewAccessibility().SetIsSelected(selected);
  }
}

Surface::SidebarRow Surface::CreateSidebarRow(
    content::WebContents* anchor,
    const std::vector<raw_ptr<content::WebContents>>& pages,
    bool folder_tab) {
  constexpr int kSegmentInset = 4;
  constexpr int kSegmentCloseWidth = 22;
  const bool group = pages.size() > 1;
  auto* row = rows_->AddChildView(std::make_unique<views::View>());
  auto* layout = row->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kHorizontal,
      group ? gfx::Insets(kSegmentInset)
            : gfx::Insets::TLBR(0, folder_tab ? kFolderTabIndent : 0, 0, 0),
      group ? kSegmentInset : 2));
  layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kStretch);
  if (group) {
    row->SetBorder(views::CreateRoundedRectBorder(
        1, appearance::kTabRowCornerRadius, ui::kColorSysNeutralOutline));
    row->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
    row->GetViewAccessibility().SetName(u"Split view");
  }
  row->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
  SidebarRow result{anchor->GetWeakPtr(), row, {}, folder_tab};
  for (auto page : pages) {
    auto* parent = row;
    auto* segment_layout = layout;
    if (group) {
      parent = row->AddChildView(std::make_unique<views::View>());
      parent->SetPreferredSize(
          gfx::Size(1, appearance::kTabRowHeight - 2 * kSegmentInset));
      layout->SetFlexForView(parent, 1, false);
      segment_layout =
          parent->SetLayoutManager(std::make_unique<views::BoxLayout>(
              views::BoxLayout::Orientation::kHorizontal));
      segment_layout->set_cross_axis_alignment(
          views::BoxLayout::CrossAxisAlignment::kStretch);
    }
    views::MdTextButton* pin_return = nullptr;
    if (!group) {
      pin_return =
          parent->AddChildView(std::make_unique<views::MdTextButton>());
      pin_return->SetCustomPadding(gfx::Insets());
      pin_return->SetPreferredSize(gfx::Size(kPinIconWidth, 1));
      pin_return->SetCornerRadius(appearance::kTabRowCornerRadius);
      pin_return->SetFocusBehavior(FocusBehavior::ALWAYS);
      pin_return->SetVisible(false);
      ConfigureSidebarButton(pin_return, ui::kColorSysOnSurface);
    }
    auto* select = parent->AddChildView(std::make_unique<SidebarTabButton>(
        *this,
        base::BindRepeating(&Desktop::SelectSidebarPage,
                            base::Unretained(&*window_), page->GetWeakPtr())));
    select->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    select->SetElideBehavior(gfx::ELIDE_TAIL);
    select->SetCornerRadius(group ? 7 : appearance::kTabRowCornerRadius);
    select->SetPreferredSize(gfx::Size(
        1, appearance::kTabRowHeight - (group ? 2 * kSegmentInset : 0)));
    ConfigureSidebarButton(select, ui::kColorSysOnSurface);
    segment_layout->SetFlexForView(select, 1, false);
    auto* close = parent->AddChildView(std::make_unique<views::MdTextButton>(
        base::BindRepeating(&Desktop::CloseSidebarPage,
                            base::Unretained(&*window_), page->GetWeakPtr()),
        u"×"));
    if (group) {
      close->SetCustomPadding(gfx::Insets());
      close->SetPreferredSize(gfx::Size(kSegmentCloseWidth, 1));
    }
    ConfigureSidebarButton(close, ui::kColorSysOnSurfaceVariant);
    result.segments.push_back({page->GetWeakPtr(), select, close, pin_return});
  }
  return result;
}

void Surface::LayoutTitleBar(int width, int left_sidebar_width) {
  constexpr int inset = 6;
  constexpr int gap = 8;
  constexpr int y = (kTitleHeight - kTitleButtonWidth) / 2;
  const int edge_inset = std::min(inset, width / 2);
  const int button_width =
      std::min(kTitleButtonWidth, (width - 2 * edge_inset) / 10);
  const int logo_width = std::min(kTitleLogoWidth, 2 * button_width);
  const int navigation_width = 3 * button_width;
  const int caption = width - navigation_width - edge_inset;
  const int left_end = edge_inset + logo_width + button_width;
  const int remaining = std::max(0, caption - left_end - navigation_width);
  const int gutter = std::min(gap, remaining / 3);
  const int navigation =
      std::clamp(left_sidebar_width + edge_inset, left_end + gutter,
                 std::max(left_end + gutter,
                          caption - navigation_width - button_width - 144));
  const int address_start = navigation + navigation_width + gutter;
  const int available = std::max(0, caption - gutter - address_start);
  const int actions_width = std::min(button_width, available);
  const int actions_gap = std::min(4, available - actions_width);
  const int address_width =
      std::min(available - actions_width - actions_gap, 440);
  const int address_x =
      address_start +
      (available - address_width - actions_width - actions_gap) / 2;
  app_menu_->SetBounds(edge_inset, y, logo_width, kTitleButtonWidth);
  toggle_sidebar_->SetBounds(edge_inset + logo_width, y, button_width,
                             kTitleButtonWidth);
  back_->SetBounds(navigation, y, button_width, kTitleButtonWidth);
  forward_->SetBounds(navigation + button_width, y, button_width,
                      kTitleButtonWidth);
  reload_->SetBounds(navigation + 2 * button_width, y, button_width,
                     kTitleButtonWidth);
  address_->SetBounds(address_x,
                      (kTitleHeight - appearance::kAddressHeight) / 2,
                      address_width, appearance::kAddressHeight);
  page_actions_button_->SetBounds(address_x + address_width + actions_gap, y,
                                  actions_width, kTitleButtonWidth);
  minimize_->SetBounds(caption, y, button_width, kTitleButtonWidth);
  maximize_->SetBounds(caption + button_width, y, button_width,
                       kTitleButtonWidth);
  close_->SetBounds(caption + 2 * button_width, y, button_width,
                    kTitleButtonWidth);
  const bool maximized = GetWidget() && GetWidget()->IsMaximized();
  const auto* maximize_label = maximized ? u"Restore Window" : u"Maximize";
  maximize_->SetText(maximized ? u"❐" : u"□");
  maximize_->GetViewAccessibility().SetName(maximize_label);
  maximize_->SetTooltipText(maximize_label);
  toggle_sidebar_->GetViewAccessibility().SetName(
      store_.sidebar_visible() ? u"Hide Sidebar" : u"Show Sidebar");
}

int Surface::TitleHitTest(const gfx::Point& point) const {
  if (HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      !toolbar_->bounds().Contains(point)) {
    return HTNOWHERE;
  }
  // Disabled navigation controls still reserve their click targets.
  for (const auto& control : toolbar_->children()) {
    if (point.x() >= control->x() && point.x() < control->bounds().right()) {
      return HTCLIENT;
    }
  }
  return HTCAPTION;
}

void Surface::Layout(PassKey) {
  const gfx::Rect bounds = GetLocalBounds();
  const bool docked = store_.sidebar_visible();
  const bool left =
      store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  const int sidebar_width = SidebarWidth();
  const int dock_width =
      docked ? sidebar_width + appearance::kSidebarDividerWidth : 0;
  const int page_start = left ? dock_width : 0;
  const int page_width = std::max(0, bounds.width() - dock_width);
  const int body_height = std::max(0, bounds.height() - kTitleHeight);
  browsing_->SetBoundsRect(bounds);
  toolbar_->SetBounds(0, 0, bounds.width(), kTitleHeight);
  LayoutTitleBar(bounds.width(), page_start);
  sidebar_->SetBounds(left ? 0 : bounds.width() - sidebar_width, kTitleHeight,
                      sidebar_width, body_height);
  sidebar_->SetVisible(docked || store_.sidebar_revealed());
  divider_->SetVisible(docked);
  divider_->SetBounds(left ? sidebar_width : page_width, kTitleHeight,
                      appearance::kSidebarDividerWidth, body_height);
  const int controls = std::max(0, sidebar_width - 12);
  constexpr int top = 8;
  const int footer_height =
      space_picker_->GetVisible() ? appearance::kTabRowHeight + 6 : 0;
  const int edit_width = edit_space_button_->GetVisible()
                             ? std::min(controls, kEditSpaceButtonWidth)
                             : 0;
  const int picker_width =
      std::max(0, controls - edit_width - (edit_width ? 4 : 0));
  space_picker_->SetBounds(6, body_height - footer_height, picker_width,
                           appearance::kTabRowHeight);
  edit_space_button_->SetBounds(6 + controls - edit_width,
                                body_height - footer_height, edit_width,
                                appearance::kTabRowHeight);
  const int status_height =
      sidebar_status_->GetVisible()
          ? sidebar_status_->GetHeightForWidth(controls) + 6
          : 0;
  sidebar_status_->SetBounds(6, body_height - footer_height - status_height,
                             controls, status_height);
  scroll_->SetBounds(
      6, top, controls,
      std::max(0, body_height - top - 12 - footer_height - status_height));
  const gfx::Rect board(page_start, kTitleHeight, page_width, body_height);
  const auto frames = split_layout_ ? SplitFrames(board, *split_layout_)
                                    : std::vector<gfx::Rect>{board};
  const float corner =
      GetWidget() && GetWidget()->IsFullscreen() && !split_layout_
          ? 0
          : appearance::kPageCornerRadius;
  for (size_t index = 0; index < frames.size(); ++index) {
    auto& pane = panes_[index];
    pane.frame->SetBoundsRect(frames[index]);
    auto local = pane.frame->GetLocalBounds();
    if (split_layout_)
      local.Inset(gfx::Insets(kSplitOutline));
    pane.web->SetBoundsRect(local);
    pane.web->layer()->SetRoundedCornerRadius(gfx::RoundedCornersF(corner));
  }
  const int empty_width = std::min(270, page_width);
  empty_->SetBounds(page_start + (page_width - empty_width) / 2,
                    board.CenterPoint().y() - 18, empty_width,
                    appearance::kAddressHeight);
  const auto pane_bounds = page_ ? page_->parent()->bounds() : board;
  const int find_width =
      std::min(kFindWidth, std::max(0, pane_bounds.width() - 2 * kFindInset));
  find_bar_->SetBounds(pane_bounds.right() - find_width - kFindInset,
                       pane_bounds.y() + kFindInset, find_width, kFindHeight);

  scrim_->SetBoundsRect(bounds);
  page_actions_scrim_->SetBoundsRect(bounds);
  if (page_action_target_) {
    constexpr int panel_margin = 8;
    const int panel_width =
        std::clamp(width() - 2 * panel_margin, 0, kPageActionsWidth);
    const int panel_x = std::clamp(
        page_actions_button_->bounds().right() - panel_width, panel_margin,
        std::max(panel_margin, width() - panel_width - panel_margin));
    page_actions_panel_->SetBounds(
        panel_x, kTitleHeight + 4, panel_width,
        page_actions_panel_->GetHeightForWidth(panel_width));
  }
  space_editor_scrim_->SetBoundsRect(bounds);
  if (space_editor_) {
    const int width = std::clamp(bounds.width() - 2 * kSpaceEditorMinSideInset,
                                 0, kSpaceEditorWidth);
    const int side_inset = std::min(
        docked ? sidebar_width + kSpaceEditorInset : kSpaceEditorMinSideInset,
        std::max(kSpaceEditorMinSideInset,
                 bounds.width() - width - kSpaceEditorMinSideInset));
    const int height =
        std::min(space_editor_->GetHeightForWidth(width),
                 std::max(0, body_height - 2 * kSpaceEditorInset));
    space_editor_->SetBounds(
        left ? side_inset : bounds.width() - side_inset - width,
        bounds.height() - kSpaceEditorInset - height, width, height);
  }
  const int panel_width =
      std::lround(appearance::CommandBarWidth(bounds.width()));
  const int result_height = std::lround(appearance::CommandBarResultsHeight(
      bounds.height(),
      command_scroll_->GetVisible() ? command_buttons_.size() : 1));
  panel_->SetBounds(
      (bounds.width() - panel_width) / 2,
      std::lround(appearance::CommandBarTopInset(bounds.height())), panel_width,
      appearance::kCommandBarInputHeight + result_height);
  const int provider_width =
      command_provider_->GetVisible()
          ? std::min(150, command_provider_->GetPreferredSize().width() + 10)
          : 0;
  command_provider_->SetBounds(12, 12, provider_width, 42);
  input_->SetBounds(12 + provider_width, 12,
                    std::max(0, panel_width - 24 - provider_width), 42);
  result_->SetBounds(8, appearance::kCommandBarInputHeight + 8,
                     std::max(0, panel_width - 16),
                     appearance::kCommandBarRowHeight);
  command_scroll_->SetBounds(8, appearance::kCommandBarInputHeight + 8,
                             std::max(0, panel_width - 16),
                             std::max(0, result_height - 16));
  LayoutSuperclass<views::View>(this);
  LayoutTabReorder();
  if (ranked_command_ && command_selection_ &&
      *command_selection_ < command_buttons_.size())
    command_buttons_[*command_selection_]->ScrollViewToVisible();
}

int Surface::SidebarWidth() const {
  return std::clamp(
      width() - kMinimumPageWidth - appearance::kSidebarDividerWidth, 0,
      static_cast<int>(store_.sidebar_width()));
}

bool Surface::SidebarOwnsPointer(gfx::Point widget_point) const {
  if (!store_.sidebar_revealed())
    return false;
  views::View::ConvertPointFromWidget(sidebar_, &widget_point);
  return sidebar_->HitTestPoint(widget_point);
}

void Surface::TrackSidebarPointer(std::optional<gfx::Point> position,
                                  bool real_movement) {
  if (store_.sidebar_visible() || HasModalOverlay() || !GetWidget()->IsActive())
    return;
  const bool revealed = store_.sidebar_revealed();
  bool inside = false;
  if ((revealed || real_movement) && position &&
      position->y() >= kTitleHeight && GetLocalBounds().Contains(*position)) {
    const bool left =
        store_.sidebar_position() == desktop::SidebarPosition::kLeft;
    const int distance = left ? position->x() : width() - 1 - position->x();
    inside = distance < (revealed ? SidebarWidth() : kSidebarRevealEdge);
  }
  if (inside == sidebar_hovered_)
    return;
  sidebar_hovered_ = inside;
  sidebar_hover_timer_.Stop();
  if (inside != revealed) {
    sidebar_hover_timer_.Start(FROM_HERE,
                               inside ? kSidebarRevealDelay : kSidebarHideDelay,
                               this, &Surface::ApplySidebarReveal);
  }
}

void Surface::ApplySidebarReveal() {
  if (store_.sidebar_visible() || HasModalOverlay() || !GetWidget()->IsActive())
    return;
  if (!sidebar_hovered_ && space_picker_->IsMenuRunning()) {
    sidebar_hover_timer_.Start(FROM_HERE, kSidebarHideDelay, this,
                               &Surface::ApplySidebarReveal);
    return;
  }
  SetSidebarRevealed(sidebar_hovered_);
}

void Surface::StopSidebarTracking() {
  sidebar_hover_timer_.Stop();
  sidebar_hovered_ = false;
}

void Surface::ResetSidebarReveal() {
  StopSidebarTracking();
  SetSidebarRevealed(false);
}

void Surface::SetSidebarRevealed(bool revealed) {
  if (store_.sidebar_revealed() == revealed)
    return;
  auto* focus_manager = GetFocusManager();
  auto* focused = focus_manager ? focus_manager->GetFocusedView() : nullptr;
  const bool restore_page = !revealed && focused &&
                            sidebar_->Contains(focused) &&
                            GetWidget()->IsActive();
  store_.SetSidebarRevealed(revealed);
  sidebar_->SetVisible(store_.sidebar_visible() || store_.sidebar_revealed());
  if (restore_page) {
    if (page_)
      page_->RequestFocus();
    else
      empty_->RequestFocus();
  }
}

void Surface::ResizeSidebar(int delta) {
  const bool left =
      store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  const int limit =
      std::max(appearance::kSidebarMinWidth,
               width() - kMinimumPageWidth - appearance::kSidebarDividerWidth);
  store_.SetSidebarWidth(
      std::min(store_.sidebar_width() + (left ? delta : -delta),
               static_cast<double>(limit)));
  InvalidateLayout();
}

bool Surface::HandlePlatformShortcut(int key, bool shift) {
  if (key == ui::VKEY_N && !shift && window_->CanOpenRegularWindow()) {
    if (!HasModalOverlay())
      window_->OpenRegularWindow();
    return true;
  }
  if (key != ui::VKEY_S)
    return false;
  if (space_editor_)
    return true;
  const bool right =
      store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  const bool saved =
      window_->IsRegularChild() ||
      (shift ? window_->SetSidebarOnRight(right)
             : window_->SetSidebarVisible(!store_.sidebar_visible()));
  if (!saved)
    return true;
  CancelSidebarDrag();
  ResetSidebarReveal();
  if (command_open_)
    Dismiss();
  if (shift) {
    store_.SetSidebarPosition(right ? desktop::SidebarPosition::kRight
                                    : desktop::SidebarPosition::kLeft);
  } else {
    store_.ToggleSidebar();
    if (!store_.sidebar_visible()) {
      DismissTabRename();
      if (window_->active() && !find_bar_->GetVisible())
        page_->RequestFocus();
      else if (!window_->active())
        empty_->RequestFocus();
    }
  }
  InvalidateLayout();
  return true;
}

void Surface::OpenSpaceEditor() {
  DismissPageActions(false);
  if (HasModalOverlay() || !GetWidget()->IsActive())
    return;
  auto draft = window_->GetActiveSpaceEdit();
  if (!draft)
    return;

  CancelSidebarDrag();
  ResetSidebarReveal();
  window_->DismissFind(false);
  space_editor_draft_ = std::move(draft);
  space_editor_ = AddChildView(std::make_unique<SpaceEditor>(
      *space_editor_draft_,
      base::BindRepeating(&Surface::SpaceEditorChanged, base::Unretained(this)),
      base::BindRepeating(
          [](Surface* surface) {
            // The button initiating this action belongs to the editor.
            base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
                FROM_HERE,
                base::BindOnce(&Surface::AbandonSpaceEditor,
                               surface->weak_factory_.GetWeakPtr(), true));
          },
          base::Unretained(this))));
  space_editor_->SetPaintToLayer();
  space_editor_->layer()->SetFillsBoundsOpaquely(false);
  SetBrowsingModal(true);
  space_editor_scrim_->SetVisible(true);
  InvalidateLayout();
  space_editor_->FocusName();
}

void Surface::SpaceEditorChanged() {
  if (!space_editor_)
    return;
  space_editor_dirty_ = true;
  UpdateSpaceBackdrop();
  space_editor_save_timer_.Start(
      FROM_HERE, kSpaceEditSaveDelay,
      base::BindOnce([](Surface* surface) { surface->SaveSpaceEditor(); },
                     base::Unretained(this)));
}

bool Surface::SaveSpaceEditor() {
  if (!space_editor_dirty_)
    return true;
  auto error = window_->SaveActiveSpaceEdit(*space_editor_draft_);
  if (!error.empty()) {
    space_editor_->SetStatus(u"Could not save Space changes. " + error);
    return false;
  }
  space_editor_dirty_ = false;
  space_editor_->SetStatus({});
  UpdateSpacePicker();
  Update();
  return true;
}

bool Surface::CloseSpaceEditor(bool restore_focus) {
  if (!space_editor_)
    return true;
  space_editor_save_timer_.Stop();
  if (!SaveSpaceEditor())
    return false;
  AbandonSpaceEditor(restore_focus);
  return true;
}

void Surface::AbandonSpaceEditor(bool restore_focus) {
  if (!space_editor_)
    return;
  space_editor_save_timer_.Stop();
  space_editor_dirty_ = false;
  auto* editor = space_editor_.get();
  space_editor_ = nullptr;
  if (auto* focus = GetFocusManager();
      focus && editor->Contains(focus->GetFocusedView())) {
    focus->ClearFocus();
  }
  RemoveChildViewT(editor);
  space_editor_draft_.reset();
  space_editor_scrim_->SetVisible(false);
  SetBrowsingModal(false);
  UpdateSpaceBackdrop();
  if (restore_focus)
    RestoreBrowsingFocus();
}

void Surface::OpenCommandBar(bool new_tab) {
  if (space_editor_)
    return;
  DismissPageActions(false);
  CancelSidebarDrag();
  ResetSidebarReveal();
  if (command_open_ && new_tab_ == new_tab) {
    Dismiss();
    return;
  }
  const bool opening = !command_open_;
  command_open_ = true;
  new_tab_ = new_tab;
  auto* page = window_->active();
  ranked_command_ = window_->BeginCommandBar(
      new_tab, base::BindRepeating(&Surface::RefreshCommandRows,
                                   base::Unretained(this)));
  if (!ranked_command_) {
    command_provider_->SetVisible(false);
    command_scroll_->SetVisible(false);
  }
  input_->SetText(new_tab || !page
                      ? std::u16string()
                      : base::UTF8ToUTF16(page->GetVisibleURL().spec()));
  if (opening) {
    SetBrowsingModal(true);
    scrim_->SetCanProcessEventsWithinSubtree(true);
    panel_->GetViewAccessibility().SetIsInvisible(false);
    panel_->GetViewAccessibility().SetIsLeaf(false);
    panel_->SetCanProcessEventsWithinSubtree(true);
    panel_->SetEnabled(true);
    AnimateCommandBar();
  }
  ContentsChanged(input_, std::u16string(input_->GetText()));
  input_->RequestFocus();
  input_->SelectAll(false);
}

void Surface::Dismiss(bool restore_focus) {
  if (!command_open_)
    return;
  command_open_ = false;
  window_->EndCommandBar();
  ranked_command_ = false;
  panel_->SetCanProcessEventsWithinSubtree(false);
  panel_->SetEnabled(false);
  panel_->GetViewAccessibility().SetIsLeaf(true);
  panel_->GetViewAccessibility().SetIsInvisible(true);
  // The exit layers remain visible briefly after the dismissal input ends.
  scrim_->SetCanProcessEventsWithinSubtree(false);
  SetBrowsingModal(false);
  AnimateCommandBar();
  if (restore_focus)
    RestoreBrowsingFocus();
}

void Surface::SetBrowsingModal(bool modal) {
  if (modal) {
    DismissTabRename();
    BlockPageEvents();
  } else {
    page_event_blockers_.clear();
  }
  browsing_->GetViewAccessibility().SetIsInvisible(modal);
  browsing_->GetViewAccessibility().SetIsLeaf(modal);
  browsing_->SetEnabled(!modal);
  browsing_->SetCanProcessEventsWithinSubtree(!modal);
}

std::optional<Surface::PageActionTarget> Surface::CurrentPageActionTarget()
    const {
  auto* page = window_->active();
  if (!page || !page_ || page_->web_contents() != page || !page_->IsDrawn() ||
      page->IsLoading() || page->IsCrashed() ||
      !page->IsDocumentOnLoadCompletedInPrimaryMainFrame() ||
      page->GetController().GetPendingEntry() ||
      Profile::FromBrowserContext(page->GetBrowserContext())
          ->IsOffTheRecord() ||
      window_->IsPageAwaitingClose(page)) {
    return std::nullopt;
  }
  auto* entry = page->GetController().GetLastCommittedEntry();
  auto* frame = page->GetPrimaryMainFrame();
  if (!entry || !frame || !frame->IsRenderFrameLive() ||
      frame->IsErrorDocument() || !entry->GetURL().SchemeIsHTTPOrHTTPS() ||
      entry->GetURL() != frame->GetLastCommittedURL() ||
      entry != page->GetController().GetVisibleEntry() ||
      frame->GetLastCommittedOrigin().opaque()) {
    return std::nullopt;
  }
  return PageActionTarget{
      page->GetWeakPtr(), frame->GetWeakDocumentPtr(), entry->GetUniqueID(),
      base::UTF8ToUTF16(frame->GetLastCommittedOrigin().Serialize())};
}

bool Surface::MatchesPageActionTarget(const PageActionTarget& target) const {
  const auto current = CurrentPageActionTarget();
  return current && current->page.get() == target.page.get() &&
         current->entry_id == target.entry_id &&
         current->origin == target.origin &&
         current->document.AsRenderFrameHostIfValid() ==
             target.document.AsRenderFrameHostIfValid();
}

void Surface::OpenPageActions() {
  if (HasModalOverlay() || !GetWidget()->IsActive() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning())) {
    return;
  }
  auto target = CurrentPageActionTarget();
  if (!target)
    return;
  CancelSidebarDrag();
  ResetSidebarReveal();
  window_->DismissFind(false);
  inspector_target_.reset();
  Observe(target->page.get());
  page_action_target_ = std::move(target);
  page_actions_origin_->SetText(page_action_target_->origin);
  page_actions_origin_->SetCustomTooltipText(page_action_target_->origin);
  auto* page = page_action_target_->page.get();
  inspector_button_->SetEnabled(DevToolsWindow::AllowDevToolsFor(
      Profile::FromBrowserContext(page->GetBrowserContext()), page));
  page_actions_button_->GetViewAccessibility().SetIsExpanded();
  SetBrowsingModal(true);
  page_actions_scrim_->SetVisible(true);
  page_actions_panel_->SetVisible(true);
  InvalidateLayout();
  if (inspector_button_->GetEnabled())
    inspector_button_->RequestFocus();
  else
    page_actions_panel_->RequestFocus();
}

void Surface::DismissPageActions(bool restore_focus) {
  if (!page_action_target_)
    return;
  Observe(nullptr);
  page_action_target_.reset();
  if (auto* focus = GetFocusManager();
      focus && page_actions_panel_->Contains(focus->GetFocusedView())) {
    focus->ClearFocus();
  }
  page_actions_panel_->SetVisible(false);
  page_actions_scrim_->SetVisible(false);
  page_actions_button_->GetViewAccessibility().SetIsCollapsed();
  SetBrowsingModal(false);
  if (restore_focus)
    RestoreBrowsingFocus();
}

void Surface::OpenInspector() {
  if (!page_action_target_ || !MatchesPageActionTarget(*page_action_target_)) {
    DismissPageActions(false);
    return;
  }
  auto* page = page_action_target_->page.get();
  if (!DevToolsWindow::AllowDevToolsFor(
          Profile::FromBrowserContext(page->GetBrowserContext()), page)) {
    return;
  }
  auto target = std::move(*page_action_target_);
  DismissPageActions(false);
  if (!MatchesPageActionTarget(target))
    return;
  window_->Run(Command::kDevTools);
  auto* tools =
      DevToolsWindow::GetInstanceForInspectedWebContents(target.page.get());
  if (auto* frontend =
          tools ? tools->GetDevToolsWebContents().get() : nullptr) {
    inspector_target_ = std::move(target);
    Observe(frontend);
  } else if (GetWidget()->IsActive() && MatchesPageActionTarget(target)) {
    RestoreBrowsingFocus();
  }
}

void Surface::DidStartNavigation(content::NavigationHandle* handle) {
  if (page_action_target_ && handle->IsInPrimaryMainFrame()) {
    DismissPageActions(false);
    page_actions_button_->SetEnabled(false);
  }
}

void Surface::PrimaryPageChanged(content::Page&) {
  DismissPageActions(false);
}

void Surface::PrimaryMainFrameRenderProcessGone(base::TerminationStatus) {
  if (page_action_target_) {
    DismissPageActions(false);
    page_actions_button_->SetEnabled(false);
  }
}

void Surface::WebContentsDestroyed() {
  if (page_action_target_) {
    DismissPageActions(false);
    page_actions_button_->SetEnabled(false);
  } else if (inspector_target_) {
    Observe(nullptr);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&Surface::RestoreInspectorFocus,
                                  weak_factory_.GetWeakPtr()));
  }
}

void Surface::RestoreInspectorFocus() {
  if (!inspector_target_ || web_contents() || !GetWidget()->IsActive())
    return;
  auto target = std::exchange(inspector_target_, std::nullopt);
  if (!HasModalOverlay() && MatchesPageActionTarget(*target))
    RestoreBrowsingFocus();
}

void Surface::RestoreBrowsingFocus() {
  if (page_)
    page_->RequestFocus();
  else if (store_.sidebar_visible())
    address_->RequestFocus();
  else
    empty_->RequestFocus();
}

bool Surface::HasRegularTabHost() const {
  return panes_.front().web->GetWidget() == GetWidget();
}

void Surface::FocusRegularTab(content::WebContents* page) {
  if (page_ && page_->web_contents() == page && !HasModalOverlay())
    page_->RequestFocus();
}

void Surface::BlockPageEvents() {
  page_event_blockers_.clear();
  for (const auto& pane : panes_) {
    auto* contents = pane.web->web_contents();
    auto* native_view = contents ? contents->GetNativeView() : nullptr;
    if (!native_view)
      continue;
    auto* captured = aura::client::GetCaptureWindow(native_view);
    if (captured && native_view->Contains(captured))
      captured->ReleaseCapture();
    page_event_blockers_.push_back(
        std::make_unique<aura::ScopedWindowEventTargetingBlocker>(native_view));
  }
}

void Surface::AnimateCommandBar() {
  ui::Layer* scrim = scrim_->layer();
  ui::Layer* panel = panel_->layer();
  scrim->GetAnimator()->AbortAllAnimations();
  panel->GetAnimator()->AbortAllAnimations();
  const auto duration =
      gfx::Animation::RichAnimationDuration(base::Milliseconds(
          command_open_ ? appearance::kCommandBarOpenMilliseconds
                        : appearance::kCommandBarCloseMilliseconds));
  if (!command_open_ && duration.is_zero()) {
    HideCommandBarLayers();
    return;
  }
  if (command_open_ && !panel_->GetVisible()) {
    scrim->SetOpacity(0);
    panel->SetOpacity(0);
    panel->SetTransform(
        gfx::Transform::MakeTranslation(0, kCommandEntranceOffset));
    scrim_->SetVisible(true);
    panel_->SetVisible(true);
  }
  if (duration.is_zero()) {
    scrim->SetOpacity(1);
    panel->SetOpacity(1);
    panel->SetTransform(gfx::Transform());
    return;
  }
  const float opacity = command_open_ ? 1.0f : 0.0f;
  views::AnimationBuilder animation;
  if (!command_open_) {
    animation.OnEnded(base::BindOnce(&Surface::HideCommandBarLayers,
                                     weak_factory_.GetWeakPtr()));
  }
  auto& sequence = animation.Once()
                       .SetDuration(duration)
                       .SetOpacity(scrim, opacity, gfx::Tween::EASE_OUT)
                       .SetOpacity(panel, opacity, gfx::Tween::EASE_OUT);
  if (command_open_)
    sequence.SetTransform(panel, gfx::Transform(), gfx::Tween::EASE_OUT);
}

void Surface::HideCommandBarLayers() {
  panel_->SetVisible(false);
  scrim_->SetVisible(false);
  command_provider_->SetVisible(false);
  command_scroll_->SetVisible(false);
}

bool Surface::ShowFind(bool focus) {
  if (space_editor_)
    return false;
  DismissPageActions(false);
  if (command_open_)
    Dismiss();
  find_bar_->SetVisible(true);
  if (focus) {
    find_input_->RequestFocus();
    find_input_->SelectAll(false);
  }
  return true;
}

void Surface::HideFind() {
  find_bar_->SetVisible(false);
}

void Surface::UpdateFindCount(int total, int ordinal, bool final) {
  const bool has_text = !find_input_->GetText().empty();
  const std::u16string count =
      base::NumberToString16(ordinal) + u" of " + base::NumberToString16(total);
  find_count_->SetText(count);
  find_count_->SetVisible(has_text);
  find_previous_->SetEnabled(has_text);
  find_next_->SetEnabled(has_text);
  if (has_text && final)
    find_count_->GetViewAccessibility().AnnouncePolitely(count);
}

void Surface::Find(bool forward, bool next) {
  window_->FindText(find_input_->GetText(), forward, next);
}

void Surface::ContentsChanged(views::Textfield* field,
                              const std::u16string& text) {
  if (tab_rename_ && field == tab_rename_->field)
    return;
  if (field == find_input_) {
    Find(true, false);
    return;
  }
  if (!command_open_)
    return;
  if (ranked_command_) {
    window_->EditCommandBar(text);
    RefreshCommandRows();
    return;
  }
  result_->SetVisible(true);
  destination_ = window_->Resolve(text, new_tab_);
  result_->SetText(destination_.label.empty()
                       ? u"Enter a web address or search."
                       : destination_.label);
  result_->SetEnabled(destination_.url.is_valid());
  result_->GetViewAccessibility().SetIsSelected(destination_.url.is_valid());
}

bool Surface::HandleKeyEvent(views::Textfield* field,
                             const ui::KeyEvent& event) {
  if (event.type() != ui::EventType::kKeyPressed || field->IsIMEComposing())
    return false;
  if (tab_rename_ && field == tab_rename_->field) {
    if (event.key_code() != ui::VKEY_ESCAPE &&
        event.key_code() != ui::VKEY_RETURN) {
      return false;
    }
    QueueTabRename(event.key_code() == ui::VKEY_RETURN, true);
    return true;
  }
  if (field == find_input_) {
    if (event.key_code() == ui::VKEY_ESCAPE)
      return window_->DismissFind(true);
    if (event.key_code() == ui::VKEY_RETURN) {
      Find(!event.IsShiftDown(), true);
      return true;
    }
    return false;
  }
  switch (event.key_code()) {
    case ui::VKEY_ESCAPE:
      Dismiss();
      return true;
    case ui::VKEY_RETURN:
      Submit(std::nullopt, false);
      return true;
    case ui::VKEY_UP:
    case ui::VKEY_DOWN:
      if (ranked_command_) {
        window_->MoveCommandSelection(event.key_code() == ui::VKEY_UP ? -1 : 1);
        RefreshCommandRows();
        return true;
      }
      return destination_.url.is_valid();
    case ui::VKEY_TAB:
      if (ranked_command_ && !event.IsShiftDown()) {
        const auto rows = window_->CommandRows();
        if (std::ranges::any_of(rows, [](const auto& row) {
              return row.selected && row.type == CommandRowType::kProvider;
            })) {
          Submit(std::nullopt, true);
          return true;
        }
      }
      return false;
    case ui::VKEY_BACK:
      if (ranked_command_ && input_->GetText().empty() &&
          !window_->CommandProvider().empty()) {
        window_->ClearCommandProvider();
        RefreshCommandRows();
        return true;
      }
      return false;
    default:
      return false;
  }
}

void Surface::Submit(std::optional<size_t> row, bool provider_only) {
  if (!command_open_)
    return;
  if (ranked_command_) {
    switch (window_->SubmitCommand(row, provider_only)) {
      case CommandSubmission::kDismiss:
        Dismiss();
        break;
      case CommandSubmission::kProvider:
        input_->SetText(u"");
        RefreshCommandRows();
        input_->RequestFocus();
        break;
      case CommandSubmission::kNone:
        RefreshCommandRows();
        break;
    }
    return;
  }
  if (destination_.url.is_valid()) {
    const GURL url = destination_.url;
    Dismiss();
    window_->Submit(url, new_tab_);
  }
}

void Surface::RefreshCommandRows() {
  if (!ranked_command_ || !command_open_)
    return;
  auto rows = window_->CommandRows();
  const bool no_results = rows.empty();
  if (no_results) {
    rows.push_back({window_->CommandHistoryUnavailable()
                        ? u"History is unavailable."
                        : u"Enter a web address or search.",
                    {},
                    {},
                    false,
                    false});
  }
  const auto provider = window_->CommandProvider();
  command_provider_->SetText(provider);
  command_provider_->SetVisible(!provider.empty());
  result_->SetVisible(false);
  command_scroll_->SetVisible(true);
  while (command_buttons_.size() < rows.size()) {
    size_t index = command_buttons_.size();
    auto* control =
        command_rows_->AddChildView(std::make_unique<views::MdTextButton>(
            base::BindRepeating(&Surface::Submit, base::Unretained(this),
                                std::optional<size_t>(index), false),
            u""));
    control->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    control->SetElideBehavior(gfx::ELIDE_TAIL);
    control->SetPreferredSize(gfx::Size(1, appearance::kCommandBarRowHeight));
    command_buttons_.push_back(control);
  }
  while (command_buttons_.size() > rows.size()) {
    auto* control = command_buttons_.back().get();
    command_buttons_.pop_back();
    command_rows_->RemoveChildViewT(control);
  }
  command_selection_.reset();
  for (size_t index = 0; index < rows.size(); ++index) {
    const auto& row = rows[index];
    auto* control = command_buttons_[index].get();
    auto label = row.title;
    if (!row.detail.empty())
      label += u" · " + row.detail;
    if (!row.action.empty())
      label += u" · " + row.action;
    control->SetText(label);
    control->SetTooltipText(label);
    control->GetViewAccessibility().SetName(label);
    control->GetViewAccessibility().SetIsSelected(row.selected);
    control->SetStyle(row.selected ? ui::ButtonStyle::kTonal
                                   : ui::ButtonStyle::kText);
    control->SetEnabled(row.enabled);
    if (row.selected)
      command_selection_ = index;
  }
  InvalidateLayout();
}

bool Surface::AcceleratorPressed(const ui::Accelerator& accelerator) {
  if (tab_reorder_drag_) {
    CancelTabReorder();
    if (accelerator.key_code() == ui::VKEY_ESCAPE)
      return true;
  }
  if (page_action_target_) {
    if (accelerator.key_code() == ui::VKEY_F12) {
      OpenInspector();
      return true;
    }
    DismissPageActions(true);
    if (accelerator.key_code() == ui::VKEY_ESCAPE ||
        accelerator.key_code() == ui::VKEY_W) {
      return true;
    }
  }
  if (space_editor_) {
    if (accelerator.key_code() == ui::VKEY_ESCAPE) {
      if (space_editor_->IsComposingText())
        return false;
      CloseSpaceEditor(true);
    } else if (accelerator.IsAltDown()) {
      return window_->HandleSpaceShortcut(accelerator.key_code(),
                                          accelerator.IsCtrlDown(), true);
    }
    return true;
  }
  if ((command_open_ && input_->IsIMEComposing()) ||
      (find_bar_->GetVisible() && find_input_->IsIMEComposing()) ||
      (tab_rename_ && tab_rename_->field->IsIMEComposing()))
    return false;
  if (accelerator.IsAltDown()) {
    return window_->HandleSpaceShortcut(accelerator.key_code(),
                                        accelerator.IsCtrlDown(), true);
  }
  switch (accelerator.key_code()) {
    case ui::VKEY_T:
      window_->Run(Command::kNewTab);
      return true;
    case ui::VKEY_L:
      window_->Run(Command::kLocation);
      return true;
    case ui::VKEY_W:
      if (command_open_)
        Dismiss();
      else
        window_->Run(Command::kCloseTab);
      return true;
    case ui::VKEY_N:
    case ui::VKEY_S:
      return HandlePlatformShortcut(accelerator.key_code(),
                                    accelerator.IsShiftDown());
    case ui::VKEY_F:
      window_->Run(Command::kFind);
      return true;
    case ui::VKEY_G:
      window_->Run(accelerator.IsShiftDown() ? Command::kFindPrevious
                                             : Command::kFindNext);
      return true;
    case ui::VKEY_ESCAPE:
      if (!command_open_)
        return window_->DismissFind(true);
      Dismiss();
      return true;
    case ui::VKEY_R:
      if (!command_open_)
        window_->Run(Command::kReload);
      return true;
    case ui::VKEY_F12:
      if (!command_open_)
        window_->Run(Command::kDevTools);
      return true;
    default:
      return false;
  }
}

}  // namespace

std::unique_ptr<Desktop> CreateWindow(Profile* profile,
                                      base::OnceClosure closed) {
  return std::make_unique<LinuxWindow>(profile, std::move(closed));
}

}  // namespace aven
