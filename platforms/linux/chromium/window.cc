#include "aven_desktop/desktop.h"
#include "aven_desktop/aven_core_bridge.h"
#include "aven_desktop/media_scan.h"

#include <fcntl.h>
#include <sys/stat.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <map>
#include <memory>
#include <optional>
#include <ranges>
#include <string_view>
#include <utility>
#include <vector>

#include "aven_desktop/appearance.h"
#include "aven_desktop/shared_icons.h"
#include "aven_desktop/aven_menu_mark.h"
#include "aven_desktop/aven_store.h"
#include "aven_desktop/split_frames.h"
#include "aven_desktop/split_drop.h"
#include "cc/paint/path_effect.h"
#include "ui/gfx/paint_vector_icon.h"
#include "ui/gfx/text_utils.h"
#include "aven_desktop/space_backdrop.h"
#include "aven_desktop/space_editor.h"
#include "aven_desktop/space_action_dialog.h"
#include "aven_desktop/workspace_create.h"
#include "aven_desktop/library_colors.h"
#include "aven_desktop/spaces_manager.h"
#include "aven_desktop/private_space_dialog.h"
#include "base/base64.h"
#include "base/containers/flat_set.h"
#include "base/files/file.h"
#include "base/files/file_enumerator.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/i18n/time_formatting.h"
#include "base/json/string_escape.h"
#include "base/memory/raw_ref.h"
#include "base/memory/weak_ptr.h"
#include "base/nix/xdg_util.h"
#include "base/numerics/byte_conversions.h"
#include "base/posix/eintr_wrapper.h"
#include "base/scoped_observation.h"
#include "base/no_destructor.h"
#include "base/task/bind_post_task.h"
#include "ui/accessibility/ax_action_data.h"
#include "ui/compositor/compositor.h"
#include "ui/compositor/compositor_animation_observer.h"
#include "ui/events/devices/haptic_touchpad_effects.h"
#include "ui/ozone/public/input_controller.h"
#include "ui/ozone/public/ozone_platform.h"
#include "ui/events/platform/platform_event_observer.h"
#include "ui/events/platform/platform_event_source.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "cc/paint/paint_flags.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "chrome/browser/devtools/devtools_window.h"
#include "chrome/browser/download/download_core_service.h"
#include "chrome/browser/download/download_core_service_factory.h"
#include "chrome/browser/platform_util.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/color/chrome_color_id.h"
#include "chrome/browser/ui/javascript_dialogs/chrome_javascript_app_modal_dialog_view_factory.h"
#include "chrome/browser/ui/simple_message_box.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "components/vector_icons/vector_icons.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "components/download/public/common/download_item.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/weak_document_ptr.h"
#include "net/base/mime_util.h"
#include "services/data_decoder/public/cpp/decode_image.h"
#include "skia/ext/image_operations.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "third_party/skia/include/core/SkCanvas.h"
#include "ui/accessibility/ax_enums.mojom.h"
#include "ui/aura/client/capture_client.h"
#include "ui/aura/scoped_window_event_targeting_blocker.h"
#include "ui/aura/scoped_window_targeter.h"
#include "ui/aura/window.h"
#include "ui/aura/window_tree_host.h"
#include "ui/aura/window_targeter.h"
#include "ui/base/accelerators/accelerator.h"
#include "ui/base/clipboard/clipboard.h"
#include "ui/base/clipboard/clipboard_format_type.h"
#include "ui/base/clipboard/file_info.h"
#include "ui/base/cursor/cursor.h"
#include "ui/base/dragdrop/mojom/drag_drop_types.mojom.h"
#include "ui/base/dragdrop/os_exchange_data.h"
#include "ui/base/hit_test.h"
#include "ui/base/ime/text_input_client.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/metadata/metadata_impl_macros.h"
#include "ui/base/models/image_model.h"
#include "ui/base/models/simple_combobox_model.h"
#include "ui/base/mojom/menu_source_type.mojom-shared.h"
#include "ui/base/ui_base_types.h"
#include "ui/color/color_id.h"
#include "ui/color/color_mixer.h"
#include "ui/color/color_provider.h"
#include "ui/color/color_provider_key.h"
#include "ui/color/color_provider_manager.h"
#include "ui/color/color_recipe.h"
#include "ui/compositor/layer.h"
#include "ui/compositor/layer_animator.h"
#include "ui/display/screen.h"
#include "ui/events/event.h"
#include "ui/events/event_handler.h"
#include "ui/events/event_target.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/animation/animation_delegate.h"
#include "ui/gfx/animation/linear_animation.h"
#include "ui/gfx/animation/slide_animation.h"
#include "ui/gfx/animation/tween.h"
#include "ui/gfx/canvas.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/geometry/insets.h"
#include "ui/gfx/geometry/cubic_bezier.h"
#include "ui/gfx/geometry/point.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "ui/gfx/image/image_skia_source.h"
#include "ui/menus/simple_menu_model.h"
#include "ui/native_theme/native_theme.h"
#include "ui/ozone/public/ozone_platform.h"
#include "ui/platform_window/extensions/wayland_extension.h"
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
#include "ui/views/controls/focus_ring.h"
#include "ui/views/controls/highlight_path_generator.h"
#include "ui/views/controls/image_view.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/menu/menu_runner.h"
#include "ui/views/controls/native/native_view_host.h"
#include "ui/views/controls/scroll_view.h"
#include "ui/views/controls/textarea/textarea.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/controls/textfield/textfield_controller.h"
#include "ui/views/controls/webview/webview.h"
#include "ui/views/drag_controller.h"
#include "ui/views/focus/focus_manager.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/view.h"
#include "ui/views/view_class_properties.h"
#include "ui/views/view_utils.h"
#include "ui/views/view_observer.h"
#include "ui/views/view_tracker.h"
#include "ui/views/widget/desktop_aura/desktop_window_tree_host_platform.h"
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
constexpr int kAddressY = (kTitleHeight - appearance::kAddressHeight) / 2;
constexpr int kPageEdgeGap =
    kTitleHeight - (kAddressY + appearance::kAddressHeight);
constexpr int kTitleButtonWidth = 28;
constexpr int kTitleLogoSize = 36;
constexpr int kTitleResizeInset = 5;
constexpr int kPageActionsWidth = 304;
constexpr int kPageActionsInset = 14;
constexpr int kSidebarRevealEdge = 8;
constexpr auto kSidebarRevealDelay = base::Milliseconds(100);
constexpr auto kSidebarHideDelay = base::Milliseconds(220);
constexpr int kEssentialColumns = 4;
constexpr int kEssentialRows = 3;
constexpr int kEssentialGridCapacity = kEssentialRows * kEssentialColumns;
constexpr int kEssentialTileHeight = 52;
constexpr int kEssentialGap = 8;
constexpr int kEssentialIconSize = 24;
constexpr int kTabFaviconSize = 16;
constexpr int kTabContentInset = 12;
constexpr int kPinSectionHeaderHeight = 28;
// Match the regular macOS sidebar's vertical layout in logical units.
constexpr int kSidebarRowGap = 3;
constexpr int kSpaceHeadingTopPadding = 14;
constexpr int kEssentialsToHeadingGap = 8 + kSpaceHeadingTopPadding;
constexpr int kPinsDividerHeight = 20;
constexpr int kNewTabHeight = 36;
constexpr int kSidebarInset = 10;
constexpr auto kSidebarHoverFade = base::Milliseconds(140);
constexpr auto kSidebarDockMotion = base::Milliseconds(260);
constexpr auto kSidebarSpaceMotion = base::Milliseconds(240);
constexpr auto kSidebarDisclosureMotion = base::Milliseconds(180);

double SidebarSlideCurve(double progress) {
  static const gfx::CubicBezier curve(0.32, 0.72, 0, 1);
  return curve.Solve(progress);
}

double SidebarSpring(double progress,
                     base::TimeDelta duration,
                     double response,
                     double damping) {
  if (progress >= 1)
    return 1;
  const double time = progress * duration.InSecondsF();
  constexpr double kTwoPi = 6.283185307179586;
  const double frequency = kTwoPi / response;
  const double decay = frequency * damping;
  const double oscillation = frequency * std::sqrt(1 - damping * damping);
  return 1 - std::exp(-decay * time) *
                 (std::cos(oscillation * time) +
                  decay / oscillation * std::sin(oscillation * time));
}

class SidebarMotion final : public gfx::AnimationDelegate {
 public:
  explicit SidebarMotion(base::RepeatingClosure update)
      : update_(std::move(update)) {}

  void Start(base::TimeDelta duration) {
    animation_.Stop();
    duration_ = duration;
    animation_.SetDuration(duration);
    animation_.Start();
  }
  void Stop() { animation_.Stop(); }
  bool running() const { return animation_.is_animating(); }
  double progress() const {
    return running() ? animation_.GetCurrentValue() : 1;
  }
  double spring(double response, double damping) const {
    return SidebarSpring(progress(), duration_, response, damping);
  }

 private:
  void AnimationProgressed(const gfx::Animation*) override { update_.Run(); }
  void AnimationEnded(const gfx::Animation*) override { update_.Run(); }

  base::RepeatingClosure update_;
  gfx::LinearAnimation animation_{this};
  base::TimeDelta duration_;
};
constexpr int kSidebarFooterButtonSize = 32;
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
  kMenuAddToEssentials,
  kMenuMoveToPins,
  kMenuMoveToTabs,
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
  return ui::ImageModel::FromVectorIcon(icons::Vector("slider.horizontal.3"),
                                        color, 16);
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


void AddLibraryColorMixer(ui::ColorProvider* provider,
                          const ui::ColorProviderKey& key) {
  auto& mixer = provider->AddMixer();
  if (key.forced_colors != ui::ColorProviderKey::ForcedColors::kNone ||
      key.contrast_mode == ui::ColorProviderKey::ContrastMode::kHigh) {
    mixer[kColorLibrarySurface] = {ui::kColorWindowBackground};
    mixer[kColorLibraryCard] = {ui::kColorSysSurface};
    mixer[kColorLibraryText] = {ui::kColorSysOnSurface};
    mixer[kColorLibrarySecondary] = {ui::kColorSysOnSurface};
    mixer[kColorLibraryButton] = {ui::kColorButtonBackground};
    mixer[kColorLibraryControl] = {ui::kColorSysSurfaceVariant};
    mixer[kColorLibrarySelection] = {ui::kColorSysStateFocusHighlight};
    mixer[kColorLibraryField] = {ui::kColorTextfieldBackground};
    mixer[kColorLibraryTile] = {ui::kColorSysSurfaceVariant};
    mixer[kColorLibraryClipboard] = {ui::kColorSysSurfaceVariant};
    mixer[kColorLibraryHover] = {ui::kColorSysStateHoverOnSubtle};
    mixer[kColorLibraryFocus] = {ui::kColorSysStateFocusRing};
    mixer[kColorLibraryTextSelection] = {
        ui::kColorTextfieldSelectionBackground};
    mixer[kColorLibrarySelectedText] = {ui::kColorTextfieldSelectionForeground};
    return;
  }

  // Aven's WinUI fallback palette until Linux Library supports Space themes.
  const bool dark = key.color_mode == ui::ColorProviderKey::ColorMode::kDark;
  const SkColor primary =
      dark ? SkColorSetRGB(245, 247, 250) : SkColorSetRGB(26, 32, 43);
  const SkColor accent = BackdropColor(dark ? appearance::kDarkFallbackAccent
                                            : appearance::kLightFallbackAccent,
                                       1)
                             .toSkColor();
  auto tint = [primary](double opacity) {
    return SkColorSetA(primary,
                       static_cast<SkAlpha>(std::lround(opacity * 255)));
  };
  mixer[kColorLibrarySurface] = {
      dark ? BackdropColor(appearance::kDarkBackground, 1).toSkColor()
           : SK_ColorWHITE};
  mixer[kColorLibraryCard] = {dark ? SkColorSetRGB(35, 39, 46)
                                   : SkColorSetRGB(248, 249, 252)};
  mixer[kColorLibraryText] = {primary};
  mixer[kColorLibrarySecondary] = {tint(0.72)};
  mixer[kColorLibraryButton] = {SK_ColorTRANSPARENT};
  mixer[kColorLibraryControl] = {tint(appearance::kAddressBackgroundOpacity)};
  mixer[kColorLibrarySelection] = {tint(appearance::kTabRowSelectedOpacity)};
  mixer[kColorLibraryField] = {tint(0.075)};
  mixer[kColorLibraryTile] = {tint(0.04)};
  mixer[kColorLibraryClipboard] = {tint(0.055)};
  mixer[kColorLibraryHover] = {tint(appearance::kSidebarButtonHoverOpacity)};
  mixer[kColorLibraryFocus] = {accent};
  mixer[kColorLibraryTextSelection] = {accent};
  mixer[kColorLibrarySelectedText] = {dark ? SK_ColorBLACK : SK_ColorWHITE};
}

void ConfigureLibraryButton(views::MdTextButton* button) {
  button->SetStyle(ui::ButtonStyle::kText);
  button->SetEnabledTextColors(kColorLibraryText);
  button->SetBgColorIdOverride(kColorLibraryButton);
  views::FocusRing::Get(button)->SetColorId(kColorLibraryFocus);
  views::InkDrop::Get(button)->SetBaseColorCallback(base::BindRepeating(
      [](views::MdTextButton* view) {
        return view->GetColorProvider()->GetColor(kColorLibraryHover);
      },
      base::Unretained(button)));
}

void SetLibraryButtonIcon(views::LabelButton* button,
                          std::u16string title,
                          std::string_view glyph,
                          int size = 16) {
  SetSharedButtonIcon(button, std::move(title), glyph, size);
  button->SetImageModel(views::Button::STATE_NORMAL,
                        ui::ImageModel::FromVectorIcon(
                            icons::Vector(glyph), kColorLibraryText, size));
}

void ConfigureLibraryField(views::Textfield* field) {
  field->SetTextColorId(kColorLibraryText);
  field->SetPlaceholderTextColorId(kColorLibrarySecondary);
  field->SetBackgroundColor(kColorLibraryField);
  field->SetSelectionBackgroundColorId(kColorLibraryTextSelection);
  field->SetSelectionTextColorId(kColorLibrarySelectedText);
  views::FocusRing::Get(field)->SetColorId(kColorLibraryFocus);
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

void DisableSubpixelRendering(views::View& root) {
  if (auto* label = views::AsViewClass<views::Label>(&root))
    label->SetSubpixelRenderingEnabled(false);
  for (auto& child : root.children())
    DisableSubpixelRendering(*child);
}

bool IsLibraryMedia(std::string_view mime) {
  return mime.starts_with("image/") || mime.starts_with("video/") ||
         mime.starts_with("audio/");
}

struct LibraryMediaFile {
  base::FilePath path;
  base::Time modified;
  std::string mime;
};

using LibraryMediaScan =
    std::pair<std::vector<LibraryMediaFile>, std::u16string>;

LibraryMediaScan ReadLibraryMediaFolders() {
  AvenMediaScanBudget budget{};
  base::flat_set<base::FilePath> seen;
  LibraryMediaScan result;
  auto& [files, notice] = result;
  const auto report = [&](const std::u16string& message) {
    if (!notice.empty())
      notice += u" ";
    notice += message;
  };
  for (const auto& [name, fallback] : {std::pair{"PICTURES", "Pictures"},
                                       {"VIDEOS", "Videos"},
                                       {"MUSIC", "Music"}}) {
    if (budget.entries_limited)
      break;
    const auto root = base::nix::GetXDGUserDirectory(name, fallback);
    if (root.empty() || root == base::GetHomeDir())
      continue;
    std::vector pending{root};
    bool unreadable = false;
    while (!pending.empty() && AvenMediaScanHasRoom(&budget)) {
      auto directory = std::move(pending.back());
      pending.pop_back();
      struct stat info;
      if (lstat(directory.value().c_str(), &info) != 0 ||
          !S_ISDIR(info.st_mode)) {
        unreadable = true;
        continue;
      }
      base::FileEnumerator entries(
          directory, false,
          base::FileEnumerator::FILES | base::FileEnumerator::DIRECTORIES |
              base::FileEnumerator::SHOW_SYM_LINKS,
          {}, base::FileEnumerator::FolderSearchPolicy::MATCH_ONLY,
          base::FileEnumerator::ErrorPolicy::STOP_ENUMERATION);
      for (auto path = entries.Next(); !path.empty(); path = entries.Next()) {
        if (!AvenMediaScanVisit(&budget))
          break;
        if (path.BaseName().value().starts_with('.') ||
            !seen.insert(path).second)
          continue;
        const auto details = entries.GetInfo();
        if (details.IsDirectory()) {
          pending.push_back(std::move(path));
          continue;
        }
        std::string mime;
        if (S_ISREG(details.stat().st_mode) &&
            net::GetWellKnownMimeTypeFromFile(path, &mime) &&
            IsLibraryMedia(mime)) {
          files.push_back({std::move(path), details.GetLastModifiedTime(),
                           std::move(mime)});
        }
      }
      if (!budget.entries_limited && entries.GetError() != base::File::FILE_OK)
        unreadable = true;
    }
    if (unreadable)
      report(u"Couldn’t read all of " + base::ASCIIToUTF16(fallback) + u".");
  }
  if (budget.entries_limited)
    report(u"Folder scan stopped after 50,000 entries.");
  std::ranges::sort(files, std::greater{}, &LibraryMediaFile::modified);
  files.resize(AvenMediaScanRetain(&budget, files.size()));
  if (budget.files_limited)
    report(u"Showing the 2,000 most recent files found in these folders.");
  return result;
}

enum class LibrarySection { kMedia, kDownloads, kArchive, kSpaces };

constexpr int kLibraryRailWidth = 80;
constexpr int kMediaDividerWidth = 6;
constexpr auto kMediaPreviewDuration = base::Milliseconds(240);

std::optional<base::File> OpenLibraryPreviewFile(const base::FilePath& path,
                                                 int64_t& size) {
  const int fd = HANDLE_EINTR(open(
      path.value().c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK));
  if (fd < 0)
    return std::nullopt;
  base::File file(fd);
  struct stat info;
  if (fstat(fd, &info) != 0 || !S_ISREG(info.st_mode) || info.st_size < 0)
    return std::nullopt;
  size = info.st_size;
  return file;
}

std::vector<uint8_t> ReadLibraryPreviewBytes(const base::FilePath& path,
                                             int64_t limit) {
  int64_t size;
  auto file = OpenLibraryPreviewFile(path, size);
  if (!file || size == 0 || size > limit)
    return {};
  std::vector<uint8_t> bytes(static_cast<size_t>(size));
  return file->ReadAtCurrentPosAndCheck(bytes) ? std::move(bytes)
                                               : std::vector<uint8_t>{};
}

std::optional<std::u16string> ReadLibraryText(const base::FilePath& path) {
  constexpr int64_t kMaxBytes = 1024 * 1024;
  int64_t size;
  auto file = OpenLibraryPreviewFile(path, size);
  if (!file)
    return std::nullopt;
  std::string bytes(static_cast<size_t>(std::min(size, kMaxBytes)), '\0');
  if (!bytes.empty() &&
      !file->ReadAtCurrentPosAndCheck(base::as_writable_byte_span(bytes)))
    return std::nullopt;
  if (bytes.find('\0') != std::string::npos)
    return std::nullopt;
  const bool truncated = size > kMaxBytes;
  const size_t length = bytes.size();
  while (truncated && length - bytes.size() < 3 && !base::IsStringUTF8(bytes))
    bytes.pop_back();
  if (!base::IsStringUTF8(bytes))
    return std::nullopt;
  auto text = base::UTF8ToUTF16(bytes);
  if (truncated)
    text +=
        u"\n\nPreview truncated after 1 MiB. Open the file to read the rest.";
  return text;
}

void DecodeLibraryImage(const base::FilePath& path,
                        data_decoder::DecodeImageCallback callback) {
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&ReadLibraryPreviewBytes, path, 16 * 1024 * 1024),
      base::BindOnce(
          [](data_decoder::DecodeImageCallback callback,
             std::vector<uint8_t> bytes) {
            if (bytes.empty()) {
              std::move(callback).Run(SkBitmap());
              return;
            }
            data_decoder::DecodeImageIsolated(
                bytes, data_decoder::mojom::ImageCodec::kDefault, true,
                16 * 1024 * 1024, gfx::Size(), std::move(callback));
          },
          std::move(callback)));
}

ui::ImageModel LibraryThumbnail(const SkBitmap& bitmap, const gfx::Size& size) {
  if (bitmap.isNull())
    return {};
  const double scale =
      std::min(size.width() / static_cast<double>(bitmap.width()),
               size.height() / static_cast<double>(bitmap.height()));
  const SkBitmap resized = skia::ImageOperations::Resize(
      bitmap, skia::ImageOperations::RESIZE_BETTER,
      std::max(1, static_cast<int>(bitmap.width() * scale)),
      std::max(1, static_cast<int>(bitmap.height() * scale)));
  return ui::ImageModel::FromImageSkia(
      gfx::ImageSkia::CreateFrom1xBitmap(resized));
}

bool IsLibraryInlinePreview(std::string_view mime) {
  return mime == "application/pdf" || mime.starts_with("audio/") ||
         mime.starts_with("video/");
}

class LibraryInlinePreview final : public views::WebView {
  METADATA_HEADER(LibraryInlinePreview, views::WebView)

 public:
  using ReportStatus = base::RepeatingCallback<void(std::u16string)>;

  LibraryInlinePreview(content::BrowserContext* context,
                       std::string mime,
                       ReportStatus status)
      : WebView(context), mime_(std::move(mime)), status_(std::move(status)) {
    SetFocusBehavior(FocusBehavior::ALWAYS);
    SetVisible(false);
    GetViewAccessibility().SetName(mime_ == "application/pdf" ? u"PDF preview"
                                   : mime_.starts_with("audio/")
                                       ? u"Audio preview"
                                       : u"Video preview");
  }

  void SetNativeContentVisible(bool visible) {
    holder()->SetVisible(visible);
    GetViewAccessibility().SetIsInvisible(!visible);
    SetFocusBehavior(visible ? FocusBehavior::ALWAYS : FocusBehavior::NEVER);
  }

  void Load(base::FilePath path, bool dark) {
    constexpr int64_t kPreviewByteLimit = 64 * 1024 * 1024;
    // The preview document receives only the selected bytes. It has an opaque
    // origin and cannot fetch the original path or any network resource.
    constexpr std::string_view kDocument = R"HTML(<!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy"
              content="default-src 'none'; style-src 'unsafe-inline';
                       media-src blob:; frame-src blob:; base-uri 'none';
                       form-action 'none'">
        <style>
          :root { color-scheme: light dark }
          html, body { height: 100%; margin: 0 }
          body { display: grid; place-items: center; overflow: hidden;
                 font: 14px system-ui }
          audio { width: min(90%, 420px) }
          video, iframe { width: 100%; height: 100%; min-width: 0;
                          min-height: 0; border: 0 }
          video { object-fit: contain }
          [hidden] { display: none }
        </style>
        <title>Library Preview</title>
        <p id="unavailable" role="status" hidden>Preview Unavailable</p>
        )HTML";
    const std::string element =
        mime_ == "application/pdf"
            ? "<iframe id='preview' title='PDF document' "
              "referrerpolicy='no-referrer'></iframe>"
        : mime_.starts_with("audio/")
            ? "<audio id='preview' controls controlslist='nodownload' "
              "aria-label='Audio'></audio>"
            : "<video id='preview' controls playsinline "
              "controlslist='nodownload nofullscreen noremoteplayback' "
              "disablepictureinpicture aria-label='Video'></video>";
    std::string document(kDocument);
    document += dark ? "<style>:root {color-scheme:dark}</style>"
                     : "<style>:root {color-scheme:light}</style>";
    document += element;
    document_url_ =
        GURL("data:text/html;base64," + base::Base64Encode(document));
    auto* contents = GetWebContents(document_url_);
    contents->SetPageBaseBackgroundColor(SK_ColorTRANSPARENT);
    contents->GetController().LoadURL(document_url_, {},
                                      ui::PAGE_TRANSITION_AUTO_TOPLEVEL, {});
    timeout_.Start(
        FROM_HERE, base::Seconds(12),
        base::BindOnce(&LibraryInlinePreview::Fail, weak_.GetWeakPtr()));
    base::ThreadPool::PostTaskAndReplyWithResult(
        FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
        base::BindOnce(&ReadLibraryPreviewBytes, std::move(path),
                       kPreviewByteLimit),
        base::BindOnce(&LibraryInlinePreview::FileReady, weak_.GetWeakPtr()));
  }

  void Stop() {
    weak_.InvalidateWeakPtrs();
    timeout_.Stop();
    bytes_ = {};
    if (!web_contents())
      return;
    web_contents()->SetAudioMuted(true);
    if (auto* frame = PreviewFrame()) {
      frame->ExecuteJavaScriptInIsolatedWorld(
          u"document.getElementById('preview')?.pause?.()", {},
          ISOLATED_WORLD_ID_CHROME_INTERNAL);
    }
  }

 private:
  content::RenderFrameHost* PreviewFrame() const {
    auto* frame = web_contents()->GetPrimaryMainFrame();
    return frame && frame->IsRenderFrameLive() &&
                   frame->GetLastCommittedURL() == document_url_
               ? frame
               : nullptr;
  }

  void DocumentOnLoadCompletedInPrimaryMainFrame() override {
    if (!PreviewFrame() || std::exchange(document_ready_, true))
      return;
    if (!bytes_.empty())
      SendChunk();
  }

  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override {
    Fail();
  }

  void CanDownload(const GURL&,
                   const std::string&,
                   base::OnceCallback<void(bool)> callback) override {
    std::move(callback).Run(false);
  }

  void FileReady(std::vector<uint8_t> bytes) {
    if (bytes.empty()) {
      Fail();
      return;
    }
    bytes_ = std::move(bytes);
    if (document_ready_)
      SendChunk();
  }

  void SendChunk() {
    auto* frame = PreviewFrame();
    if (!frame) {
      Fail();
      return;
    }
    constexpr size_t kChunkSize = 512 * 1024;
    const auto chunk = base::span(bytes_).subspan(
        offset_, std::min(kChunkSize, bytes_.size() - offset_));
    offset_ += chunk.size();
    const bool finished = offset_ == bytes_.size();
    std::string script =
        "(() => { globalThis.previewParts ??= []; "
        "globalThis.previewParts.push(Uint8Array.fromBase64('" +
        base::Base64Encode(chunk) + "'));";
    if (finished) {
      script +=
          "const view = document.getElementById('preview');"
          "const url = URL.createObjectURL(new Blob(globalThis.previewParts, "
          "{type:" +
          base::GetQuotedJSONString(mime_) +
          "}));"
          "globalThis.previewParts = [];"
          "view.addEventListener('error', () => {"
          "view.hidden = true; document.getElementById('unavailable').hidden = "
          "false; });"
          "view.src = view.localName === 'iframe' "
          "? url + '#navpanes=0&view=Fit' : url;";
    }
    script += "return true; })()";
    frame->ExecuteJavaScriptInIsolatedWorld(
        base::UTF8ToUTF16(script),
        base::BindOnce(&LibraryInlinePreview::ChunkSent, weak_.GetWeakPtr(),
                       finished),
        ISOLATED_WORLD_ID_CHROME_INTERNAL);
    if (finished)
      bytes_ = {};
  }

  void ChunkSent(bool finished, base::Value accepted) {
    if (!accepted.is_bool() || !accepted.GetBool()) {
      Fail();
      return;
    }
    if (!finished) {
      SendChunk();
      return;
    }
    timeout_.Stop();
    SetVisible(true);
    status_.Run({});
  }

  void Fail() {
    Stop();
    SetVisible(false);
    status_.Run(u"Preview Unavailable");
  }

  const std::string mime_;
  const ReportStatus status_;
  GURL document_url_;
  bool document_ready_ = false;
  size_t offset_ = 0;
  std::vector<uint8_t> bytes_;
  base::OneShotTimer timeout_;
  base::WeakPtrFactory<LibraryInlinePreview> weak_{this};
};

BEGIN_METADATA(LibraryInlinePreview)
END_METADATA

bool CanOpenLibraryDownload(download::DownloadItem& item) {
  return item.GetState() == download::DownloadItem::COMPLETE &&
         !item.IsDangerous() && !item.IsInsecure() &&
         !item.GetFileExternallyRemoved() && item.CanOpenDownload();
}

constexpr int kMenuClipboardAction = 29996;
constexpr int kMenuClipboardRemove = 29997;
constexpr int kMenuClipboardPause = 29998;
constexpr int kMenuClipboardClear = 29999;
constexpr auto kClipboardLifetime = base::Minutes(2);
constexpr int kMenuDownloadReset = 30000;
constexpr int kMenuDownloadState = 30001;
constexpr int kMenuDownloadKind = 30006;
constexpr int kMenuDownloadProfile = 30100;
constexpr std::array kLibraryKinds = {"all",      "image",   "video", "audio",
                                      "document", "archive", "other"};
constexpr std::array<std::u16string_view, 7> kLibraryKindNames = {
    u"All Types", u"Images",   u"Video", u"Audio",
    u"Documents", u"Archives", u"Other"};
constexpr std::array<std::u16string_view, 5> kLibraryStateNames = {
    u"All States", u"In Progress", u"Completed", u"Cancelled", u"Interrupted"};
constexpr auto kLibraryCurve = base::Milliseconds(260);
enum class LibraryDownloadAction { kOpen, kPauseResume, kCancel, kReveal };

struct LibraryDownloadKey {
  std::string profile;
  std::string guid;
  bool operator==(const LibraryDownloadKey&) const = default;
};

bool IsDownloadFilterCommand(int id) {
  return id >= kMenuDownloadReset &&
         id < kMenuDownloadKind + static_cast<int>(kLibraryKinds.size());
}

std::string_view LibraryFileKind(std::string_view mime) {
  if (mime.starts_with("image/"))
    return "image";
  if (mime.starts_with("video/"))
    return "video";
  if (mime.starts_with("audio/"))
    return "audio";
  if (mime.starts_with("text/") || mime == "application/pdf" ||
      mime.find("officedocument") != std::string_view::npos ||
      mime.find("msword") != std::string_view::npos) {
    return "document";
  }
  if (mime.find("zip") != std::string_view::npos ||
      mime.find("tar") != std::string_view::npos ||
      mime.find("compressed") != std::string_view::npos)
    return "archive";
  return "other";
}

std::string_view LibraryMediaGlyph(std::string_view mime) {
  if (mime.starts_with("image/"))
    return "photo";
  if (mime.starts_with("video/"))
    return "play.circle.fill";
  if (mime.starts_with("audio/"))
    return "waveform.circle.fill";
  return "doc";
}

class LibraryTiles final : public views::View {
  METADATA_HEADER(LibraryTiles, views::View)

 public:
  gfx::Size CalculatePreferredSize(
      const views::SizeBounds& bounds) const override {
    const int columns = Columns(bounds.width().value_or(width()));
    const int count = static_cast<int>(children().size());
    const int rows = (count + columns - 1) / columns;
    return {1, std::max(0, rows * (kHeight + kRowGap) - kRowGap)};
  }

  void Layout(PassKey) override {
    const int columns = Columns(width());
    const int available = std::max(0, width() - (columns - 1) * kGap);
    int index = 0;
    for (const auto& child : children()) {
      const int column = index % columns;
      const int start = available * column / columns;
      const int end = available * (column + 1) / columns;
      child->SetBounds(start + column * kGap,
                       index / columns * (kHeight + kRowGap), end - start,
                       kHeight);
      ++index;
    }
  }

 private:
  static int Columns(int width) { return std::max(1, (width + kGap) / 130); }
  static constexpr int kHeight = 128;
  static constexpr int kGap = 10;
  static constexpr int kRowGap = 12;
};

BEGIN_METADATA(LibraryTiles)
END_METADATA

class LibraryRailButton final : public views::MdTextButton {
  METADATA_HEADER(LibraryRailButton, views::MdTextButton)

 public:
  LibraryRailButton(base::RepeatingClosure action,
                    std::u16string title,
                    std::string_view glyph,
                    bool wrap)
      : views::MdTextButton(std::move(action), u"") {
    ConfigureLibraryButton(this);
    SetPreferredSize(gfx::Size(64, 74));
    SetCornerRadius(12);
    SetCustomPadding(gfx::Insets());
    SetFocusBehavior(FocusBehavior::ALWAYS);
    GetViewAccessibility().SetName(title);
    icon_ = AddChildView(std::make_unique<views::ImageView>());
    icon_->SetImage(ui::ImageModel::FromVectorIcon(icons::Vector(glyph),
                                                   kColorLibraryText, 22));
    const auto caption_text = wrap ? u"Archived\nTabs" : title;
    caption_ = AddChildView(std::make_unique<views::Label>(caption_text));
    caption_->SetEnabledColor(kColorLibraryText);
    const auto& font = caption_->font_list();
    caption_->SetFontList(font.DeriveWithSizeDelta(10 - font.GetFontSize()));
    caption_->SetMultiLine(wrap);
    caption_->SetLineHeight(14);
    caption_->SetHorizontalAlignment(gfx::ALIGN_CENTER);
    for (auto* child : {static_cast<views::View*>(icon_.get()),
                        static_cast<views::View*>(caption_.get())}) {
      child->SetCanProcessEventsWithinSubtree(false);
      child->GetViewAccessibility().SetIsIgnored(true);
    }
  }

  void Layout(PassKey) override {
    LayoutSuperclass<views::MdTextButton>(this);
    constexpr int kCaptionInset = 6;
    const int caption_width = std::max(0, width() - 2 * kCaptionInset);
    const int caption_height = caption_->GetHeightForWidth(caption_width);
    const int top = std::max(0, (height() - 29 - caption_height) / 2);
    icon_->SetBounds(0, top, width(), 22);
    caption_->SetBounds(kCaptionInset, top + 29, caption_width, caption_height);
  }

 private:
  raw_ptr<views::ImageView> icon_;
  raw_ptr<views::Label> caption_;
};

BEGIN_METADATA(LibraryRailButton)
END_METADATA

class LibraryArchiveButton final : public views::MdTextButton {
  METADATA_HEADER(LibraryArchiveButton, views::MdTextButton)

 public:
  LibraryArchiveButton(base::RepeatingClosure restore,
                       const std::u16string& name,
                       std::u16string detail,
                       double closed,
                       bool enabled)
      : views::MdTextButton(std::move(restore), u"") {
    ConfigureLibraryButton(this);
    SetCustomPadding(gfx::Insets());
    SetCornerRadius(9);
    SetPreferredSize(gfx::Size(1, 52));
    if (closed >= 0 && closed <= 253402300799.0) {
      if (!detail.empty())
        detail += u"  ·  ";
      detail += base::TimeFormatShortDate(
          base::Time::FromSecondsSinceUnixEpoch(closed));
    }
    if (!enabled)
      detail += detail.empty() ? u"Unavailable" : u"  ·  Unavailable";
    SetTooltipText(name);
    GetViewAccessibility().SetName(enabled ? u"Restore " + name
                                           : name + u" · Restore unavailable");
    if (!detail.empty())
      GetViewAccessibility().SetDescription(detail);
    globe_ = AddGlyph("globe");
    restore_ = AddGlyph("arrow.uturn.backward");
    title_ = AddLabel(name);
    detail_ = AddLabel(std::move(detail));
    const auto& font = detail_->font_list();
    detail_->SetFontList(font.DeriveWithSizeDelta(10 - font.GetFontSize()));
    detail_->SetEnabledColor(kColorLibrarySecondary);
  }

  void Layout(PassKey) override {
    LayoutSuperclass<views::MdTextButton>(this);
    const int glyph_top = (height() - 16) / 2;
    globe_->SetBounds(12, glyph_top, 16, 16);
    restore_->SetBounds(std::max(0, width() - 28), glyph_top, 16, 16);
    const int text_width = std::max(0, width() - 72);
    const int top = (height() - 35) / 2;
    title_->SetBounds(36, top, text_width, 18);
    detail_->SetBounds(36, top + 20, text_width, 15);
  }

 private:
  views::ImageView* AddGlyph(std::string_view glyph) {
    auto* view = AddChildView(std::make_unique<views::ImageView>());
    view->SetImage(ui::ImageModel::FromVectorIcon(icons::Vector(glyph),
                                                  kColorLibrarySecondary, 16));
    view->SetCanProcessEventsWithinSubtree(false);
    view->GetViewAccessibility().SetIsIgnored(true);
    return view;
  }

  views::Label* AddLabel(std::u16string text) {
    auto* view = AddChildView(std::make_unique<views::Label>(text));
    view->SetEnabledColor(kColorLibraryText);
    view->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    view->SetElideBehavior(gfx::ELIDE_TAIL);
    view->SetCanProcessEventsWithinSubtree(false);
    view->GetViewAccessibility().SetIsIgnored(true);
    return view;
  }

  raw_ptr<views::ImageView> globe_;
  raw_ptr<views::ImageView> restore_;
  raw_ptr<views::Label> title_;
  raw_ptr<views::Label> detail_;
};

BEGIN_METADATA(LibraryArchiveButton)
END_METADATA

class DownloadFooterButton final : public views::MdTextButton {
  METADATA_HEADER(DownloadFooterButton, views::MdTextButton)

 public:
  explicit DownloadFooterButton(base::RepeatingClosure action)
      : views::MdTextButton(std::move(action), u"") {
    SetStyle(ui::ButtonStyle::kText);
    SetCustomPadding(gfx::Insets());
    SetCornerRadius(8);
    SetProgress(0, -1);
  }

  void SetProgress(size_t active, double fraction) {
    if (!active_.has_value() || *active_ != active) {
      SetSharedButtonIcon(this, u"",
                          active ? "arrow.down" : "arrow.down.circle",
                          active ? 14 : 18);
      GetViewAccessibility().SetName(
          active ? u"Downloads, " + base::NumberToString16(active) +
                       u" in progress"
                 : u"Downloads");
      active_ = active;
    }
    fraction_ = fraction;
    UpdateRotation();
    SchedulePaint();
  }

  void VisibilityChanged(View* starting_from, bool visible) override {
    views::MdTextButton::VisibilityChanged(starting_from, visible);
    UpdateRotation();
  }

  void OnPaintBackground(gfx::Canvas* canvas) override {
    views::MdTextButton::OnPaintBackground(canvas);
    if (!active_.value_or(0))
      return;
    const auto color = GetColorProvider()->GetColor(ui::kColorSysOnSurface);
    constexpr float kDiameter = 23;
    const auto ring =
        SkRect::MakeXYWH((width() - kDiameter) / 2, (height() - kDiameter) / 2,
                         kDiameter, kDiameter);
    cc::PaintFlags paint;
    paint.setAntiAlias(true);
    paint.setStyle(cc::PaintFlags::kStroke_Style);
    paint.setStrokeWidth(2);
    paint.setStrokeCap(cc::PaintFlags::kRound_Cap);
    paint.setColor(SkColorSetA(color, 40));
    canvas->sk_canvas()->drawArc(ring, 0, 360, paint);
    paint.setColor(color);
    const float start =
        rotation_.IsRunning()
            ? -90 + 360 * std::fmod((base::TimeTicks::Now() - rotation_start_)
                                            .InSecondsF() /
                                        1.1,
                                    1.0)
            : -90;
    const float sweep =
        fraction_ < 0 ? 100.8 : 360 * std::clamp(fraction_, 0.0, 1.0);
    if (sweep > 0)
      canvas->sk_canvas()->drawArc(ring, start, sweep, paint);
  }

 private:
  void UpdateRotation() {
    if (!active_.value_or(0) || fraction_ >= 0 || !IsDrawn() ||
        !gfx::Animation::ShouldRenderRichAnimation()) {
      rotation_.Stop();
    } else if (!rotation_.IsRunning()) {
      rotation_start_ = base::TimeTicks::Now();
      rotation_.Start(FROM_HERE, base::Milliseconds(33),
                      base::BindRepeating(&DownloadFooterButton::SchedulePaint,
                                          base::Unretained(this)));
    }
  }

  std::optional<size_t> active_;
  double fraction_ = -1;
  base::TimeTicks rotation_start_;
  base::RepeatingTimer rotation_;
};

BEGIN_METADATA(DownloadFooterButton)
END_METADATA

class LibraryClipboardButton final : public views::MdTextButton {
  METADATA_HEADER(LibraryClipboardButton, views::MdTextButton)

 public:
  LibraryClipboardButton(base::RepeatingClosure action, std::u16string title)
      : views::MdTextButton(std::move(action), title) {}

  void OnMouseReleased(const ui::MouseEvent& event) override {
    if (event.GetClickCount() >= 2)
      views::MdTextButton::OnMouseReleased(event);
    else
      views::MdTextButton::OnMouseCaptureLost();
  }
};

BEGIN_METADATA(LibraryClipboardButton)
END_METADATA

views::ImageView* AddLibraryGlyph(views::View* parent,
                                  std::string_view glyph,
                                  int size = 30) {
  auto* image = parent->AddChildView(std::make_unique<views::ImageView>());
  image->SetImage(ui::ImageModel::FromVectorIcon(icons::Vector(glyph),
                                                 kColorLibrarySecondary, size));
  image->SetPreferredSize(gfx::Size(size, size));
  image->GetViewAccessibility().SetIsIgnored(true);
  return image;
}

class DownloadPeekBackground final : public views::Background {
 public:
  void Paint(gfx::Canvas* canvas, views::View* view) const override {
    const auto surface =
        view->GetColorProvider()->GetColor(kColorLibrarySurface);
    if (KeepNativeBackdrop(view) ||
        view->GetNativeTheme()->prefers_reduced_transparency()) {
      canvas->FillRect(view->GetLocalBounds(), surface);
      return;
    }
    const SkPoint axis[] = {{0, 0}, {0, static_cast<float>(view->height())}};
    const SkColor4f colors[] = {
        SkColor4f::FromColor(SkColorSetA(surface, 0)),
        SkColor4f::FromColor(SkColorSetA(surface, 224)),
        SkColor4f::FromColor(SkColorSetA(surface, 245))};
    constexpr SkScalar stops[] = {0, 0.5f, 1};
    cc::PaintFlags paint;
    paint.setShader(cc::PaintShader::MakeLinearGradient(axis, colors, stops, 3,
                                                        SkTileMode::kClamp));
    canvas->DrawRect(gfx::RectF(view->GetLocalBounds()), paint);
  }
};

class SidebarRowView final : public views::View, public gfx::AnimationDelegate {
 public:
  METADATA_HEADER(SidebarRowView, views::View)

 public:
  SidebarRowView() {
    SetNotifyEnterExitOnChild(true);
    hover_.SetSlideDuration(kSidebarHoverFade);
    hover_.SetTweenType(gfx::Tween::EASE_OUT);
  }

  bool pointer_inside() const { return pointer_inside_; }
  bool is_split() const { return split_; }

  void AddPointerChangedCallback(base::RepeatingClosure callback) {
    pointer_changed_.push_back(std::move(callback));
  }

  void SetSelected(bool selected) {
    selected_ = selected;
    SchedulePaint();
  }

  void SetSplitSelection(int index) {
    split_ = true;
    selected_segment_ = index;
    SetSelected(index >= 0);
  }

  void OnMouseEntered(const ui::MouseEvent&) override { SetHovered(true); }
  void OnMouseExited(const ui::MouseEvent&) override { SetHovered(false); }

  void AnimationProgressed(const gfx::Animation*) override { SchedulePaint(); }

  void OnPaintBackground(gfx::Canvas* canvas) override {
    const double hover = hover_.GetCurrentValue();
    if (!split_ && !selected_ && hover == 0)
      return;
    const auto& colors = *GetColorProvider();
    const SkColor fill =
        KeepNativeBackdrop(this)
            ? colors.GetColor(selected_ ? ui::kColorSysSurfaceVariant
                                        : ui::kColorSysStateHoverOnSubtle)
            : SidebarHighlight(colors, selected_
                                           ? appearance::kTabRowSelectedOpacity
                                           : appearance::kTabRowHoverOpacity);
    cc::PaintFlags flags;
    flags.setColor(selected_
                       ? fill
                       : SkColorSetA(fill, static_cast<SkAlpha>(std::lround(
                                               SkColorGetA(fill) * hover))));
    flags.setAntiAlias(true);
    canvas->DrawRoundRect(gfx::RectF(GetLocalBounds()),
                          appearance::kTabRowCornerRadius, flags);
    if (!split_)
      return;
    for (size_t index = 0; index < children().size(); ++index) {
      const auto& bounds = children()[index]->bounds();
      if (selected_) {
        flags.setColor(SidebarHighlight(
            colors, static_cast<int>(index) == selected_segment_ ? .15 : .08));
        canvas->DrawRoundRect(gfx::RectF(bounds), 7, flags);
      } else if (index + 1 < children().size()) {
        flags.setColor(SidebarHighlight(colors, .16));
        canvas->DrawRect(
            gfx::Rect(bounds.right() + 1, bounds.CenterPoint().y() - 7, 1, 15),
            flags);
      }
    }
  }

 private:
  void SetHovered(bool hovered) {
    pointer_inside_ = hovered;
    if (!gfx::Animation::ShouldRenderRichAnimation()) {
      hover_.Reset(hovered ? 1.0 : 0.0);
      SchedulePaint();
    } else if (hovered) {
      hover_.Show();
    } else {
      hover_.Hide();
    }
    for (const auto& callback : pointer_changed_)
      callback.Run();
  }

  gfx::SlideAnimation hover_{this};
  std::vector<base::RepeatingClosure> pointer_changed_;
  bool pointer_inside_ = false;
  bool selected_ = false;
  bool split_ = false;
  int selected_segment_ = -1;
};

BEGIN_METADATA(SidebarRowView)
END_METADATA

class SidebarCloseButton final : public views::MdTextButton {
 public:
  METADATA_HEADER(SidebarCloseButton, views::MdTextButton)

 public:
  SidebarCloseButton(SidebarRowView* row, PressedCallback close)
      : views::MdTextButton(std::move(close), u"×"), row_(row) {
    SetSharedButtonText(this, u"×");
    SetFocusBehavior(FocusBehavior::ALWAYS);
    SetStyle(ui::ButtonStyle::kText);
    SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
    views::InkDrop::Get(this)->SetMode(views::InkDropHost::InkDropMode::OFF);
  }

  void InstallHoverReveal() {
    if (!row_)
      return;
    SetPaintToLayer();
    layer()->SetFillsBoundsOpaquely(false);
    row_->AddPointerChangedCallback(base::BindRepeating(
        &SidebarCloseButton::UpdateOpacity, base::Unretained(this)));
    UpdateOpacity();
  }

  void OnFocus() override {
    views::MdTextButton::OnFocus();
    UpdateOpacity();
  }

  void OnBlur() override {
    views::MdTextButton::OnBlur();
    UpdateOpacity();
  }

 private:
  void UpdateOpacity() {
    if (!row_ || !layer())
      return;
    const float opacity = row_->pointer_inside() || HasFocus() ? 1.f : 0.f;
    if (row_->is_split()) {
      SetCanProcessEventsWithinSubtree(opacity != 0);
      GetViewAccessibility().SetIsIgnored(opacity == 0);
    }
    if (layer()->GetTargetOpacity() == opacity)
      return;
    layer()->GetAnimator()->AbortAllAnimations();
    const auto duration =
        gfx::Animation::RichAnimationDuration(kSidebarHoverFade);
    if (duration.is_zero()) {
      layer()->SetOpacity(opacity);
      return;
    }
    views::AnimationBuilder().Once().SetDuration(duration).SetOpacity(
        layer(), opacity, gfx::Tween::EASE_OUT);
  }

  const raw_ptr<SidebarRowView> row_;
};

BEGIN_METADATA(SidebarCloseButton)
END_METADATA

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

// The temporary native preview never owns the page or changes membership.
struct WindowTabDrag final : ui::PlatformEventObserver {
  WindowTabDrag() {
    if (auto* events = ui::PlatformEventSource::GetInstance())
      events->AddPlatformEventObserver(this);
  }
  ~WindowTabDrag() override {
    if (auto* events = ui::PlatformEventSource::GetInstance())
      events->RemovePlatformEventObserver(this);
  }
  void WillProcessEvent(const ui::PlatformEvent& event) override;
  void DidProcessEvent(const ui::PlatformEvent&) override {}
  base::WeakPtr<Surface> source, target;
  base::WeakPtr<content::WebContents> page;
  raw_ptr<views::Widget> preview = nullptr;
  raw_ptr<views::ImageView> image = nullptr;
  gfx::Point drop;
  bool cancelled = false, other_window = false, released = false;
};
WindowTabDrag* window_tab_drag = nullptr;
std::vector<Surface*>& TabDragSurfaces() {
  static base::NoDestructor<std::vector<Surface*>> surfaces;
  return *surfaces;
}

// Keep the original pixels so each display scale is rendered directly from
// the website artwork.
class SidebarFaviconSource final : public gfx::ImageSkiaSource {
 public:
  SidebarFaviconSource(SkBitmap bitmap, int size)
      : bitmap_(std::move(bitmap)), size_(size) {}

  gfx::ImageSkiaRep GetImageForScale(float scale) override {
    const int pixels = std::max(1, static_cast<int>(std::round(size_ * scale)));
    const double fit = static_cast<double>(pixels) /
                       std::max(bitmap_.width(), bitmap_.height());
    const int width =
        std::max(1, static_cast<int>(std::round(bitmap_.width() * fit)));
    const int height =
        std::max(1, static_cast<int>(std::round(bitmap_.height() * fit)));
    const auto resized = skia::ImageOperations::Resize(
        bitmap_, skia::ImageOperations::RESIZE_BEST, width, height);
    if (width == pixels && height == pixels)
      return gfx::ImageSkiaRep(resized, scale);
    SkBitmap square;
    square.allocN32Pixels(pixels, pixels);
    square.eraseColor(SK_ColorTRANSPARENT);
    SkCanvas canvas(square);
    canvas.drawImage(resized.asImage(), (pixels - width) / 2,
                     (pixels - height) / 2);
    return gfx::ImageSkiaRep(square, scale);
  }

  bool HasRepresentationAtAllScales() const override { return true; }

 private:
  const SkBitmap bitmap_;
  const int size_;
};

SkBitmap DecodeSidebarFavicon(base::span<const uint8_t> png) {
  // Saved bytes can come from older clients. Bound the allocation before
  // decoding the PNG IHDR and let the codec validate the complete payload.
  constexpr std::array<uint8_t, 16> kPngHeader = {
      137, 'P', 'N', 'G', 13, 10, 26, 10, 0, 0, 0, 13, 'I', 'H', 'D', 'R'};
  if (png.size() < 24 || png.size() > (1 << 20) ||
      !std::ranges::equal(png.first<kPngHeader.size()>(), kPngHeader))
    return {};
  const auto width = base::U32FromBigEndian(png.subspan<16, 4>());
  const auto height = base::U32FromBigEndian(png.subspan<20, 4>());
  if (!width || !height || width > 256 || height > 256)
    return {};
  return gfx::PNGCodec::Decode(png);
}

class SidebarTabButton final : public views::MdTextButton {
  METADATA_HEADER(SidebarTabButton, views::MdTextButton)

 public:
  SidebarTabButton(Surface& owner, PressedCallback select);
  void SetSplitAppearance() {
    SetCustomPadding(gfx::Insets::TLBR(0, 6, 0, 3));
    SetImageLabelSpacing(6);
    SetMinSize(gfx::Size());
    const auto& font = label()->font_list();
    label()->SetFontList(font.DeriveWithSizeDelta(13 - font.GetFontSize())
                             .DeriveWithWeight(gfx::Font::Weight::MEDIUM));
  }
  void SetReorderAvailable(bool available);
  void SetFavicon(SidebarFaviconData favicon, int size, bool custom_icon);
  bool reorder_available() const { return reorder_available_; }
  std::optional<size_t> split_pane;

 private:
  bool OnMousePressed(const ui::MouseEvent& event) override;
  bool OnMouseDragged(const ui::MouseEvent& event) override;
  void OnMouseReleased(const ui::MouseEvent& event) override;
  void OnMouseCaptureLost() override;
  gfx::Point PositionInSurface(const ui::MouseEvent& event) const;

  const base::WeakPtr<Surface> owner_;
  std::vector<uint8_t> live_favicon_;
  std::vector<uint8_t> saved_favicon_;
  int favicon_size_ = 0;
  bool custom_icon_ = false;
  std::optional<gfx::Point> pressed_;
  bool dragging_ = false;
  bool reorder_available_ = false;
};

BEGIN_METADATA(SidebarTabButton)
END_METADATA

// Inert previews share the Mac split geometry without changing the saved board.
class SplitPlaceholder final : public views::View {
  METADATA_HEADER(SplitPlaceholder, views::View)
 public:
  explicit SplitPlaceholder(bool row = false) : row_(row) {
    SetCanProcessEventsWithinSubtree(false);
    GetViewAccessibility().SetIsIgnored(true);
    SetPaintToLayer();
    layer()->SetFillsBoundsOpaquely(false);
    SetVisible(false);
  }
  void SetTitle(std::u16string title, bool dropping = true) {
    title_ = std::move(title);
    dropping_ = dropping;
    SchedulePaint();
  }
  void OnPaint(gfx::Canvas* canvas) override {
    auto rect = gfx::RectF(GetLocalBounds());
    rect.Inset(.5f);
    const auto color = GetColorProvider()->GetColor(
        dropping_ ? ui::kColorSysPrimary : ui::kColorSysOnSurface);
    cc::PaintFlags flags;
    flags.setAntiAlias(true);
    flags.setColor(SkColorSetA(color, 15));
    const float radius = row_ ? 7 : appearance::kPageCornerRadius;
    canvas->DrawRoundRect(rect, radius, flags);
    flags.setStyle(cc::PaintFlags::kStroke_Style);
    flags.setColor(SkColorSetA(color, dropping_ ? 140 : 77));
    const SkScalar dash[] = {row_ ? 4.f : 5.f, row_ ? 3.f : 5.f};
    flags.setPathEffect(cc::PathEffect::MakeDash(dash, 2, 0));
    canvas->DrawRoundRect(rect, radius, flags);
    if (title_.empty())
      return;
    const auto ink =
        GetColorProvider()->GetColor(ui::kColorLabelForegroundSecondary);
    const auto font = gfx::FontList().DeriveWithSizeDelta(1);
    const int text_width = gfx::GetStringWidth(title_, font);
    const int left = (width() - text_width - 23) / 2;
    canvas->DrawImageInt(
        gfx::CreateVectorIcon(icons::Vector("rectangle.dashed"), 16, ink), left,
        height() / 2 - 8);
    canvas->DrawStringRect(
        title_, font, ink,
        gfx::Rect(left + 23, height() / 2 - 12, text_width, 24));
  }

 private:
  std::u16string title_ = u"Drop Tab Here";
  bool dropping_ = true;
  const bool row_;
};
BEGIN_METADATA(SplitPlaceholder)
END_METADATA

class SplitControlStrip final : public views::View,
                                public gfx::AnimationDelegate {
  METADATA_HEADER(SplitControlStrip, views::View)
 public:
  SplitControlStrip() {
    SetPaintToLayer();
    layer()->SetFillsBoundsOpaquely(false);
    SetBackground(
        views::CreateRoundedRectBackground(SkColorSetARGB(212, 0, 0, 0), 6));
    animation_.SetSlideDuration(base::Milliseconds(120));
    animation_.SetTweenType(gfx::Tween::EASE_OUT);
    SetVisible(false);
  }
  void Show(bool shown, bool captured) {
    captured_ = captured;
    if (shown_ == shown) {
      Refresh();
      return;
    }
    shown_ = shown;
    GetViewAccessibility().SetIsInvisible(!shown);
    GetViewAccessibility().SetIsLeaf(!shown);
    SetCanProcessEventsWithinSubtree(shown || captured);
    if (!gfx::Animation::ShouldRenderRichAnimation())
      animation_.Reset(shown ? 1 : 0);
    else if (shown)
      animation_.Show();
    else
      animation_.Hide();
    Refresh();
  }
  bool accepts_pointer() const { return shown_; }
  void AnimationProgressed(const gfx::Animation*) override { Refresh(); }
  void AnimationEnded(const gfx::Animation*) override { Refresh(); }

 private:
  void Refresh() {
    layer()->SetOpacity(animation_.GetCurrentValue());
    SetVisible(shown_ || captured_ || animation_.is_animating());
  }
  bool shown_ = false, captured_ = false;
  gfx::SlideAnimation animation_{this};
};
BEGIN_METADATA(SplitControlStrip)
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

class SplitResizeHandle final : public views::View,
                                public gfx::AnimationDelegate,
                                public ui::CompositorAnimationObserver {
  METADATA_HEADER(SplitResizeHandle, views::View)
 public:
  // Begin, move, commit, cancel. Root coordinates stay stable as gaps move.
  using Change = base::RepeatingCallback<bool(int, int)>;
  explicit SplitResizeHandle(Change change) : change_(std::move(change)) {
    SetFocusBehavior(FocusBehavior::ALWAYS);
    GetViewAccessibility().SetRole(ax::mojom::Role::kSplitter);
    SetPaintToLayer();
    layer()->SetFillsBoundsOpaquely(false);
    hover_.SetSlideDuration(base::Milliseconds(120));
    hover_.SetTweenType(gfx::Tween::EASE_OUT);
  }
  ~SplitResizeHandle() override { ClearPending(); }
  void Configure(bool horizontal, double fraction) {
    horizontal_ = horizontal;
    GetViewAccessibility().SetName(horizontal ? u"Resize panes horizontally"
                                              : u"Resize panes vertically");
    GetViewAccessibility().SetValue(
        base::NumberToString16(std::lround(fraction * 100)) + u"%");
  }
  void Reset() {
    ClearPending();
    origin_.reset();
    last_translation_.reset();
    SchedulePaint();
  }
  void OnAnimationStep(base::TimeTicks) override {
    const auto translation = pending_translation_;
    ClearPending();
    if (origin_ && translation)
      DispatchMove(*translation);
  }
  void OnCompositingShuttingDown(ui::Compositor*) override {
    OnMouseCaptureLost();
  }
  void RemovedFromWidget() override {
    OnMouseCaptureLost();
    View::RemovedFromWidget();
  }
  ui::Cursor GetCursor(const ui::MouseEvent&) override {
    return ui::Cursor(horizontal_ ? ui::mojom::CursorType::kEastWestResize
                                  : ui::mojom::CursorType::kNorthSouthResize);
  }
  bool OnMousePressed(const ui::MouseEvent& event) override {
    if (!event.IsOnlyLeftMouseButton() || !change_.Run(0, 0))
      return false;
    ClearPending();
    last_translation_ = 0;
    origin_ = Position(event);
    RequestFocus();
    SchedulePaint();
    return true;
  }
  bool OnMouseDragged(const ui::MouseEvent& event) override {
    if (!origin_)
      return false;
    pending_translation_ = Position(event) - *origin_;
    if (pending_translation_ == last_translation_) {
      ClearPending();
    } else if (!compositor_observation_.IsObserving()) {
      if (auto* compositor = GetWidget()->GetCompositor()) {
        compositor_observation_.Observe(compositor);
      } else {
        const int translation = *pending_translation_;
        ClearPending();
        DispatchMove(translation);
      }
    }
    return true;
  }
  void OnMouseReleased(const ui::MouseEvent& event) override {
    if (!origin_)
      return;
    const int translation = Position(event) - *origin_;
    const auto alive = weak_factory_.GetWeakPtr();
    ClearPending();
    DispatchMove(translation);
    if (!alive || !origin_)
      return;
    origin_.reset();
    auto change = change_;
    change.Run(2, 0);
  }
  void OnMouseCaptureLost() override {
    const bool dragging = origin_.has_value();
    Reset();
    if (dragging) {
      auto change = change_;
      change.Run(3, 0);
    }
  }
  bool OnKeyPressed(const ui::KeyEvent& event) override {
    if (event.key_code() == ui::VKEY_ESCAPE) {
      Reset();
      return change_.Run(3, 0);
    }
    const auto backward = horizontal_ ? ui::VKEY_LEFT : ui::VKEY_UP;
    const auto forward = horizontal_ ? ui::VKEY_RIGHT : ui::VKEY_DOWN;
    if (event.key_code() != backward && event.key_code() != forward)
      return false;
    if (change_.Run(0, 0)) {
      change_.Run(1, event.key_code() == backward ? -20 : 20);
      change_.Run(4, 0);
    }
    return true;
  }
  bool HandleAccessibleAction(const ui::AXActionData& action) override {
    if (action.action != ax::mojom::Action::kIncrement &&
        action.action != ax::mojom::Action::kDecrement)
      return View::HandleAccessibleAction(action);
    if (!change_.Run(0, 0))
      return false;
    change_.Run(1, action.action == ax::mojom::Action::kIncrement ? 20 : -20);
    change_.Run(4, 0);
    return true;
  }
  void OnMouseEntered(const ui::MouseEvent&) override { Hover(true); }
  void OnMouseExited(const ui::MouseEvent&) override { Hover(false); }
  void AnimationProgressed(const gfx::Animation*) override { SchedulePaint(); }
  void OnFocus() override {
    View::OnFocus();
    SchedulePaint();
  }
  void OnBlur() override {
    View::OnBlur();
    SchedulePaint();
  }
  void OnPaint(gfx::Canvas* canvas) override {
    cc::PaintFlags flags;
    const double opacity =
        .35 + .35 * ((origin_ || HasFocus()) ? 1 : hover_.GetCurrentValue());
    flags.setColor(
        SkColorSetA(GetColorProvider()->GetColor(ui::kColorSysOnSurface),
                    std::lround(255 * opacity)));
    flags.setAntiAlias(true);
    const auto center = GetLocalBounds().CenterPoint();
    canvas->DrawRoundRect(
        gfx::RectF(center.x() - (horizontal_ ? 1 : 14),
                   center.y() - (horizontal_ ? 14 : 1), horizontal_ ? 2 : 28,
                   horizontal_ ? 28 : 2),
        1, flags);
  }

 private:
  void Hover(bool value) {
    if (!gfx::Animation::ShouldRenderRichAnimation()) {
      hover_.Reset(value ? 1 : 0);
      SchedulePaint();
    } else if (value)
      hover_.Show();
    else
      hover_.Hide();
  }
  void ClearPending() {
    pending_translation_.reset();
    compositor_observation_.Reset();
  }
  void DispatchMove(int translation) {
    if (last_translation_ == translation)
      return;
    last_translation_ = translation;
    const auto alive = weak_factory_.GetWeakPtr();
    auto change = change_;
    if (!change.Run(1, translation) && alive)
      Reset();
  }
  int Position(const ui::MouseEvent& event) const {
    const auto point = event.root_location();
    return horizontal_ ? point.x() : point.y();
  }
  Change change_;
  bool horizontal_ = true;
  std::optional<int> origin_;
  std::optional<int> pending_translation_;
  std::optional<int> last_translation_;
  base::ScopedObservation<ui::Compositor, ui::CompositorAnimationObserver>
      compositor_observation_{this};
  gfx::SlideAnimation hover_{this};
  base::WeakPtrFactory<SplitResizeHandle> weak_factory_{this};
};
BEGIN_METADATA(SplitResizeHandle)
END_METADATA

class EssentialsGrid final : public views::View {
  METADATA_HEADER(EssentialsGrid, views::View)

 public:
  void SetPreview(std::optional<int> slot, std::optional<int> source = {}) {
    if (slot == preview_slot_ && source == preview_source_)
      return;
    const int old_count = TileCount();
    start_bounds_.clear();
    if (gfx::Animation::ShouldRenderRichAnimation()) {
      for (const auto& child : children())
        start_bounds_.push_back(child->bounds());
      reflow_.Start(base::Milliseconds(420));
    } else {
      reflow_.Stop();
    }
    preview_slot_ = slot;
    preview_source_ = source;
    LayoutTiles();
    if (TileCount() != old_count)
      PreferredSizeChanged();
  }

  gfx::Size CalculatePreferredSize(const views::SizeBounds&) const override {
    const int tiles = TileCount();
    if (tiles == 0)
      return gfx::Size();
    const int columns = std::min(kEssentialColumns, tiles);
    const int grid_tiles = std::min(tiles, kEssentialGridCapacity);
    const int rows = (grid_tiles + columns - 1) / columns;
    const int grid_height =
        rows * kEssentialTileHeight + (rows - 1) * kEssentialGap;
    const int overflow_height =
        (tiles - grid_tiles) * (appearance::kTabRowHeight + kEssentialGap);
    return gfx::Size(1, grid_height + overflow_height);
  }

  void Layout(PassKey) override { LayoutTiles(); }

  void ResetMotion() {
    reflow_.Stop();
    start_bounds_.clear();
  }

  gfx::Rect TileBounds(int index, int count) const {
    if (index >= kEssentialGridCapacity) {
      constexpr int kOverflowTop =
          kEssentialRows * (kEssentialTileHeight + kEssentialGap);
      constexpr int kOverflowStride = appearance::kTabRowHeight + kEssentialGap;
      return {0,
              kOverflowTop + (index - kEssentialGridCapacity) * kOverflowStride,
              width(), appearance::kTabRowHeight};
    }
    const int columns = std::clamp(count, 1, kEssentialColumns);
    const int available = std::max(0, width() - (columns - 1) * kEssentialGap);
    const int column = index % columns;
    const int start = available * column / columns;
    const int end = available * (column + 1) / columns;
    return gfx::Rect(start + column * kEssentialGap,
                     index / columns * (kEssentialTileHeight + kEssentialGap),
                     end - start, kEssentialTileHeight);
  }

  gfx::Rect PreviewBounds() const {
    return preview_slot_ ? TileBounds(*preview_slot_, TileCount())
                         : gfx::Rect();
  }

 private:
  int TileCount() const {
    return static_cast<int>(children().size()) +
           (preview_slot_ && !preview_source_ ? 1 : 0);
  }

  void LayoutTiles() {
    int slot = 0;
    const bool animate =
        reflow_.running() && start_bounds_.size() == children().size();
    const double progress = animate ? reflow_.spring(0.24, 0.88) : 1;
    for (size_t index = 0; index < children().size(); ++index) {
      if (preview_source_ == static_cast<int>(index)) {
        children()[index]->SetBoundsRect({});
        continue;
      }
      if (preview_slot_ == slot)
        ++slot;
      const auto target = TileBounds(slot++, TileCount());
      const auto bounds = animate && !start_bounds_[index].IsEmpty()
                              ? gfx::Tween::RectValueBetween(
                                    progress, start_bounds_[index], target)
                              : target;
      children()[index]->SetBoundsRect(bounds);
    }
  }

  std::optional<int> preview_slot_;
  std::optional<int> preview_source_;
  std::vector<gfx::Rect> start_bounds_;
  SidebarMotion reflow_{base::BindRepeating(&EssentialsGrid::LayoutTiles,
                                            base::Unretained(this))};
};

BEGIN_METADATA(EssentialsGrid)
END_METADATA

class Surface final : public views::View,
                      public views::TextfieldController,
                      public ui::SimpleMenuModel::Delegate,
                      public views::ContextMenuController,
                      private download::AllDownloadItemNotifier::Observer,
                      private views::DragController,
                      private views::ViewObserver,
                      private content::WebContentsObserver {
  METADATA_HEADER(Surface, views::View)

 public:
  Surface(LinuxWindow& window, Profile* profile);
  ~Surface() override;
  void Update();
  void UpdateSpacePicker();
  void UpdateSpaceBackdrop();
  void UpdateBackgroundBlur();
  void FocusEmptyPage();
  bool IsCommandBarOpen() const { return command_open_; }
  bool HasActiveSpaceDialog() const {
    return space_action_dialog_ && space_action_dialog_->IsActive();
  }
  void OpenCommandBar(bool new_tab);
  void OpenSplitCommand();
  void CancelSplitResize();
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
  void ResetMediaClipboardCapture();
  void PrivateSpaceAccessChanged();
  void OpenSelectedPrivateSpace();
  void TrackDownloadsPointer(std::optional<gfx::Point> position);
  void TrackSidebarPointer(std::optional<gfx::Point> position,
                           bool real_movement);
  void StopSidebarTracking();
  void ResetSidebarReveal();
  void SetParked(bool parked);
  void RestoreBrowsingFocus();
  bool HasRegularTabHost() const;
  bool HasSinglePage(content::WebContents* page) const {
    return !split_layout_ && page_ && page_->web_contents() == page &&
           page_->IsDrawn();
  }
  bool IsBrowsingAvailable() const { return !HasModalOverlay(); }
  void FocusRegularTab(content::WebContents* page);
  bool SidebarOwnsPointer(gfx::Point widget_point) const;
  void TrackSplitPointer(std::optional<gfx::Point> point);
  void TrackSplitModifiers(int flags);
  bool SplitOwnsPointer(gfx::Point point) const;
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
  friend struct WindowTabDrag;
  void RunWindowTabDrag();
  bool Submit(std::optional<size_t> row, bool provider_only);
  void RefreshCommandRows();
  void UpdatePanes(const SplitGroup* split);
  bool ResizeSplit(SplitDivider::ID id, int phase, int translation);
  void AddSplitMenu(ui::SimpleMenuModel& menu, content::WebContents* page);
  void CommitSplit(Desktop::RegularSplitIntent intent);
  void ApplySplit(Desktop::RegularSplitIntent intent, bool restore_focus);
  void ShowPaneMenu(size_t index, const ui::Event& event);
  void FinishSplitSubmission(CommandSubmission result);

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
    return command_open_ || space_editor_ || page_action_target_ ||
           (download_library_open_ && !IsMediaSection()) ||
           media_preview_shown_;
  }
  bool CanUseSpaceActions() const {
    return !HasModalOverlay() ||
           (download_library_open_ &&
            library_section_ == LibrarySection::kSpaces && !command_open_ &&
            !space_editor_ && !page_action_target_ && !media_preview_shown_);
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
  void OpenManagerSpaceEditor(SpaceEditorDraft draft);
  void ShowSpaceEditor(SpaceEditorDraft draft);
  void OpenSpacesManager();
  void SpaceEditorChanged();
  bool SaveSpaceEditor();
  void AnimateCommandBar();
  void HideCommandBarLayers();
  void SetDownloadPeek(bool shown);
  content::DownloadManager* LibraryDownloadManager() const;
  std::vector<std::pair<std::string, content::DownloadManager*>>
  LibraryDownloadManagers() const;
  void LoadLibraryDownloadProfiles();
  void ObserveCurrentDownloads();
  void OnManagerInitialized(content::DownloadManager*) override;
  void OnDownloadCreated(content::DownloadManager*,
                         download::DownloadItem*) override;
  void OnDownloadUpdated(content::DownloadManager*,
                         download::DownloadItem*) override;
  void OnDownloadRemoved(content::DownloadManager*,
                         download::DownloadItem*) override;
  void ScheduleTransferPresentation();
  void RefreshTransferPresentation();
  void OpenDownloadLibrary(bool media);
  void CloseDownloadLibrary();
  void ShowLibrarySection(LibrarySection section);
  void RestoreLibraryArchive(std::string id);
  bool IsMediaSection() const {
    return library_section_ == LibrarySection::kMedia;
  }
  bool IsDownloadsSection() const {
    return library_section_ == LibrarySection::kDownloads;
  }
  void UpdateDownloadSectionMotion();
  void RefreshMediaFolders();
  void PollMediaClipboard();
  void ExpireMediaClipboard();
  bool CanCaptureMediaClipboard() const;
  void InsertMediaClipboardText(uint64_t id);
  void ShowClipboardPreview(uint64_t id);
  void RecordMediaClipboard(std::u16string text,
                            std::vector<uint8_t> image,
                            std::vector<ui::FileInfo> files);
  void WriteDragDataForView(views::View* sender,
                            const gfx::Point&,
                            ui::OSExchangeData* data) override;
  int GetDragOperationsForView(views::View* sender, const gfx::Point&) override;
  bool CanStartDragForView(views::View* sender,
                           const gfx::Point&,
                           const gfx::Point&) override;
  void ShowMediaClipboardOptions();
  void ResizeMediaPanel(int delta);
  int MediaPanelFootprint(int width) const;
  double MediaPanelAmount() const;
  void UpdateMediaPanelCoverage();
  void ShowMediaPreview(base::FilePath path, std::string mime);
  bool PresentMediaPreview(std::u16string title, base::FilePath path);
  data_decoder::DecodeImageCallback PreparePreviewImage(bool media);
  void CloseMediaPreview(bool immediate = false);
  void UpdateMediaPreviewMotion();
  void ReadPreviewImage(const base::FilePath& path, bool media);
  void ReadPreviewText(const base::FilePath& path, bool media);
  void ShowInlinePreview(const base::FilePath& path,
                         std::string mime,
                         bool media);
  void ClearInlinePreview(bool media);
  void StartMediaThumbnail();
  void ShowDownloadDetails(LibraryDownloadKey key);
  download::DownloadItem* FindLibraryDownload(
      const LibraryDownloadKey& key) const;
  void RunDownloadAction(LibraryDownloadKey key, LibraryDownloadAction action);
  void ShowDownloadFilters();
  void RefreshDownloadRowsSoon();
  void RefreshDownloadSurfaces();
  content::DownloadManager::DownloadVector CurrentDownloads() const;
  void Find(bool forward, bool next);
  void ResizeSidebar(int delta);
  int SidebarWidthLimit() const;
  int SidebarWidth() const;
  void ApplySidebarReveal();
  void SetSidebarRevealed(bool revealed, bool animate = false);
  double SidebarDockAmount() const;
  double SidebarRevealAmount() const;
  void UpdateSidebarRevealMotion();
  void UpdateSidebarSpaceMotion();
  void AnimateSidebarDisclosure();
  void PickSpace(size_t index);
  void LayoutTitleBar(int width, int left_sidebar_width);
  void ShowAppMenu(const ui::Event& event);
  void ShowNewMenu(const ui::Event& event);
  void AddMenuAction(ui::SimpleMenuModel& menu, std::u16string title,
                     base::RepeatingClosure action, bool enabled = true,
                     std::optional<bool> selected = std::nullopt);
  void ShowSpaceMenu(views::View* source, const std::string& id,
                     const gfx::Point& point, ui::mojom::MenuSourceType type);
  void ShowActiveSpaceMenu();
  void EditSpace(const std::string& id, bool theme);
  void CreateSpaceEntry(PinnedCreateKind kind, std::string space, bool assign = false);
  void ChangeSpace(Desktop::SpacesManagerSnapshot expected, int operation,
                   std::string space, std::string target = {});
  void DeleteSpace(Desktop::SpacesManagerSnapshot expected, std::string space);
  void OpenPrivateSpaceAction(std::string space, bool protect);
  void ReportSpaceError(std::u16string error);
  void ShowSidebarMenu(views::MenuButton* anchor,
                       const ui::Event& event,
                       bool new_only);
  void OnAppMenuClosed();
  void ExecuteCommand(int command_id, int event_flags) override;
  bool IsCommandIdEnabled(int command_id) const override;
  bool IsCommandIdChecked(int command_id) const override;
  bool GetAcceleratorForCommandId(int command_id,
                                  ui::Accelerator* accelerator) const override;

  struct MenuDestination {
    bool selected;
    base::RepeatingClosure action;
    bool enabled = true;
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
    raw_ptr<SidebarRowView> full_width = nullptr;
  };
  struct TabDrop {
    base::WeakPtr<content::WebContents> anchor;
    bool after;
    gfx::Rect bounds = {};
  };
  enum class PlacementKind { kTab, kPin, kFolderTab, kFolder, kEssential };
  struct PlacementItem {
    std::string id;
    std::string profile;
    PlacementKind kind;
    base::WeakPtr<content::WebContents> page;
    raw_ptr<views::View> view;
    raw_ptr<SidebarTabButton> button;
  };
  struct PlacementSource {
    std::string space;
    std::string id;
    std::string profile;
    PlacementKind kind;
    base::WeakPtr<content::WebContents> page;
    content::WeakDocumentPtr document;
  };
  struct PlacementDrop {
    SidebarTabPlacement placement;
    std::string anchor = {};
    std::string profile = {};
    PlacementKind anchor_kind = PlacementKind::kTab;
    bool after = false;
    gfx::Rect cue = {};
    std::optional<int> essential_slot = std::nullopt;
    bool operator==(const PlacementDrop&) const = default;
  };
  struct TabReorderDrag {
    base::WeakPtr<content::WebContents> source;
    std::string space_id;
    gfx::Point start;
    gfx::Point position;
    gfx::Rect preview_bounds;
    std::optional<PlacementSource> placement = std::nullopt;
    std::optional<PlacementDrop> candidate = std::nullopt;
    bool candidate_valid = false;
    std::optional<bool> can_drop_in_tabs = std::nullopt;
    content::WeakDocumentPtr document;
    gfx::ImageSkia snapshot;
    std::string selected;
    bool from_pane = false;
    int flags = 0;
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
  void TrackTabReorder(gfx::Point point, int flags = 0);
  void UpdateSplitControls();
  void BeginPaneDrag(size_t index, gfx::Point start);
  void CaptureTabDragSnapshot();
  void UpdateSplitDrop(gfx::Point point);
  std::optional<Desktop::RegularSplitIntent> PanePlacementIntent(
      const PlacementDrop& target);
  void ClearSplitDrop();
  void SetSplitDragPage(bool show);
  void LayoutSplitDrag();
  void CommitSplitDrop(Desktop::RegularSplitIntent intent);
  void ActOnSplitPane(size_t index, bool close);
  void DropTabReorder(gfx::Point point);
  std::optional<TabDrop> ResolveTabDrop(gfx::Point point) const;
  const PlacementItem* FindPlacementItem(std::string_view id) const;
  std::optional<PlacementSource> CapturePlacement(
      const PlacementItem& item) const;
  bool ApplyPlacement(const PlacementSource& source,
                      const PlacementDrop& target,
                      bool commit,
                      std::u16string* error = nullptr);
  std::optional<PlacementDrop> ResolvePlacementDrop(gfx::Point point);
  std::optional<PlacementDrop> TabsEndDrop(const gfx::Rect& zone) const;
  gfx::Rect TabsDropBounds(const gfx::Rect& viewport);
  std::optional<PlacementDrop> PlacementMenuDrop(int command) const;
  void CommitPlacement(PlacementSource source,
                       PlacementDrop target,
                       bool restore_focus);
  void SetPlacementHint(views::Label* hint, bool visible);
  gfx::Rect PlacementBounds(const views::View* view) const;
  gfx::Rect PlacementSlotBounds(const views::View* view) const;
  int EssentialIndex(const PlacementItem& item) const;
  void LayoutTabReorder();
  void LayoutTabReorderLine(gfx::Rect bounds);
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
  const raw_ptr<Profile> initial_profile_;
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
  raw_ptr<views::View> tab_reorder_slot_;
  raw_ptr<views::View> tab_reorder_tabs_zone_;
  raw_ptr<views::Label> tab_reorder_preview_;
  raw_ptr<views::Label> empty_essentials_;
  raw_ptr<views::Label> empty_pins_;
  std::vector<PlacementItem> placement_items_;
  std::optional<PlacementSource> placement_menu_source_;
  bool placement_available_ = false;
  bool placement_pins_expanded_ = false;
  raw_ptr<views::Label> sidebar_status_;
  std::string sidebar_space_;
  std::string tab_reorder_space_;
  std::optional<TabReorderDrag> tab_reorder_drag_;
  struct SplitDropPreview {
    SplitDropPlan plan;
    Desktop::RegularSplitIntent intent;
    bool sidebar = false;
    gfx::Rect row;
  };
  std::optional<SplitDropPreview> split_drop_;
  raw_ptr<SplitPlaceholder> split_placeholder_;
  raw_ptr<views::View> split_row_preview_;
  raw_ptr<views::ImageView> split_drag_icon_;
  raw_ptr<views::WebView> split_drag_page_;
  std::unique_ptr<aura::ScopedWindowEventTargetingBlocker> split_drag_input_;
  std::optional<gfx::Point> split_pointer_;
  gfx::Rect split_placeholder_start_;
  SidebarMotion split_drop_motion_{
      base::BindRepeating([](Surface* surface) { surface->InvalidateLayout(); },
                          base::Unretained(this))};

  std::optional<gfx::Size> drag_tile_size_;
  gfx::Size drag_size_start_;
  bool drag_size_ease_out_ = false;
  int drag_line_width_ = 0;
  int drag_line_start_ = 0;
  SidebarMotion drag_size_motion_{
      base::BindRepeating(&Surface::LayoutTabReorder, base::Unretained(this))};
  SidebarMotion drag_line_motion_{
      base::BindRepeating(&Surface::LayoutTabReorder, base::Unretained(this))};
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
  raw_ptr<views::View> pins_heading_;
  raw_ptr<views::View> pins_divider_;
  raw_ptr<views::MdTextButton> new_tab_button_;
  raw_ptr<SidebarRowView> new_tab_row_;
  views::ViewTracker tab_drag_ghost_;
  bool tab_drag_ghost_layer_ = false;
  raw_ptr<views::Combobox> space_picker_;
  raw_ptr<views::View> space_buttons_;
  bool backdrop_blurred_ = false;
  raw_ptr<views::MdTextButton> edit_space_button_;
  raw_ptr<DownloadFooterButton> downloads_button_;
  std::vector<std::unique_ptr<download::AllDownloadItemNotifier>>
      library_download_observers_;
  base::OneShotTimer transfer_presentation_timer_;
  raw_ptr<views::View> download_peek_backdrop_;
  raw_ptr<views::View> download_peek_;
  raw_ptr<views::View> download_library_;
  raw_ptr<views::View> download_search_header_;
  raw_ptr<views::Textfield> download_search_;
  raw_ptr<views::View> download_results_;
  raw_ptr<views::View> download_rail_;
  raw_ptr<views::View> download_body_;
  raw_ptr<views::MdTextButton> media_rail_button_;
  raw_ptr<views::MdTextButton> download_rail_button_;
  raw_ptr<views::MdTextButton> archive_rail_button_;
  raw_ptr<views::MdTextButton> spaces_rail_button_;
  raw_ptr<SpacesManager> spaces_manager_;
  std::unique_ptr<PrivateSpaceWindow> private_space_dialog_;
  std::unique_ptr<SpaceActionDialog> space_action_dialog_;
  raw_ptr<views::MdTextButton> clipboard_options_ = nullptr;
  struct MediaClipboardEntry {
    uint64_t id;
    std::u16string text;
    std::vector<uint8_t> image;
    std::vector<ui::FileInfo> files;
    base::TimeTicks expires;
    std::optional<ui::ImageModel> thumbnail;
  };
  std::vector<MediaClipboardEntry> media_clipboard_;
  const MediaClipboardEntry* ClipboardDragEntry(views::View* sender) const;
  std::map<views::View*, base::FilePath> media_drag_files_;
  std::map<views::View*, uint64_t> media_clipboard_rows_;
  std::optional<uint64_t> media_clipboard_menu_target_;
  std::optional<uint64_t> media_preview_clipboard_id_;
  std::optional<ui::ClipboardSequenceNumberToken> media_clipboard_sequence_;
  uint64_t media_clipboard_revision_ = 0;
  uint64_t next_media_clipboard_id_ = 1;
  bool media_clipboard_paused_ = false;
  base::RepeatingTimer media_clipboard_poll_;
  base::OneShotTimer media_clipboard_expiry_;
  ui::SimpleMenuModel media_clipboard_menu_{this};
  std::unique_ptr<views::MenuRunner> media_clipboard_menu_runner_;
  raw_ptr<views::MdTextButton> download_filter_button_;
  raw_ptr<views::View> download_detail_;
  raw_ptr<views::ImageView> download_detail_glyph_;
  raw_ptr<views::Label> download_detail_title_;
  raw_ptr<views::Label> download_detail_subtitle_;
  raw_ptr<views::ImageView> download_detail_image_;
  raw_ptr<views::Textarea> download_detail_text_;
  raw_ptr<LibraryInlinePreview> download_inline_preview_ = nullptr;
  raw_ptr<SidebarDivider> media_divider_;
  raw_ptr<Scrim> media_preview_scrim_;
  raw_ptr<views::View> media_preview_card_;
  raw_ptr<views::Label> media_preview_title_;
  raw_ptr<views::Label> media_preview_status_;
  raw_ptr<views::ImageView> media_preview_image_;
  raw_ptr<views::Textarea> media_preview_text_;
  raw_ptr<LibraryInlinePreview> media_inline_preview_ = nullptr;
  raw_ptr<views::MdTextButton> media_preview_close_;
  raw_ptr<views::MdTextButton> media_preview_open_;
  views::ViewTracker media_preview_origin_;
  gfx::Point media_preview_anchor_;
  base::FilePath media_preview_path_;
  bool media_preview_shown_ = false;
  bool media_preview_has_file_ = false;
  double media_preview_start_ = 0;
  uint64_t media_preview_revision_ = 0;
  uint64_t download_preview_revision_ = 0;
  int media_panel_width_ = 420;
  double media_panel_start_ = 0;
  bool media_panel_target_ = false;
  int download_state_filter_ = -1;
  size_t download_kind_filter_ = 0;
  LibraryDownloadKey selected_download_;
  std::optional<download::DownloadItem::DownloadState> selected_download_state_;
  bool selected_download_paused_ = false;
  bool selected_download_can_open_ = false;
  ui::SimpleMenuModel download_filters_{this};
  ui::SimpleMenuModel download_state_menu_{this};
  ui::SimpleMenuModel download_kind_menu_{this};
  ui::SimpleMenuModel download_profile_menu_{this};
  std::vector<std::string> download_menu_profiles_;
  std::string download_profile_filter_;
  base::flat_set<std::string> attempted_library_profiles_;
  bool library_profile_loading_ = false;
  bool library_profile_failed_ = false;
  std::unique_ptr<views::MenuRunner> download_filter_runner_;
  base::OneShotTimer download_hover_timer_;
  base::OneShotTimer download_rows_timer_;
  SidebarMotion media_panel_motion_{
      base::BindRepeating([](Surface* surface) { surface->InvalidateLayout(); },
                          base::Unretained(this))};
  SidebarMotion media_preview_motion_{
      base::BindRepeating(&Surface::UpdateMediaPreviewMotion,
                          base::Unretained(this))};
  bool download_hovered_ = false;
  bool download_peek_shown_ = false;
  bool download_library_open_ = false;
  LibrarySection library_section_ = LibrarySection::kDownloads;
  uint64_t archive_restore_revision_ = 0;
  bool archive_restoring_ = false;
  std::u16string archive_status_;
  views::ViewTracker download_return_focus_;
  bool media_folders_loading_ = false;
  std::u16string media_folders_notice_;
  std::vector<LibraryMediaFile> media_files_;
  size_t media_file_limit_ = 100;
  std::map<base::FilePath, ui::ImageModel> media_thumbnails_;
  std::map<base::FilePath, raw_ptr<views::MdTextButton>>
      media_thumbnail_buttons_;
  bool media_thumbnail_loading_ = false;
  uint64_t media_thumbnail_revision_ = 0;
  std::unique_ptr<ui::Layer> outgoing_download_section_;
  std::unique_ptr<ui::Layer> outgoing_download_detail_;
  SidebarMotion download_section_motion_{
      base::BindRepeating(&Surface::UpdateDownloadSectionMotion,
                          base::Unretained(this))};
  double download_library_start_ = 0;
  bool opens_directly_to_media_ = false;
  SidebarMotion download_library_motion_{
      base::BindRepeating([](Surface* surface) { surface->InvalidateLayout(); },
                          base::Unretained(this))};
  raw_ptr<views::MenuButton> new_menu_button_;
  std::vector<SpaceDisplay> spaces_;
  std::optional<size_t> selected_space_;
  struct Pane {
    raw_ptr<views::View> frame;
    raw_ptr<views::WebView> web;
    base::CallbackListSubscription focus;
    base::WeakPtr<content::WebContents> page;
    raw_ptr<SplitControlStrip> controls;
    raw_ptr<SidebarTabButton> menu;
    raw_ptr<views::MdTextButton> unsplit;
    raw_ptr<views::MdTextButton> close;
  };
  std::array<Pane, kSplitLimit> panes_;
  std::optional<SplitLayout> split_layout_;
  std::string split_id_;
  SplitSizing split_sizing_;
  gfx::Rect split_board_;
  std::array<raw_ptr<SplitResizeHandle>, 6> split_handles_;
  std::optional<SplitResize> split_resize_;
  std::optional<Desktop::RegularSplitIntent> split_resize_intent_;
  std::array<gfx::Rect, kSplitLimit> split_start_frames_;
  SidebarMotion split_motion_{
      base::BindRepeating([](Surface* surface) { surface->InvalidateLayout(); },
                          base::Unretained(this))};

  raw_ptr<views::WebView> page_ = nullptr;
  raw_ptr<SidebarDivider> divider_;
  raw_ptr<views::View> empty_state_;
  raw_ptr<views::ImageView> empty_glyph_;
  raw_ptr<views::Label> empty_heading_;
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
  std::map<std::string, raw_ptr<SidebarTabButton>> unavailable_rows_;
  Destination destination_;
  desktop::AvenStore store_;
  base::OneShotTimer sidebar_hover_timer_;
  std::optional<bool> sidebar_docked_;
  double sidebar_dock_start_ = 0;
  double sidebar_reveal_start_ = 0;
  bool sidebar_reveal_fade_ = false;
  SidebarMotion sidebar_dock_motion_{
      base::BindRepeating([](Surface* surface) { surface->InvalidateLayout(); },
                          base::Unretained(this))};
  SidebarMotion sidebar_reveal_motion_{
      base::BindRepeating(&Surface::UpdateSidebarRevealMotion,
                          base::Unretained(this))};
  int sidebar_space_direction_ = 0;
  SidebarMotion sidebar_space_motion_{
      base::BindRepeating(&Surface::UpdateSidebarSpaceMotion,
                          base::Unretained(this))};
  std::vector<std::pair<std::unique_ptr<views::ViewTracker>, gfx::Rect>>
      sidebar_disclosure_positions_;
  bool sidebar_hovered_ = false;
  bool new_tab_ = true;
  bool split_command_ = false;
  bool opening_split_command_ = false;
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
      owner_(owner.weak_factory_.GetWeakPtr()) {
  // Views derives its default leading inset from the current button state's
  // image, even when that state displays the normal state's favicon.
  auto padding = GetInsets();
  padding.set_left(kTabContentInset);
  SetCustomPadding(padding);
}

void SidebarTabButton::SetFavicon(SidebarFaviconData favicon,
                                  int size,
                                  bool custom_icon) {
  if (custom_icon) {
    favicon.live.clear();
    favicon.saved.clear();
  }
  if (favicon.live == live_favicon_ && favicon.saved == saved_favicon_ &&
      size == favicon_size_ && custom_icon == custom_icon_) {
    return;
  }
  live_favicon_ = std::move(favicon.live);
  saved_favicon_ = std::move(favicon.saved);
  favicon_size_ = size;
  custom_icon_ = custom_icon;
  auto bitmap = DecodeSidebarFavicon(live_favicon_);
  if (bitmap.empty() && live_favicon_ != saved_favicon_)
    bitmap = DecodeSidebarFavicon(saved_favicon_);
  if (!bitmap.empty()) {
    const auto image = ui::ImageModel::FromImageSkia(gfx::ImageSkia(
        std::make_unique<SidebarFaviconSource>(std::move(bitmap), size),
        gfx::Size(size, size)));
    SetImageModel(STATE_NORMAL, image);
    SetImageModel(STATE_DISABLED, image);
  } else if (custom_icon) {
    SetImageModel(STATE_NORMAL, std::nullopt);
    SetImageModel(STATE_DISABLED, std::nullopt);
  } else {
    SetImageModel(STATE_NORMAL,
                  ui::ImageModel::FromVectorIcon(icons::Vector("globe"),
                                                 ui::kColorSysOnSurface, size));
    SetImageModel(STATE_DISABLED, ui::ImageModel::FromVectorIcon(
                                      icons::Vector("globe"),
                                      ui::kColorSysStateDisabled, size));
  }
}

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
    dragging_ = false;
    pressed_ = PositionInSurface(event);
  }
  return handled;
}

bool SidebarTabButton::OnMouseDragged(const ui::MouseEvent& event) {
  if (!owner_)
    return views::MdTextButton::OnMouseDragged(event);
  if (!dragging_ && pressed_) {
    const auto point = PositionInSurface(event);
    if (split_pane ? (point - *pressed_).Length() >= 5
                   : ExceededDragThreshold(point - *pressed_)) {
      dragging_ = true;
      views::MdTextButton::OnMouseCaptureLost();
      owner_->BeginTabReorder(*this, *pressed_);
    }
  }
  if (!dragging_)
    return views::MdTextButton::OnMouseDragged(event);
  owner_->TrackTabReorder(PositionInSurface(event), event.flags());
  return true;
}

void SidebarTabButton::OnMouseReleased(const ui::MouseEvent& event) {
  if (window_tab_drag) {
    dragging_ = false;
    pressed_.reset();
    views::MdTextButton::OnMouseCaptureLost();
    return;
  }
  // A release can be the first event beyond the drag threshold.
  if (!dragging_ && pressed_ && owner_ &&
      (event.changed_button_flags() & ui::EF_LEFT_MOUSE_BUTTON)) {
    const auto point = PositionInSurface(event);
    if (split_pane ? (point - *pressed_).Length() >= 5
                   : ExceededDragThreshold(point - *pressed_)) {
      const auto start = *std::exchange(pressed_, std::nullopt);
      views::MdTextButton::OnMouseCaptureLost();
      owner_->BeginTabReorder(*this, start);
      owner_->DropTabReorder(point);
      return;
    }
  }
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
  if (std::exchange(dragging_, false) && owner_ &&
      (!window_tab_drag || window_tab_drag->source.get() != owner_.get()))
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
    if ((surface_->SidebarOwnsPointer(event->location()) ||
         surface_->SplitOwnsPointer(event->location())) &&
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
  using Desktop::EnsurePinnedLibraryProfile;
  using Desktop::QueryPinnedWorkspaceCreate;
  using Desktop::CreatePinnedWorkspaceEntry;
  using Desktop::PinnedArchiveRows;
  using Desktop::PinnedLibraryProfile;
  using Desktop::PinnedLibraryProfileID;
  using Desktop::PinnedLibraryProfiles;
  using Desktop::RestorePinnedArchive;
  using Desktop::SupportsLibraryProfiles;
  using Desktop::SupportsPinnedArchive;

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
    [[maybe_unused]] static const bool library_colors_registered = [] {
      ui::ColorProviderManager::Get().AppendColorProviderInitializer(
          base::BindRepeating(&AddLibraryColorMixer));
      return true;
    }();
    delegate_.SetTitle(IsRegularChild() ? u"Aven — New Window" : u"Aven");
    delegate_.SetHasWindowSizeControls(true);
    surface_ =
        delegate_.SetContentsView(std::make_unique<Surface>(*this, profile_));
    widget_ = std::make_unique<views::Widget>();
    views::Widget::InitParams params(
        views::Widget::InitParams::CLIENT_OWNS_WIDGET);
    params.wayland_app_id = "aven";
    params.wm_class_name = "aven";
    params.wm_class_class = "Aven";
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
    if (!IsRegularChild() && views::Widget::IsWindowCompositingSupported())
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

  void LayoutSelectedPage(content::WebContents* page) override {
    if (RegularBrowsingContainerAvailable() && surface_->HasSinglePage(page))
      widget_->LayoutRootViewIfNecessary();
  }

  void OpenCommandBar(bool new_tab) override {
    if (surface_)
      surface_->OpenCommandBar(new_tab);
  }

  void CloseWindow() override { widget_->Close(); }

  void PrivateSpaceAccessChanged() override {
    if (surface_)
      surface_->PrivateSpaceAccessChanged();
  }

  bool RegularBrowsingContainerAvailable() const override {
    return surface_ && widget_ && widget_->IsVisible() &&
           !widget_->IsClosed() && surface_->IsBrowsingAvailable();
  }

  bool RegularWindowHasForeground() const override {
    return widget_ && widget_->IsVisible() && !widget_->IsClosed() &&
           (widget_->IsActive() || (surface_ && surface_->HasActiveSpaceDialog()));
  }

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
      surface_->CancelSplitResize();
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
    surface_->ResetMediaClipboardCapture();
    surface_->TrackSplitPointer(std::nullopt);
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
      surface_->TrackSplitPointer(std::nullopt);
      surface_->TrackDownloadsPointer(std::nullopt);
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
    surface_->TrackSplitPointer(point);
    surface_->TrackDownloadsPointer(point);
    surface_->TrackSidebarPointer(point, real_movement);
  }

  void OnKeyEvent(ui::KeyEvent* event) override {
    if (surface_ && (event->key_code() == ui::VKEY_MENU ||
                     event->key_code() == ui::VKEY_SHIFT ||
                     event->key_code() == ui::VKEY_CONTROL))
      surface_->TrackSplitModifiers(event->flags());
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

Surface::Surface(LinuxWindow& window, Profile* profile)
    : window_(window), initial_profile_(profile) {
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
    SetSharedButtonText(view, text);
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
      views::BoxLayout::Orientation::kVertical, gfx::Insets(), kSidebarRowGap));
  sidebar_status_ = sidebar_->AddChildView(std::make_unique<views::Label>());
  sidebar_status_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  sidebar_status_->SetMultiLine(true);
  sidebar_status_->SetVisible(false);
  essentials_ = rows_->AddChildView(std::make_unique<EssentialsGrid>());
  essentials_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  essentials_->GetViewAccessibility().SetName(u"Essentials");
  essentials_->SetVisible(false);
  empty_essentials_ = rows_->AddChildView(
      std::make_unique<views::Label>(u"Drag tabs here for Essentials"));
  empty_essentials_->SetPreferredSize(gfx::Size(1, kEssentialTileHeight));
  empty_essentials_->SetBackground(
      views::CreateRoundedRectBackground(ui::kColorSysSurfaceVariant, 12));
  SetPlacementHint(empty_essentials_, false);
  pins_heading_ = rows_->AddChildView(std::make_unique<views::View>());
  pins_heading_->SetPreferredSize(gfx::Size(1, kPinSectionHeaderHeight));
  pins_heading_->SetVisible(false);
  empty_pins_ = rows_->AddChildView(
      std::make_unique<views::Label>(u"Drag tabs here to pin"));
  empty_pins_->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
  SetPlacementHint(empty_pins_, false);
  auto* heading_layout =
      pins_heading_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal));
  pins_header_ = button(pins_heading_, u"", base::RepeatingClosure());
  heading_layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kCenter);
  heading_layout->SetFlexForView(pins_header_, 1);
  pins_divider_ = rows_->AddChildView(std::make_unique<views::View>());
  pins_divider_->SetPreferredSize(gfx::Size(1, kPinsDividerHeight));
  auto* divider_layout =
      pins_divider_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal, gfx::Insets::VH(0, 6),
          6));
  divider_layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kCenter);
  auto* rule = pins_divider_->AddChildView(std::make_unique<views::View>());
  rule->SetPreferredSize(gfx::Size(1, 1));
  rule->SetBackground(views::CreateSolidBackground(ui::kColorSysStateDisabled));
  rule->GetViewAccessibility().SetIsIgnored(true);
  rule->SetCanProcessEventsWithinSubtree(false);
  divider_layout->SetFlexForView(rule, 1);
  auto* clear = button(pins_divider_, u"Clear", base::RepeatingClosure());
  clear->SetEnabled(false);
  clear->SetCustomPadding(gfx::Insets::VH(0, 4));
  clear->SetTooltipText(u"Clear tabs is unavailable in this build");
  pins_divider_->SetVisible(false);
  new_tab_row_ = rows_->AddChildView(std::make_unique<SidebarRowView>());
  new_tab_row_->SetUseDefaultFillLayout(true);
  new_tab_row_->SetPreferredSize(gfx::Size(1, kNewTabHeight));
  new_tab_button_ = button(new_tab_row_, u"New Tab", command(Command::kNewTab));
  SetSharedButtonIcon(new_tab_button_, u"New Tab", "plus");
  new_tab_button_->GetViewAccessibility().SetName(u"New Tab");
  new_tab_button_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  new_tab_button_->SetPreferredSize(gfx::Size(1, kNewTabHeight));
  ConfigureSidebarButton(new_tab_button_, ui::kColorSysOnSurfaceVariant);
  views::InkDrop::Get(new_tab_button_)
      ->SetMode(views::InkDropHost::InkDropMode::OFF);
  download_peek_backdrop_ =
      sidebar_->AddChildView(std::make_unique<views::View>());
  download_peek_backdrop_->SetPaintToLayer();
  download_peek_backdrop_->layer()->SetFillsBoundsOpaquely(false);
  download_peek_backdrop_->SetBackground(
      std::make_unique<DownloadPeekBackground>());
  download_peek_backdrop_->SetCanProcessEventsWithinSubtree(false);
  download_peek_backdrop_->GetViewAccessibility().SetIsIgnored(true);
  download_peek_backdrop_->SetVisible(false);
  download_peek_ = sidebar_->AddChildView(std::make_unique<views::View>());
  download_peek_->SetPaintToLayer();
  download_peek_->layer()->SetFillsBoundsOpaquely(false);
  download_peek_->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(10), 4));
  download_peek_->SetVisible(false);
  downloads_button_ = sidebar_->AddChildView(
      std::make_unique<DownloadFooterButton>(base::BindRepeating(
          &Surface::OpenDownloadLibrary, base::Unretained(this), false)));
  space_buttons_ = sidebar_->AddChildView(std::make_unique<views::View>());
  space_buttons_->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kHorizontal, gfx::Insets(), 2));
  space_buttons_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  space_buttons_->GetViewAccessibility().SetName(u"Spaces");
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
      pins_heading_, u"⋯",
      base::BindRepeating(&Surface::ShowActiveSpaceMenu, base::Unretained(this)));
  ConfigureSidebarButton(edit_space_button_, ui::kColorSysOnSurface);
  edit_space_button_->SetCustomPadding(gfx::Insets::VH(0, 3));
  edit_space_button_->SetFocusBehavior(FocusBehavior::ALWAYS);
  edit_space_button_->SetPreferredSize(
      gfx::Size(kPinSectionHeaderHeight, kPinSectionHeaderHeight));
  edit_space_button_->GetViewAccessibility().SetName(u"Space Settings");
  edit_space_button_->GetViewAccessibility().SetHasPopup(ax::mojom::HasPopup::kMenu);
  pins_header_->set_context_menu_controller(this);
  pins_heading_->set_context_menu_controller(this);
  edit_space_button_->SetTooltipText(u"Space Settings");
  edit_space_button_->SetVisible(false);
  new_menu_button_ = sidebar_->AddChildView(std::make_unique<views::MenuButton>(
      base::BindRepeating(&Surface::ShowNewMenu, base::Unretained(this))));
  SetSharedButtonText(new_menu_button_, u"+");
  new_menu_button_->SetFocusBehavior(FocusBehavior::ALWAYS);
  new_menu_button_->SetTooltipText(u"New");
  new_menu_button_->GetViewAccessibility().SetName(u"New");
  new_menu_button_->GetViewAccessibility().SetHasPopup(
      ax::mojom::HasPopup::kMenu);
  new_menu_button_->GetViewAccessibility().SetIsCollapsed();
  // The hover backdrop extends behind the footer. Keep its controls above it.
  for (auto* control :
       {static_cast<views::View*>(downloads_button_.get()),
        space_buttons_.get(), static_cast<views::View*>(space_picker_.get()),
        static_cast<views::View*>(new_menu_button_.get())}) {
    control->SetPaintToLayer();
    control->layer()->SetFillsBoundsOpaquely(false);
  }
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
  for (size_t index = 0; index < panes_.size(); ++index) {
    auto& pane = panes_[index];
    pane.controls =
        pane.frame->AddChildView(std::make_unique<SplitControlStrip>());
    pane.menu = pane.controls->AddChildView(std::make_unique<SidebarTabButton>(
        *this, base::BindRepeating(&Surface::ShowPaneMenu,
                                   weak_factory_.GetWeakPtr(), index)));
    pane.menu->split_pane = index;
    pane.menu->SetReorderAvailable(true);
    pane.unsplit =
        pane.controls->AddChildView(std::make_unique<views::MdTextButton>(
            base::BindRepeating(&Surface::ActOnSplitPane,
                                weak_factory_.GetWeakPtr(), index, false)));
    pane.close =
        pane.controls->AddChildView(std::make_unique<views::MdTextButton>(
            base::BindRepeating(&Surface::ActOnSplitPane,
                                weak_factory_.GetWeakPtr(), index, true)));
    for (auto [control, icon, name] :
         {std::tuple<views::MdTextButton*, const char*, const char16_t*>{
              pane.menu, "line.3.horizontal", u"Rearrange Split Tile"},
          {pane.unsplit, "rectangle.on.rectangle", u"Unsplit Tile"},
          {pane.close, "xmark", u"Close Tile"}}) {
      control->SetText(u"");
      control->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      control->SetImageLabelSpacing(0);
      control->SetStyle(ui::ButtonStyle::kText);
      control->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
      views::InkDrop::Get(control)->SetBaseColor(SK_ColorWHITE);
      views::InkDrop::Get(control)->SetHighlightOpacity(.12f);
      control->SetCustomPadding(gfx::Insets());
      control->SetMinSize(gfx::Size());
      control->SetCornerRadius(4);
      control->SetImageModel(views::Button::STATE_NORMAL,
                             ui::ImageModel::FromVectorIcon(
                                 icons::Vector(icon, true),
                                 SkColorSetARGB(217, 255, 255, 255), 10));
      control->SetTooltipText(name);
      control->GetViewAccessibility().SetName(name);
      control->SetFocusBehavior(FocusBehavior::ALWAYS);
      DisableSubpixelRendering(*control);
    }
    pane.menu->SetTooltipText(u"Drag to Rearrange. Click for Layouts.");
    pane.menu->GetViewAccessibility().SetName(u"Rearrange Split Tile");
    pane.menu->GetViewAccessibility().SetHasPopup(ax::mojom::HasPopup::kMenu);
    pane.menu->SetBounds(2, 2, 23, 21);
    pane.unsplit->SetBounds(27, 2, 21, 21);
    pane.close->SetBounds(50, 2, 21, 21);
  }
  for (size_t index = 0; index < split_handles_.size(); ++index) {
    split_handles_[index] = browsing_->AddChildView(
        std::make_unique<SplitResizeHandle>(base::BindRepeating(
            [](base::WeakPtr<Surface> surface, SplitDivider::ID id, int phase,
               int delta) {
              return surface && surface->ResizeSplit(id, phase, delta);
            },
            weak_factory_.GetWeakPtr(), static_cast<SplitDivider::ID>(index))));
    split_handles_[index]->SetVisible(false);
  }
  split_placeholder_ = browsing_->AddChildView(std::make_unique<SplitPlaceholder>());
  divider_ = browsing_->AddChildView(std::make_unique<SidebarDivider>(
      base::BindRepeating(&Surface::ResizeSidebar, base::Unretained(this))));
  empty_state_ = browsing_->AddChildView(std::make_unique<views::View>());
  empty_state_->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(), 16));
  empty_glyph_ =
      empty_state_->AddChildView(std::make_unique<views::ImageView>());
  empty_glyph_->SetImageSize(gfx::Size(30, 30));
  empty_glyph_->GetViewAccessibility().SetIsIgnored(true);
  empty_heading_ = empty_state_->AddChildView(
      std::make_unique<views::Label>(u"A little room to explore."));
  empty_heading_->SetFontList(
      empty_heading_->font_list().DeriveWithSizeDelta(4).DeriveWithWeight(
          gfx::Font::Weight::MEDIUM));
  empty_heading_->SetEnabledColor(ui::kColorSysOnSurface);
  empty_heading_->SetAutoColorReadabilityEnabled(false);
  empty_heading_->SetSubpixelRenderingEnabled(false);
  empty_heading_->SetMultiLine(true);
  empty_heading_->GetViewAccessibility().SetRole(ax::mojom::Role::kHeading);
  empty_ = button(empty_state_, u"Search or enter a URL (Ctrl+T)",
                  command(Command::kNewTab));
  ConfigureSidebarButton(empty_, ui::kColorSysOnSurfaceVariant);
  empty_->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
  empty_->SetPreferredSize(gfx::Size(1, appearance::kAddressHeight));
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
  tab_reorder_slot_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::View>());
  tab_reorder_slot_->SetBorder(
      views::CreateRoundedRectBorder(1, 12, ui::kColorSysPrimary));
  tab_reorder_slot_->SetVisible(false);
  tab_reorder_tabs_zone_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::View>());
  tab_reorder_tabs_zone_->SetBorder(
      views::CreateRoundedRectBorder(1, 12, ui::kColorSysOutline));
  tab_reorder_tabs_zone_->SetVisible(false);
  tab_reorder_layer_->ReorderChildView(tab_reorder_tabs_zone_, 0);
  split_row_preview_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::View>());
  split_row_preview_->SetPaintToLayer();
  split_row_preview_->layer()->SetFillsBoundsOpaquely(false);
  split_row_preview_->SetVisible(false);
  split_drag_icon_ =
      tab_reorder_layer_->AddChildView(std::make_unique<views::ImageView>());
  split_drag_icon_->SetImageSize(gfx::Size(14, 14));
  split_drag_icon_->SetBackground(
      views::CreateRoundedRectBackground(ui::kColorSysSurface, 7));
  split_drag_icon_->SetVisible(false);
  split_drag_page_ = tab_reorder_layer_->AddChildView(
      std::make_unique<views::WebView>(profile));
  split_drag_page_->GetViewAccessibility().SetIsLeaf(true);
  split_drag_page_->GetViewAccessibility().SetIsIgnored(true);
  split_drag_page_->SetFocusBehavior(FocusBehavior::NEVER);
  split_drag_page_->SetVisible(false);

  for (auto* visual : {tab_reorder_line_.get(), tab_reorder_slot_.get(),
                       tab_reorder_tabs_zone_.get(),
                       static_cast<views::View*>(tab_reorder_preview_.get())}) {
    visual->SetPaintToLayer();
    visual->layer()->SetFillsBoundsOpaquely(false);
  }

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
                   base::BindRepeating(base::IgnoreResult(&Surface::Submit),
                                       base::Unretained(this),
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
  download_library_ = AddChildView(std::make_unique<views::View>());
  download_library_->SetPaintToLayer();
  download_library_->layer()->SetMasksToBounds(true);
  download_library_->SetBackground(
      views::CreateSolidBackground(kColorLibrarySurface));
  download_library_->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
  download_library_->GetViewAccessibility().SetName(u"Library");
  download_rail_ =
      download_library_->AddChildView(std::make_unique<views::View>());
  download_rail_->SetPreferredSize(gfx::Size(kLibraryRailWidth, 1));
  download_rail_->SetBackground(
      views::CreateSolidBackground(kColorLibraryControl));
  auto* rail_layout =
      download_rail_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical, gfx::Insets(8), 14));
  auto* rail_top =
      download_rail_->AddChildView(std::make_unique<views::View>());
  rail_layout->SetFlexForView(rail_top, 1);
  auto add_section = [&](std::u16string title, std::string_view glyph,
                         LibrarySection section) {
    return download_rail_->AddChildView(std::make_unique<LibraryRailButton>(
        base::BindRepeating(&Surface::ShowLibrarySection,
                            base::Unretained(this), section),
        title, glyph, section == LibrarySection::kArchive));
  };
  media_rail_button_ =
      add_section(u"Media", "photo.on.rectangle", LibrarySection::kMedia);
  download_rail_button_ = add_section(u"Downloads", "arrow.down.circle",
                                      LibrarySection::kDownloads);
  spaces_rail_button_ =
      add_section(u"Spaces", "rectangle.on.rectangle", LibrarySection::kSpaces);
  spaces_rail_button_->SetVisible(window_->SupportsSpacesManager() &&
                                  !window_->IsDetachedWindow());
  archive_rail_button_ =
      add_section(u"Archived Tabs", "archivebox", LibrarySection::kArchive);
  archive_rail_button_->SetVisible(false);
  auto* rail_bottom =
      download_rail_->AddChildView(std::make_unique<views::View>());
  rail_layout->SetFlexForView(rail_bottom, 1);
  auto* back_host =
      download_rail_->AddChildView(std::make_unique<views::View>());
  auto* back_layout =
      back_host->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal));
  back_layout->set_main_axis_alignment(
      views::BoxLayout::MainAxisAlignment::kCenter);
  auto* back = button(back_host, u"←",
                      base::BindRepeating(&Surface::CloseDownloadLibrary,
                                          base::Unretained(this)));
  ConfigureLibraryButton(back);
  back->SetBgColorIdOverride(kColorLibraryControl);
  SetLibraryButtonIcon(back, u"", "arrow.left");
  back->GetViewAccessibility().SetName(u"Back to Browser");
  back->SetTooltipText(u"Back to Browser");
  back->SetPreferredSize(gfx::Size(32, 32));

  download_body_ =
      download_library_->AddChildView(std::make_unique<views::View>());
  auto* body_layout =
      download_body_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical,
          gfx::Insets::TLBR(20, 20, 12, 20), 10));
  download_search_header_ =
      download_body_->AddChildView(std::make_unique<views::View>());
  auto* search_header = download_search_header_.get();
  search_header->SetPaintToLayer();
  search_header->layer()->SetFillsBoundsOpaquely(false);
  auto* search_layout =
      search_header->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal, gfx::Insets(), 8));
  download_search_ =
      search_header->AddChildView(std::make_unique<views::Textfield>());
  ConfigureLibraryField(download_search_);
  download_search_->SetPreferredSize(gfx::Size(1, 42));
  download_search_->SetController(this);
  search_layout->SetFlexForView(download_search_, 1);
  download_filter_button_ =
      button(search_header, u"",
             base::BindRepeating(&Surface::ShowDownloadFilters,
                                 base::Unretained(this)));
  ConfigureLibraryButton(download_filter_button_);
  SetLibraryButtonIcon(download_filter_button_, u"",
                       "line.3.horizontal.decrease.circle");
  download_filter_button_->GetViewAccessibility().SetName(u"Filter Downloads");
  download_filter_button_->SetTooltipText(u"Filter Downloads");
  download_filter_button_->SetPreferredSize(gfx::Size(42, 42));

  auto* results =
      download_body_->AddChildView(std::make_unique<views::ScrollView>());
  results->SetBackgroundColor(std::nullopt);
  results->ClipHeightTo(0, 1000000);
  results->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  results->SetVerticalScrollBarMode(
      views::ScrollView::ScrollBarMode::kHiddenButEnabled);
  body_layout->SetFlexForView(results, 1);
  auto* result_host = results->SetContents(std::make_unique<views::View>());
  result_host->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical));
  download_results_ =
      result_host->AddChildView(std::make_unique<views::View>());
  download_results_->SetPaintToLayer();
  download_results_->layer()->SetFillsBoundsOpaquely(false);
  download_results_->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets::VH(12, 0), 10));
  spaces_manager_ =
      download_library_->AddChildView(std::make_unique<SpacesManager>(
          *window_,
          base::BindRepeating(&Surface::OpenManagerSpaceEditor,
                              weak_factory_.GetWeakPtr()),
          base::BindRepeating(&Surface::ShowSpaceMenu,
                              weak_factory_.GetWeakPtr()),
          base::BindRepeating(
              [](Desktop* owner, const std::string& space,
                 const std::string& row, int size) {
                const auto favicon = owner->ManagerSidebarFavicon(space, row);
                auto bitmap = DecodeSidebarFavicon(favicon.live);
                if (bitmap.empty())
                  bitmap = DecodeSidebarFavicon(favicon.saved);
                return bitmap.empty()
                           ? ui::ImageModel::FromVectorIcon(
                                 icons::Vector("globe"), kColorLibrarySecondary,
                                 size)
                           : ui::ImageModel::FromImageSkia(gfx::ImageSkia(
                                 std::make_unique<SidebarFaviconSource>(
                                     std::move(bitmap), size),
                                 gfx::Size(size, size)));
              },
              base::Unretained(&window_.get())),
          base::BindRepeating(&Surface::CloseDownloadLibrary,
                              weak_factory_.GetWeakPtr())));
  spaces_manager_->SetVisible(false);
  window_->EnableSpaceProtection();
  download_detail_ =
      download_library_->AddChildView(std::make_unique<views::View>());
  download_detail_->SetPaintToLayer();
  download_detail_->layer()->SetFillsBoundsOpaquely(false);
  auto* detail_layout =
      download_detail_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical, gfx::Insets(20), 8));
  detail_layout->set_main_axis_alignment(
      views::BoxLayout::MainAxisAlignment::kCenter);
  download_detail_glyph_ = AddLibraryGlyph(download_detail_, "doc");
  download_detail_title_ = download_detail_->AddChildView(
      std::make_unique<views::Label>(u"Select a Download"));
  download_detail_title_->SetEnabledColor(kColorLibraryText);
  download_detail_title_->SetFontList(
      download_detail_title_->font_list()
          .DeriveWithSizeDelta(3)
          .DeriveWithWeight(gfx::Font::Weight::SEMIBOLD));
  download_detail_title_->SetElideBehavior(gfx::ELIDE_TAIL);
  download_detail_subtitle_ = download_detail_->AddChildView(
      std::make_unique<views::Label>(u"Choose an item to preview it here."));
  download_detail_subtitle_->SetEnabledColor(kColorLibrarySecondary);
  download_detail_subtitle_->SetMultiLine(true);
  download_detail_image_ =
      download_detail_->AddChildView(std::make_unique<views::ImageView>());
  download_detail_image_->SetVisible(false);
  download_detail_text_ =
      download_detail_->AddChildView(std::make_unique<views::Textarea>());
  ConfigureLibraryField(download_detail_text_);
  download_detail_text_->SetReadOnly(true);
  download_detail_text_->SetVisible(false);
  download_detail_text_->GetViewAccessibility().SetName(
      u"Download text preview");
  detail_layout->SetFlexForView(download_detail_text_, 1);

  media_divider_ = AddChildView(std::make_unique<SidebarDivider>(
      base::BindRepeating(&Surface::ResizeMediaPanel, base::Unretained(this))));
  media_divider_->SetVisible(false);
  media_preview_scrim_ = AddChildView(std::make_unique<Scrim>(
      base::BindRepeating(&Surface::CloseMediaPreview, base::Unretained(this),
                          false),
      0.42));
  media_preview_scrim_->SetVisible(false);
  media_preview_card_ = AddChildView(std::make_unique<views::View>());
  media_preview_card_->SetPaintToLayer();
  media_preview_card_->layer()->SetMasksToBounds(true);
  media_preview_card_->layer()->SetFillsBoundsOpaquely(false);
  media_preview_card_->SetBackground(
      views::CreateRoundedRectBackground(kColorLibraryCard, 16));
  media_preview_card_->GetViewAccessibility().SetRole(ax::mojom::Role::kDialog);
  media_preview_card_->GetViewAccessibility().SetName(u"Media Preview");
  media_preview_card_->SetVisible(false);
  auto* media_layout =
      media_preview_card_->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kVertical, gfx::Insets(16), 8));
  auto* preview_header =
      media_preview_card_->AddChildView(std::make_unique<views::View>());
  auto* preview_header_layout =
      preview_header->SetLayoutManager(std::make_unique<views::BoxLayout>(
          views::BoxLayout::Orientation::kHorizontal));
  media_preview_title_ =
      preview_header->AddChildView(std::make_unique<views::Label>());
  media_preview_title_->SetEnabledColor(kColorLibraryText);
  media_preview_title_->SetHorizontalAlignment(gfx::ALIGN_LEFT);
  media_preview_title_->SetElideBehavior(gfx::ELIDE_TAIL);
  preview_header_layout->SetFlexForView(media_preview_title_, 1);
  media_preview_close_ =
      button(preview_header, u"×",
             base::BindRepeating(&Surface::CloseMediaPreview,
                                 base::Unretained(this), false));
  ConfigureLibraryButton(media_preview_close_);
  SetLibraryButtonIcon(media_preview_close_, u"", "xmark");
  media_preview_close_->GetViewAccessibility().SetName(u"Close Media Preview");
  media_preview_image_ =
      media_preview_card_->AddChildView(std::make_unique<views::ImageView>());
  media_layout->SetFlexForView(media_preview_image_, 1);
  media_preview_text_ =
      media_preview_card_->AddChildView(std::make_unique<views::Textarea>());
  ConfigureLibraryField(media_preview_text_);
  media_preview_text_->SetReadOnly(true);
  media_preview_text_->SetVisible(false);
  media_preview_text_->GetViewAccessibility().SetName(u"Media text preview");
  media_layout->SetFlexForView(media_preview_text_, 1);
  media_preview_status_ =
      media_preview_card_->AddChildView(std::make_unique<views::Label>());
  media_preview_status_->SetEnabledColor(kColorLibrarySecondary);
  media_preview_open_ =
      button(media_preview_card_, u"Open in Default App",
             base::BindRepeating(
                 [](Surface* surface) {
                   if (surface->media_preview_shown_ &&
                       surface->media_preview_has_file_) {
                     platform_util::OpenItem(surface->initial_profile_,
                                             surface->media_preview_path_,
                                             platform_util::OPEN_FILE, {});
                   }
                 },
                 base::Unretained(this)));
  ConfigureLibraryButton(media_preview_open_);
  download_library_->SetVisible(false);

  AddAccelerator(
      ui::Accelerator(ui::VKEY_M, ui::EF_CONTROL_DOWN | ui::EF_SHIFT_DOWN));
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
  TabDragSurfaces().push_back(this);

}

Surface::~Surface() {
  std::erase(TabDragSurfaces(), this);
  ClearInlinePreview(true);
  ClearInlinePreview(false);
  if (space_editor_)
    RemoveChildViewT(space_editor_.ExtractAsDangling());
}

void Surface::UpdateSpacePicker() {
  auto spaces = window_->Spaces();
  const bool changed = !std::ranges::equal(
      spaces_, spaces, [](const auto& first, const auto& second) {
        return first.id == second.id && first.title == second.title &&
               first.symbol == second.symbol;
      });
  spaces_ = std::move(spaces);
  selected_space_.reset();
  for (size_t index = 0; index < spaces_.size(); ++index) {
    if (spaces_[index].selected)
      selected_space_ = index;
  }
  if (changed) {
    space_buttons_->RemoveAllChildViews();
    std::vector<ui::SimpleComboboxModel::Item> entries;
    for (size_t index = 0; index < spaces_.size(); ++index) {
      const auto& space = spaces_[index];
      entries.emplace_back(space.title);
      auto* button =
          space_buttons_->AddChildView(std::make_unique<views::MdTextButton>(
              base::BindRepeating(&Surface::PickSpace,
                                  weak_factory_.GetWeakPtr(), index),
              u""));
      button->SetPreferredSize(
          gfx::Size(kSidebarFooterButtonSize, kSidebarFooterButtonSize));
      button->SetCustomPadding(gfx::Insets());
      button->SetCornerRadius(8);
      button->SetFocusBehavior(FocusBehavior::ALWAYS);
      button->SetStyle(ui::ButtonStyle::kText);
      SetSidebarForeground(button, ui::kColorSysOnSurface);
      button->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
      views::InkDrop::Get(button)->SetMode(
          views::InkDropHost::InkDropMode::OFF);
      button->set_context_menu_controller(this);
      button->SetTooltipText(space.title);
      button->GetViewAccessibility().SetName(space.title);
    }
    space_picker_->SetOwnedModel(
        std::make_unique<ui::SimpleComboboxModel>(std::move(entries)));
  }
  space_picker_->SetSelectedIndex(selected_space_);
  for (size_t index = 0; index < spaces_.size(); ++index) {
    auto* button = static_cast<views::MdTextButton*>(
        space_buttons_->children()[index].get());
    const bool active = spaces_[index].selected;
    const auto& symbol = spaces_[index].symbol;
    const auto key = base::UTF16ToUTF8(symbol);
    if (!active) {
      SetSharedButtonIcon(button, u"", "circle.fill", 9);
    } else if (linux_ui::FindSpaceIcon(key)) {
      SetSharedButtonIcon(button, u"", key);
    } else if (symbol.empty()) {
      SetSharedButtonIcon(button, u"", "circle");
    } else {
      SetSharedButtonText(button, symbol);
    }
    button->GetViewAccessibility().SetName(spaces_[index].title);
    button->GetViewAccessibility().SetIsSelected(active);
  }
  edit_space_button_->SetVisible(selected_space_.has_value());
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
    UpdateBackgroundBlur();
  }
}

void Surface::AddMenuAction(ui::SimpleMenuModel& menu,
                            std::u16string title,
                            base::RepeatingClosure action,
                            bool enabled,
                            std::optional<bool> selected) {
  const int command = kFirstMenuDestination + menu_destinations_.size();
  menu_destinations_.push_back(
      {selected.value_or(false), std::move(action), enabled});
  if (selected)
    menu.AddCheckItem(command, title);
  else
    menu.AddItem(command, title);
}

void Surface::ReportSpaceError(std::u16string error) {
  if (error.empty())
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(
                     [](base::WeakPtr<Surface> owner, std::u16string error) {
                       if (!owner)
                         return;
                       owner->space_action_dialog_ =
                           std::make_unique<SpaceActionDialog>(
                               owner->GetWidget(), u"Could not change Space",
                               u"OK", std::move(error), false,
                               std::vector<Desktop::PinnedCreateProfile>(),
                               base::BindRepeating([](const std::u16string&,
                                                      const std::string&) {
                                 return std::u16string();
                               }));
                     },
                     weak_factory_.GetWeakPtr(), std::move(error)));
}

void Surface::CreateSpaceEntry(PinnedCreateKind kind,
                               std::string space,
                               bool assign) {
  const auto snapshot = window_->ReadSpacesManager();
  if (!snapshot || !CanUseSpaceActions())
    return;
  std::vector<Desktop::PinnedCreateProfile> profiles;
  if (kind == PinnedCreateKind::kSpace &&
      !(window_->QueryPinnedWorkspaceCreate(space, &profiles) &
        static_cast<uint32_t>(kind)))
    return;
  const auto* title = kind == PinnedCreateKind::kFolder  ? u"New Folder"
                      : kind == PinnedCreateKind::kSpace ? u"New Space"
                                                         : u"New Profile";
  space_action_dialog_ = std::make_unique<SpaceActionDialog>(
      GetWidget(), title, u"Create",
      assign
          ? u"This Space’s tabs will reopen with separate cookies and logins."
      : kind == PinnedCreateKind::kSpace
          ? u"Choose the profile for cookies and logins."
      : kind == PinnedCreateKind::kProfile
          ? u"Creates a profile and a Space with separate cookies and logins."
          : u"Organize pins in this Space.",
      true, std::move(profiles),
      base::BindRepeating(
          [](base::WeakPtr<Surface> owner,
             Desktop::SpacesManagerSnapshot expected, PinnedCreateKind kind,
             std::string space, bool assign, const std::u16string& name,
             const std::string& profile) -> std::u16string {
            if (!owner || !owner->window_->ValidateSpaceName(name))
              return u"Enter a name.";
            if (assign) {
              const bool accepted = owner->window_->AssignManagerSpaceProfile(
                  expected, space, {}, name, {},
                  base::BindOnce(&Surface::ReportSpaceError, owner));
              return accepted ? std::u16string()
                              : u"The Space changed. Reopen this menu and try "
                                u"again.";
            }
            if (kind == PinnedCreateKind::kFolder) {
              const auto result = owner->window_->ApplySpacesManager(
                  expected, 2, space, {}, {}, name);
              owner->Update();
              return result.second;
            }
            const bool accepted = owner->window_->CreatePinnedWorkspaceEntry(
                kind, space, profile, name, {},
                base::BindRepeating(
                    [](base::WeakPtr<Surface> owner) {
                      return owner &&
                             (owner->GetWidget()->IsActive() ||
                              (owner->space_action_dialog_ &&
                               owner->space_action_dialog_->IsActive()));
                    },
                    owner),
                base::BindOnce(&Surface::ReportSpaceError, owner));
            return accepted
                       ? std::u16string()
                       : u"The Space changed or could not be saved. Try again.";
          },
          weak_factory_.GetWeakPtr(), *snapshot, kind, std::move(space),
          assign));
}

void Surface::ChangeSpace(Desktop::SpacesManagerSnapshot expected,
                          int operation,
                          std::string space,
                          std::string target) {
  const auto result =
      window_->ApplySpacesManager(expected, operation, space, {}, target, {});
  if (!result.second.empty()) {
    ReportSpaceError(result.second);
    return;
  }
  if (operation == 12)
    window_->RestoreTabs(false);
  UpdateSpacePicker();
  Update();
}

void Surface::DeleteSpace(Desktop::SpacesManagerSnapshot expected,
                          std::string space) {
  space_action_dialog_ = std::make_unique<SpaceActionDialog>(
      GetWidget(), u"Delete Space", u"Delete Space",
      u"Delete this Space and its tabs and pins? Other Spaces and the browser "
      u"profile remain. Pages with unsaved changes may ask before closing.",
      false, std::vector<Desktop::PinnedCreateProfile>(),
      base::BindRepeating(
          [](base::WeakPtr<Surface> owner,
             Desktop::SpacesManagerSnapshot expected, std::string space,
             const std::u16string&, const std::string&) -> std::u16string {
            if (!owner)
              return u"The window closed.";
            const auto current = owner->window_->ReadSpacesManager();
            if (!current || current->revision != expected.revision ||
                current->rows_revision != expected.rows_revision)
              return u"The Space changed. Cancel and try again.";
            auto plan = owner->window_->PrepareSpaceChange(1, space, {}, 0);
            if (!plan.first)
              return plan.second.empty() ? u"This Space cannot be deleted."
                                         : plan.second;
            const bool accepted = owner->window_->CommitSpaceChange(
                *plan.first, false,
                base::BindOnce(
                    [](base::WeakPtr<Surface> owner, bool success,
                       std::u16string error) {
                      if (!owner)
                        return;
                      owner->UpdateSpacePicker();
                      owner->Update();
                      if (!success && !error.empty())
                        owner->ReportSpaceError(std::move(error));
                    },
                    owner));
            if (!accepted)
              owner->window_->CancelSpaceChange(*plan.first);
            return accepted
                       ? std::u16string()
                       : u"Could not delete this Space. Its tabs remain open.";
          },
          weak_factory_.GetWeakPtr(), std::move(expected), std::move(space)));
}

void Surface::OpenPrivateSpaceAction(std::string space, bool protect) {
  if (!window_->SupportsEncryptedSpaces() || window_->PrivateSpaceBusy())
    return;
  private_space_dialog_ = std::make_unique<PrivateSpaceWindow>(
      *window_, GetWidget(), std::move(space), protect);
}

void Surface::EditSpace(const std::string& id, bool theme) {
  if (!CanUseSpaceActions())
    return;
  const auto snapshot = window_->ReadSpacesManager();
  if (!snapshot)
    return;
  const auto found = std::ranges::find(
      snapshot->columns, id, &Desktop::SpacesManagerSnapshot::Column::id);
  if (found == snapshot->columns.end() || !found->style ||
      !window_->IsWorkspaceSpaceAccessible(id))
    return;
  ShowSpaceEditor(*found->style);
  if (theme)
    space_editor_->FocusTheme();
}

void Surface::ShowActiveSpaceMenu() {
  if (selected_space_)
    ShowSpaceMenu(edit_space_button_, spaces_[*selected_space_].id,
                  edit_space_button_->GetBoundsInScreen().bottom_left(),
                  ui::mojom::MenuSourceType::kMouse);
}

void Surface::ShowSpaceMenu(views::View* source,
                            const std::string& id,
                            const gfx::Point& point,
                            ui::mojom::MenuSourceType type) {
  if (!CanUseSpaceActions() || !GetWidget()->IsActive() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()))
    return;
  const auto snapshot = window_->ReadSpacesManager();
  if (!snapshot)
    return;
  const auto found = std::ranges::find(
      snapshot->columns, id, &Desktop::SpacesManagerSnapshot::Column::id);
  if (found == snapshot->columns.end())
    return;
  const auto& column = *found;
  const bool accessible = !(column.flags & 16);
  const bool regular = !(column.flags & 8);
  CancelSidebarDrag();
  app_menu_runner_.reset();
  app_menu_model_.Clear();
  menu_spaces_.Clear();
  menu_tabs_.Clear();
  menu_destinations_.clear();
  const auto add = [&](std::u16string label, base::RepeatingClosure action,
                       bool enabled = true) {
    AddMenuAction(
        app_menu_model_, std::move(label),
        base::BindRepeating(
            [](base::WeakPtr<Surface> owner, uint64_t revision,
               base::RepeatingClosure action) {
              if (!owner)
                return;
              const auto current = owner->window_->ReadSpacesManager();
              if (current && current->revision == revision)
                action.Run();
            },
            weak_factory_.GetWeakPtr(), snapshot->revision, std::move(action)),
        enabled);
  };
  add(u"Edit Space…",
      base::BindRepeating(&Surface::EditSpace, weak_factory_.GetWeakPtr(), id,
                          false),
      accessible);
  add(u"Edit Theme Color…",
      base::BindRepeating(&Surface::EditSpace, weak_factory_.GetWeakPtr(), id,
                          true),
      accessible);
  for (const auto& profile : column.profiles) {
    AddMenuAction(
        menu_spaces_, profile.name,
        base::BindRepeating(
            [](base::WeakPtr<Surface> owner,
               Desktop::SpacesManagerSnapshot expected, std::string space,
               std::string profile) {
              if (owner &&
                  !owner->window_->AssignManagerSpaceProfile(
                      expected, space, profile, {}, {},
                      base::BindOnce(&Surface::ReportSpaceError, owner)))
                owner->ReportSpaceError(
                    u"The Space changed. Reopen this menu and try again.");
            },
            weak_factory_.GetWeakPtr(), *snapshot, id, profile.id),
        regular, profile.id == column.profile);
  }
  AddMenuAction(menu_spaces_, u"New Profile…",
                base::BindRepeating(&Surface::CreateSpaceEntry,
                                    weak_factory_.GetWeakPtr(),
                                    PinnedCreateKind::kProfile, id, true),
                regular);
  app_menu_model_.AddSubMenu(kMenuSpaces, u"Set Profile", &menu_spaces_);
  app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
  add(u"New Folder…",
      base::BindRepeating(&Surface::CreateSpaceEntry,
                          weak_factory_.GetWeakPtr(), PinnedCreateKind::kFolder,
                          id, false),
      accessible);
  add(u"Move Space Left",
      base::BindRepeating(&Surface::ChangeSpace, weak_factory_.GetWeakPtr(),
                          *snapshot, 0, id, std::string()),
      column.flags & 2);
  add(u"Move Space Right",
      base::BindRepeating(&Surface::ChangeSpace, weak_factory_.GetWeakPtr(),
                          *snapshot, 1, id, std::string()),
      column.flags & 4);
  for (const auto& target : snapshot->columns) {
    if (target.id == id)
      continue;
    AddMenuAction(
        menu_tabs_, target.name,
        base::BindRepeating(&Surface::ChangeSpace, weak_factory_.GetWeakPtr(),
                            *snapshot, 12, id, target.id),
        regular && accessible && !(target.flags & 24));
  }
  app_menu_model_.AddSubMenu(kMenuTabs, u"Export into Folder", &menu_tabs_);
  add(u"Manage Spaces…", base::BindRepeating(&Surface::OpenSpacesManager,
                                             weak_factory_.GetWeakPtr()));
  app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
  if (regular) {
    add(u"Make Space Private…",
        base::BindRepeating(&Surface::OpenPrivateSpaceAction,
                            weak_factory_.GetWeakPtr(), id, true),
        window_->SupportsEncryptedSpaces() && !window_->PrivateSpaceBusy());
  } else if (accessible) {
    add(u"Lock Private Space",
        base::BindRepeating(
            [](base::WeakPtr<Surface> owner, std::string id) {
              if (owner)
                owner->window_->SealPrivateSpace(id);
            },
            weak_factory_.GetWeakPtr(), id),
        !window_->PrivateSpaceBusy());
  } else {
    add(u"Unlock Private Space…",
        base::BindRepeating(&Surface::OpenPrivateSpaceAction,
                            weak_factory_.GetWeakPtr(), id, false),
        window_->SupportsEncryptedSpaces() && !window_->PrivateSpaceBusy());
  }
  app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
  add(u"Delete Space…",
      base::BindRepeating(&Surface::DeleteSpace, weak_factory_.GetWeakPtr(),
                          *snapshot, id),
      regular && snapshot->columns.size() > 1);
  app_menu_focus_.SetView(source);
  app_menu_dispatched_ = false;
  source->RequestFocus();
  app_menu_runner_ = std::make_unique<views::MenuRunner>(
      &app_menu_model_, views::MenuRunner::CONTEXT_MENU,
      base::BindRepeating(&Surface::OnAppMenuClosed,
                          weak_factory_.GetWeakPtr()));
  app_menu_runner_->RunMenuAt(GetWidget(), nullptr,
                              gfx::Rect(point, gfx::Size(1, 1)),
                              views::MenuAnchorPosition::kTopLeft, type);
}

void Surface::ShowAppMenu(const ui::Event& event) {
  ShowSidebarMenu(app_menu_, event, false);
}

void Surface::ShowNewMenu(const ui::Event& event) {
  ShowSidebarMenu(new_menu_button_, event, true);
}

void Surface::ShowSidebarMenu(views::MenuButton* anchor,
                              const ui::Event& event,
                              bool new_only) {
  if (HasModalOverlay() || (app_menu_runner_ && app_menu_runner_->IsRunning()))
    return;

  CancelTabReorder();
  app_menu_runner_.reset();
  app_menu_model_.Clear();
  menu_spaces_.Clear();
  menu_tabs_.Clear();
  menu_destinations_.clear();
  app_menu_model_.AddItem(kMenuNewTab, u"New Tab");
  if (window_->SupportsRegularSplitActions())
    AddMenuAction(app_menu_model_, u"Add Split…",
                  base::BindRepeating(&Surface::OpenSplitCommand,
                                      weak_factory_.GetWeakPtr()),
                  window_->CanBeginSplitCommand());
  if (window_->CanOpenRegularWindow())
    app_menu_model_.AddItem(kMenuNewWindow, u"New Window");
  if (new_only && selected_space_ && !window_->IsDetachedWindow()) {
    const auto id = spaces_[*selected_space_].id;
    const auto capabilities = window_->QueryPinnedWorkspaceCreate(id, nullptr);
    app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
    for (const auto& [kind, label] :
         {std::pair{PinnedCreateKind::kFolder, u"New Folder…"},
          std::pair{PinnedCreateKind::kSpace, u"New Space…"},
          std::pair{PinnedCreateKind::kProfile, u"New Profile…"}}) {
      AddMenuAction(
          app_menu_model_, label,
          base::BindRepeating(&Surface::CreateSpaceEntry,
                              weak_factory_.GetWeakPtr(), kind, id, false),
          capabilities & static_cast<uint32_t>(kind));
    }
    AddMenuAction(
        app_menu_model_, u"New Private Space…",
        base::BindRepeating(&Surface::OpenPrivateSpaceAction,
                            weak_factory_.GetWeakPtr(), std::string(), false),
        window_->SupportsEncryptedSpaces() && !window_->PrivateSpaceBusy());
    app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
    AddMenuAction(app_menu_model_, u"Manage Spaces…",
                  base::BindRepeating(&Surface::OpenSpacesManager,
                                      weak_factory_.GetWeakPtr()),
                  window_->SupportsSpacesManager());
    AddMenuAction(app_menu_model_, u"Archived Tabs",
                  base::BindRepeating(
                      [](base::WeakPtr<Surface> owner) {
                        if (!owner)
                          return;
                        if (!owner->download_library_open_)
                          owner->OpenDownloadLibrary(false);
                        owner->ShowLibrarySection(LibrarySection::kArchive);
                      },
                      weak_factory_.GetWeakPtr()),
                  window_->SupportsPinnedArchive());
  }
  const auto spaces =
      (new_only || window_->IsDetachedWindow()) ? std::vector<SpaceDisplay>() : window_->Spaces();
  const auto tabs = new_only ? decltype(window_->tabs()){} : window_->tabs();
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
    if (window_->SupportsSpacesManager()) {
      menu_spaces_.AddSeparator(ui::NORMAL_SEPARATOR);
      add(menu_spaces_, u"Manage Spaces…", false,
          base::BindRepeating(&Surface::OpenSpacesManager,
                              weak_factory_.GetWeakPtr()));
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
  if (!new_only) {
    app_menu_model_.AddSeparator(ui::NORMAL_SEPARATOR);
    app_menu_model_.AddItem(kMenuCloseWindow, u"Close Window");
  }
  app_menu_runner_ = std::make_unique<views::MenuRunner>(
      &app_menu_model_, views::MenuRunner::HAS_MNEMONICS,
      base::BindRepeating(&Surface::OnAppMenuClosed,
                          weak_factory_.GetWeakPtr()));
  app_menu_focus_.SetView(GetFocusManager()->GetFocusedView());
  app_menu_dispatched_ = false;
  anchor->GetViewAccessibility().SetIsExpanded();
  app_menu_runner_->RunMenuAt(
      GetWidget(), anchor->button_controller(), anchor->GetBoundsInScreen(),
      new_only ? views::MenuAnchorPosition::kBottomCenter
               : views::MenuAnchorPosition::kTopLeft,
      event.IsKeyEvent() ? ui::mojom::MenuSourceType::kKeyboard
                         : ui::mojom::MenuSourceType::kMouse);
}

void Surface::OnAppMenuClosed() {
  app_menu_->GetViewAccessibility().SetIsCollapsed();
  new_menu_button_->GetViewAccessibility().SetIsCollapsed();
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
  if (command_id == kMenuClipboardAction ||
      command_id == kMenuClipboardRemove) {
    const auto id = std::exchange(media_clipboard_menu_target_, std::nullopt);
    if (!id || !download_library_open_ || !IsMediaSection() ||
        HasModalOverlay() || !GetWidget()->IsActive())
      return;
    const auto entry =
        std::ranges::find(media_clipboard_, *id, &MediaClipboardEntry::id);
    if (entry == media_clipboard_.end() ||
        entry->expires <= base::TimeTicks::Now())
      return;
    if (command_id == kMenuClipboardRemove) {
      ResetMediaClipboardCapture();
      media_clipboard_.erase(entry);
      RefreshDownloadRowsSoon();
    } else if (entry->text.empty()) {
      ShowClipboardPreview(*id);
    } else {
      InsertMediaClipboardText(*id);
    }
    return;
  }
  if (command_id == kMenuClipboardPause || command_id == kMenuClipboardClear) {
    if (!download_library_open_ || !IsMediaSection())
      return;
    ResetMediaClipboardCapture();
    if (command_id == kMenuClipboardPause)
      media_clipboard_paused_ = !media_clipboard_paused_;
    else {
      if (media_preview_clipboard_id_)
        CloseMediaPreview(true);
      media_clipboard_.clear();
      media_clipboard_expiry_.Stop();
    }
    RefreshDownloadRowsSoon();
    return;
  }
  const bool profile_filter =
      command_id >= kMenuDownloadProfile &&
      static_cast<size_t>(command_id - kMenuDownloadProfile) <
          download_menu_profiles_.size();
  if (IsDownloadFilterCommand(command_id) || profile_filter) {
    if (!download_library_open_ || !IsDownloadsSection())
      return;
    if (command_id == kMenuDownloadReset) {
      download_state_filter_ = -1;
      download_kind_filter_ = 0;
      download_profile_filter_.clear();
      download_search_->SetText(u"");
    } else if (profile_filter) {
      download_profile_filter_ =
          download_menu_profiles_[command_id - kMenuDownloadProfile];
    } else if (command_id < kMenuDownloadKind) {
      download_state_filter_ = command_id - kMenuDownloadState - 1;
    } else {
      download_kind_filter_ = command_id - kMenuDownloadKind;
    }
    RefreshDownloadSurfaces();
    LoadLibraryDownloadProfiles();
    return;
  }
  if (auto target = PlacementMenuDrop(command_id)) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&Surface::CommitPlacement, weak_factory_.GetWeakPtr(),
                       *placement_menu_source_, std::move(*target), true));
    return;
  }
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
    if (menu_destinations_[command_id - kFirstMenuDestination].enabled)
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
  if (command_id >= kFirstMenuDestination &&
      static_cast<size_t>(command_id - kFirstMenuDestination) < menu_destinations_.size())
    return menu_destinations_[command_id - kFirstMenuDestination].enabled;
  if (IsDownloadFilterCommand(command_id))
    return download_library_open_ && IsDownloadsSection();
  if (command_id == kMenuAddToEssentials || command_id == kMenuMoveToPins ||
      command_id == kMenuMoveToTabs) {
    return PlacementMenuDrop(command_id).has_value();
  }
  if (placement_menu_source_ &&
      (command_id == kMenuMoveTabUp || command_id == kMenuMoveTabDown) &&
      placement_menu_source_->kind != PlacementKind::kFolderTab) {
    return PlacementMenuDrop(command_id).has_value();
  }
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
  if (command_id >= kMenuDownloadProfile &&
      static_cast<size_t>(command_id - kMenuDownloadProfile) <
          download_menu_profiles_.size()) {
    return download_profile_filter_ ==
           download_menu_profiles_[command_id - kMenuDownloadProfile];
  }
  if (IsDownloadFilterCommand(command_id) && command_id != kMenuDownloadReset) {
    return command_id < kMenuDownloadKind
               ? download_state_filter_ == command_id - kMenuDownloadState - 1
               : download_kind_filter_ ==
                     static_cast<size_t>(command_id - kMenuDownloadKind);
  }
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

void Surface::UpdateBackgroundBlur() {
  auto* widget = GetWidget();
  auto* native = widget ? widget->GetNativeWindow() : nullptr;
  if (!native || !native->GetHost())
    return;
  auto* host = views::DesktopWindowTreeHostPlatform::GetHostForWidget(
      native->GetHost()->GetAcceleratedWidget());
  auto* blur = host && host->platform_window()
                   ? ui::GetWaylandBackgroundBlur(*host->platform_window())
                   : nullptr;
  bool active = false;
  if (blur) {
    if (!blur->on_capability_changed) {
      blur->on_capability_changed = base::BindRepeating(
          &Surface::UpdateBackgroundBlur, weak_factory_.GetWeakPtr());
    }
    const auto style = space_editor_draft_ && selected_space_ &&
                           space_editor_draft_->id == spaces_[*selected_space_].id
                       ? space_editor_draft_->backdrop
                                           : window_->GetActiveSpaceBackdrop();
    const bool eligible =
        style && style->opacity < 1 &&
        widget->ShouldWindowContentsBeTransparent() &&
        !widget->GetNativeTheme()->prefers_reduced_transparency() &&
        !KeepNativeBackdrop(this);
    std::vector<gfx::Rect> region;
    if (eligible && !GetLocalBounds().IsEmpty())
      region.push_back(GetLocalBounds());
    active = blur->update_region.Run(region) && !region.empty();
  }
  if (active != backdrop_blurred_) {
    backdrop_blurred_ = active;
    UpdateSpaceBackdrop();
  }
}

void Surface::UpdateSpaceBackdrop() {
  auto style = space_editor_draft_ && selected_space_ &&
                           space_editor_draft_->id == spaces_[*selected_space_].id
                       ? space_editor_draft_->backdrop
                                   : window_->GetActiveSpaceBackdrop();
  const bool overlay =
      !store_.sidebar_visible() &&
      (store_.sidebar_revealed() || sidebar_reveal_motion_.running());
  sidebar_->layer()->SetFillsBoundsOpaquely(overlay);
  if (overlay && style) {
    sidebar_->SetBackground(std::make_unique<SpaceBackground>(*style, true));
  } else {
    sidebar_->SetBackground(
        overlay ? views::CreateSolidBackground(ui::kColorWindowBackground)
                : nullptr);
  }
  if (style) {
    browsing_->SetBackground(std::make_unique<SpaceBackground>(
        std::move(*style), !backdrop_blurred_));
  } else {
    browsing_->SetBackground(
        views::CreateSolidBackground(ui::kColorWindowBackground));
    GetWidget()->SetColorModeOverride(std::nullopt);
  }
  scroll_->SetBackgroundColor(std::nullopt);
  InvalidateLayout();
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
  const auto next_layout = split ? std::optional(split->layout) : std::nullopt;
  const bool layout_changed =
      split_layout_ != next_layout || split_id_ != (split ? split->id : "");
  if (split_resize_ &&
      (layout_changed || !split || split_sizing_ != split->sizing ||
       !split_resize_intent_ ||
       split_resize_intent_->selected != window_->SidebarPageTabID(active)))
    CancelSplitResize();
  split_layout_ = next_layout;
  split_id_ = split ? split->id : "";
  split_sizing_ = split ? split->sizing : SplitSizing{};
  const auto page_for = [&](size_t index) -> content::WebContents* {
    if (split)
      return index < split->pages.size() ? split->pages[index].get() : nullptr;
    return index == 0 ? active : nullptr;
  };
  bool changed = false;
  for (size_t index = 0; index < panes_.size(); ++index)
    changed |= panes_[index].page.get() != page_for(index);
  if (tab_reorder_drag_ && (changed || layout_changed))
    CancelTabReorder();
  if (changed)
    CancelSplitResize();
  if ((changed || layout_changed) && split &&
      gfx::Animation::ShouldRenderRichAnimation()) {
    for (size_t index = 0; index < panes_.size(); ++index) {
      auto previous = std::ranges::find_if(panes_, [&](const auto& pane) {
        return pane.page.get() == page_for(index);
      });
      split_start_frames_[index] =
          previous == panes_.end() ? split_board_ : previous->frame->bounds();
    }
    split_motion_.Start(base::Milliseconds(160));
  }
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
    pane.page = contents ? contents->GetWeakPtr()
                         : base::WeakPtr<content::WebContents>();
    auto* hosted = contents && split_drag_page_->web_contents() == contents
                       ? nullptr
                       : contents;
    if (pane.web->web_contents() != hosted)
      pane.web->SetWebContents(hosted);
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
  UpdateSplitControls();
  if (changed && HasModalOverlay())
    BlockPageEvents();
}

void Surface::CancelSplitResize() {
  if (!split_resize_)
    return;
  split_resize_.reset();
  split_resize_intent_.reset();
  for (auto handle : split_handles_)
    handle->Reset();
  InvalidateLayout();
}

bool Surface::ResizeSplit(SplitDivider::ID id, int phase, int translation) {
  if (phase == 3) {
    CancelSplitResize();
    return true;
  }
  if (!GetWidget()->IsActive() || HasModalOverlay() || !split_layout_)
    return false;
  if (phase == 0) {
    CancelSplitResize();
    auto intent = window_->PrepareSplitResize();
    const auto dividers =
        SplitDividers(split_board_, *split_layout_, split_sizing_);
    auto divider = std::ranges::find(dividers, id, &SplitDivider::id);
    if (!intent || divider == dividers.end() || divider->length <= 0)
      return false;
    split_motion_.Stop();
    split_resize_intent_ = std::move(intent);
    split_resize_.emplace(*split_layout_, *divider, split_sizing_);
    return true;
  }
  if (!split_resize_ || split_resize_->divider.id != id)
    return false;
  if (phase == 1) {
    if (split_resize_->Update(translation)) {
      auto* input = ui::OzonePlatform::GetInstance()->GetInputController();
      if (input && input->HasHapticTouchpad())
        input->PlayHapticTouchpadEffect(ui::HapticTouchpadEffect::kSnap,
                                        ui::HapticTouchpadEffectStrength::kLow);
    }
    InvalidateLayout();
    GetWidget()->LayoutRootViewIfNecessary();
  } else if (phase == 2 || phase == 4) {
    auto intent = std::move(*split_resize_intent_);
    split_resize_->sizing.Normalize(*split_layout_);
    intent.sizing = split_resize_->sizing;
    CancelSplitResize();
    ApplySplit(std::move(intent), phase == 2);
  }
  return true;
}

void Surface::CommitSplit(Desktop::RegularSplitIntent intent) {
  ApplySplit(std::move(intent), true);
}

void Surface::ApplySplit(Desktop::RegularSplitIntent intent,
                         bool restore_focus) {
  std::u16string error;
  if (!window_->CommitRegularSplit(
          intent,
          base::BindRepeating(
              [](base::WeakPtr<Surface> surface, bool restore_focus) {
                return restore_focus && surface &&
                       surface->GetWidget()->IsActive() &&
                       !surface->HasModalOverlay();
              },
              weak_factory_.GetWeakPtr(), restore_focus),
          &error)) {
    ReportSpaceError(error.empty() ? u"The Split View changed. Try again."
                                   : error);
  }
  InvalidateLayout();
}

void Surface::AddSplitMenu(ui::SimpleMenuModel& menu,
                           content::WebContents* page) {
  if (!page || !window_->SupportsRegularSplitActions())
    return;
  const auto id = window_->SidebarPageTabID(page);
  const auto add = [&](int operation, const char* layout,
                       const char16_t* label) {
    if (auto intent = window_->PrepareRegularSplit(operation, id, layout))
      AddMenuAction(menu, label,
                    base::BindRepeating(&Surface::CommitSplit,
                                        weak_factory_.GetWeakPtr(), *intent),
                    true);
  };
  AddMenuAction(menu, u"Add Split…",
                base::BindRepeating(&Surface::OpenSplitCommand,
                                    weak_factory_.GetWeakPtr()),
                window_->CanBeginSplitCommand());
  add(AVEN_SPLIT_OPEN, "", u"Open in Split View");
  for (const auto& [layout, label] : {std::pair{"sideBySide", u"Side by Side"},
                                      {"stacked", u"Stacked"},
                                      {"columns", u"Three Columns"},
                                      {"leadingColumn", u"Full Height Left"},
                                      {"trailingColumn", u"Full Height Right"},
                                      {"topRow", u"Pair Below"},
                                      {"bottomRow", u"Pair Above"},
                                      {"grid", u"Four Panes"}})
    add(AVEN_SPLIT_SET_LAYOUT, layout, label);
  add(AVEN_SPLIT_ROTATE, "", u"Rotate Split View");
  if (page == window_->active()) {
    add(AVEN_SPLIT_MOVE_LEFT, "", u"Move Pane Left");
    add(AVEN_SPLIT_MOVE_RIGHT, "", u"Move Pane Right");
    add(AVEN_SPLIT_MOVE_UP, "", u"Move Pane Up");
    add(AVEN_SPLIT_MOVE_DOWN, "", u"Move Pane Down");
  }
  add(AVEN_SPLIT_DETACH, "", u"Unsplit Pane");
  add(AVEN_SPLIT_DISSOLVE, "", u"Dissolve Split View");
}

void Surface::ShowPaneMenu(size_t index, const ui::Event& event) {
  if (HasModalOverlay() ||
      (tab_reorder_menu_runner_ && tab_reorder_menu_runner_->IsRunning()))
    return;
  auto* page = panes_[index].web->web_contents();
  if (!page)
    return;
  tab_reorder_menu_runner_.reset();
  tab_reorder_menu_.Clear();
  menu_destinations_.clear();
  const auto id = window_->SidebarPageTabID(page);
  struct LayoutChoice {
    SplitLayout value;
    const char* id;
    const char16_t* title;
  };
  for (auto [value, layout, title] :
       {LayoutChoice{SplitLayout::kSideBySide, "sideBySide", u"Side by Side"},
        {SplitLayout::kStacked, "stacked", u"Stacked"},
        {SplitLayout::kColumns, "columns", u"Three Columns"},
        {SplitLayout::kLeadingColumn, "leadingColumn", u"Tall Tile on Left"},
        {SplitLayout::kTrailingColumn, "trailingColumn", u"Tall Tile on Right"},
        {SplitLayout::kTopRow, "topRow", u"Wide Tile on Top"},
        {SplitLayout::kBottomRow, "bottomRow", u"Wide Tile on Bottom"},
        {SplitLayout::kGrid, "grid", u"Four Tiles"}}) {
    if (auto intent =
            window_->PrepareRegularSplit(AVEN_SPLIT_SET_LAYOUT, id, layout))
      AddMenuAction(tab_reorder_menu_, title,
                    base::BindRepeating(&Surface::CommitSplit,
                                        weak_factory_.GetWeakPtr(), *intent),
                    true, split_layout_ == value);
  }
  tab_reorder_menu_runner_ = std::make_unique<views::MenuRunner>(
      &tab_reorder_menu_, views::MenuRunner::HAS_MNEMONICS);
  auto* button = panes_[index].menu.get();
  tab_reorder_menu_runner_->RunMenuAt(
      GetWidget(), nullptr, button->GetBoundsInScreen(),
      views::MenuAnchorPosition::kTopRight,
      event.IsKeyEvent() ? ui::mojom::MenuSourceType::kKeyboard
                         : ui::mojom::MenuSourceType::kMouse);
}

void Surface::OpenSplitCommand() {
  if (!window_->CanBeginSplitCommand())
    return;
  opening_split_command_ = true;
  OpenCommandBar(true);
  opening_split_command_ = false;
}

void Surface::FinishSplitSubmission(CommandSubmission result) {
  if (!command_open_ || !split_command_)
    return;
  if (result == CommandSubmission::kDismiss) {
    Dismiss();
  } else {
    if (result == CommandSubmission::kProvider)
      input_->SetText(u"");
    RefreshCommandRows();
    input_->RequestFocus();
  }
}

void Surface::OnPaneFocused(views::WebView* view) {
  if (!view->web_contents() || !split_layout_ || HasModalOverlay() ||
      tab_reorder_drag_)
    return;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(&Surface::ConfirmPaneFocus, weak_factory_.GetWeakPtr(),
                     view->web_contents()->GetWeakPtr()));
}

void Surface::ConfirmPaneFocus(base::WeakPtr<content::WebContents> page) {
  auto* widget = GetWidget();
  if (!page || !split_layout_ || HasModalOverlay() || tab_reorder_drag_ ||
      !widget || !widget->IsActive())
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
  if (download_library_open_ && library_section_ == LibrarySection::kSpaces)
    spaces_manager_->Refresh();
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
  empty_state_->SetVisible(!active);
  bool locked = false;
  std::u16string lock_status;
  if (const auto manager = window_->ReadSpacesManager()) {
    for (const auto& column : manager->columns) {
      if (column.flags & 1) {
        locked = column.flags & 16;
        lock_status = window_->PrivateSpaceStatus(column.id);
        break;
      }
    }
  }
  empty_glyph_->SetImage(
      ui::ImageModel::FromVectorIcon(icons::Vector(locked ? "lock" : "globe"),
                                     ui::kColorSysOnSurfaceVariant, 30));
  empty_heading_->SetText(locked ? u"Private Space Locked"
                                 : u"A little room to explore.");
  empty_->SetText(
      locked ? (lock_status.empty() ? u"Unlock Private Space" : lock_status)
             : u"Search or enter a URL (Ctrl+T)");
  empty_->SetEnabled(!locked || (window_->SupportsEncryptedSpaces() &&
                                 !window_->PrivateSpaceBusy()));
  empty_->SetCallback(base::BindRepeating(
      [](base::WeakPtr<Surface> surface, bool locked) {
        if (!surface)
          return;
        if (locked)
          surface->OpenSelectedPrivateSpace();
        else
          surface->window_->Run(Command::kNewTab);
      },
      weak_factory_.GetWeakPtr(), locked));
  const GURL url = active ? active->GetVisibleURL() : GURL();
  address_->SetText(url.has_host() ? base::UTF8ToUTF16(url.host())
                                   : u"Search or Enter URL…");
  if (url.SchemeIs("http"))
    address_->SetText(u"Not secure  ·  " + base::UTF8ToUTF16(url.host()));
  back_->SetEnabled(active && active->GetController().CanGoBack());
  forward_->SetEnabled(active && active->GetController().CanGoForward());
  reload_->SetEnabled(active);
  const bool loading = active && active->IsLoading();
  SetSharedButtonText(reload_, loading ? u"×" : u"↻");
  reload_->GetViewAccessibility().SetName(loading ? u"Stop Loading"
                                                  : u"Reload");
  reload_->SetTooltipText(loading ? u"Stop Loading" : u"Reload");

  ObserveCurrentDownloads();
  UpdateSidebar(groups, complete_split_projection);
  InvalidateLayout();
}

void Surface::UpdateSidebar(const std::vector<SplitGroup>& groups,
                            bool complete_split_projection) {
  if (tab_reorder_drag_) {
    tab_reorder_drag_->candidate.reset();
    tab_reorder_drag_->can_drop_in_tabs.reset();
  }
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
    sidebar_space_motion_.Stop();
    const auto outgoing =
        std::ranges::find(spaces_, sidebar_space_, &SpaceDisplay::id);
    const auto incoming =
        std::ranges::find(spaces_, sidebar.space_id, &SpaceDisplay::id);
    if (outgoing != spaces_.end() && incoming != spaces_.end() &&
        store_.sidebar_visible() &&
        gfx::Animation::ShouldRenderRichAnimation()) {
      sidebar_space_direction_ = incoming > outgoing ? 1 : -1;
      sidebar_space_motion_.Start(kSidebarSpaceMotion);
    }
    UpdateSidebarSpaceMotion();
    CancelTabReorder();
    sidebar_space_ = sidebar.space_id;
    ++tab_context_menu_generation_;
    tab_edit_menu_target_.reset();
    tab_pin_previous_focus_.SetView(nullptr);
    sidebar_status_->SetVisible(false);
  }
  placement_items_.clear();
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
  placement_available_ = ordered && window_->SupportsTabPlacement();
  placement_pins_expanded_ = placement_available_ && !sidebar.pins_collapsed;
  UpdateEssentials(sidebar.essentials);
  SetPlacementHint(empty_essentials_,
                   placement_available_ && sidebar.essentials.empty());
  const bool has_essentials_section =
      essentials_->GetVisible() || empty_essentials_->GetVisible();
  const int heading_top_margin = has_essentials_section
                                     ? kEssentialsToHeadingGap - kSidebarRowGap
                                     : kSpaceHeadingTopPadding;
  pins_heading_->SetProperty(views::kMarginsKey,
                             gfx::Insets::TLBR(heading_top_margin, 0, 0, 0));
  const bool has_pins =
      std::ranges::any_of(sidebar.entries, [](const auto& row) {
        return row.kind == Kind::kPin || row.kind == Kind::kFolder;
      });
  SetPlacementHint(empty_pins_, placement_pins_expanded_ && !has_pins);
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
  const auto reorder_space = ordered && (!child || window_->IsDetachedWindow()) && all_tab_rows_local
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
  rows_->ReorderChildView(essentials_, 0);
  rows_->ReorderChildView(empty_essentials_, 1);
  size_t position = 2;
  const auto append_unavailable = [&](const SidebarEntry& entry) {
    auto previous = existing_unavailable.extract(entry.id);
    auto* row = previous.empty()
                    ? rows_->AddChildView(std::make_unique<SidebarTabButton>(
                          *this, views::Button::PressedCallback()))
                    : previous.mapped().get();
    unavailable_rows_.emplace(entry.id, row);
    const auto label = UnavailableTabLabel(entry.title, entry.in_other_window);
    auto favicon = window_->SidebarFavicon(entry.id);
    const auto& icon = entry.icon.empty() ? favicon.custom_icon : entry.icon;
    row->SetText(icon.empty() ? label : icon + u"  " + label);
    const bool custom_icon = !icon.empty();
    row->SetFavicon(std::move(favicon), kTabFaviconSize, custom_icon);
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
      const bool placement = placement_available_ && (ordinary || pin) &&
                             !entry->profile_id.empty();
      if (placement) {
        placement_items_.push_back({entry->id, entry->profile_id,
                                    ordinary     ? PlacementKind::kTab
                                    : folder_tab ? PlacementKind::kFolderTab
                                                 : PlacementKind::kPin,
                                    entry->page, row.row, segment.select});
      }
      const bool reorder = ordinary && !reorder_space.empty() &&
                           window_->CanReorderOrdinarySidebarTab(page);
      segment.select->SetReorderAvailable(reorder || placement);
      const bool show_in_window =
          ordinary && window_->CanShowTabInNewWindow(page);
      segment.pin_placement =
          ordinary || pin ? std::optional(entry->kind) : std::nullopt;
      const bool change_pin =
          segment.pin_placement && window_->CanChangeSidebarPin(page);
      segment.select->set_context_menu_controller(
          placement || reorder || show_in_window || change_pin ||
                  window_->SupportsRegularSplitActions() ? this
                                                               : nullptr);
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
          SetSharedButtonText(pin_icon,
                              entry->icon.empty() ? u"↶" : entry->icon);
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
      auto favicon = (ordinary || pin)
                         ? window_->SidebarFavicon(entry->id, page)
                         : window_->TabFavicon(page);
      if (favicon.custom_icon.empty() && (ordinary || pin))
        favicon.custom_icon = entry->icon;
      const bool custom_icon = !favicon.custom_icon.empty();
      if (custom_icon && !show_pin_return)
        label = favicon.custom_icon + u"  " + label;
      segment.select->SetFavicon(std::move(favicon),
                                 group ? 14 : kTabFaviconSize, custom_icon);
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
      if (group) {
        segment.close->SetText(u"");
        segment.close->SetImageLabelSpacing(0);
        segment.close->SetHorizontalAlignment(gfx::ALIGN_CENTER);
        segment.close->SetImageModel(
            views::Button::STATE_NORMAL,
            ui::ImageModel::FromVectorIcon(icons::Vector("xmark"),
                                           ui::kColorSysOnSurfaceVariant, 9));
      } else {
        SetSharedButtonText(segment.close, close_unloaded ? u"−" : u"×");
      }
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
  pins_heading_->SetVisible(ordered && !window_->IsDetachedWindow());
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
    rows_->ReorderChildView(pins_heading_, position++);
    rows_->ReorderChildView(empty_pins_, position++);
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
          if (placement_available_) {
            placement_items_.push_back(
                {entry.id, {}, PlacementKind::kFolder, {}, folder, nullptr});
          }
          break;
        }
        case Kind::kDivider:
          rows_->ReorderChildView(pins_divider_, position++);
          break;
        case Kind::kNewTab:
          rows_->ReorderChildView(new_tab_row_, position++);
          break;
      }
    }
  } else {
    // TAB-only workspaces cannot distinguish hidden pins from omitted panes.
    rows_->ReorderChildView(new_tab_row_, position++);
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
  if (tab_reorder_drag_) {
    const auto& placement = tab_reorder_drag_->placement;
    const auto* current =
        placement ? FindPlacementItem(placement->id) : nullptr;
    if (placement ? !current || current->page.get() != placement->page.get() ||
                        current->kind != placement->kind
                  : !ReorderRow(tab_reorder_drag_->source.get())) {
      CancelTabReorder();
    }
  }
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
    CloseDownloadLibrary();
    SetDownloadPeek(false);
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
  return GetWidget() && GetWidget()->IsActive() &&
         !sidebar_dock_motion_.running() && !sidebar_space_motion_.running() &&
         !HasModalOverlay() && !tab_rename_ &&
         (placement_available_ || !tab_reorder_space_.empty()) &&
         (!app_menu_runner_ || !app_menu_runner_->IsRunning()) &&
         (!tab_reorder_menu_runner_ || !tab_reorder_menu_runner_->IsRunning());
}

void WindowTabDrag::WillProcessEvent(const ui::PlatformEvent& event) {
  if (event->type() == ui::EventType::kKeyPressed &&
      event->AsKeyEvent()->key_code() == ui::VKEY_ESCAPE) {
    cancelled = true;
    return;
  }
  if (event->type() == ui::EventType::kMouseReleased)
    released = true;
  if (released || !preview ||
      (event->type() != ui::EventType::kMouseMoved &&
       event->type() != ui::EventType::kMouseDragged &&
       event->type() != ui::EventType::kMouseEntered) ||
      !(event->flags() & ui::EF_LEFT_MOUSE_BUTTON))
    return;
  auto* screen = display::Screen::Get();
  const auto point = screen->GetCursorScreenPoint();
  auto* native = screen->GetLocalProcessWindowAtPoint(point, {});
  // The compositor may refocus the preview before synthesizing button release.
  if (native == preview->GetNativeWindow() ||
      (!native && event->type() == ui::EventType::kMouseEntered))
    return;
  target.reset();
  other_window = native != nullptr;
  for (auto* surface : TabDragSurfaces()) {
    if (surface->GetWidget() &&
        surface->GetWidget()->GetNativeWindow() == native) {
      target = surface->weak_factory_.GetWeakPtr();
      drop = point;
      views::View::ConvertPointFromScreen(surface, &drop);
      break;
    }
  }
}

void Surface::RunWindowTabDrag() {
  if (window_tab_drag || !tab_reorder_drag_ ||
      !window_->CanShowTabInNewWindow(tab_reorder_drag_->source.get()) ||
      !GetWidget()->IsMoveLoopSupported())
    return;
  const auto drag = *tab_reorder_drag_;
  const auto weak = weak_factory_.GetWeakPtr();
  WindowTabDrag session;
  session.source = weak;
  session.page = drag.source;
  window_tab_drag = &session;
  gfx::ImageSkia image = drag.snapshot;
  if (image.isNull()) {
    gfx::Canvas canvas(gfx::Size(320, 200), 1.f, false);
    canvas.FillRect(gfx::Rect(320, 200), SkColorSetRGB(32, 34, 37));
    canvas.DrawStringRect(drag.source->GetTitle(), gfx::FontList(),
                          SK_ColorWHITE, gfx::Rect(16, 16, 288, 168));
    image = gfx::ImageSkia::CreateFrom1xBitmap(canvas.GetBitmap());
  }
  auto point = drag.position;
  views::View::ConvertPointToScreen(this, &point);
  views::Widget preview;
  views::Widget::InitParams params(
      views::Widget::InitParams::CLIENT_OWNS_WIDGET,
      views::Widget::InitParams::TYPE_WINDOW_FRAMELESS);
  params.bounds = gfx::Rect(point - gfx::Vector2d(32, 16), gfx::Size(320, 200));
  params.activatable = views::Widget::InitParams::Activatable::kNo;
  params.accept_events = false;
  params.remove_standard_frame = true;
  preview.Init(std::move(params));
  auto* content = preview.SetContentsView(std::make_unique<views::ImageView>());
  content->SetImageSize(gfx::Size(320, 200));
  content->SetImage(ui::ImageModel::FromImageSkia(image));
  content->GetViewAccessibility().SetIsIgnored(true);
  session.preview = &preview;
  session.image = content;
  tab_reorder_layer_->SetVisible(false);
  GetWidget()->PrepareForMoveLoop(views::Widget::MoveLoopSource::kMouse);
  preview.ShowInactive();
  base::RepeatingTimer validity;
  validity.Start(
      FROM_HERE, base::Milliseconds(100),
      base::BindRepeating(
          [](WindowTabDrag* session, content::WeakDocumentPtr document) {
            const auto source = session->source;
            const auto page = session->page;
            if (!source || !page ||
                document.AsRenderFrameHostIfValid() !=
                    page->GetPrimaryMainFrame() ||
                !source->window_->CanShowTabInNewWindow(page.get())) {
              session->cancelled = true;
              session->preview->EndMoveLoop();
            }
          },
          base::Unretained(&session), drag.document));
  const auto result = preview.RunMoveLoop(
      gfx::Vector2d(32, 16), views::Widget::MoveLoopSource::kMouse,
      views::Widget::MoveLoopEscapeBehavior::kHide);
  validity.Stop();
  window_tab_drag = nullptr;
  session.image = nullptr;
  session.preview = nullptr;
  preview.CloseNow();
  if (!weak)
    return;
  CancelTabReorder();
  if (result != views::Widget::MoveLoopResult::kSuccessful ||
      session.cancelled || !drag.source ||
      drag.document.AsRenderFrameHostIfValid() !=
          drag.source->GetPrimaryMainFrame()) {
    GetWidget()->Activate();
    return;
  }
  if (session.target) {
    if (session.target.get() == weak.get()) {
      GetWidget()->Activate();
      tab_reorder_drag_ = drag;
      DropTabReorder(session.drop);
    } else {
      auto* target = session.target.get();
      std::string before;
      const auto sidebar = target->window_->Sidebar();
      for (const auto& row : target->tab_rows_) {
        const auto id = target->window_->SidebarPageTabID(row.anchor.get());
        if (!std::ranges::any_of(sidebar.entries, [&](const auto& entry) {
              return entry.kind == SidebarEntry::Kind::kTab && entry.id == id;
            }))
          continue;
        const auto bounds = target->PlacementBounds(row.row);
        if (bounds.Contains(session.drop) ||
            (session.drop.x() >= bounds.x() &&
             session.drop.x() < bounds.right() &&
             session.drop.y() < bounds.CenterPoint().y())) {
          before = target->window_->SidebarPageTabID(row.anchor.get());
          break;
        }
      }
      const bool received = target->window_->ReceiveDraggedTab(
          *window_, drag.source.get(), before);
      if (received)
        target->GetWidget()->Activate();
      else
        GetWidget()->Activate();
    }
  } else if (!session.other_window) {
    window_->ShowTabInNewWindow(drag.source.get());
  }
}

void Surface::TrackSplitModifiers(int flags) {
  if (tab_reorder_drag_)
    TrackTabReorder(tab_reorder_drag_->position, flags);
}

void Surface::TrackSplitPointer(std::optional<gfx::Point> point) {
  split_pointer_ = point;
  UpdateSplitControls();
}

bool Surface::SplitOwnsPointer(gfx::Point point) const {
  for (const auto& pane : panes_) {
    if (pane.controls->IsDrawn() && pane.controls->accepts_pointer() &&
        PlacementBounds(pane.controls).Contains(point))
      return true;
  }
  return false;
}

void Surface::UpdateSplitControls() {
  const bool available = GetWidget() && GetWidget()->IsActive() &&
                         split_layout_ && !HasModalOverlay() &&
                         !tab_reorder_drag_;
  for (size_t index = 0; index < panes_.size(); ++index) {
    auto& pane = panes_[index];
    const bool captured = tab_reorder_drag_ && tab_reorder_drag_->from_pane &&
                          tab_reorder_drag_->source.get() == pane.page.get();
    const bool hovered = available && pane.page && split_pointer_ &&
                         pane.frame->bounds().Contains(*split_pointer_);
    const bool focused =
        available &&
        pane.controls->Contains(
            GetFocusManager() ? GetFocusManager()->GetFocusedView() : nullptr);
    pane.controls->Show(hovered || focused, captured);
    pane.close->SetEnabled(pane.page &&
                           window_->CanCloseSidebarTab(pane.page.get()));
  }
}

void Surface::ActOnSplitPane(size_t index, bool close) {
  if (index >= panes_.size() || HasModalOverlay() || tab_reorder_drag_)
    return;
  auto page = panes_[index].page;
  if (!page)
    return;
  if (close) {
    window_->CloseSidebarPage(page);
  } else if (auto intent = window_->PrepareRegularSplit(
                 AVEN_SPLIT_DETACH, window_->SidebarPageTabID(page.get()),
                 "")) {
    CommitSplit(std::move(*intent));
  }
}

void Surface::BeginPaneDrag(size_t index, gfx::Point start) {
  if (index >= panes_.size() || !split_layout_ || !panes_[index].page ||
      !window_->SupportsRegularSplitDrop())
    return;
  CancelSplitResize();
  auto page = panes_[index].page;
  tab_reorder_drag_ = TabReorderDrag{
      page, tab_reorder_space_, start, start,
      gfx::Rect(start - gfx::Vector2d(110, 18), gfx::Size(220, 37))};
  tab_reorder_drag_->from_pane = true;
  tab_reorder_drag_->selected = window_->SidebarPageTabID(window_->active());
  tab_reorder_drag_->document =
      page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const auto id = window_->SidebarPageTabID(page.get());
  if (auto profile = window_->TabPlacementProfile(sidebar_space_, id))
    tab_reorder_drag_->placement =
        PlacementSource{sidebar_space_,      id,   *profile,
                        PlacementKind::kTab, page, tab_reorder_drag_->document};
  tab_reorder_preview_->SetText(page->GetTitle());
  CaptureTabDragSnapshot();
  for (const auto& row : tab_rows_)
    for (const auto& part : row.segments)
      if (part.page.get() == page.get()) {
        tab_drag_ghost_.SetView(part.select);
        tab_drag_ghost_layer_ = !part.select->layer();
        if (tab_drag_ghost_layer_)
          part.select->SetPaintToLayer();
        part.select->layer()->SetOpacity(.35f);
      }
  panes_[index].web->SetVisible(false);
  UpdateSplitControls();
  InvalidateLayout();
}

void Surface::SetSplitDragPage(bool show) {
  auto* moving = tab_reorder_drag_ ? tab_reorder_drag_->source.get() : nullptr;
  if (show && moving && split_drag_page_->web_contents() != moving) {
    for (auto& pane : panes_)
      if (pane.web->web_contents() == moving)
        pane.web->SetWebContents(nullptr);
    split_drag_page_->SetWebContents(moving);
    if (auto* native = moving->GetNativeView())
      split_drag_input_ =
          std::make_unique<aura::ScopedWindowEventTargetingBlocker>(native);
  } else if (!show && split_drag_page_->web_contents()) {
    auto* page = split_drag_page_->web_contents();
    split_drag_input_.reset();
    split_drag_page_->SetWebContents(nullptr);
    for (auto& pane : panes_)
      if (pane.page.get() == page)
        pane.web->SetWebContents(page);
  }
  split_drag_page_->SetVisible(show && moving);
  for (auto& pane : panes_)
    pane.web->SetVisible(
        !(moving && pane.page.get() == moving &&
          (show || (tab_reorder_drag_ && tab_reorder_drag_->from_pane))));
}

void Surface::ClearSplitDrop() {
  if (split_drop_) {
    const auto frame = split_drag_page_->GetVisible()
                           ? split_drag_page_->bounds()
                           : split_drag_icon_->bounds();
    if (!frame.IsEmpty())
      tab_reorder_preview_->SetBoundsRect(frame);
  }
  SetSplitDragPage(false);
  if (!split_drop_)
    return;
  for (size_t index = 0; index < panes_.size(); ++index)
    split_start_frames_[index] = panes_[index].frame->bounds();
  split_placeholder_start_ = split_placeholder_->bounds();
  const bool board = !split_drop_->sidebar;
  split_drop_.reset();
  split_row_preview_->SetVisible(false);
  split_drag_icon_->SetVisible(false);
  tab_reorder_preview_->SetVisible(true);
  if (board && gfx::Animation::ShouldRenderRichAnimation())
    split_drop_motion_.Start(base::Milliseconds(160));
  InvalidateLayout();
}

void Surface::UpdateSplitDrop(gfx::Point point) {
  if (!tab_reorder_drag_ || !window_->SupportsRegularSplitDrop())
    return;
  auto& drag = *tab_reorder_drag_;
  if (drag.selected != window_->SidebarPageTabID(window_->active()) ||
      !drag.source ||
      drag.document.AsRenderFrameHostIfValid() !=
          drag.source->GetPrimaryMainFrame()) {
    CancelTabReorder();
    return;
  }
  const auto moving = window_->SidebarPageTabID(drag.source.get());
  const auto groups = window_->GetSplitGroups();
  const bool grouped = std::ranges::any_of(groups, [&](const auto& group) {
    return std::ranges::any_of(group.pages, [&](const auto& page) {
      return page.get() == drag.source.get();
    });
  });
  std::optional<SplitDropPreview> next;
  const bool over_sidebar =
      sidebar_->IsDrawn() && PlacementBounds(sidebar_).Contains(point);
  if (!over_sidebar && split_board_.Contains(point) &&
      (!grouped || drag.from_pane)) {
    std::vector<std::string> ids;
    for (const auto& pane : panes_)
      if (pane.page)
        ids.push_back(window_->SidebarPageTabID(pane.page.get()));
    if (auto plan = PreviewSplitDrop(moving, point, split_board_, ids,
                                     split_layout_, split_sizing_)) {
      if (auto intent = window_->PrepareRegularSplitDrop(moving, plan->layout,
                                                         plan->panes))
        next = SplitDropPreview{std::move(*plan), std::move(*intent)};
    }
  } else if ((!grouped || drag.from_pane) &&
             window_->SupportsRegularSplitSidebarDrop()) {
    const auto viewport =
        ConvertRectToTarget(rows_, this, scroll_->GetVisibleRect());
    if (viewport.Contains(point)) {
      for (const auto& row : tab_rows_) {
        auto rect = PlacementSlotBounds(row.row);
        rect.Intersect(viewport);
        if (!rect.Contains(point) || !row.anchor)
          continue;
        const auto anchor = window_->SidebarPageTabID(row.anchor.get());
        const auto* item = FindPlacementItem(anchor);
        const bool pinned = item && item->kind == PlacementKind::kPin;
        const int edge = std::min(7, rect.height() / 4);
        const bool centered =
            point.y() > rect.y() + edge && point.y() < rect.bottom() - edge;
        if (!drag.from_pane && moving != anchor && centered &&
            (!pinned || (drag.flags & ui::EF_ALT_DOWN))) {
          std::vector<std::string> ids;
          for (const auto& segment : row.segments)
            ids.push_back(window_->SidebarPageTabID(segment.page.get()));
          if (ids.empty() || ids.size() >= kSplitLimit)
            break;
          const size_t slot = std::min(
              ids.size(), static_cast<size_t>(double(point.x() - rect.x()) /
                                              std::max(1, rect.width()) *
                                              (ids.size() + 1)));
          ids.insert(ids.begin() + slot, moving);
          if (auto intent = window_->PrepareRegularSplitSidebarDrop(
                  moving, 7 + slot, anchor)) {
            const auto layout = ids.size() == 2   ? SplitLayout::kSideBySide
                                : ids.size() == 3 ? SplitLayout::kColumns
                                                  : SplitLayout::kGrid;
            next = SplitDropPreview{
                SplitDropPlan{std::move(ids), layout, slot, rect},
                std::move(*intent), true, rect};
          }
        } else if (drag.from_pane) {
          const bool after = point.y() >= rect.CenterPoint().y();
          if (auto intent = window_->PrepareRegularSplitSidebarDrop(
                  moving, after ? 5 : 4, anchor)) {
            next = SplitDropPreview{
                {{}, SplitLayout::kSideBySide, 0, {}},
                std::move(*intent),
                true,
                gfx::Rect(rect.x(), (after ? rect.bottom() : rect.y()) - 1,
                          rect.width(), 2)};
          }
        }
        break;
      }
      if (!next && drag.from_pane && drag.placement) {
        if (auto target = ResolvePlacementDrop(point)) {
          if (auto intent = PanePlacementIntent(*target))
            next = SplitDropPreview{{{}, SplitLayout::kSideBySide, 0, {}},
                                    std::move(*intent),
                                    true,
                                    target->cue};
        }
      }
    }
  }
  if (!next) {
    ClearSplitDrop();
    return;
  }
  if (split_drop_ && split_drop_->sidebar == next->sidebar &&
      split_drop_->plan.panes == next->plan.panes &&
      split_drop_->plan.layout == next->plan.layout &&
      split_drop_->intent.sidebar_drop == next->intent.sidebar_drop &&
      split_drop_->intent.drop_anchor == next->intent.drop_anchor) {
    if (!window_->ValidateRegularSplitDrop(split_drop_->intent))
      CancelTabReorder();
    return;
  }
  for (size_t index = 0; index < panes_.size(); ++index)
    split_start_frames_[index] = panes_[index].frame->bounds();
  split_placeholder_start_ = split_placeholder_->GetVisible()
                                 ? split_placeholder_->bounds()
                                 : next->plan.frame;
  if (split_drop_ && !split_drop_->sidebar && next->sidebar)
    tab_reorder_preview_->SetBoundsRect(split_drag_page_->bounds());
  split_drop_ = std::move(next);
  SetSplitDragPage(!split_drop_->sidebar);
  split_motion_.Stop();
  if (gfx::Animation::ShouldRenderRichAnimation())
    split_drop_motion_.Start(base::Milliseconds(160));
  else
    split_drop_motion_.Stop();
  if (auto* input = ui::OzonePlatform::GetInstance()->GetInputController();
      input && input->HasHapticTouchpad())
    input->PlayHapticTouchpadEffect(ui::HapticTouchpadEffect::kSnap,
                                    ui::HapticTouchpadEffectStrength::kLow);
  const auto icon = [&](const std::string& id) {
    auto data = window_->SidebarFavicon(id);
    auto bitmap = DecodeSidebarFavicon(data.live);
    if (bitmap.drawsNothing())
      bitmap = DecodeSidebarFavicon(data.saved);
    return bitmap.drawsNothing()
               ? gfx::CreateVectorIcon(
                     icons::Vector("globe"), 14,
                     GetColorProvider()->GetColor(ui::kColorSysOnSurface))
               : gfx::ImageSkia(std::make_unique<SidebarFaviconSource>(
                                    std::move(bitmap), 14),
                                gfx::Size(14, 14));
  };
  split_drag_icon_->SetImage(ui::ImageModel::FromImageSkia(icon(moving)));
  split_row_preview_->RemoveAllChildViews();
  split_row_preview_->SetBackground(
      views::CreateRoundedRectBackground(ui::kColorSysSurface, 11));
  if (split_drop_->sidebar && !split_drop_->plan.panes.empty()) {
    for (const auto& id : split_drop_->plan.panes) {
      auto* segment =
          split_row_preview_->AddChildView(std::make_unique<views::LabelButton>(
              views::Button::PressedCallback()));
      segment->SetImageModel(views::Button::STATE_NORMAL,
                             ui::ImageModel::FromImageSkia(icon(id)));

      // Page titles are already held by the native owner; a preview never loads
      // another URL.
      for (const auto& page : panes_)
        if (page.page && window_->SidebarPageTabID(page.page.get()) == id)
          segment->SetText(page.page->GetTitle());
      if (id == moving)
        segment->SetText(drag.source->GetTitle());
      for (const auto& row : tab_rows_)
        for (const auto& part : row.segments)
          if (part.page && window_->SidebarPageTabID(part.page.get()) == id)
            segment->SetText(part.select->GetText());
      segment->SetHorizontalAlignment(gfx::ALIGN_LEFT);
      segment->SetBorder(views::CreateEmptyBorder(gfx::Insets::VH(0, 6)));
      segment->SetBackground(views::CreateRoundedRectBackground(
          id == moving ? ui::kColorSysTonalContainer
                       : ui::kColorSysSurfaceVariant,
          7));
      DisableSubpixelRendering(*segment);
      if (id == moving) {
        auto* outline =
            segment->AddChildView(std::make_unique<SplitPlaceholder>(true));
        outline->SetTitle(u"");
        outline->SetVisible(true);
      }
    }
  }
  UpdateSplitControls();
  InvalidateLayout();
}

void Surface::LayoutSplitDrag() {
  if (!tab_reorder_drag_ || !split_drop_)
    return;
  const auto& drag = *tab_reorder_drag_;
  const auto& preview = *split_drop_;
  tab_reorder_layer_->SetBoundsRect(GetLocalBounds());
  tab_reorder_layer_->SetVisible(true);
  tab_reorder_line_->SetVisible(false);
  tab_reorder_slot_->SetVisible(false);
  tab_reorder_tabs_zone_->SetVisible(false);
  tab_reorder_preview_->SetVisible(false);
  essentials_->SetPreview(std::nullopt);
  const bool joining = preview.sidebar;
  split_row_preview_->SetVisible(joining);
  split_drag_icon_->SetVisible(joining);
  const auto target_size =
      joining ? gfx::Size(30, 27) : preview.plan.frame.size();
  drag_size_ease_out_ = true;
  if (drag_tile_size_ != target_size) {
    drag_size_start_ = drag_tile_size_.value_or(drag.preview_bounds.size());
    drag_tile_size_ = target_size;
    if (gfx::Animation::ShouldRenderRichAnimation())
      drag_size_motion_.Start(base::Milliseconds(160));
    else
      drag_size_motion_.Stop();
  }
  const auto size = gfx::Tween::SizeValueBetween(
      gfx::Tween::CalculateValue(gfx::Tween::EASE_OUT,
                                 drag_size_motion_.progress()),
      drag_size_start_, target_size);
  if (joining) {
    split_row_preview_->SetBoundsRect(preview.row);
    const auto count = split_row_preview_->children().size();
    for (size_t index = 0; index < count; ++index) {
      auto* segment = split_row_preview_->children()[index].get();
      const int width = (preview.row.width() - 8 - 4 * (count - 1)) / count;
      segment->SetBounds(4 + index * (width + 4), 4, width,
                         std::max(0, preview.row.height() - 8));
      for (auto& outline : segment->children())
        if (outline->GetClassName() == std::string_view("SplitPlaceholder"))
          outline->SetBoundsRect(segment->GetLocalBounds());
    }
    const double t = gfx::Tween::CalculateValue(gfx::Tween::EASE_OUT,
                                                split_drop_motion_.progress());
    split_row_preview_->layer()->SetOpacity(t);
    gfx::Transform transform;
    const double scale = .96 + .04 * t;
    transform.Translate(preview.row.width() * (1 - scale) / 2,
                        preview.row.height() * (1 - scale) / 2);
    transform.Scale(scale, scale);
    split_row_preview_->layer()->SetTransform(transform);
    split_drag_icon_->SetBounds(drag.position.x() - size.width() / 2,
                                drag.position.y() - 35, size.width(),
                                size.height());
  } else {
    split_drag_page_->SetBounds(
        drag.position.x() - size.width() / 2,
        drag.position.y() - std::min(18, size.height() / 2), size.width(),
        size.height());
  }
}

void Surface::CommitSplitDrop(Desktop::RegularSplitIntent intent) {
  if (!CanInteractWithReorder() || !window_->ValidateRegularSplitDrop(intent))
    return;
  split_drop_motion_.Stop();
  CommitSplit(std::move(intent));
  split_motion_.Stop();
  InvalidateLayout();
}

void Surface::BeginTabReorder(const SidebarTabButton& source,
                              gfx::Point start) {
  if (!CanInteractWithReorder())
    return;
  if (source.split_pane) {
    BeginPaneDrag(*source.split_pane, start);
    return;
  }
  const auto item = std::ranges::find_if(placement_items_, [&](const auto& it) {
    return it.button.get() == &source;
  });
  auto placement =
      item == placement_items_.end() ? std::nullopt : CapturePlacement(*item);
  const auto* row = placement ? nullptr : ReorderRowForView(&source);
  if (!placement && !row)
    return;
  auto* ghost = placement ? item->view.get() : row->row.get();
  tab_drag_ghost_.SetView(ghost);
  tab_drag_ghost_layer_ = !ghost->layer();
  if (tab_drag_ghost_layer_)
    ghost->SetPaintToLayer();
  ghost->layer()->SetOpacity(0.4f);
  tab_reorder_drag_ = TabReorderDrag{placement ? placement->page : row->anchor,
                                     tab_reorder_space_,
                                     start,
                                     start,
                                     PlacementBounds(&source),
                                     std::move(placement)};
  tab_reorder_drag_->selected = window_->SidebarPageTabID(window_->active());
  const auto& tooltip = source.GetTooltipText();
  tab_reorder_preview_->SetText(tooltip.empty() ? source.GetText() : tooltip);
  if (auto* page = tab_reorder_drag_->source.get())
    tab_reorder_drag_->document =
        page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  CaptureTabDragSnapshot();
}

void Surface::CaptureTabDragSnapshot() {
  if (!tab_reorder_drag_)
    return;
  auto* page = tab_reorder_drag_->source.get();
  if (page && page->GetRenderWidgetHostView()) {
    page->GetRenderWidgetHostView()->CopyFromSurface(
        gfx::Rect(), gfx::Size(320, 200), base::Milliseconds(150),
        base::BindPostTaskToCurrentDefault(base::BindOnce(
            [](base::WeakPtr<Surface> surface,
               base::WeakPtr<content::WebContents> page,
               content::WeakDocumentPtr document,
               const content::CopyFromSurfaceResult& result) {
              if (surface && page && surface->tab_reorder_drag_ &&
                  result.has_value() &&
                  surface->tab_reorder_drag_->source.get() == page.get() &&
                  document.AsRenderFrameHostIfValid() ==
                      page->GetPrimaryMainFrame()) {
                surface->tab_reorder_drag_->snapshot =
                    gfx::ImageSkia::CreateFrom1xBitmap(result->bitmap);
                if (window_tab_drag &&
                    window_tab_drag->source.get() == surface.get() &&
                    window_tab_drag->page.get() == page.get() &&
                    window_tab_drag->image)
                  window_tab_drag->image->SetImage(
                      ui::ImageModel::FromImageSkia(
                          surface->tab_reorder_drag_->snapshot));
              }
            },
            weak_factory_.GetWeakPtr(), page->GetWeakPtr(),
            tab_reorder_drag_->document)));
  }
}

void Surface::TrackTabReorder(gfx::Point point, int flags) {
  if (!tab_reorder_drag_)
    return;
  if (!CanInteractWithReorder() || !tab_reorder_drag_->source ||
      (!tab_reorder_drag_->from_pane && !tab_reorder_drag_->placement &&
       !ReorderRow(tab_reorder_drag_->source.get()))) {
    CancelTabReorder();
    return;
  }
  tab_reorder_drag_->position = point;
  tab_reorder_drag_->flags = flags;
  if (tab_reorder_drag_->from_pane && !store_.sidebar_visible()) {
    TrackSidebarPointer(point, true);
    if (sidebar_hovered_ && !store_.sidebar_revealed()) {
      sidebar_hover_timer_.Stop();
      SetSidebarRevealed(true, true);
    }
  }
  UpdateSplitDrop(point);
  if (!tab_reorder_drag_)
    return;
  if (!GetLocalBounds().Contains(point) &&
      window_->CanShowTabInNewWindow(tab_reorder_drag_->source.get())) {
    RunWindowTabDrag();
    return;
  }
  LayoutTabReorder();
}

void Surface::SetPlacementHint(views::Label* hint, bool visible) {
  hint->SetEnabledColor(ui::kColorLabelForegroundSecondary);
  hint->SetHorizontalAlignment(gfx::ALIGN_CENTER);
  hint->SetCanProcessEventsWithinSubtree(false);
  hint->SetVisible(visible);
}

gfx::Rect Surface::PlacementBounds(const views::View* view) const {
  return ConvertRectToTarget(view, this, view->GetLocalBounds());
}

gfx::Rect Surface::PlacementSlotBounds(const views::View* view) const {
  // Use the settled layout slot for hit testing.
  return ConvertRectToTarget(view->parent(), this, view->GetMirroredBounds());
}

int Surface::EssentialIndex(const PlacementItem& item) const {
  const auto& children = essentials_->children();
  return static_cast<int>(
      std::ranges::find(children, item.view.get(),
                        [](const auto& view) { return view.get(); }) -
      children.begin());
}

const Surface::PlacementItem* Surface::FindPlacementItem(
    std::string_view id) const {
  const auto item = std::ranges::find(placement_items_, id, &PlacementItem::id);
  return item == placement_items_.end() ? nullptr : &*item;
}

std::optional<Surface::PlacementSource> Surface::CapturePlacement(
    const PlacementItem& item) const {
  if (!item.page || item.profile.empty())
    return std::nullopt;
  const auto profile = window_->TabPlacementProfile(sidebar_space_, item.id);
  if (!profile || *profile != item.profile)
    return std::nullopt;
  return PlacementSource{
      sidebar_space_, item.id,
      item.profile,   item.kind,
      item.page,      item.page->GetPrimaryMainFrame()->GetWeakDocumentPtr()};
}

std::optional<Desktop::RegularSplitIntent> Surface::PanePlacementIntent(
    const PlacementDrop& target) {
  if (!tab_reorder_drag_ || !tab_reorder_drag_->from_pane ||
      !tab_reorder_drag_->source)
    return std::nullopt;
  const int operation = target.anchor.empty()
                            ? static_cast<int>(target.placement)
                        : target.anchor_kind == PlacementKind::kFolder ? 6
                        : target.after                                 ? 5
                                                                       : 4;
  return window_->PrepareRegularSplitSidebarDrop(
      window_->SidebarPageTabID(tab_reorder_drag_->source.get()), operation,
      target.anchor);
}

bool Surface::ApplyPlacement(const PlacementSource& source,
                             const PlacementDrop& target,
                             bool commit,
                             std::u16string* error) {
  if (!CanInteractWithReorder() || source.space != sidebar_space_ ||
      !source.page) {
    return false;
  }
  if (tab_reorder_drag_ && tab_reorder_drag_->from_pane)
    return !commit && PanePlacementIntent(target).has_value();
  const auto* current = FindPlacementItem(source.id);
  if (!current || current->kind != source.kind ||
      current->page.get() != source.page.get() ||
      current->profile != source.profile ||
      source.document.AsRenderFrameHostIfValid() !=
          source.page->GetPrimaryMainFrame()) {
    return false;
  }
  if (target.anchor.empty()) {
    return window_->PlaceSidebarTab(source.space, source.id, source.profile,
                                    target.placement, {}, commit, error);
  }
  const auto* anchor = FindPlacementItem(target.anchor);
  return anchor && anchor->kind == target.anchor_kind &&
         anchor->profile == target.profile && anchor->id != source.id &&
         window_->PlaceSidebarTabBeside(
             source.space, source.id, source.profile, target.anchor,
             target.profile, target.after,
             target.anchor_kind == PlacementKind::kFolder, commit, error);
}

std::optional<Surface::PlacementDrop> Surface::TabsEndDrop(
    const gfx::Rect& zone) const {
  const auto& source = *tab_reorder_drag_->placement;
  if (source.kind != PlacementKind::kTab) {
    return PlacementDrop{SidebarTabPlacement::kTabs, {},    {},
                         PlacementKind::kTab,        false, zone};
  }
  const auto last = std::ranges::find_if(
      std::views::reverse(placement_items_), [&](const auto& item) {
        return item.kind == PlacementKind::kTab && item.id != source.id;
      });
  if (last == placement_items_.rend()) {
    if (tab_reorder_drag_->from_pane)
      return PlacementDrop{SidebarTabPlacement::kTabs, {},    {},
                           PlacementKind::kTab,        false, zone};
    return std::nullopt;
  }
  const auto bounds = PlacementSlotBounds(last->view);
  const int y = std::clamp(bounds.bottom() - 1, zone.y(), zone.bottom() - 2);
  return PlacementDrop{SidebarTabPlacement::kTabs,
                       last->id,
                       last->profile,
                       last->kind,
                       true,
                       gfx::Rect(zone.x(), y, zone.width(), 2)};
}

gfx::Rect Surface::TabsDropBounds(const gfx::Rect& viewport) {
  auto& drag = *tab_reorder_drag_;
  if (!drag.placement)
    return {};
  if (!new_tab_row_->IsDrawn())
    return {};
  const int top = std::max(viewport.y(), PlacementBounds(new_tab_row_).y());
  if (viewport.bottom() - top < 2)
    return {};
  const gfx::Rect zone(viewport.x(), top, viewport.width(),
                       viewport.bottom() - top);
  if (!drag.can_drop_in_tabs) {
    const auto end = TabsEndDrop(zone);
    drag.can_drop_in_tabs = end && ApplyPlacement(*drag.placement, *end, false);
  }
  return *drag.can_drop_in_tabs ? zone : gfx::Rect();
}

std::optional<Surface::PlacementDrop> Surface::ResolvePlacementDrop(
    gfx::Point point) {
  const auto viewport =
      ConvertRectToTarget(rows_, this, scroll_->GetVisibleRect());
  if (!tab_reorder_drag_ || !tab_reorder_drag_->placement ||
      !viewport.Contains(point)) {
    return std::nullopt;
  }
  auto& drag = *tab_reorder_drag_;
  const auto& source = *drag.placement;
  const auto* source_item = FindPlacementItem(source.id);
  auto resolve = [&](PlacementDrop target) -> std::optional<PlacementDrop> {
    if (drag.candidate != target) {
      drag.candidate = target;
      drag.candidate_valid = ApplyPlacement(source, target, false);
    }
    return drag.candidate_valid ? std::optional(target) : std::nullopt;
  };
  for (const auto [view, placement] :
       {std::pair{static_cast<views::View*>(empty_essentials_.get()),
                  SidebarTabPlacement::kEssentials},
        {static_cast<views::View*>(empty_pins_.get()),
         SidebarTabPlacement::kPins},
        {static_cast<views::View*>(pins_divider_.get()),
         SidebarTabPlacement::kPins}}) {
    if (!view->GetVisible() || (placement == SidebarTabPlacement::kPins &&
                                !placement_pins_expanded_)) {
      continue;
    }
    auto bounds = PlacementBounds(view);
    if (!bounds.Contains(point))
      continue;
    if (view == pins_divider_) {
      bounds.set_height(2);
      const auto anchor = std::ranges::find_if(
          std::views::reverse(placement_items_), [&](const auto& item) {
            return item.kind == PlacementKind::kPin && item.id != source.id;
          });
      if (anchor != placement_items_.rend())
        return resolve({placement, anchor->id, anchor->profile, anchor->kind,
                        true, bounds});
    }
    return resolve({placement, {}, {}, PlacementKind::kTab, false, bounds});
  }
  const auto grid = PlacementBounds(essentials_);
  const int tile_count = static_cast<int>(essentials_->children().size());
  if (essentials_->GetVisible() && grid.Contains(point) &&
      source.kind != PlacementKind::kEssential) {
    if (tile_count >= kEssentialGridCapacity)
      return std::nullopt;
    auto local = point;
    ConvertPointToTarget(this, essentials_, &local);
    const int columns = std::min(tile_count, kEssentialColumns);
    const int row = (local.y() + kEssentialGap / 2) /
                    (kEssentialTileHeight + kEssentialGap);
    int slot = std::min(row * columns, tile_count);
    const int row_end = std::min(slot + columns, tile_count);
    while (slot < row_end &&
           local.x() >=
               essentials_->TileBounds(slot, tile_count).CenterPoint().x()) {
      ++slot;
    }
    if (slot == tile_count) {
      return resolve({SidebarTabPlacement::kEssentials,
                      {},
                      {},
                      PlacementKind::kTab,
                      false,
                      {},
                      slot});
    }
    const auto anchor =
        std::ranges::find_if(placement_items_, [&](const auto& item) {
          return item.kind == PlacementKind::kEssential &&
                 (EssentialIndex(item) == slot ||
                  EssentialIndex(item) == slot - 1);
        });
    if (anchor == placement_items_.end())
      return std::nullopt;
    return resolve({SidebarTabPlacement::kEssentials,
                    anchor->id,
                    anchor->profile,
                    anchor->kind,
                    EssentialIndex(*anchor) < slot,
                    {},
                    slot});
  }
  for (const auto& item : placement_items_) {
    if (item.kind == PlacementKind::kEssential &&
        source.kind != PlacementKind::kEssential) {
      continue;
    }
    const bool essential = item.kind == PlacementKind::kEssential;
    const int tile_index = essential ? EssentialIndex(item) : -1;
    const bool is_tile = essential && tile_index < kEssentialGridCapacity;
    auto bounds = essential ? ConvertRectToTarget(essentials_, this,
                                                  essentials_->TileBounds(
                                                      tile_index, tile_count))
                            : PlacementSlotBounds(item.view);
    auto hit = bounds;
    if (is_tile) {
      hit.Inset(gfx::Insets(-kEssentialGap / 2));
      hit.Intersect(grid);
    } else {
      hit.Inset(gfx::Insets::VH(-(kSidebarRowGap + 1) / 2, 0));
    }
    if (!hit.Contains(point) || item.id == source.id)
      continue;
    // Releasing directly over a sibling moves into that sibling's slot in
    // either direction. Cross-section drops still accept before/after halves.
    const bool after = source_item && source.kind == item.kind
                           ? source_item < &item
                           : point.y() >= bounds.CenterPoint().y();
    if (!essential) {
      const bool folder = item.kind == PlacementKind::kFolder;
      bounds = gfx::Rect(bounds.x() + (folder ? 16 : 0),
                         (folder || after ? bounds.bottom() : bounds.y()) - 1,
                         bounds.width() - (folder ? 16 : 0), 2);
    }
    const auto placement = essential ? SidebarTabPlacement::kEssentials
                           : item.kind == PlacementKind::kTab
                               ? SidebarTabPlacement::kTabs
                               : SidebarTabPlacement::kPins;
    if (auto drop =
            resolve({placement, item.id, item.profile, item.kind, after, bounds,
                     essential ? std::optional(tile_index) : std::nullopt})) {
      return drop;
    }
    // A row without placement authority can still be inside the Tabs zone.
    if (placement != SidebarTabPlacement::kTabs)
      return std::nullopt;
    break;
  }
  const auto tabs = TabsDropBounds(viewport);
  if (tabs.Contains(point) &&
      !(source.kind == PlacementKind::kTab && source_item &&
        PlacementSlotBounds(source_item->view).Contains(point)))
    return TabsEndDrop(tabs);
  return std::nullopt;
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
    const auto bounds = PlacementSlotBounds(row.row);
    if (bounds.Contains(point))
      return TabDrop{row.anchor, point.y() >= bounds.CenterPoint().y(), bounds};
  }
  return std::nullopt;
}

void Surface::LayoutTabReorder() {
  if (!tab_reorder_drag_)
    return;
  if (split_drop_ && (!split_drop_->sidebar ||
                      split_drop_->intent.sidebar_drop.value_or(0) >= 7)) {
    LayoutSplitDrag();
    return;
  }
  const auto& drag = *tab_reorder_drag_;
  const auto viewport =
      ConvertRectToTarget(rows_, this, scroll_->GetVisibleRect());
  tab_reorder_layer_->SetBoundsRect(GetLocalBounds());
  const bool inside = viewport.Contains(drag.position);
  tab_reorder_preview_->SetVisible(true);
  split_drag_icon_->SetVisible(false);
  split_row_preview_->SetVisible(false);
  tab_reorder_layer_->SetVisible(true);
  auto preview = drag.preview_bounds;
  if (drag.placement) {
    auto tabs_zone = TabsDropBounds(viewport);
    if (!tabs_zone.IsEmpty()) {
      tab_reorder_tabs_zone_->SetBoundsRect(tabs_zone);
    }
    tab_reorder_tabs_zone_->SetVisible(inside && !tabs_zone.IsEmpty());
    const auto target = ResolvePlacementDrop(drag.position);
    if (!target && split_drop_ && split_drop_->sidebar) {
      tab_reorder_slot_->SetVisible(false);
      tab_reorder_line_->SetVisible(true);
      LayoutTabReorderLine(split_drop_->row);
      preview.Offset(drag.position - drag.start);
      tab_reorder_preview_->SetBoundsRect(preview);
      return;
    }
    const auto slot = target ? target->essential_slot : std::nullopt;
    const auto* source =
        slot && drag.placement->kind == PlacementKind::kEssential
            ? FindPlacementItem(drag.placement->id)
            : nullptr;
    essentials_->SetPreview(
        slot, source ? std::optional(EssentialIndex(*source)) : std::nullopt);
    auto rect = slot     ? ConvertRectToTarget(essentials_, this,
                                               essentials_->PreviewBounds())
                : target ? target->cue
                         : gfx::Rect();
    const bool outlined = rect.height() > 2;
    auto* cue = outlined ? tab_reorder_slot_.get() : tab_reorder_line_.get();
    auto* other = outlined ? tab_reorder_line_.get() : tab_reorder_slot_.get();
    other->SetVisible(false);
    cue->SetVisible(target.has_value());
    if (target) {
      rect.Intersect(viewport);
      if (outlined)
        cue->SetBoundsRect(rect);
      else
        LayoutTabReorderLine(rect);
    }
    if (!target || outlined) {
      drag_line_motion_.Stop();
      drag_line_width_ = 0;
    }
    const auto tile_size = slot ? std::optional(rect.size()) : std::nullopt;
    if (drag_tile_size_ != tile_size) {
      drag_size_start_ = tab_reorder_preview_->GetVisible() &&
                                 !tab_reorder_preview_->bounds().IsEmpty()
                             ? tab_reorder_preview_->size()
                             : preview.size();
      drag_tile_size_ = tile_size;
      drag_size_ease_out_ = drag_size_ease_out_ && !slot;
      if (gfx::Animation::ShouldRenderRichAnimation())
        drag_size_motion_.Start(
            base::Milliseconds(drag_size_ease_out_ ? 160 : 420));
      else
        drag_size_motion_.Stop();
    }
    const auto target_size = drag_tile_size_.value_or(preview.size());
    const auto size = gfx::Tween::SizeValueBetween(
        drag_size_ease_out_
            ? gfx::Tween::CalculateValue(gfx::Tween::EASE_OUT,
                                         drag_size_motion_.progress())
            : drag_size_motion_.spring(0.24, 0.88),
        drag_size_start_, target_size);
    const auto grab = drag.start - preview.origin();
    const auto scale_offset = [](int offset, int original, int current) {
      return static_cast<int>(std::lround(static_cast<double>(offset) *
                                          current / std::max(1, original)));
    };
    // Preserve the grab point across the sidebar and page as the card resizes.
    preview =
        gfx::Rect(drag.position.x() -
                      scale_offset(grab.x(), preview.width(), size.width()),
                  drag.position.y() -
                      scale_offset(grab.y(), preview.height(), size.height()),
                  size.width(), size.height());
    tab_reorder_preview_->SetBoundsRect(preview);
    return;
  }
  tab_reorder_slot_->SetVisible(false);
  tab_reorder_tabs_zone_->SetVisible(false);
  preview.Offset(drag.position - drag.start);
  tab_reorder_preview_->SetBoundsRect(preview);
  const auto target = ResolveTabDrop(drag.position);
  const auto detach = split_drop_ && split_drop_->sidebar;
  tab_reorder_line_->SetVisible(target.has_value() || detach);
  if (detach) {
    LayoutTabReorderLine(split_drop_->row);
  } else if (target) {
    const auto& rect = target->bounds;
    LayoutTabReorderLine({rect.x(),
                          (target->after ? rect.bottom() : rect.y()) - 1,
                          rect.width(), 2});
  } else {
    drag_line_motion_.Stop();
    drag_line_width_ = 0;
  }
}

void Surface::LayoutTabReorderLine(gfx::Rect bounds) {
  if (drag_line_width_ != bounds.width()) {
    drag_line_start_ = drag_line_width_ ? tab_reorder_line_->width() : 0;
    drag_line_width_ = bounds.width();
    if (gfx::Animation::ShouldRenderRichAnimation())
      drag_line_motion_.Start(base::Milliseconds(360));
    else
      drag_line_motion_.Stop();
  }
  const int width = std::lround(std::lerp(drag_line_start_, drag_line_width_,
                                          drag_line_motion_.spring(0.22, 0.9)));
  bounds.set_x(bounds.right() - width);
  bounds.set_width(width);
  tab_reorder_line_->SetBoundsRect(bounds);
}

bool Surface::CancelTabReorder() {
  const bool pane_drag = tab_reorder_drag_ && tab_reorder_drag_->from_pane;
  ClearSplitDrop();
  if (auto* ghost = tab_drag_ghost_.view()) {
    ghost->layer()->SetOpacity(1.f);
    if (tab_drag_ghost_layer_)
      ghost->DestroyLayer();
    tab_drag_ghost_.SetView(nullptr);
  }
  if (!tab_reorder_drag_)
    return false;
  tab_reorder_drag_.reset();
  for (auto& pane : panes_)
    pane.web->SetVisible(true);
  if (pane_drag && page_ && GetWidget()->IsActive() && !HasModalOverlay())
    page_->RequestFocus();
  split_placeholder_->SetVisible(false);
  UpdateSplitControls();
  InvalidateLayout();
  drag_tile_size_.reset();
  drag_size_ease_out_ = false;
  drag_line_width_ = 0;
  drag_size_motion_.Stop();
  drag_line_motion_.Stop();
  essentials_->SetPreview(std::nullopt);
  tab_reorder_layer_->SetVisible(false);
  tab_reorder_tabs_zone_->SetVisible(false);
  return true;
}

void Surface::DropTabReorder(gfx::Point point) {
  if (tab_reorder_drag_) {
    tab_reorder_drag_->position = point;
    UpdateSplitDrop(point);
    if (!tab_reorder_drag_)
      return;
    if (split_drop_) {
      auto intent = split_drop_->intent;
      const bool valid = window_->ValidateRegularSplitDrop(intent);
      CancelTabReorder();
      if (valid)
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE,
            base::BindOnce(&Surface::CommitSplitDrop,
                           weak_factory_.GetWeakPtr(), std::move(intent)));
      return;
    }
    if (tab_reorder_drag_->from_pane && GetLocalBounds().Contains(point)) {
      CancelTabReorder();
      return;
    }
  }
  if (tab_reorder_drag_ && !GetLocalBounds().Contains(point)) {
    auto drag = *tab_reorder_drag_;
    const bool detach = CanInteractWithReorder() &&
                        window_->CanShowTabInNewWindow(drag.source.get());
    CancelTabReorder();
    if (detach) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(
              [](base::WeakPtr<Surface> surface, TabReorderDrag drag) {
                if (surface && surface->CanInteractWithReorder() &&
                    surface->tab_reorder_space_ == drag.space_id &&
                    drag.source &&
                    drag.document.AsRenderFrameHostIfValid() ==
                        drag.source->GetPrimaryMainFrame()) {
                  surface->window_->ShowTabInNewWindow(drag.source.get());
                }
              },
              weak_factory_.GetWeakPtr(), std::move(drag)));
    }
    return;
  }
  if (tab_reorder_drag_ && tab_reorder_drag_->placement) {
    tab_reorder_drag_->candidate.reset();
    tab_reorder_drag_->can_drop_in_tabs.reset();
    auto target = ResolvePlacementDrop(point);
    auto source = std::move(*tab_reorder_drag_->placement);
    CancelTabReorder();
    if (target) {
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE,
          base::BindOnce(&Surface::CommitPlacement, weak_factory_.GetWeakPtr(),
                         std::move(source), std::move(*target), false));
    }
    return;
  }
  const auto target = ResolveTabDrop(point);
  auto drag = std::move(tab_reorder_drag_);
  CancelTabReorder();
  if (drag && target) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(&Surface::CommitTabReorder, weak_factory_.GetWeakPtr(),
                       std::move(drag->space_id), drag->source, *target,
                       false));
  }
}

void Surface::CommitPlacement(PlacementSource source,
                              PlacementDrop target,
                              bool restore_focus) {
  std::u16string error;
  if (!ApplyPlacement(source, target, true, &error)) {
    if (!error.empty())
      SetSidebarStatus(error);
    return;
  }
  if (restore_focus) {
    const auto* current = FindPlacementItem(source.id);
    if (current && current->button && current->button->IsDrawn())
      current->button->RequestFocus();
  }
  InvalidateLayout();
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
  if (source == pins_header_ || source == pins_heading_) {
    if (selected_space_)
      ShowSpaceMenu(source, spaces_[*selected_space_].id, point, source_type);
    return;
  }
  for (size_t i = 0; i < space_buttons_->children().size(); ++i) {
    if (space_buttons_->children()[i].get() == source && i < spaces_.size()) {
      ShowSpaceMenu(source, spaces_[i].id, point, source_type);
      return;
    }
  }
  if (auto row = media_clipboard_rows_.find(source);
      row != media_clipboard_rows_.end()) {
    if (!download_library_open_ || !IsMediaSection() || HasModalOverlay() ||
        !GetWidget()->IsActive() ||
        (media_clipboard_menu_runner_ &&
         media_clipboard_menu_runner_->IsRunning()))
      return;
    const auto entry = std::ranges::find(media_clipboard_, row->second,
                                         &MediaClipboardEntry::id);
    if (entry == media_clipboard_.end() ||
        entry->expires <= base::TimeTicks::Now())
      return;
    media_clipboard_menu_runner_.reset();
    media_clipboard_menu_target_ = entry->id;
    source->RequestFocus();
    media_clipboard_menu_.Clear();
    media_clipboard_menu_.AddItem(
        kMenuClipboardAction,
        entry->text.empty() ? u"Preview" : u"Paste into Page");
    media_clipboard_menu_.AddItem(kMenuClipboardRemove, u"Remove from History");
    media_clipboard_menu_runner_ = std::make_unique<views::MenuRunner>(
        &media_clipboard_menu_, views::MenuRunner::CONTEXT_MENU);
    media_clipboard_menu_runner_->RunMenuAt(
        GetWidget(), nullptr, gfx::Rect(point, gfx::Size(1, 1)),
        views::MenuAnchorPosition::kTopLeft, source_type);
    return;
  }
  if (!GetWidget()->IsActive() || !store_.sidebar_visible() ||
      HasModalOverlay() ||
      (app_menu_runner_ && app_menu_runner_->IsRunning()) ||
      (tab_reorder_menu_runner_ && tab_reorder_menu_runner_->IsRunning())) {
    return;
  }
  const auto row = std::ranges::find_if(tab_rows_, [source](const auto& row) {
    return std::ranges::any_of(row.segments, [source](const auto& segment) {
      return segment.select.get() == source;
    });
  });
  const auto placement = std::ranges::find_if(
      placement_items_,
      [source](const auto& item) { return item.button.get() == source; });
  placement_menu_source_ = placement == placement_items_.end()
                               ? std::nullopt
                               : CapturePlacement(*placement);
  if (row == tab_rows_.end() && !placement_menu_source_)
    return;
  const bool has_row = row != tab_rows_.end();
  const bool reorder =
      has_row && CanInteractWithReorder() && ReorderRow(row->anchor.get());
  const bool placement_reorder =
      placement_menu_source_ &&
      placement_menu_source_->kind != PlacementKind::kFolderTab;
  auto target = CurrentPageActionTarget();
  if (!has_row || !target || target->page.get() != row->anchor.get() ||
      !window_->CanShowTabInNewWindow(target->page.get())) {
    target.reset();
  }
  auto* page =
      has_row ? std::ranges::find_if(row->segments,
                                     [source](const auto& segment) {
                                       return segment.select.get() == source;
                                     })
                    ->page.get()
              : nullptr;
  const auto pin_placement =
      has_row ? row->segments.front().pin_placement : std::nullopt;
  const bool can_change_pin =
      pin_placement && window_->CanChangeSidebarPin(page);
  if (!reorder && !target && !can_change_pin && !placement_menu_source_ &&
      !(page && window_->SupportsRegularSplitActions()))
    return;

  CancelTabReorder();
  ++tab_context_menu_generation_;
  tab_reorder_menu_source_ = has_row ? row->anchor : nullptr;
  tab_reorder_menu_space_ = tab_reorder_space_;
  tab_window_menu_target_ = std::move(target);
  tab_edit_menu_target_.reset();
  tab_pin_previous_focus_.SetView(nullptr);
  tab_reorder_menu_runner_.reset();
  tab_reorder_menu_.Clear();
  menu_destinations_.clear();
  AddSplitMenu(tab_reorder_menu_, page);
  if (reorder || placement_reorder) {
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
    if (reorder || placement_reorder || tab_window_menu_target_)
      tab_reorder_menu_.AddSeparator(ui::NORMAL_SEPARATOR);
    tab_reorder_menu_.AddItem(pin ? kMenuPinTab : kMenuRemovePin,
                              pin ? u"Pin" : u"Remove Pin");
    if (tab_edit_menu_target_->rename_navigation_id)
      tab_reorder_menu_.AddItem(kMenuRenameTab, u"Rename…");
  }
  if (placement_menu_source_) {
    const auto kind = placement_menu_source_->kind;
    if (kind != PlacementKind::kEssential) {
      tab_reorder_menu_.AddItem(kMenuAddToEssentials, u"Add to Essentials");
    }
    if (kind != PlacementKind::kPin &&
        (kind != PlacementKind::kTab || !can_change_pin)) {
      tab_reorder_menu_.AddItem(kMenuMoveToPins, kind == PlacementKind::kTab
                                                     ? u"Pin"
                                                     : u"Move to Pins");
    }
    if (kind != PlacementKind::kTab && !can_change_pin)
      tab_reorder_menu_.AddItem(kMenuMoveToTabs, u"Remove Pin");
  }
  tab_reorder_menu_runner_ = std::make_unique<views::MenuRunner>(
      &tab_reorder_menu_, views::MenuRunner::CONTEXT_MENU);
  tab_reorder_menu_runner_->RunMenuAt(
      GetWidget(), nullptr, gfx::Rect(point, gfx::Size(1, 1)),
      views::MenuAnchorPosition::kTopLeft, source_type);
}

std::optional<Surface::PlacementDrop> Surface::PlacementMenuDrop(
    int command) const {
  if (!placement_menu_source_ ||
      placement_menu_source_->space != sidebar_space_)
    return std::nullopt;
  switch (command) {
    case kMenuMoveTabUp:
    case kMenuMoveTabDown: {
      const auto kind = placement_menu_source_->kind;
      if (kind == PlacementKind::kFolderTab)
        break;
      const bool after = command == kMenuMoveTabDown;
      const PlacementItem* neighbor = nullptr;
      bool found = false;
      for (const auto& item : placement_items_) {
        if (item.kind != kind)
          continue;
        if (item.id == placement_menu_source_->id) {
          found = true;
          if (!after)
            break;
        } else if (after ? found : !found) {
          neighbor = &item;
          if (after)
            break;
        }
      }
      if (found && neighbor) {
        const auto placement =
            kind == PlacementKind::kEssential ? SidebarTabPlacement::kEssentials
            : kind == PlacementKind::kPin     ? SidebarTabPlacement::kPins
                                              : SidebarTabPlacement::kTabs;
        return PlacementDrop{placement, neighbor->id, neighbor->profile, kind,
                             after};
      }
      break;
    }
    case kMenuAddToEssentials:
      if (placement_menu_source_->kind != PlacementKind::kEssential &&
          essentials_->children().size() < kEssentialGridCapacity) {
        return PlacementDrop{SidebarTabPlacement::kEssentials};
      }
      break;
    case kMenuMoveToPins:
    case kMenuPinTab:
      if (placement_menu_source_->kind != PlacementKind::kPin)
        return PlacementDrop{SidebarTabPlacement::kPins};
      break;
    case kMenuMoveToTabs:
    case kMenuRemovePin:
      if (placement_menu_source_->kind != PlacementKind::kTab)
        return PlacementDrop{SidebarTabPlacement::kTabs};
      break;
  }
  return std::nullopt;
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
  new_tab_button_->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
  edit_space_button_->SetBgColorOverrideDeprecated(idle);
  if (theme_changed) {
    SetSidebarForeground(empty_, ui::kColorSysOnSurfaceVariant);
    SetSidebarForeground(new_tab_button_, ui::kColorSysOnSurfaceVariant);
    SetSidebarForeground(edit_space_button_, ui::kColorSysOnSurface);
  }
  const auto* active = window_->active();
  for (const auto& row : tab_rows_) {
    int selected_segment = -1;
    for (size_t index = 0; index < row.segments.size(); ++index) {
      const auto& segment = row.segments[index];
      if (active && segment.page.get() == active)
        selected_segment = static_cast<int>(index);
      segment.select->SetStyle(ui::ButtonStyle::kText);
      segment.select->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
      if (segment.pin_return)
        segment.pin_return->SetBgColorOverrideDeprecated(SK_ColorTRANSPARENT);
      if (theme_changed) {
        SetSidebarForeground(segment.select, ui::kColorSysOnSurface);
        SetSidebarForeground(segment.close, ui::kColorSysOnSurfaceVariant);
        if (segment.pin_return)
          SetSidebarForeground(segment.pin_return, ui::kColorSysOnSurface);
      }
    }
    if (row.full_width)
      row.full_width->SetSelected(selected_segment >= 0);
    else
      static_cast<SidebarRowView*>(row.row.get())
          ->SetSplitSelection(selected_segment);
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
  SetSharedButtonIcon(button, title,
                      collapsed ? "chevron.right" : "chevron.down");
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
              surface->sidebar_disclosure_positions_.clear();
              if (gfx::Animation::ShouldRenderRichAnimation()) {
                for (const auto& row : surface->rows_->children()) {
                  if (!row->GetVisible())
                    continue;
                  auto tracker = std::make_unique<views::ViewTracker>();
                  tracker->SetView(row);
                  surface->sidebar_disclosure_positions_.emplace_back(
                      std::move(tracker), row->bounds());
                }
              }
              surface->window_->ToggleSidebarDisclosure(space, folder);
            }
          },
          weak_factory_.GetWeakPtr(), space_id, folder_id));
}

void Surface::AnimateSidebarDisclosure() {
  auto positions = std::exchange(sidebar_disclosure_positions_, {});
  for (const auto& [tracker, previous] : positions) {
    auto* row = tracker->view();
    if (!row || !row->GetVisible() || previous.y() == row->y())
      continue;
    if (!row->layer())
      row->SetPaintToLayer();
    auto* layer = row->layer();
    layer->SetFillsBoundsOpaquely(false);
    layer->GetAnimator()->AbortAllAnimations();
    layer->SetTransform(
        gfx::Transform::MakeTranslation(0, previous.y() - row->y()));
    views::AnimationBuilder()
        .Once()
        .SetDuration(kSidebarDisclosureMotion)
        .SetTransform(layer, gfx::Transform(), gfx::Tween::EASE_IN_OUT);
  }
}

void Surface::UpdateEssentials(const std::vector<EssentialTab>& essentials) {
  if (!std::ranges::equal(essential_pages_, essentials,
                          [](const auto& page, const auto& essential) {
                            return page.get() == essential.page.get();
                          })) {
    CancelTabReorder();
    essentials_->ResetMotion();
    essentials_->RemoveAllChildViews();
    essential_pages_.clear();
    for (const auto& essential : essentials) {
      auto* tile = essentials_->AddChildView(std::make_unique<SidebarTabButton>(
          *this,
          base::BindRepeating(&Desktop::SelectSidebarPage,
                              base::Unretained(&*window_), essential.page)));
      tile->SetFocusBehavior(FocusBehavior::ALWAYS);
      const bool overflow = essential_pages_.size() >= kEssentialGridCapacity;
      tile->SetCustomPadding(overflow ? gfx::Insets::VH(0, 8) : gfx::Insets());
      tile->SetCornerRadius(12);
      tile->SetStyle(ui::ButtonStyle::kText);
      if (overflow) {
        tile->SetHorizontalAlignment(gfx::ALIGN_LEFT);
        tile->SetElideBehavior(gfx::ELIDE_TAIL);
      }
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
        static_cast<SidebarTabButton*>(essentials_->children()[index].get());
    const bool selected =
        essential.page && essential.page.get() == window_->active();
    const std::u16string title =
        essential.title.empty() ? u"New Tab" : essential.title;
    tile->SetBgColorIdOverride(selected ? ui::kColorSysTonalContainer
                                        : ui::kColorSysSurfaceVariant);
    auto favicon = window_->SidebarFavicon(essential.id, essential.page.get());
    const auto& icon =
        essential.icon.empty() ? favicon.custom_icon : essential.icon;
    const bool overflow = index >= kEssentialGridCapacity;
    const bool custom_icon = !icon.empty();
    const auto text =
        overflow ? (custom_icon ? icon + u"  " + title : title) : icon;
    if (tile->GetText() != text)
      tile->SetText(text);
    tile->SetFavicon(std::move(favicon),
                     overflow ? kTabFaviconSize : kEssentialIconSize,
                     custom_icon);
    const auto label =
        essential.page ? title
                       : UnavailableTabLabel(title, essential.in_other_window);
    tile->SetEnabled(!!essential.page);
    tile->SetTooltipText(label);
    tile->GetViewAccessibility().SetName(label);
    tile->GetViewAccessibility().SetIsSelected(selected);
    const bool placement =
        placement_available_ && essential.page && !essential.profile_id.empty();
    tile->SetReorderAvailable(placement);
    tile->set_context_menu_controller(placement ? this : nullptr);
    if (placement) {
      placement_items_.push_back({essential.id, essential.profile_id,
                                  PlacementKind::kEssential, essential.page,
                                  tile, tile});
    }
  }
}

Surface::SidebarRow Surface::CreateSidebarRow(
    content::WebContents* anchor,
    const std::vector<raw_ptr<content::WebContents>>& pages,
    bool folder_tab) {
  constexpr int kSegmentInset = 4;
  constexpr int kSegmentCloseSize = 22;
  const bool group = pages.size() > 1;
  auto* row = rows_->AddChildView(std::make_unique<SidebarRowView>());
  SidebarRowView* full_width = group ? nullptr : row;
  auto* layout = row->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kHorizontal,
      group ? gfx::Insets(kSegmentInset)
            : gfx::Insets::TLBR(0, folder_tab ? kFolderTabIndent : 0, 0, 0),
      group ? kSegmentInset : 2));
  layout->set_cross_axis_alignment(
      group ? views::BoxLayout::CrossAxisAlignment::kStretch
            : views::BoxLayout::CrossAxisAlignment::kCenter);
  if (group) {
    row->SetSplitSelection(-1);
    row->GetViewAccessibility().SetRole(ax::mojom::Role::kGroup);
    row->GetViewAccessibility().SetName(u"Split view");
  }
  row->SetPreferredSize(gfx::Size(1, appearance::kTabRowHeight));
  SidebarRow result{anchor->GetWeakPtr(), row, {}, folder_tab, full_width};
  for (auto page : pages) {
    views::View* parent = row;
    auto* segment_layout = layout;
    if (group) {
      parent = row->AddChildView(std::make_unique<views::View>());
      parent->SetPreferredSize(
          gfx::Size(1, appearance::kTabRowHeight - 2 * kSegmentInset));
      layout->SetFlexForView(parent, 1, false);
      segment_layout =
          parent->SetLayoutManager(std::make_unique<views::BoxLayout>(
              views::BoxLayout::Orientation::kHorizontal,
              gfx::Insets::TLBR(0, 0, 0, 2)));
      segment_layout->set_cross_axis_alignment(
          views::BoxLayout::CrossAxisAlignment::kCenter);
    }
    views::MdTextButton* pin_return = nullptr;
    if (!group) {
      pin_return =
          parent->AddChildView(std::make_unique<views::MdTextButton>());
      pin_return->SetCustomPadding(gfx::Insets());
      pin_return->SetPreferredSize(gfx::Size(kPinIconWidth, kPinIconWidth));
      pin_return->SetCornerRadius(appearance::kTabRowCornerRadius);
      pin_return->SetFocusBehavior(FocusBehavior::ALWAYS);
      pin_return->SetVisible(false);
      ConfigureSidebarButton(pin_return, ui::kColorSysOnSurface);
      views::InkDrop::Get(pin_return)
          ->SetMode(views::InkDropHost::InkDropMode::OFF);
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
    views::InkDrop::Get(select)->SetMode(views::InkDropHost::InkDropMode::OFF);
    if (group)
      select->SetSplitAppearance();
    segment_layout->SetFlexForView(select, 1, false);
    auto* close = parent->AddChildView(std::make_unique<SidebarCloseButton>(
        row,
        base::BindRepeating(&Desktop::CloseSidebarPage,
                            base::Unretained(&*window_), page->GetWeakPtr())));
    close->SetCustomPadding(gfx::Insets());
    const int close_size = group ? 21 : kSegmentCloseSize;
    close->SetPreferredSize(gfx::Size(close_size, close_size));
    if (group) {
      close->SetMinSize(gfx::Size());
      close->SetCornerRadius(6);
      views::InkDrop::Get(close)->SetMode(views::InkDropHost::InkDropMode::ON);
      views::InkDrop::Get(close)->SetBaseColorCallback(base::BindRepeating(
          [](views::View* view) {
            return view->GetColorProvider()->GetColor(ui::kColorSysOnSurface);
          },
          base::Unretained(close)));
      views::InkDrop::Get(close)->SetHighlightOpacity(.08f);
    }
    SetSidebarForeground(close, ui::kColorSysOnSurfaceVariant);
    close->InstallHoverReveal();
    result.segments.push_back({page->GetWeakPtr(), select, close, pin_return});
  }
  return result;
}

void Surface::LayoutTitleBar(int width, int left_sidebar_width) {
  constexpr int inset = 6;
  constexpr int gap = 8;
  const int edge_inset = std::min(inset, width / 2);
  const int button_width =
      std::min(kTitleButtonWidth, (width - 2 * edge_inset) / 10);
  const int y = (kTitleHeight - button_width) / 2;
  const int logo_width = std::min(kTitleLogoSize, 2 * button_width);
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
  app_menu_->SetBounds(edge_inset, (kTitleHeight - logo_width) / 2, logo_width,
                       logo_width);
  toggle_sidebar_->SetBounds(edge_inset + logo_width, y, button_width,
                             button_width);
  back_->SetBounds(navigation, y, button_width, button_width);
  forward_->SetBounds(navigation + button_width, y, button_width, button_width);
  reload_->SetBounds(navigation + 2 * button_width, y, button_width,
                     button_width);
  address_->SetBounds(address_x, kAddressY, address_width,
                      appearance::kAddressHeight);
  page_actions_button_->SetBounds(address_x + address_width + actions_gap,
                                  (kTitleHeight - actions_width) / 2,
                                  actions_width, actions_width);
  minimize_->SetBounds(caption, y, button_width, button_width);
  maximize_->SetBounds(caption + button_width, y, button_width, button_width);
  close_->SetBounds(caption + 2 * button_width, y, button_width, button_width);
  const bool maximized = GetWidget() && GetWidget()->IsMaximized();
  const auto* maximize_label = maximized ? u"Restore Window" : u"Maximize";
  SetSharedButtonText(maximize_, maximized ? u"❐" : u"□");
  maximize_->GetViewAccessibility().SetName(maximize_label);
  maximize_->SetTooltipText(maximize_label);
  SetSharedButtonIcon(
      toggle_sidebar_, u"",
      store_.sidebar_position() == desktop::SidebarPosition::kLeft
          ? "sidebar.left"
          : "sidebar.right");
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
  DisableSubpixelRendering(*sidebar_);
  if (download_library_open_ || download_library_motion_.running())
    DisableSubpixelRendering(*download_library_);
  if (media_preview_shown_ || media_preview_motion_.running())
    DisableSubpixelRendering(*media_preview_card_);
  const gfx::Rect bounds = GetLocalBounds();
  const bool docked = store_.sidebar_visible();
  if (sidebar_docked_ != docked) {
    sidebar_dock_start_ = SidebarDockAmount();
    const bool animate = sidebar_docked_.has_value() &&
                         gfx::Animation::ShouldRenderRichAnimation();
    sidebar_docked_ = docked;
    if (animate)
      sidebar_dock_motion_.Start(kSidebarDockMotion);
    else
      sidebar_dock_motion_.Stop();
  }
  const bool left =
      store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  const int sidebar_base_width = SidebarWidth();
  const int full_dock_width =
      sidebar_base_width + appearance::kSidebarDividerWidth;
  const int dock_width = std::lround(full_dock_width * SidebarDockAmount());
  const bool sliding_dock = sidebar_dock_motion_.running();
  const int sidebar_width =
      docked || sliding_dock ? full_dock_width : sidebar_base_width;
  const int exposed_width =
      sliding_dock || docked
          ? dock_width
          : std::lround(sidebar_width * SidebarRevealAmount());
  const double media_amount = MediaPanelAmount();
  const int media_footprint = MediaPanelFootprint(bounds.width());
  const int page_start = std::lround(
      std::lerp(left ? dock_width : 0, media_footprint, media_amount));
  const int page_end = std::lround(std::lerp(
      bounds.width() - (left ? 0 : dock_width), bounds.width(), media_amount));
  const int page_right = std::min(page_end, bounds.right() - kPageEdgeGap);
  const int page_width = std::max(0, page_right - page_start);
  const int body_height = std::max(0, bounds.height() - kTitleHeight);
  browsing_->SetBoundsRect(bounds);
  UpdateBackgroundBlur();
  toolbar_->SetBounds(0, 0, bounds.width(), kTitleHeight);
  LayoutTitleBar(bounds.width(), page_start);
  sidebar_->SetBounds(
      left ? exposed_width - sidebar_width : bounds.width() - exposed_width,
      kTitleHeight, sidebar_width, body_height);
  const bool media_visible = media_panel_target_ || media_amount > 0;
  sidebar_->SetVisible(!media_visible &&
                       (docked || store_.sidebar_revealed() || sliding_dock ||
                        sidebar_reveal_motion_.running()));
  sidebar_->SetCanProcessEventsWithinSubtree(docked ||
                                             store_.sidebar_revealed());
  sidebar_->GetViewAccessibility().SetIsInvisible(!docked &&
                                                  !store_.sidebar_revealed());
  divider_->SetVisible(docked && !sliding_dock && !media_visible);
  divider_->SetBounds(
      left ? sidebar_base_width : bounds.width() - full_dock_width,
      kTitleHeight, appearance::kSidebarDividerWidth, body_height);
  const int controls = std::max(0, sidebar_width - 2 * kSidebarInset);
  const int footer_height = kSidebarFooterButtonSize + kSidebarInset;
  const int footer_y = std::max(0, body_height - footer_height);
  const int available = std::max(0, controls - 2 * kSidebarFooterButtonSize);
  const int spaces_width = space_buttons_->GetPreferredSize().width();
  const bool show_spaces = !window_->IsDetachedWindow() && !spaces_.empty() &&
                           spaces_width <= available;
  space_buttons_->SetVisible(show_spaces);
  space_picker_->SetVisible(!window_->IsDetachedWindow() && !spaces_.empty() &&
                            !show_spaces);
  new_menu_button_->SetVisible(!window_->IsDetachedWindow());
  const int picker_width = std::min(available, kSidebarFooterButtonSize);
  space_buttons_->SetBounds((sidebar_width - spaces_width) / 2, footer_y,
                            spaces_width, kSidebarFooterButtonSize);
  downloads_button_->SetBounds(kSidebarInset, footer_y,
                               kSidebarFooterButtonSize,
                               kSidebarFooterButtonSize);
  space_picker_->SetBounds((sidebar_width - picker_width) / 2, footer_y,
                           picker_width, picker_width);
  new_menu_button_->SetBounds(
      sidebar_width - kSidebarInset - kSidebarFooterButtonSize, footer_y,
      kSidebarFooterButtonSize, kSidebarFooterButtonSize);
  const int status_height =
      sidebar_status_->GetVisible()
          ? sidebar_status_->GetHeightForWidth(controls) + 6
          : 0;
  sidebar_status_->SetBounds(kSidebarInset,
                             std::max(0, footer_y - status_height), controls,
                             status_height);
  scroll_->SetBounds(kSidebarInset, 0, controls,
                     std::max(0, footer_y - kSidebarInset - status_height));
  const gfx::Rect board(page_start, kTitleHeight, page_width,
                        std::max(0, body_height - kPageEdgeGap));
  if (board != split_board_) {
    CancelSplitResize();
    CancelTabReorder();
    split_motion_.Stop();
    split_board_ = board;
  }
  const auto sizing = split_resize_ ? split_resize_->sizing : split_sizing_;
  auto frames = split_layout_
                    ? ResizedSplitFrames(board, *split_layout_, sizing)
                    : std::vector<gfx::Rect>{board};
  if (split_motion_.running() && !split_resize_) {
    const double progress = gfx::Tween::CalculateValue(
        gfx::Tween::EASE_OUT, split_motion_.progress());
    for (size_t index = 0; index < frames.size(); ++index)
      frames[index] = gfx::Tween::RectValueBetween(
          progress, split_start_frames_[index], frames[index]);
  }
  const bool board_preview = split_drop_ && !split_drop_->sidebar;
  const bool adding_preview = command_open_ && split_command_;
  auto preview_frames = frames;
  if (board_preview) {
    const auto& plan = split_drop_->plan;
    preview_frames = ResizedSplitFrames(
        board, plan.layout,
        plan.sizing.value_or(SplitSizing::Defaults(plan.layout)));
    for (size_t index = 0; index < frames.size(); ++index) {
      const auto id = window_->SidebarPageTabID(panes_[index].page.get());
      const auto slot = std::ranges::find(plan.panes, id);
      if (slot != plan.panes.end())
        frames[index] = preview_frames[slot - plan.panes.begin()];
    }
  } else if (adding_preview && frames.size() < kSplitLimit) {
    const auto next = frames.size() == 1   ? SplitLayout::kSideBySide
                      : frames.size() == 2 ? SplitLayout::kColumns
                                           : SplitLayout::kGrid;
    preview_frames =
        ResizedSplitFrames(board, next, SplitSizing::Defaults(next));
    std::copy_n(preview_frames.begin(), frames.size(), frames.begin());
  }
  if (split_drop_motion_.running()) {
    const double progress = gfx::Tween::CalculateValue(
        gfx::Tween::EASE_OUT, split_drop_motion_.progress());
    for (size_t index = 0; index < frames.size(); ++index)
      frames[index] = gfx::Tween::RectValueBetween(
          progress, split_start_frames_[index], frames[index]);
  }
  std::array<bool, 6> visible_handles{};
  if (split_layout_ && !HasModalOverlay() && !tab_reorder_drag_ &&
      !split_motion_.running()) {
    for (const auto& divider : SplitDividers(board, *split_layout_, sizing)) {
      auto* handle = split_handles_[static_cast<size_t>(divider.id)].get();
      handle->SetBoundsRect(divider.frame);
      handle->Configure(divider.horizontal, sizing.*divider.fraction);
      visible_handles[static_cast<size_t>(divider.id)] = true;
    }
  }
  for (size_t index = 0; index < split_handles_.size(); ++index)
    split_handles_[index]->SetVisible(visible_handles[index]);
  for (size_t index = 0; index < frames.size(); ++index) {
    auto& pane = panes_[index];
    pane.frame->SetBoundsRect(frames[index]);
    auto local = pane.frame->GetLocalBounds();
    if (split_layout_)
      local.Inset(gfx::Insets(kSplitOutline));
    pane.web->SetBoundsRect(local);
    pane.controls->SetBounds(local.CenterPoint().x() - 36, local.y() + 6, 73,
                             25);
  }
  if (board_preview || adding_preview ||
      (tab_reorder_drag_ && tab_reorder_drag_->from_pane)) {
    auto placeholder = board_preview    ? preview_frames[split_drop_->plan.slot]
                       : adding_preview ? preview_frames.back()
                                        : gfx::Rect();
    if (!board_preview && !adding_preview) {
      for (const auto& pane : panes_)
        if (pane.page.get() == tab_reorder_drag_->source.get())
          placeholder = pane.frame->bounds();
    }
    if (split_drop_motion_.running())
      placeholder = gfx::Tween::RectValueBetween(
          gfx::Tween::CalculateValue(gfx::Tween::EASE_OUT,
                                     split_drop_motion_.progress()),
          split_placeholder_start_, placeholder);
    split_placeholder_->SetBoundsRect(placeholder);
    std::u16string title = adding_preview ? u"Add a Tab" : u"Drop Tab Here";
    if (board_preview && split_drop_->plan.layout == SplitLayout::kSideBySide)
      title = split_drop_->plan.slot == 0 ? u"Drop Tab on Left"
                                          : u"Drop Tab on Right";
    if (board_preview && split_drop_->plan.layout == SplitLayout::kStacked)
      title =
          split_drop_->plan.slot == 0 ? u"Drop Tab Above" : u"Drop Tab Below";
    split_placeholder_->SetTitle(title, !adding_preview);
    split_placeholder_->SetVisible(!placeholder.IsEmpty());
  } else {
    split_placeholder_->SetVisible(false);
  }
  UpdateSplitControls();
  const int empty_width = std::min(360, board.width());
  const int empty_height = empty_state_->GetHeightForWidth(empty_width);
  empty_state_->SetBounds(board.CenterPoint().x() - empty_width / 2,
                          board.CenterPoint().y() - empty_height / 2,
                          empty_width, empty_height);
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
  const int peek_height =
      std::min(footer_y, download_peek_->GetHeightForWidth(controls));
  const int peek_top = footer_y - peek_height;
  constexpr int kPeekFadeInset = 30;
  const int backdrop_top = std::max(0, peek_top - kPeekFadeInset);
  download_peek_backdrop_->SetBounds(0, backdrop_top, sidebar_width,
                                     body_height - backdrop_top);
  download_peek_->SetBounds(kSidebarInset, peek_top, controls, peek_height);
  const double library_amount =
      std::lerp(download_library_start_, download_library_open_ ? 1.0 : 0.0,
                SidebarSlideCurve(download_library_motion_.progress()));
  const int media_width = std::max(0, media_footprint - kMediaDividerWidth);
  const bool media_only_width =
      IsMediaSection() &&
      (!download_library_open_ ||
       (opens_directly_to_media_ && download_library_motion_.running()));
  const double library_width =
      media_only_width ? media_width
                       : std::lerp(bounds.width(), media_width, media_amount);
  download_library_->SetBounds(0, kTitleHeight,
                               std::lround(library_width * library_amount),
                               body_height);
  const int content_width =
      std::max(0, download_library_->width() - kLibraryRailWidth);
  const int detail_width = IsDownloadsSection() ? content_width / 2
                           : library_section_ == LibrarySection::kArchive
                               ? content_width / 3
                               : 0;
  download_rail_->SetBounds(0, 0, kLibraryRailWidth, body_height);
  spaces_manager_->SetBounds(kLibraryRailWidth, 0, content_width, body_height);
  download_body_->SetBounds(kLibraryRailWidth, 0, content_width - detail_width,
                            body_height);
  download_detail_->SetBounds(kLibraryRailWidth + content_width - detail_width,
                              0, detail_width, body_height);
  download_library_->layer()->SetOpacity(library_amount);
  download_library_->SetVisible(download_library_open_ ||
                                download_library_motion_.running());
  media_divider_->SetVisible(
      media_panel_target_ && !media_panel_motion_.running() &&
      !download_library_motion_.running() && !media_preview_shown_);
  media_divider_->SetBounds(media_width, kTitleHeight, kMediaDividerWidth,
                            body_height);
  media_preview_scrim_->SetBoundsRect(bounds);
  const int preview_width = std::max(0, std::min(660, bounds.width() - 48));
  const int preview_height = std::max(0, std::min(520, bounds.height() - 64));
  media_preview_card_->SetBounds((bounds.width() - preview_width) / 2,
                                 (bounds.height() - preview_height) / 2,
                                 preview_width, preview_height);
  if (media_preview_shown_ || media_preview_motion_.running())
    UpdateMediaPreviewMotion();
  LayoutSuperclass<views::View>(this);
  UpdateSidebarSpaceMotion();
  AnimateSidebarDisclosure();
  LayoutTabReorder();
  if (ranked_command_ && command_selection_ &&
      *command_selection_ < command_buttons_.size())
    command_buttons_[*command_selection_]->ScrollViewToVisible();
}

int Surface::SidebarWidthLimit() const {
  const bool left =
      store_.sidebar_position() == desktop::SidebarPosition::kLeft;
  const int reserved = kMinimumPageWidth + appearance::kSidebarDividerWidth +
                       (left ? kPageEdgeGap : 0);
  return std::max(0, width() - reserved);
}

int Surface::SidebarWidth() const {
  return std::min(SidebarWidthLimit(),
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
  SetSidebarRevealed(sidebar_hovered_, true);
}

void Surface::StopSidebarTracking() {
  sidebar_hover_timer_.Stop();
  sidebar_hovered_ = false;
}

void Surface::ResetSidebarReveal() {
  StopSidebarTracking();
  SetSidebarRevealed(false);
}

double Surface::SidebarDockAmount() const {
  return std::lerp(sidebar_dock_start_,
                   sidebar_docked_.value_or(false) ? 1.0 : 0.0,
                   SidebarSlideCurve(sidebar_dock_motion_.progress()));
}

double Surface::SidebarRevealAmount() const {
  if (sidebar_reveal_fade_ && sidebar_reveal_motion_.running())
    return 1;
  return std::clamp(
      std::lerp(sidebar_reveal_start_, store_.sidebar_revealed() ? 1.0 : 0.0,
                sidebar_reveal_motion_.spring(0.22, 0.95)),
      0.0, 1.0);
}

void Surface::UpdateSidebarSpaceMotion() {
  const double remaining =
      1 - SidebarSlideCurve(sidebar_space_motion_.progress());
  rows_->SetTransform(gfx::Transform::MakeTranslation(
      sidebar_space_direction_ * scroll_->width() * remaining, 0));
}

void Surface::UpdateSidebarRevealMotion() {
  if (!sidebar_reveal_motion_.running() && !store_.sidebar_revealed() &&
      !store_.sidebar_visible() && !sidebar_dock_motion_.running()) {
    sidebar_->SetVisible(false);
  }
  const double progress = sidebar_reveal_motion_.progress();
  const float opacity =
      sidebar_reveal_fade_ && sidebar_reveal_motion_.running()
          ? std::lerp(
                sidebar_reveal_start_, store_.sidebar_revealed() ? 1.0 : 0.0,
                gfx::Tween::CalculateValue(gfx::Tween::EASE_OUT, progress))
          : 1.0f;
  sidebar_->layer()->SetOpacity(opacity);
  if (!sidebar_reveal_motion_.running())
    UpdateSpaceBackdrop();
  else
    InvalidateLayout();
}

void Surface::SetSidebarRevealed(bool revealed, bool animate) {
  if (!animate)
    sidebar_reveal_motion_.Stop();
  if (store_.sidebar_revealed() == revealed) {
    if (!animate)
      UpdateSidebarRevealMotion();
    return;
  }
  auto* focus_manager = GetFocusManager();
  auto* focused = focus_manager ? focus_manager->GetFocusedView() : nullptr;
  const bool restore_page = !revealed && focused &&
                            sidebar_->Contains(focused) &&
                            GetWidget()->IsActive();
  const bool fade = !gfx::Animation::ShouldRenderRichAnimation();
  sidebar_reveal_start_ =
      fade ? (sidebar_reveal_motion_.running() && sidebar_reveal_fade_
                  ? sidebar_->layer()->opacity()
              : store_.sidebar_revealed() ? 1.0
                                          : 0.0)
           : SidebarRevealAmount();
  sidebar_reveal_fade_ = fade;
  store_.SetSidebarRevealed(revealed);
  if (animate) {
    sidebar_reveal_motion_.Start(base::Milliseconds(fade ? 100 : 360));
    UpdateSpaceBackdrop();
  }
  UpdateSidebarRevealMotion();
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
  const int limit = std::max(appearance::kSidebarMinWidth, SidebarWidthLimit());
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
  ShowSpaceEditor(std::move(*draft));
}

void Surface::OpenManagerSpaceEditor(SpaceEditorDraft draft) {
  if (!download_library_open_ || library_section_ != LibrarySection::kSpaces ||
      space_editor_ || !GetWidget()->IsActive() ||
      !window_->IsWorkspaceSpaceAccessible(draft.id))
    return;
  ShowSpaceEditor(std::move(draft));
}

void Surface::ShowSpaceEditor(SpaceEditorDraft draft) {
  space_editor_draft_ = std::move(draft);
  space_editor_ = AddChildView(std::make_unique<SpaceEditor>(
      *space_editor_draft_, window_->GetSpaceGradientResolver(),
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
  ReorderChildView(space_editor_scrim_, children().size() - 1);
  ReorderChildView(space_editor_, children().size() - 1);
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
  const auto active = window_->GetActiveSpaceEdit();
  auto error = active && active->id == space_editor_draft_->id
                   ? window_->SaveActiveSpaceEdit(*space_editor_draft_)
                   : window_->SaveManagerSpaceEdit(*space_editor_draft_);
  if (!space_editor_)
    return error.empty();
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
  SetBrowsingModal(HasModalOverlay());
  UpdateSpaceBackdrop();
  if (restore_focus) {
    if (download_library_open_ && library_section_ == LibrarySection::kSpaces)
      spaces_manager_->Focus();
    else
      RestoreBrowsingFocus();
  }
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
  if (download_library_open_ && IsMediaSection()) {
    ReorderChildView(scrim_, children().size() - 1);
    ReorderChildView(panel_, children().size() - 1);
  }
  split_command_ = opening_split_command_;
  new_tab_ = new_tab;
  auto* page = window_->active();
  auto update =
      base::BindRepeating(&Surface::RefreshCommandRows, base::Unretained(this));
  ranked_command_ = split_command_ ? window_->BeginSplitCommandBar(update)
                                   : window_->BeginCommandBar(new_tab, update);
  command_open_ = true;
  if (split_command_ && !ranked_command_) {
    Dismiss();
    return;
  }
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

content::DownloadManager* Surface::LibraryDownloadManager() const {
  if (window_->SupportsLibraryProfiles()) {
    const auto active = window_->PinnedLibraryProfileID();
    auto* profile = window_->PinnedLibraryProfile(active);
    return profile ? profile->GetDownloadManager() : nullptr;
  }
  auto* profile =
      window_->active()
          ? Profile::FromBrowserContext(window_->active()->GetBrowserContext())
          : initial_profile_.get();
  return profile && !profile->IsOffTheRecord() ? profile->GetDownloadManager()
                                               : nullptr;
}

std::vector<std::pair<std::string, content::DownloadManager*>>
Surface::LibraryDownloadManagers() const {
  std::vector<std::pair<std::string, content::DownloadManager*>> managers;
  if (!window_->SupportsLibraryProfiles()) {
    if (auto* manager = LibraryDownloadManager())
      managers.emplace_back(std::string(), manager);
    return managers;
  }
  for (const auto& choice : window_->PinnedLibraryProfiles()) {
    if (auto* profile = window_->PinnedLibraryProfile(choice.id))
      managers.emplace_back(choice.id, profile->GetDownloadManager());
  }
  return managers;
}

content::DownloadManager::DownloadVector Surface::CurrentDownloads() const {
  content::DownloadManager::DownloadVector items;
  if (auto* manager = LibraryDownloadManager())
    manager->GetAllDownloads(&items);
  std::ranges::sort(items, std::greater{},
                    &download::DownloadItem::GetStartTime);
  return items;
}

void Surface::ObserveCurrentDownloads() {
  base::flat_set<content::DownloadManager*> managers;
  if (auto* manager = LibraryDownloadManager())
    managers.insert(manager);
  if (download_library_open_ && library_section_ != LibrarySection::kArchive) {
    for (const auto& [id, manager] : LibraryDownloadManagers())
      managers.insert(manager);
  }
  const auto removed =
      std::erase_if(library_download_observers_, [&](const auto& notifier) {
        return !managers.erase(notifier->GetManager());
      });
  for (auto* manager : managers) {
    library_download_observers_.push_back(
        std::make_unique<download::AllDownloadItemNotifier>(
            manager,
            static_cast<download::AllDownloadItemNotifier::Observer*>(this)));
    if (auto* service = DownloadCoreServiceFactory::GetForBrowserContext(
            manager->GetBrowserContext())) {
      service->InitializeHistory(
          DownloadCoreService::DownloadHistoryLoadTrigger::kDownloadsPage);
    }
  }
  if (removed || !managers.empty())
    ScheduleTransferPresentation();
}

void Surface::LoadLibraryDownloadProfiles() {
  if (library_profile_loading_ || !download_library_open_ ||
      library_section_ == LibrarySection::kArchive)
    return;
  const auto profiles = window_->PinnedLibraryProfiles();
  const auto pending = std::ranges::find_if(profiles, [&](const auto& choice) {
    return (!IsDownloadsSection() || download_profile_filter_.empty() ||
            choice.id == download_profile_filter_) &&
           !attempted_library_profiles_.contains(choice.id) &&
           !window_->PinnedLibraryProfile(choice.id);
  });
  if (pending == profiles.end())
    return;
  attempted_library_profiles_.insert(pending->id);
  library_profile_loading_ = true;
  window_->EnsurePinnedLibraryProfile(
      pending->id,
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, std::u16string error) {
            if (!surface)
              return;
            surface->library_profile_loading_ = false;
            surface->library_profile_failed_ |= !error.empty();
            surface->ObserveCurrentDownloads();
            surface->LoadLibraryDownloadProfiles();
            surface->ScheduleTransferPresentation();
          },
          weak_factory_.GetWeakPtr()));
}

void Surface::OnManagerInitialized(content::DownloadManager*) {
  ScheduleTransferPresentation();
}

void Surface::OnDownloadCreated(content::DownloadManager*,
                                download::DownloadItem*) {
  ScheduleTransferPresentation();
}

void Surface::OnDownloadUpdated(content::DownloadManager*,
                                download::DownloadItem*) {
  ScheduleTransferPresentation();
}

void Surface::OnDownloadRemoved(content::DownloadManager*,
                                download::DownloadItem*) {
  ScheduleTransferPresentation();
}

void Surface::ScheduleTransferPresentation() {
  if (!transfer_presentation_timer_.IsRunning()) {
    transfer_presentation_timer_.Start(
        FROM_HERE, base::Milliseconds(120),
        base::BindOnce(&Surface::RefreshTransferPresentation,
                       weak_factory_.GetWeakPtr()));
  }
}

void Surface::RefreshTransferPresentation() {
  size_t active = 0;
  int64_t received = 0;
  int64_t total = 0;
  bool unknown = false;
  for (const auto& item : CurrentDownloads()) {
    if (item->GetState() != download::DownloadItem::IN_PROGRESS)
      continue;
    ++active;
    const int64_t bytes = item->GetTotalBytes();
    if (bytes <= 0 || bytes > std::numeric_limits<int64_t>::max() - total) {
      unknown = true;
      continue;
    }
    total += bytes;
    received += std::clamp(item->GetReceivedBytes(), int64_t{0}, bytes);
  }
  downloads_button_->SetProgress(
      active, unknown || !total ? -1.0 : received / static_cast<double>(total));
  if (download_library_open_ && IsDownloadsSection() &&
      !selected_download_.guid.empty()) {
    auto* selected = FindLibraryDownload(selected_download_);
    if (!selected || selected->GetState() != selected_download_state_ ||
        selected->IsPaused() != selected_download_paused_ ||
        CanOpenLibraryDownload(*selected) != selected_download_can_open_) {
      ShowDownloadDetails(selected_download_);
    }
  }
  auto* focus =
      GetFocusManager() ? GetFocusManager()->GetFocusedView() : nullptr;
  if ((download_peek_shown_ ||
       (download_library_open_ &&
        library_section_ != LibrarySection::kArchive)) &&
      (!focus || (!download_results_->Contains(focus) &&
                  !download_peek_->Contains(focus)))) {
    RefreshDownloadSurfaces();
  }
}

void Surface::TrackDownloadsPointer(std::optional<gfx::Point> point) {
  const bool inside = point && sidebar_->IsDrawn() && !HasModalOverlay() &&
                      (PlacementBounds(downloads_button_).Contains(*point) ||
                       (download_peek_shown_ &&
                        PlacementBounds(download_peek_).Contains(*point)));
  if (inside == download_hovered_)
    return;
  download_hovered_ = inside;
  download_hover_timer_.Start(
      FROM_HERE, base::Milliseconds(inside ? 240 : 180),
      base::BindOnce(&Surface::SetDownloadPeek, weak_factory_.GetWeakPtr(),
                     inside));
}

void Surface::SetDownloadPeek(bool shown) {
  if (shown && (HasModalOverlay() || !sidebar_->IsDrawn()))
    return;
  if (shown == download_peek_shown_)
    return;
  download_peek_shown_ = shown;
  auto* layer = download_peek_->layer();
  auto* backdrop_layer = download_peek_backdrop_->layer();
  layer->GetAnimator()->AbortAllAnimations();
  backdrop_layer->GetAnimator()->AbortAllAnimations();
  const auto duration =
      gfx::Animation::RichAnimationDuration(base::Milliseconds(180));
  if (shown) {
    RefreshDownloadSurfaces();
    if (!download_peek_->GetVisible() && !duration.is_zero()) {
      layer->SetOpacity(0);
      backdrop_layer->SetOpacity(0);
      layer->SetTransform(gfx::Transform::MakeTranslation(0, 10));
    }
    download_peek_->SetVisible(true);
    download_peek_backdrop_->SetVisible(true);
  }
  download_peek_->SetCanProcessEventsWithinSubtree(shown);
  download_peek_->GetViewAccessibility().SetIsInvisible(!shown);
  if (duration.is_zero()) {
    layer->SetOpacity(shown ? 1 : 0);
    backdrop_layer->SetOpacity(shown ? 1 : 0);
    layer->SetTransform(gfx::Transform());
    download_peek_->SetVisible(shown);
    download_peek_backdrop_->SetVisible(shown);
    return;
  }
  views::AnimationBuilder animation;
  if (!shown) {
    animation.OnEnded(base::BindOnce(
        [](base::WeakPtr<Surface> surface) {
          if (surface && !surface->download_peek_shown_) {
            surface->download_peek_->SetVisible(false);
            surface->download_peek_backdrop_->SetVisible(false);
          }
        },
        weak_factory_.GetWeakPtr()));
  }
  animation.Once()
      .SetDuration(duration)
      .SetOpacity(backdrop_layer, shown ? 1 : 0, gfx::Tween::EASE_OUT)
      .SetOpacity(layer, shown ? 1 : 0, gfx::Tween::EASE_OUT)
      .SetTransform(layer, gfx::Transform::MakeTranslation(0, shown ? 0 : 10),
                    gfx::Tween::EASE_OUT);
}

void Surface::OpenSpacesManager() {
  if (window_->IsDetachedWindow() || !window_->SupportsSpacesManager())
    return;
  if (!download_library_open_)
    OpenDownloadLibrary(false);
  ShowLibrarySection(LibrarySection::kSpaces);
}

void Surface::OpenDownloadLibrary(bool media) {
  if (HasModalOverlay())
    return;
  download_hover_timer_.Stop();
  download_hovered_ = false;
  SetDownloadPeek(false);
  CancelSidebarDrag();
  download_return_focus_.SetView(GetFocusManager()->GetFocusedView());
  download_library_start_ = download_library_->layer()->opacity();
  if (!download_library_->GetVisible())
    download_library_start_ = 0;
  download_library_open_ = true;
  attempted_library_profiles_.clear();
  library_profile_failed_ = false;
  selected_download_ = {};
  download_profile_filter_.clear();
  download_state_filter_ = -1;
  download_kind_filter_ = 0;
  download_search_->SetText({});
  opens_directly_to_media_ = media;
  if (gfx::Animation::ShouldRenderRichAnimation())
    download_library_motion_.Start(base::Milliseconds(260));
  download_library_->SetVisible(true);
  download_library_->SetEnabled(true);
  download_library_->GetViewAccessibility().SetIsInvisible(false);
  archive_rail_button_->SetVisible(window_->SupportsPinnedArchive());
  ShowLibrarySection(media ? LibrarySection::kMedia
                           : LibrarySection::kDownloads);
  download_search_->RequestFocus();
}

void Surface::CloseDownloadLibrary() {
  if (!download_library_open_)
    return;
  download_library_start_ = download_library_->layer()->opacity();
  CloseMediaPreview(true);
  ClearInlinePreview(false);
  download_library_open_ = false;
  ObserveCurrentDownloads();
  ++archive_restore_revision_;
  archive_restoring_ = false;
  archive_status_.clear();
  media_clipboard_poll_.Stop();
  ResetMediaClipboardCapture();
  media_clipboard_menu_target_.reset();
  if (media_clipboard_menu_runner_ && media_clipboard_menu_runner_->IsRunning())
    media_clipboard_menu_runner_->Cancel();
  UpdateMediaPanelCoverage();
  download_section_motion_.Stop();
  UpdateDownloadSectionMotion();
  if (gfx::Animation::ShouldRenderRichAnimation())
    download_library_motion_.Start(base::Milliseconds(260));
  else
    download_library_motion_.Stop();
  download_library_->SetEnabled(false);
  download_library_->GetViewAccessibility().SetIsInvisible(true);
  SetBrowsingModal(false);
  if (auto* focused = download_return_focus_.view();
      focused && focused->IsDrawn())
    focused->RequestFocus();
  else if (page_)
    page_->RequestFocus();
  else
    empty_->RequestFocus();
  download_return_focus_.SetView(nullptr);
  InvalidateLayout();
}

void Surface::ShowLibrarySection(LibrarySection section) {
  if (space_editor_ || !download_library_open_ ||
      (section == LibrarySection::kSpaces &&
       !window_->SupportsSpacesManager()) ||
      (section == LibrarySection::kArchive &&
       !window_->SupportsPinnedArchive()))
    return;
  const bool animate = library_section_ != section &&
                       gfx::Animation::ShouldRenderRichAnimation();
  download_section_motion_.Stop();
  UpdateDownloadSectionMotion();
  if (animate) {
    if (download_results_->IsDrawn())
      outgoing_download_section_ = download_results_->RecreateLayer();
    if (download_detail_->IsDrawn())
      outgoing_download_detail_ = download_detail_->RecreateLayer();
  }
  if (library_section_ != section) {
    ++archive_restore_revision_;
    archive_restoring_ = false;
    archive_status_.clear();
    selected_download_ = {};
  }
  CloseMediaPreview(true);
  if (section != LibrarySection::kDownloads)
    ClearInlinePreview(false);
  library_section_ = section;
  ObserveCurrentDownloads();
  LoadLibraryDownloadProfiles();
  const bool media = IsMediaSection();
  if (media)
    media_file_limit_ = 100;
  UpdateMediaPanelCoverage();
  SetBrowsingModal(HasModalOverlay());
  const bool spaces = section == LibrarySection::kSpaces;
  spaces_manager_->SetVisible(spaces);
  download_body_->SetVisible(!spaces);
  download_detail_->SetVisible(!media && !spaces);
  if (spaces) {
    spaces_manager_->Refresh();
    spaces_manager_->Focus();
  } else {
    download_search_->RequestFocus();
  }
  download_filter_button_->SetVisible(IsDownloadsSection());
  for (const auto [button, item_section] :
       {std::pair{media_rail_button_.get(), LibrarySection::kMedia},
        std::pair{download_rail_button_.get(), LibrarySection::kDownloads},
        std::pair{archive_rail_button_.get(), LibrarySection::kArchive},
        std::pair{spaces_rail_button_.get(), LibrarySection::kSpaces}}) {
    const bool selected = section == item_section;
    button->SetBgColorIdOverride(selected ? kColorLibrarySelection
                                          : kColorLibraryButton);
    button->GetViewAccessibility().SetIsSelected(selected);
  }
  if (IsDownloadsSection()) {
    download_detail_glyph_->SetImage(ui::ImageModel::FromVectorIcon(
        icons::Vector("doc"), kColorLibrarySecondary, 30));
    ShowDownloadDetails(selected_download_);
  } else if (section == LibrarySection::kArchive) {
    ++download_preview_revision_;
    download_detail_image_->SetImage(ui::ImageModel());
    download_detail_image_->SetVisible(false);
    download_detail_text_->SetText({});
    download_detail_text_->SetVisible(false);
    download_detail_glyph_->SetImage(ui::ImageModel::FromVectorIcon(
        icons::Vector("archivebox"), kColorLibrarySecondary, 30));
    download_detail_title_->SetText(u"Restore an archived tab");
    download_detail_subtitle_->SetText(
        u"Select a tab from the list to restore it.");
  }
  const std::u16string placeholder = media ? u"Search Media & Clipboard"
                                     : IsDownloadsSection()
                                         ? u"Search Downloads"
                                         : u"Search Archived Tabs";
  download_search_->SetPlaceholderText(placeholder + u"…");
  download_search_->GetViewAccessibility().SetName(placeholder);
  if (media) {
    RefreshMediaFolders();
    ResetMediaClipboardCapture();
    media_clipboard_poll_.Start(
        FROM_HERE, base::Milliseconds(400),
        base::BindRepeating(&Surface::PollMediaClipboard,
                            weak_factory_.GetWeakPtr()));
  } else {
    media_clipboard_poll_.Stop();
    ResetMediaClipboardCapture();
    media_clipboard_menu_target_.reset();
    if (media_clipboard_menu_runner_ &&
        media_clipboard_menu_runner_->IsRunning())
      media_clipboard_menu_runner_->Cancel();
  }
  RefreshDownloadSurfaces();
  if (animate) {
    download_section_motion_.Start(base::Milliseconds(260));
    UpdateDownloadSectionMotion();
  }
}

void Surface::RestoreLibraryArchive(std::string id) {
  if (!download_library_open_ || library_section_ != LibrarySection::kArchive ||
      archive_restoring_ || !GetWidget()->IsActive())
    return;
  archive_restoring_ = true;
  archive_status_ = u"Restoring tab…";
  const uint64_t revision = ++archive_restore_revision_;
  auto current = base::BindRepeating(
      [](base::WeakPtr<Surface> surface, uint64_t revision) {
        return surface && surface->download_library_open_ &&
               surface->archive_restoring_ &&
               surface->library_section_ == LibrarySection::kArchive &&
               revision == surface->archive_restore_revision_ &&
               surface->GetWidget()->IsActive();
      },
      weak_factory_.GetWeakPtr(), revision);
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE,
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, std::string id, uint64_t revision,
             base::RepeatingCallback<bool()> current) {
            if (!current.Run()) {
              if (surface && surface->archive_restore_revision_ == revision) {
                surface->archive_restoring_ = false;
                surface->archive_status_.clear();
                surface->RefreshDownloadSurfaces();
              }
              return;
            }
            surface->RefreshDownloadSurfaces();
            surface->window_->RestorePinnedArchive(
                std::move(id), std::move(current),
                base::BindOnce(
                    [](base::WeakPtr<Surface> surface, uint64_t revision,
                       std::u16string error) {
                      if (!surface ||
                          surface->archive_restore_revision_ != revision)
                        return;
                      surface->archive_restoring_ = false;
                      if (error.empty()) {
                        surface->CloseDownloadLibrary();
                        surface->RestoreBrowsingFocus();
                      } else {
                        surface->archive_status_ = std::move(error);
                        surface->RefreshDownloadSurfaces();
                      }
                    },
                    surface, revision));
          },
          weak_factory_.GetWeakPtr(), std::move(id), revision,
          std::move(current)));
}

void Surface::UpdateDownloadSectionMotion() {
  const double progress =
      SidebarSlideCurve(download_section_motion_.progress());
  for (auto* layer : {download_results_->layer(), download_detail_->layer(),
                      download_search_header_->layer()}) {
    layer->SetOpacity(progress);
    layer->SetTransform(
        gfx::Transform::MakeTranslation(12 * (1 - progress), 0));
  }
  if (!download_section_motion_.running()) {
    outgoing_download_section_.reset();
    outgoing_download_detail_.reset();
  } else {
    for (auto* layer :
         {outgoing_download_section_.get(), outgoing_download_detail_.get()}) {
      if (!layer)
        continue;
      layer->SetOpacity(1 - progress);
      layer->SetTransform(gfx::Transform::MakeTranslation(12 * progress, 0));
    }
  }
}

int Surface::MediaPanelFootprint(int width) const {
  return std::min(kLibraryRailWidth + media_panel_width_ + kMediaDividerWidth,
                  std::max(0, width - kMinimumPageWidth - kPageEdgeGap));
}

double Surface::MediaPanelAmount() const {
  return std::lerp(media_panel_start_, media_panel_target_ ? 1.0 : 0.0,
                   SidebarSlideCurve(media_panel_motion_.progress()));
}

void Surface::UpdateMediaPanelCoverage() {
  const bool target = download_library_open_ && IsMediaSection();
  if (media_panel_target_ != target) {
    media_panel_start_ = MediaPanelAmount();
    media_panel_target_ = target;
    if (gfx::Animation::ShouldRenderRichAnimation())
      media_panel_motion_.Start(kLibraryCurve);
    else
      media_panel_motion_.Stop();
  }
  InvalidateLayout();
}

void Surface::ResizeMediaPanel(int delta) {
  const int visible_width =
      MediaPanelFootprint(width()) - kLibraryRailWidth - kMediaDividerWidth;
  media_panel_width_ = std::clamp(visible_width + delta, 280, 560);
  InvalidateLayout();
}

void Surface::ShowMediaPreview(base::FilePath path, std::string mime) {
  if (!PresentMediaPreview(path.BaseName().LossyDisplayName(), path))
    return;
  if (mime.starts_with("image/"))
    ReadPreviewImage(path, true);
  else if (mime.starts_with("text/"))
    ReadPreviewText(path, true);
  else if (IsLibraryInlinePreview(mime))
    ShowInlinePreview(path, std::move(mime), true);
}

bool Surface::PresentMediaPreview(std::u16string title, base::FilePath path) {
  if (!download_library_open_ || !IsMediaSection() || HasModalOverlay())
    return false;
  ClearInlinePreview(true);
  auto* focus = GetFocusManager()->GetFocusedView();
  media_preview_origin_.SetView(focus);
  media_preview_anchor_ = focus && download_results_->Contains(focus)
                              ? PlacementBounds(focus).CenterPoint()
                              : download_library_->bounds().CenterPoint();
  media_preview_path_ = std::move(path);
  media_preview_has_file_ = !media_preview_path_.empty();
  media_preview_open_->SetVisible(media_preview_has_file_);
  media_preview_start_ = media_preview_card_->GetVisible()
                             ? media_preview_card_->layer()->opacity()
                             : 0;
  media_preview_shown_ = true;
  media_preview_title_->SetText(title);
  media_preview_status_->SetText(u"Preview Unavailable");
  media_preview_image_->SetImage(ui::ImageModel());
  media_preview_image_->SetVisible(false);
  media_preview_text_->SetText({});
  media_preview_text_->SetVisible(false);
  ReorderChildView(media_preview_scrim_, children().size() - 1);
  ReorderChildView(media_preview_card_, children().size() - 1);
  media_preview_scrim_->SetVisible(true);
  media_preview_card_->SetVisible(true);
  media_preview_scrim_->SetCanProcessEventsWithinSubtree(true);
  media_preview_card_->SetCanProcessEventsWithinSubtree(true);
  media_preview_card_->GetViewAccessibility().SetIsInvisible(false);
  download_library_->SetEnabled(false);
  download_library_->GetViewAccessibility().SetIsInvisible(true);
  SetBrowsingModal(true);
  if (gfx::Animation::ShouldRenderRichAnimation())
    media_preview_motion_.Start(kMediaPreviewDuration);
  else
    media_preview_motion_.Stop();
  UpdateMediaPreviewMotion();
  media_preview_close_->RequestFocus();
  InvalidateLayout();
  return true;
}

void Surface::CloseMediaPreview(bool immediate) {
  if (!media_preview_shown_ && !media_preview_motion_.running())
    return;
  const bool was_shown = std::exchange(media_preview_shown_, false);
  ++media_preview_revision_;
  if (media_inline_preview_) {
    media_inline_preview_->SetNativeContentVisible(false);
    media_inline_preview_->Stop();
  }
  media_preview_has_file_ = false;
  media_preview_clipboard_id_.reset();
  media_preview_path_ = {};
  media_preview_start_ = media_preview_card_->layer()->opacity();
  if (immediate || !gfx::Animation::ShouldRenderRichAnimation())
    media_preview_motion_.Stop();
  else
    media_preview_motion_.Start(kMediaPreviewDuration);
  media_preview_scrim_->SetCanProcessEventsWithinSubtree(false);
  media_preview_card_->SetCanProcessEventsWithinSubtree(false);
  media_preview_card_->GetViewAccessibility().SetIsInvisible(true);
  if (was_shown) {
    download_library_->SetEnabled(true);
    download_library_->GetViewAccessibility().SetIsInvisible(false);
    SetBrowsingModal(HasModalOverlay());
    if (!immediate) {
      auto* focus = media_preview_origin_.view();
      (focus && focus->IsDrawn() ? focus : download_search_.get())
          ->RequestFocus();
    }
  }
  media_preview_origin_.SetView(nullptr);
  UpdateMediaPreviewMotion();
  InvalidateLayout();
}

void Surface::UpdateMediaPreviewMotion() {
  if (!media_preview_shown_ && !media_preview_motion_.running()) {
    media_preview_card_->SetVisible(false);
    media_preview_scrim_->SetVisible(false);
    media_preview_image_->SetImage(ui::ImageModel());
    media_preview_text_->SetText({});
    ClearInlinePreview(true);
    return;
  }

  static const gfx::CubicBezier curve(0.22, 1, 0.36, 1);
  const double opacity =
      std::lerp(media_preview_start_, media_preview_shown_ ? 1.0 : 0.0,
                curve.Solve(media_preview_motion_.progress()));
  const double scale = std::lerp(0.08, 1.0, opacity);
  const auto target = media_preview_card_->bounds().CenterPoint();
  const auto origin = media_preview_card_->GetLocalBounds().CenterPoint();
  const auto travel = media_preview_anchor_ - target;
  gfx::Transform transform;
  transform.Translate(origin.x() * (1 - scale) + travel.x() * (1 - opacity),
                      origin.y() * (1 - scale) + travel.y() * (1 - opacity));
  transform.Scale(scale, scale);
  media_preview_card_->layer()->SetTransform(transform);
  media_preview_card_->layer()->SetOpacity(opacity);
  media_preview_scrim_->layer()->SetOpacity(opacity);
  // Aura maps the native host's bounds through the card's transform during
  // layout. Show the host once that mapping is back at its final geometry.
  if (media_inline_preview_ && media_preview_shown_ &&
      !media_preview_motion_.running()) {
    media_inline_preview_->SetNativeContentVisible(true);
  }
}

data_decoder::DecodeImageCallback Surface::PreparePreviewImage(bool media) {
  const auto revision =
      media ? ++media_preview_revision_ : ++download_preview_revision_;
  auto* label =
      media ? media_preview_status_.get() : download_detail_subtitle_.get();
  label->SetText(u"Loading…");
  auto current = [](Surface* surface, bool media, uint64_t revision) {
    return surface && surface->download_library_open_ &&
           (media ? surface->media_preview_shown_ &&
                        surface->media_preview_revision_ == revision
                  : surface->IsDownloadsSection() &&
                        surface->download_preview_revision_ == revision);
  };
  return base::BindOnce(
      [](base::WeakPtr<Surface> surface, bool media, uint64_t revision,
         decltype(current) current, const SkBitmap& bitmap) {
        if (!current(surface.get(), media, revision))
          return;
        auto* label = media ? surface->media_preview_status_.get()
                            : surface->download_detail_subtitle_.get();
        auto* image = media ? surface->media_preview_image_.get()
                            : surface->download_detail_image_.get();
        if (bitmap.isNull()) {
          label->SetText(u"Preview Unavailable");
          return;
        }
        constexpr int kMaxDisplayWidth = 400;
        constexpr int kMaxDisplayHeight = 360;
        const double scale = std::min(
            {1.0, kMaxDisplayWidth / static_cast<double>(bitmap.width()),
             kMaxDisplayHeight / static_cast<double>(bitmap.height())});
        image->SetImageSize(
            {std::max(1, static_cast<int>(bitmap.width() * scale)),
             std::max(1, static_cast<int>(bitmap.height() * scale))});
        image->SetImage(ui::ImageModel::FromImageSkia(
            gfx::ImageSkia::CreateFrom1xBitmap(bitmap)));
        image->GetViewAccessibility().SetName(u"Image preview");
        image->SetVisible(true);
        label->SetText(u"");
        surface->InvalidateLayout();
      },
      weak_factory_.GetWeakPtr(), media, revision, current);
}

void Surface::ReadPreviewImage(const base::FilePath& path, bool media) {
  DecodeLibraryImage(path, PreparePreviewImage(media));
}

void Surface::ReadPreviewText(const base::FilePath& path, bool media) {
  const uint64_t revision =
      media ? ++media_preview_revision_ : ++download_preview_revision_;
  auto* status =
      media ? media_preview_status_.get() : download_detail_subtitle_.get();
  status->SetText(u"Loading preview…");
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&ReadLibraryText, path),
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, bool media, uint64_t revision,
             std::optional<std::u16string> text) {
            if (!surface || !surface->download_library_open_)
              return;
            if (media ? !surface->media_preview_shown_ ||
                            revision != surface->media_preview_revision_
                      : !surface->IsDownloadsSection() ||
                            revision != surface->download_preview_revision_)
              return;
            auto* status = media ? surface->media_preview_status_.get()
                                 : surface->download_detail_subtitle_.get();
            if (!text || text->empty()) {
              status->SetText(text ? u"This file is empty."
                                   : u"Preview Unavailable");
              return;
            }
            auto* preview = media ? surface->media_preview_text_.get()
                                  : surface->download_detail_text_.get();
            preview->SetText(std::move(*text));
            preview->SetVisible(true);
            status->SetText({});
            surface->InvalidateLayout();
          },
          weak_factory_.GetWeakPtr(), media, revision));
}

void Surface::ShowInlinePreview(const base::FilePath& path,
                                std::string mime,
                                bool media) {
  auto* container = (media ? media_preview_card_ : download_detail_).get();
  auto& slot = media ? media_inline_preview_ : download_inline_preview_;
  auto* status =
      media ? media_preview_status_.get() : download_detail_subtitle_.get();
  status->SetText(u"Loading preview…");
  auto* context = window_->active() ? window_->active()->GetBrowserContext()
                                    : initial_profile_.get();
  auto report = base::BindRepeating(
      [](base::WeakPtr<Surface> surface, bool media, std::u16string value) {
        if (!surface)
          return;
        auto* label = media ? surface->media_preview_status_.get()
                            : surface->download_detail_subtitle_.get();
        label->SetText(value);
        surface->InvalidateLayout();
      },
      weak_factory_.GetWeakPtr(), media);
  slot = container->AddChildView(std::make_unique<LibraryInlinePreview>(
      context, std::move(mime), std::move(report)));
  auto* layout = static_cast<views::BoxLayout*>(container->GetLayoutManager());
  layout->SetFlexForView(slot, 1);
  if (media) {
    container->ReorderChildView(slot, 1);
    slot->SetNativeContentVisible(!media_preview_motion_.running());
  }
  slot->Load(path, GetNativeTheme()->preferred_color_scheme() ==
                       ui::NativeTheme::PreferredColorScheme::kDark);
}

void Surface::ClearInlinePreview(bool media) {
  auto& slot = media ? media_inline_preview_ : download_inline_preview_;
  if (slot)
    slot->parent()->RemoveChildViewT(slot.ExtractAsDangling());
}

void Surface::StartMediaThumbnail() {
  if (media_thumbnail_loading_ || !download_library_open_ ||
      !IsMediaSection()) {
    return;
  }
  const auto clip =
      std::ranges::find_if(media_clipboard_, [&](const auto& entry) {
        return !entry.image.empty() && !entry.thumbnail &&
               entry.expires > base::TimeTicks::Now() &&
               std::ranges::any_of(media_clipboard_rows_, [&](const auto& row) {
                 return row.second == entry.id;
               });
      });
  if (clip != media_clipboard_.end()) {
    media_thumbnail_loading_ = true;
    data_decoder::DecodeImageIsolated(
        clip->image, data_decoder::mojom::ImageCodec::kDefault, true,
        16 * 1024 * 1024, gfx::Size(),
        base::BindOnce(
            [](base::WeakPtr<Surface> surface, uint64_t id,
               const SkBitmap& bitmap) {
              if (!surface)
                return;
              surface->media_thumbnail_loading_ = false;
              auto found = std::ranges::find(surface->media_clipboard_, id,
                                             &MediaClipboardEntry::id);
              if (found != surface->media_clipboard_.end()) {
                found->thumbnail = LibraryThumbnail(bitmap, {36, 36});
                for (const auto& [view, row_id] :
                     surface->media_clipboard_rows_) {
                  if (row_id == id && !found->thumbnail->IsEmpty()) {
                    static_cast<views::MdTextButton*>(view)->SetImageModel(
                        views::Button::STATE_NORMAL, found->thumbnail);
                    break;
                  }
                }
              }
              surface->StartMediaThumbnail();
            },
            weak_factory_.GetWeakPtr(), clip->id));
    return;
  }
  if (media_thumbnails_.size() >= 32)
    return;
  const auto next =
      std::ranges::find_if(media_thumbnail_buttons_, [&](const auto& entry) {
        return !media_thumbnails_.contains(entry.first);
      });
  if (next == media_thumbnail_buttons_.end())
    return;
  media_thumbnail_loading_ = true;
  DecodeLibraryImage(
      next->first,
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, base::FilePath path,
             uint64_t revision, const SkBitmap& bitmap) {
            if (!surface)
              return;
            surface->media_thumbnail_loading_ = false;
            if (surface->media_thumbnail_revision_ == revision) {
              auto image = LibraryThumbnail(bitmap, {132, 94});
              surface->media_thumbnails_.emplace(path, image);
              if (auto found = surface->media_thumbnail_buttons_.find(path);
                  found != surface->media_thumbnail_buttons_.end() &&
                  !image.IsEmpty()) {
                found->second->SetImageModel(views::Button::STATE_NORMAL,
                                             image);
              }
            }
            surface->StartMediaThumbnail();
          },
          weak_factory_.GetWeakPtr(), next->first, media_thumbnail_revision_));
}

download::DownloadItem* Surface::FindLibraryDownload(
    const LibraryDownloadKey& key) const {
  if (key.guid.empty())
    return nullptr;
  if (key.profile.empty())
    return !window_->SupportsLibraryProfiles() && LibraryDownloadManager()
               ? LibraryDownloadManager()->GetDownloadByGuid(key.guid)
               : nullptr;
  auto* profile = window_->PinnedLibraryProfile(key.profile);
  return profile ? profile->GetDownloadManager()->GetDownloadByGuid(key.guid)
                 : nullptr;
}

void Surface::ShowDownloadDetails(LibraryDownloadKey key) {
  selected_download_ = std::move(key);
  ++download_preview_revision_;
  ClearInlinePreview(false);
  download_detail_image_->SetImage(ui::ImageModel());
  download_detail_image_->SetVisible(false);
  download_detail_text_->SetText({});
  download_detail_text_->SetVisible(false);
  auto* item = FindLibraryDownload(selected_download_);
  if (!item) {
    selected_download_ = {};
    selected_download_state_.reset();
    download_detail_title_->SetText(u"Select a Download");
    download_detail_subtitle_->SetText(u"Choose an item to preview it here.");
    return;
  }
  selected_download_state_ = item->GetState();
  selected_download_paused_ = item->IsPaused();
  selected_download_can_open_ = CanOpenLibraryDownload(*item);
  download_detail_title_->SetText(
      item->GetFileNameToReportUser().LossyDisplayName());
  if (selected_download_can_open_ &&
      item->GetMimeType().starts_with("image/")) {
    ReadPreviewImage(item->GetTargetFilePath(), false);
  } else if (selected_download_can_open_ &&
             item->GetMimeType().starts_with("text/")) {
    ReadPreviewText(item->GetTargetFilePath(), false);
  } else if (selected_download_can_open_ &&
             IsLibraryInlinePreview(item->GetMimeType())) {
    ShowInlinePreview(item->GetTargetFilePath(), item->GetMimeType(), false);
  } else {
    download_detail_subtitle_->SetText(
        item->IsPaused() ? u"Download paused"
        : item->GetState() == download::DownloadItem::IN_PROGRESS
            ? u"Download in progress"
        : item->IsDangerous() || item->IsInsecure()
            ? u"Preview Unavailable — blocked by download protection"
        : item->GetFileExternallyRemoved()
            ? u"Preview Unavailable — file is missing"
            : u"Preview Unavailable");
  }
}

void Surface::RunDownloadAction(LibraryDownloadKey key,
                                LibraryDownloadAction action) {
  if (!download_library_open_ && !download_peek_shown_)
    return;
  auto* item = FindLibraryDownload(key);
  if (!item)
    return;

  switch (action) {
    case LibraryDownloadAction::kOpen:
      if (CanOpenLibraryDownload(*item))
        item->OpenDownload();
      break;
    case LibraryDownloadAction::kPauseResume:
      if (item->CanResume())
        item->Resume(true);
      else if (item->GetState() == download::DownloadItem::IN_PROGRESS &&
               !item->IsPaused())
        item->Pause();
      break;
    case LibraryDownloadAction::kCancel:
      if (item->GetState() == download::DownloadItem::IN_PROGRESS)
        item->Cancel(true);
      break;
    case LibraryDownloadAction::kReveal:
      if (CanOpenLibraryDownload(*item))
        item->ShowDownloadInShell();
      break;
  }
  RefreshDownloadRowsSoon();
}

void Surface::RefreshDownloadRowsSoon() {
  download_rows_timer_.Start(FROM_HERE, base::Milliseconds(90),
                             base::BindOnce(&Surface::RefreshDownloadSurfaces,
                                            weak_factory_.GetWeakPtr()));
}

void Surface::ShowDownloadFilters() {
  if (!download_library_open_ || !IsDownloadsSection() ||
      (download_filter_runner_ && download_filter_runner_->IsRunning())) {
    return;
  }
  download_filter_runner_.reset();
  download_filters_.Clear();
  download_state_menu_.Clear();
  download_kind_menu_.Clear();
  download_profile_menu_.Clear();
  download_menu_profiles_.clear();
  download_filters_.AddItem(kMenuDownloadReset, u"All Downloads");
  const auto profiles = window_->PinnedLibraryProfiles();
  if (!profiles.empty()) {
    download_profile_menu_.AddCheckItem(kMenuDownloadProfile, u"All Profiles");
    download_menu_profiles_.emplace_back();
    for (const auto& choice : profiles) {
      download_profile_menu_.AddCheckItem(
          kMenuDownloadProfile + download_menu_profiles_.size(), choice.title);
      download_menu_profiles_.push_back(choice.id);
    }
    download_filters_.AddSubMenu(kMenuDownloadProfile, u"Profile",
                                 &download_profile_menu_);
  }
  for (size_t index = 0; index < kLibraryStateNames.size(); ++index)
    download_state_menu_.AddCheckItem(
        kMenuDownloadState + index, std::u16string(kLibraryStateNames[index]));
  for (size_t index = 0; index < kLibraryKindNames.size(); ++index)
    download_kind_menu_.AddCheckItem(kMenuDownloadKind + index,
                                     std::u16string(kLibraryKindNames[index]));
  download_filters_.AddSubMenu(kMenuDownloadState, u"Status",
                               &download_state_menu_);
  download_filters_.AddSubMenu(kMenuDownloadKind, u"File Type",
                               &download_kind_menu_);
  download_filter_runner_ =
      std::make_unique<views::MenuRunner>(&download_filters_, 0);
  download_filter_runner_->RunMenuAt(
      GetWidget(), nullptr, download_filter_button_->GetBoundsInScreen(),
      views::MenuAnchorPosition::kTopRight, ui::mojom::MenuSourceType::kNone);
}

void Surface::OpenSelectedPrivateSpace() {
  if (!window_->SupportsEncryptedSpaces() || window_->PrivateSpaceBusy())
    return;
  if (const auto snapshot = window_->ReadSpacesManager()) {
    for (const auto& column : snapshot->columns) {
      if ((column.flags & 1) && (column.flags & 16)) {
        private_space_dialog_ = std::make_unique<PrivateSpaceWindow>(
            *window_, GetWidget(), column.id, false);
        return;
      }
    }
  }
}

void Surface::PrivateSpaceAccessChanged() {
  CloseMediaPreview(true);
  ClearInlinePreview(false);
  ResetMediaClipboardCapture();
  media_clipboard_.clear();
  media_clipboard_menu_target_.reset();
  if (media_clipboard_menu_runner_ && media_clipboard_menu_runner_->IsRunning())
    media_clipboard_menu_runner_->Cancel();
  AbandonSpaceEditor(false);
  Update();
  RefreshDownloadSurfaces();
}

void Surface::ResetMediaClipboardCapture() {
  ++media_clipboard_revision_;
  media_clipboard_sequence_.reset();
}

bool Surface::CanCaptureMediaClipboard() const {
  auto* page = window_->active();
  return download_library_open_ && IsMediaSection() &&
         !media_clipboard_paused_ && GetWidget() && GetWidget()->IsActive() &&
         page && !page->GetBrowserContext()->IsOffTheRecord() &&
         !HasModalOverlay();
}

void Surface::PollMediaClipboard() {
  if (!CanCaptureMediaClipboard()) {
    if (media_clipboard_sequence_)
      ResetMediaClipboardCapture();
    return;
  }
  constexpr auto buffer = ui::ClipboardBuffer::kCopyPaste;
  auto* clipboard = ui::Clipboard::GetForCurrentThread();
  const auto sequence = clipboard->GetSequenceNumber(buffer);
  const auto previous = std::exchange(media_clipboard_sequence_, sequence);
  if (!previous || *previous == sequence)
    return;

  auto page = window_->active()->GetWeakPtr();
  auto document = page->GetPrimaryMainFrame()->GetWeakDocumentPtr();
  const uint64_t revision = ++media_clipboard_revision_;
  auto current = base::BindRepeating(
      [](base::WeakPtr<Surface> surface,
         base::WeakPtr<content::WebContents> page,
         const content::WeakDocumentPtr& document, uint64_t revision,
         ui::ClipboardSequenceNumberToken sequence) {
        return surface && page && surface->CanCaptureMediaClipboard() &&
               surface->window_->active() == page.get() &&
               document.AsRenderFrameHostIfValid() ==
                   page->GetPrimaryMainFrame() &&
               surface->media_clipboard_revision_ == revision &&
               ui::Clipboard::GetForCurrentThread()->GetSequenceNumber(
                   ui::ClipboardBuffer::kCopyPaste) == sequence;
      },
      weak_factory_.GetWeakPtr(), page, document, revision, sequence);
  clipboard->GetAllAvailableFormats(
      buffer, std::nullopt,
      base::BindOnce(
          [](base::WeakPtr<Surface> surface,
             base::RepeatingCallback<bool()> current,
             base::flat_set<ui::ClipboardFormatType> formats) {
            if (!current.Run())
              return;
            for (const auto& format : formats) {
              const auto name = base::ToLowerASCII(format.GetName());
              if (name.find("password") != std::string::npos ||
                  name.find("concealed") != std::string::npos ||
                  name.find("transient") != std::string::npos ||
                  name.find("confidential") != std::string::npos)
                return;
            }
            auto* clipboard = ui::Clipboard::GetForCurrentThread();
            constexpr auto buffer = ui::ClipboardBuffer::kCopyPaste;
            if (formats.contains(ui::ClipboardFormatType::FilenamesType())) {
              clipboard->ReadFilenames(
                  buffer, std::nullopt,
                  base::BindOnce(
                      [](base::WeakPtr<Surface> surface,
                         base::RepeatingCallback<bool()> current,
                         std::vector<ui::FileInfo> files) {
                        if (!current.Run())
                          return;
                        std::erase_if(files, [](const auto& file) {
                          return !file.path.IsAbsolute() ||
                                 file.path.ReferencesParent();
                        });
                        if (files.size() > 16)
                          files.resize(16);
                        for (auto& file : std::views::reverse(files))
                          surface->RecordMediaClipboard({}, {},
                                                        {std::move(file)});
                      },
                      surface, current));
            } else if (formats.contains(ui::ClipboardFormatType::PngType()) ||
                       formats.contains(
                           ui::ClipboardFormatType::BitmapType())) {
              clipboard->ReadPng(buffer, std::nullopt,
                                 base::BindOnce(
                                     [](base::WeakPtr<Surface> surface,
                                        base::RepeatingCallback<bool()> current,
                                        const std::vector<uint8_t>& bytes) {
                                       if (current.Run() && !bytes.empty() &&
                                           bytes.size() <= 4 * 1024 * 1024)
                                         surface->RecordMediaClipboard(
                                             {}, bytes, {});
                                     },
                                     surface, current));
            } else if (formats.contains(
                           ui::ClipboardFormatType::PlainTextType())) {
              clipboard->ReadText(
                  buffer, std::nullopt,
                  base::BindOnce(
                      [](base::WeakPtr<Surface> surface,
                         base::RepeatingCallback<bool()> current,
                         std::u16string text) {
                        if (current.Run() && !text.empty() &&
                            text.size() <= 8192)
                          surface->RecordMediaClipboard(std::move(text), {},
                                                        {});
                      },
                      surface, current));
            }
          },
          weak_factory_.GetWeakPtr(), std::move(current)));
}

void Surface::RecordMediaClipboard(std::u16string text,
                                   std::vector<uint8_t> image,
                                   std::vector<ui::FileInfo> files) {
  auto& entries = media_clipboard_;
  std::erase_if(entries, [&](const auto& entry) {
    return entry.text == text && entry.image == image && entry.files == files;
  });
  entries.insert(
      entries.begin(),
      {next_media_clipboard_id_++, std::move(text), std::move(image),
       std::move(files), base::TimeTicks::Now() + kClipboardLifetime});
  size_t image_bytes = 0;
  size_t keep = 0;
  while (keep < entries.size() && keep < 24) {
    image_bytes += entries[keep].image.size();
    if (image_bytes > 16 * 1024 * 1024)
      break;
    ++keep;
  }
  entries.resize(keep);
  ExpireMediaClipboard();
  RefreshDownloadRowsSoon();
}

void Surface::ShowClipboardPreview(uint64_t id) {
  const auto entry =
      std::ranges::find(media_clipboard_, id, &MediaClipboardEntry::id);
  if (entry == media_clipboard_.end() ||
      entry->expires <= base::TimeTicks::Now())
    return;
  if (!entry->image.empty()) {
    if (PresentMediaPreview(u"Copied Image", {})) {
      media_preview_clipboard_id_ = id;
      data_decoder::DecodeImageIsolated(
          entry->image, data_decoder::mojom::ImageCodec::kDefault, true,
          16 * 1024 * 1024, gfx::Size(), PreparePreviewImage(true));
    }
  } else if (!entry->files.empty()) {
    const auto& path = entry->files.front().path;
    std::string mime;
    net::GetWellKnownMimeTypeFromFile(path, &mime);
    ShowMediaPreview(path, mime);
    if (media_preview_shown_)
      media_preview_clipboard_id_ = id;
  }
}

const Surface::MediaClipboardEntry* Surface::ClipboardDragEntry(
    views::View* sender) const {
  const auto row = media_clipboard_rows_.find(sender);
  if (row == media_clipboard_rows_.end())
    return nullptr;
  const auto entry = std::ranges::find(media_clipboard_, row->second,
                                       &MediaClipboardEntry::id);
  return entry != media_clipboard_.end() &&
                 entry->expires > base::TimeTicks::Now()
             ? &*entry
             : nullptr;
}

void Surface::WriteDragDataForView(views::View* sender,
                                   const gfx::Point&,
                                   ui::OSExchangeData* data) {
  if (GetDragOperationsForView(sender, {}) == 0)
    return;
  if (const auto* entry = ClipboardDragEntry(sender)) {
    if (!entry->text.empty())
      data->SetString(entry->text);
    else if (!entry->image.empty())
      data->SetFileContents(base::FilePath("Copied Image.png"), entry->image);
    else
      data->SetFilenames(entry->files);
  } else if (auto file = media_drag_files_.find(sender);
             file != media_drag_files_.end()) {
    data->SetFilename(file->second);
  }
}

int Surface::GetDragOperationsForView(views::View* sender, const gfx::Point&) {
  if (!download_library_open_ || !IsMediaSection() || HasModalOverlay() ||
      (!media_drag_files_.contains(sender) && !ClipboardDragEntry(sender))) {
    return 0;
  }
  return static_cast<int>(ui::mojom::DragOperation::kCopy);
}

bool Surface::CanStartDragForView(views::View* sender,
                                  const gfx::Point&,
                                  const gfx::Point& point) {
  return GetDragOperationsForView(sender, point) != 0;
}

void Surface::ExpireMediaClipboard() {
  auto& entries = media_clipboard_;
  const auto now = base::TimeTicks::Now();
  const size_t removed = std::erase_if(
      entries, [&](const auto& entry) { return entry.expires <= now; });
  if (removed && media_preview_clipboard_id_ &&
      std::ranges::find(entries, *media_preview_clipboard_id_,
                        &MediaClipboardEntry::id) == entries.end())
    CloseMediaPreview(true);
  if (removed && download_library_open_ && IsMediaSection()) {
    if (media_clipboard_menu_runner_ &&
        media_clipboard_menu_runner_->IsRunning())
      media_clipboard_menu_runner_->Cancel();
    RefreshDownloadRowsSoon();
  }
  if (!entries.empty()) {
    media_clipboard_expiry_.Start(FROM_HERE, entries.back().expires - now,
                                  base::BindOnce(&Surface::ExpireMediaClipboard,
                                                 weak_factory_.GetWeakPtr()));
  }
}

void Surface::InsertMediaClipboardText(uint64_t id) {
  if (!download_library_open_ || !IsMediaSection() || HasModalOverlay())
    return;
  const auto entry =
      std::ranges::find(media_clipboard_, id, &MediaClipboardEntry::id);
  auto* page = window_->active();
  if (entry == media_clipboard_.end() ||
      entry->expires <= base::TimeTicks::Now() || !page || !page_ ||
      page_->web_contents() != page ||
      page->GetBrowserContext()->IsOffTheRecord())
    return;
  auto* frame = page->GetFocusedFrame();
  auto* renderer = page->GetRenderWidgetHostView();
  auto* client = renderer ? renderer->GetTextInputClient() : nullptr;
  if (!frame || !client ||
      client->GetTextInputType() == ui::TEXT_INPUT_TYPE_NONE ||
      client->GetTextInputType() == ui::TEXT_INPUT_TYPE_PASSWORD)
    return;
  const auto document = frame->GetWeakDocumentPtr();
  const auto text = entry->text;
  page_->RequestFocus();
  if (window_->active() == page &&
      document.AsRenderFrameHostIfValid() == page->GetFocusedFrame() &&
      page->GetRenderWidgetHostView() == renderer &&
      client->GetTextInputType() != ui::TEXT_INPUT_TYPE_NONE &&
      client->GetTextInputType() != ui::TEXT_INPUT_TYPE_PASSWORD) {
    client->InsertText(
        text,
        ui::TextInputClient::InsertTextCursorBehavior::kMoveCursorAfterText);
  }
}

void Surface::ShowMediaClipboardOptions() {
  if (!clipboard_options_ || (media_clipboard_menu_runner_ &&
                              media_clipboard_menu_runner_->IsRunning()))
    return;
  media_clipboard_menu_runner_.reset();
  media_clipboard_menu_target_.reset();
  media_clipboard_menu_.Clear();
  media_clipboard_menu_.AddItem(kMenuClipboardPause,
                                media_clipboard_paused_
                                    ? u"Resume Clipboard History"
                                    : u"Pause Clipboard History");
  media_clipboard_menu_.AddItem(kMenuClipboardClear,
                                u"Clear Clipboard History");
  media_clipboard_menu_runner_ =
      std::make_unique<views::MenuRunner>(&media_clipboard_menu_, 0);
  media_clipboard_menu_runner_->RunMenuAt(
      GetWidget(), nullptr, clipboard_options_->GetBoundsInScreen(),
      views::MenuAnchorPosition::kTopRight, ui::mojom::MenuSourceType::kNone);
}

void Surface::RefreshMediaFolders() {
  if (media_folders_loading_)
    return;
  media_folders_loading_ = true;
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock(), base::TaskPriority::USER_VISIBLE},
      base::BindOnce(&ReadLibraryMediaFolders),
      base::BindOnce(
          [](base::WeakPtr<Surface> surface, LibraryMediaScan result) {
            if (!surface)
              return;
            surface->media_folders_loading_ = false;
            surface->media_files_ = std::move(result.first);
            surface->media_folders_notice_ = std::move(result.second);
            surface->media_thumbnails_.clear();
            ++surface->media_thumbnail_revision_;
            if (surface->download_library_open_ && surface->IsMediaSection())
              surface->RefreshDownloadSurfaces();
          },
          weak_factory_.GetWeakPtr()));
}

void Surface::RefreshDownloadSurfaces() {
  if (download_library_open_ && library_section_ == LibrarySection::kSpaces) {
    spaces_manager_->Refresh();
    return;
  }
  if ((media_clipboard_menu_runner_ &&
       media_clipboard_menu_runner_->IsRunning()) ||
      (GetWidget() &&
       (media_drag_files_.contains(GetWidget()->dragged_view()) ||
        media_clipboard_rows_.contains(GetWidget()->dragged_view())))) {
    RefreshDownloadRowsSoon();
    return;
  }
  auto add_label = [](views::View* parent, std::u16string text,
                      bool heading = false) {
    auto* label = parent->AddChildView(std::make_unique<views::Label>(text));
    label->SetAutoColorReadabilityEnabled(false);
    label->SetEnabledColor(heading ? kColorLibraryText
                                   : kColorLibrarySecondary);
    label->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    label->SetElideBehavior(gfx::ELIDE_TAIL);
    if (heading) {
      label->GetViewAccessibility().SetRole(ax::mojom::Role::kHeading);
      label->SetFontList(
          label->font_list().DeriveWithWeight(gfx::Font::Weight::SEMIBOLD));
    }
    return label;
  };
  auto add_button = [](views::View* parent, std::u16string title,
                       base::RepeatingClosure action) {
    auto* button = parent->AddChildView(
        std::make_unique<views::MdTextButton>(std::move(action), title));
    ConfigureLibraryButton(button);
    button->SetCornerRadius(9);
    button->SetElideBehavior(gfx::ELIDE_TAIL);
    button->GetViewAccessibility().SetName(title);
    return button;
  };
  auto add_media_placeholder = [&](std::u16string text) {
    auto* label = add_label(download_results_, std::move(text));
    label->SetHorizontalAlignment(gfx::ALIGN_CENTER);
    label->SetMultiLine(true);
    label->SetBorder(views::CreateEmptyBorder(gfx::Insets(12)));
    label->SetPreferredSize(gfx::Size(1, 72));
    label->SetBackground(
        views::CreateRoundedRectBackground(kColorLibraryTile, 12));
  };
  auto add_download_row = [&](views::View* parent, download::DownloadItem& item,
                              const std::string& profile, bool compact) {
    const auto name = item.GetFileNameToReportUser().LossyDisplayName();
    auto* row = parent->AddChildView(std::make_unique<views::View>());
    row->SetPreferredSize(gfx::Size(1, compact ? 38 : 55));
    auto* layout = row->SetLayoutManager(std::make_unique<views::BoxLayout>(
        views::BoxLayout::Orientation::kHorizontal, gfx::Insets(), 4));
    const LibraryDownloadKey key{profile, item.GetGuid()};
    auto action = [&](LibraryDownloadAction action) {
      return base::BindRepeating(&Surface::RunDownloadAction,
                                 weak_factory_.GetWeakPtr(), key, action);
    };
    auto* select = add_button(
        row, name,
        compact ? action(LibraryDownloadAction::kOpen)
                : base::BindRepeating(&Surface::ShowDownloadDetails,
                                      weak_factory_.GetWeakPtr(), key));
    select->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    SetLibraryButtonIcon(select, name, LibraryMediaGlyph(item.GetMimeType()));
    layout->SetFlexForView(select, 1);
    if (compact)
      select->SetEnabled(CanOpenLibraryDownload(item));
    const bool running = item.GetState() == download::DownloadItem::IN_PROGRESS;
    if (running || item.CanResume()) {
      const bool resume = item.IsPaused() || !running;
      add_button(row, resume ? u"Resume" : u"Pause",
                 action(LibraryDownloadAction::kPauseResume));
      if (!compact && running)
        add_button(row, u"Cancel", action(LibraryDownloadAction::kCancel));
    } else if (CanOpenLibraryDownload(item)) {
      if (!compact)
        add_button(row, u"Open", action(LibraryDownloadAction::kOpen));
      add_button(row, u"Show in Folder",
                 action(LibraryDownloadAction::kReveal));
    }
    if (running && !compact) {
      const int percent = item.PercentComplete();
      add_label(row, item.IsPaused() ? u"Paused"
                     : percent < 0   ? u"Downloading"
                                     : base::NumberToString16(percent) + u"%");
    }
  };
  if (download_peek_shown_) {
    const auto downloads = CurrentDownloads();
    download_peek_->RemoveAllChildViews();
    if (downloads.empty()) {
      add_label(download_peek_, u"No recent downloads")
          ->SetHorizontalAlignment(gfx::ALIGN_CENTER);
    } else {
      const auto profile = window_->PinnedLibraryProfileID();
      for (const auto& item : std::views::take(downloads, 4))
        add_download_row(download_peek_, *item, profile, true);
    }
  }
  if (!download_library_open_) {
    InvalidateLayout();
    return;
  }

  clipboard_options_ = nullptr;
  media_thumbnail_buttons_.clear();
  media_drag_files_.clear();
  media_clipboard_rows_.clear();
  download_results_->RemoveAllChildViews();
  const auto query = base::ToLowerASCII(download_search_->GetText());
  if (library_section_ == LibrarySection::kArchive) {
    const auto entries = window_->PinnedArchiveRows(
        base::UTF16ToUTF8(download_search_->GetText()));
    if (!archive_status_.empty())
      add_label(download_results_, archive_status_)->SetMultiLine(true);
    if (entries && !entries->empty()) {
      for (const auto& entry : *entries) {
        auto* row = download_results_->AddChildView(
            std::make_unique<LibraryArchiveButton>(
                base::BindRepeating(&Surface::RestoreLibraryArchive,
                                    weak_factory_.GetWeakPtr(), entry.id),
                entry.title.empty() ? entry.host : entry.title, entry.host,
                entry.closed, entry.enabled));
        row->SetEnabled(entry.enabled && !archive_restoring_);
      }
    } else {
      auto* gap =
          download_results_->AddChildView(std::make_unique<views::View>());
      gap->SetPreferredSize(gfx::Size(1, 60));
      AddLibraryGlyph(download_results_, "archivebox");
      auto* empty = add_label(download_results_,
                              !entries        ? u"Archive Unavailable"
                              : query.empty() ? u"No Archived Tabs"
                                              : u"No Matches",
                              true);
      empty->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      auto* detail = add_label(
          download_results_,
          query.empty() ? u"Closed tabs appear here. Select one to restore it."
                        : u"Try another search.");
      detail->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      detail->SetMultiLine(true);
    }
    DisableSubpixelRendering(*download_results_);
    InvalidateLayout();
    return;
  }
  struct ListedDownload {
    std::string profile;
    raw_ptr<download::DownloadItem> item;
  };
  std::vector<ListedDownload> downloads;
  for (const auto& [profile, manager] : LibraryDownloadManagers()) {
    if (IsDownloadsSection() && !download_profile_filter_.empty() &&
        download_profile_filter_ != profile)
      continue;
    content::DownloadManager::DownloadVector items;
    manager->GetAllDownloads(&items);
    for (const auto& item : items)
      downloads.push_back({profile, item.get()});
  }
  std::ranges::stable_sort(downloads, std::greater{}, [](const auto& row) {
    return row.item->GetStartTime();
  });

  size_t matches = 0;
  if (IsMediaSection()) {
    auto* clipboard_header =
        download_results_->AddChildView(std::make_unique<views::View>());
    auto* clipboard_layout =
        clipboard_header->SetLayoutManager(std::make_unique<views::BoxLayout>(
            views::BoxLayout::Orientation::kHorizontal));
    clipboard_layout->SetFlexForView(
        add_label(clipboard_header, u"Clipboard", true), 1);
    clipboard_options_ =
        add_button(clipboard_header, u"Clipboard History Options",
                   base::BindRepeating(&Surface::ShowMediaClipboardOptions,
                                       weak_factory_.GetWeakPtr()));
    SetLibraryButtonIcon(clipboard_options_, u"", "ellipsis");
    clipboard_options_->SetPreferredSize(gfx::Size(28, 28));
    const std::u16string clipboard_detail =
        u"This session only. Temporary items disappear after 2 minutes.";
    clipboard_options_->SetTooltipText(clipboard_detail);
    clipboard_options_->GetViewAccessibility().SetName(
        u"Clipboard History Options");
    clipboard_options_->GetViewAccessibility().SetDescription(clipboard_detail);
    if (media_clipboard_paused_)
      add_label(download_results_, u"Clipboard history is paused.");
    size_t clips = 0;
    for (const auto& entry : media_clipboard_) {
      if (entry.expires <= base::TimeTicks::Now())
        continue;
      const bool text = !entry.text.empty();
      const auto full_title =
          text ? entry.text
          : !entry.image.empty()
              ? std::u16string(u"Copied Image")
              : entry.files.front().path.BaseName().LossyDisplayName();
      if (base::ToLowerASCII(full_title).find(query) == std::u16string::npos)
        continue;
      auto title = full_title.substr(0, 160);
      for (auto& ch : title) {
        if (ch == u'\r' || ch == u'\n' || ch == u'\t')
          ch = u' ';
      }
      auto* clip = text ? static_cast<views::MdTextButton*>(
                              download_results_->AddChildView(
                                  std::make_unique<LibraryClipboardButton>(
                                      base::BindRepeating(
                                          &Surface::InsertMediaClipboardText,
                                          weak_factory_.GetWeakPtr(), entry.id),
                                      title)))
                        : add_button(download_results_, title,
                                     base::BindRepeating(
                                         &Surface::ShowClipboardPreview,
                                         weak_factory_.GetWeakPtr(), entry.id));
      ConfigureLibraryButton(clip);
      clip->SetBgColorIdOverride(kColorLibraryClipboard);
      clip->SetHorizontalAlignment(gfx::ALIGN_LEFT);
      clip->SetElideBehavior(gfx::ELIDE_TAIL);
      clip->SetPreferredSize(gfx::Size(1, 54));
      SetLibraryButtonIcon(clip, title,
                           text                  ? "text.alignleft"
                           : entry.image.empty() ? "doc"
                                                 : "photo",
                           18);
      if (entry.thumbnail && !entry.thumbnail->IsEmpty())
        clip->SetImageModel(views::Button::STATE_NORMAL, entry.thumbnail);
      clip->SetTooltipText(text ? u"Double-click or press Return to paste into "
                                  u"the focused page input"
                                : u"Preview");
      clip->set_context_menu_controller(this);
      clip->set_drag_controller(this);
      media_clipboard_rows_.emplace(clip, entry.id);
      ++clips;
    }
    if (!clips)
      add_media_placeholder(query.empty() ? u"Copy text, images or files"
                                          : u"No clipboard matches");
    auto* heading =
        download_results_->AddChildView(std::make_unique<views::View>());
    auto* heading_layout =
        heading->SetLayoutManager(std::make_unique<views::BoxLayout>(
            views::BoxLayout::Orientation::kHorizontal));
    heading_layout->SetFlexForView(add_label(heading, u"Recent Files", true),
                                   1);
    auto* refresh =
        add_button(heading, u"Refresh Media Folders",
                   base::BindRepeating(&Surface::RefreshMediaFolders,
                                       weak_factory_.GetWeakPtr()));
    SetLibraryButtonIcon(refresh, u"", "arrow.clockwise");
    refresh->SetTooltipText(
        u"Refresh Pictures, Videos, Music and Aven Downloads");
    refresh->GetViewAccessibility().SetName(u"Refresh Media Folders");
    refresh->SetPreferredSize(gfx::Size(28, 28));
    if (!media_folders_loading_ && !media_folders_notice_.empty()) {
      refresh->GetViewAccessibility().SetDescription(media_folders_notice_);
      add_label(download_results_, media_folders_notice_)->SetMultiLine(true);
    }
    if (media_folders_loading_ && media_files_.empty())
      add_media_placeholder(u"Loading media…");
    auto* tiles =
        download_results_->AddChildView(std::make_unique<LibraryTiles>());
    bool has_more = false;
    auto add_media_tile = [&](const base::FilePath& path,
                              const std::string& mime) {
      const auto name = path.BaseName().LossyDisplayName();
      if (base::ToLowerASCII(name).find(query) == std::u16string::npos)
        return;
      if (matches == media_file_limit_) {
        has_more = true;
        return;
      }
      auto* tile = tiles->AddChildView(std::make_unique<views::View>());
      auto* tile_layout =
          tile->SetLayoutManager(std::make_unique<views::BoxLayout>(
              views::BoxLayout::Orientation::kVertical, gfx::Insets(), 6));
      auto* preview = add_button(
          tile, name,
          base::BindRepeating(&Surface::ShowMediaPreview,
                              weak_factory_.GetWeakPtr(), path, mime));
      SetLibraryButtonIcon(preview, u"", LibraryMediaGlyph(mime), 22);
      preview->GetViewAccessibility().SetName(name);
      preview->SetTooltipText(name);
      preview->set_drag_controller(this);
      media_drag_files_.emplace(preview, path);
      preview->SetPreferredSize(gfx::Size(1, 94));
      preview->SetBgColorIdOverride(kColorLibraryTile);
      if (mime.starts_with("image/")) {
        media_thumbnail_buttons_.emplace(path, preview);
        const auto image = media_thumbnails_.find(path);
        if (image != media_thumbnails_.end() && !image->second.IsEmpty())
          preview->SetImageModel(views::Button::STATE_NORMAL, image->second);
      }
      auto* caption = add_label(tile, name);
      caption->GetViewAccessibility().SetIsIgnored(true);
      tile_layout->SetFlexForView(caption, 1);
      ++matches;
    };
    auto files = media_files_;
    size_t media_downloads = 0;
    for (const auto& [profile, item] : downloads) {
      if (!CanOpenLibraryDownload(*item) ||
          !IsLibraryMedia(item->GetMimeType()))
        continue;
      files.push_back(
          {item->GetTargetFilePath(), item->GetEndTime(), item->GetMimeType()});
      if (++media_downloads == 500)
        break;
    }
    std::ranges::sort(files, std::greater{}, &LibraryMediaFile::modified);
    base::flat_set<base::FilePath> shown_files;
    for (const auto& file : files) {
      if (shown_files.insert(file.path).second)
        add_media_tile(file.path, file.mime);
      if (has_more)
        break;
    }
    if (has_more) {
      add_button(download_results_, u"Load More",
                 base::BindRepeating(
                     [](base::WeakPtr<Surface> surface) {
                       if (!surface)
                         return;
                       surface->media_file_limit_ += 100;
                       surface->RefreshDownloadRowsSoon();
                     },
                     weak_factory_.GetWeakPtr()));
    }
  } else {
    bool selection_visible = selected_download_.guid.empty();
    std::optional<base::Time> last_day;
    const auto today = base::Time::Now().LocalMidnight();
    const auto yesterday = (today - base::Hours(1)).LocalMidnight();
    for (const auto& [profile, item] : downloads) {
      const auto name = item->GetFileNameToReportUser().LossyDisplayName();
      const auto host = base::UTF8ToUTF16(item->GetURL().host());
      if ((base::ToLowerASCII(name).find(query) == std::u16string::npos &&
           base::ToLowerASCII(host).find(query) == std::u16string::npos) ||
          (download_state_filter_ >= 0 &&
           item->GetState() != download_state_filter_) ||
          (download_kind_filter_ && LibraryFileKind(item->GetMimeType()) !=
                                        kLibraryKinds[download_kind_filter_])) {
        continue;
      }
      if (!item->GetStartTime().is_null()) {
        const auto day = item->GetStartTime().LocalMidnight();
        if (day != last_day) {
          add_label(download_results_,
                    day == today       ? u"Today"
                    : day == yesterday ? u"Yesterday"
                                       : base::TimeFormatShortDate(day),
                    true);
          last_day = day;
        }
      }
      add_download_row(download_results_, *item, profile, false);
      selection_visible |=
          selected_download_ == LibraryDownloadKey{profile, item->GetGuid()};
      ++matches;
    }
    if (!selection_visible)
      ShowDownloadDetails({});
  }
  if (!matches && !(IsMediaSection() && media_folders_loading_)) {
    if (IsMediaSection()) {
      add_media_placeholder(!query.empty() ? u"No matching files"
                            : !media_folders_notice_.empty()
                                ? u"No available media"
                                : u"No recent media");
    } else {
      auto* gap =
          download_results_->AddChildView(std::make_unique<views::View>());
      gap->SetPreferredSize(gfx::Size(1, 60));
      AddLibraryGlyph(download_results_, "arrow.down.to.line");
      const bool no_download_filters =
          query.empty() && download_state_filter_ < 0 &&
          !download_kind_filter_ && download_profile_filter_.empty();
      auto* empty =
          add_label(download_results_,
                    library_profile_loading_  ? u"Loading downloads…"
                    : library_profile_failed_ ? u"Downloads Unavailable"
                    : no_download_filters     ? u"No Downloads Yet"
                                              : u"No Matches");
      empty->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      empty->SetMultiLine(true);
      empty->SetFontList(
          empty->font_list().DeriveWithSizeDelta(3).DeriveWithWeight(
              gfx::Font::Weight::SEMIBOLD));
      auto* subtitle = add_label(
          download_results_,
          library_profile_loading_  ? u""
          : library_profile_failed_ ? u"Some profiles could not be opened."
          : no_download_filters
              ? u"Your downloaded files will appear here."
              : u"Try another search or change your filters.");
      subtitle->SetHorizontalAlignment(gfx::ALIGN_CENTER);
      subtitle->SetMultiLine(true);
    }
  }
  DisableSubpixelRendering(*download_results_);
  StartMediaThumbnail();
  InvalidateLayout();
}

void Surface::SetBrowsingModal(bool modal) {
  if (modal)
    CancelSplitResize();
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
  if (field == download_search_) {
    RefreshDownloadSurfaces();
    return;
  }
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
  if (field == download_search_) {
    if (event.type() == ui::EventType::kKeyPressed &&
        event.key_code() == ui::VKEY_ESCAPE && !field->IsIMEComposing()) {
      if (media_preview_shown_)
        CloseMediaPreview();
      else
        CloseDownloadLibrary();
      return true;
    }
    return false;
  }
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
      return ranked_command_ && !event.IsShiftDown() &&
             Submit(std::nullopt, true);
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

bool Surface::Submit(std::optional<size_t> row, bool provider_only) {
  if (!command_open_ || (provider_only && !ranked_command_))
    return false;
  if (ranked_command_ && split_command_) {
    auto available = base::BindRepeating(
        [](base::WeakPtr<Surface> surface) {
          return surface && surface->GetWidget()->IsActive() &&
                 surface->command_open_ && surface->split_command_;
        },
        weak_factory_.GetWeakPtr());
    const auto result = window_->SubmitSplitCommand(
        row, provider_only, available, available,
        base::BindOnce(&Surface::FinishSplitSubmission,
                       weak_factory_.GetWeakPtr()));
    if (provider_only && result == CommandSubmission::kNone)
      return false;
    FinishSplitSubmission(result);
    return result != CommandSubmission::kNone;
  }
  if (ranked_command_) {
    const auto result = window_->SubmitCommand(row, provider_only);
    switch (result) {
      case CommandSubmission::kDismiss:
        Dismiss();
        break;
      case CommandSubmission::kProvider:
        input_->SetText(u"");
        RefreshCommandRows();
        input_->RequestFocus();
        break;
      case CommandSubmission::kNone:
        if (!provider_only)
          RefreshCommandRows();
        break;
    }
    return result != CommandSubmission::kNone;
  }
  if (!destination_.url.is_valid())
    return false;
  const GURL url = destination_.url;
  const bool new_tab = new_tab_ || destination_.opens_new_tab;
  Dismiss();
  window_->Submit(url, new_tab);
  return true;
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
            base::BindRepeating(base::IgnoreResult(&Surface::Submit),
                                base::Unretained(this),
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
  if (split_resize_ && accelerator.key_code() == ui::VKEY_ESCAPE) {
    CancelSplitResize();
    RestoreBrowsingFocus();
    return true;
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
  if (accelerator.key_code() == ui::VKEY_M && accelerator.IsCtrlDown() &&
      accelerator.IsShiftDown()) {
    if (!download_library_open_)
      OpenDownloadLibrary(true);
    else if (IsMediaSection())
      CloseDownloadLibrary();
    else
      ShowLibrarySection(LibrarySection::kMedia);
    return true;
  }
  const bool close_preview = media_preview_shown_ &&
                             accelerator.key_code() == ui::VKEY_W &&
                             accelerator.IsCtrlDown();
  if (download_library_open_ &&
      (accelerator.key_code() == ui::VKEY_ESCAPE || close_preview)) {
    if (media_preview_shown_)
      CloseMediaPreview();
    else
      CloseDownloadLibrary();
    return true;
  }
  if (download_library_open_ && (!IsMediaSection() || media_preview_shown_))
    return false;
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
