#ifndef AVEN_DESKTOP_LINUX_SPACE_EDITOR_H_
#define AVEN_DESKTOP_LINUX_SPACE_EDITOR_H_

#include <algorithm>
#include <array>
#include <cmath>
#include <iterator>
#include <limits>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "aven_desktop/appearance.h"
#include "aven_desktop/desktop.h"
#include "aven_desktop/space_backdrop.h"
#include "aven_desktop/space_icon_paths.h"
#include "aven_desktop/aven_vector_icons.h"
#include "ui/gfx/paint_vector_icon.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/i18n/break_iterator.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/raw_ref.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/stringprintf.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "cc/paint/paint_flags.h"
#include "third_party/skia/include/core/SkColor.h"
#include "ui/accessibility/ax_enums.mojom.h"
#include "ui/base/models/image_model.h"
#include "ui/base/metadata/metadata_header_macros.h"
#include "ui/base/ui_base_types.h"
#include "ui/color/color_id.h"
#include "ui/color/color_provider.h"
#include "ui/compositor/layer.h"
#include "ui/compositor/layer_animator.h"
#include "ui/gfx/animation/animation.h"
#include "ui/gfx/animation/tween.h"
#include "ui/gfx/canvas.h"
#include "ui/gfx/image/canvas_image_source.h"
#include "ui/native_theme/native_theme.h"
#include "ui/views/accessibility/view_accessibility.h"
#include "ui/views/animation/animation_builder.h"
#include "ui/views/background.h"
#include "ui/views/border.h"
#include "ui/views/controls/button/md_text_button.h"
#include "ui/views/controls/label.h"
#include "ui/views/controls/scroll_view.h"
#include "ui/views/controls/slider.h"
#include "ui/views/controls/textfield/textfield.h"
#include "ui/views/controls/textfield/textfield_controller.h"
#include "ui/views/layout/box_layout.h"
#include "ui/views/view.h"
#include "ui/views/widget/widget.h"

namespace aven {

namespace space_editor {

struct TintPreset {
  std::u16string_view name;
  std::string_view hex;
};

inline constexpr auto kTints = std::to_array<TintPreset>({
    {u"Default", ""},
    {u"Gray", "#777777"},
    {u"Blue", "#6276B8"},
    {u"Lavender", "#8970AD"},
    {u"Steel Blue", "#577C9E"},
    {u"Sage", "#678C78"},
    {u"Rose", "#B17388"},
    {u"Sand", "#AF906B"},
    {u"Clay", "#A36E58"},
    {u"Ruby", "#B85D64"},
    {u"Amber", "#C99151"},
    {u"Teal", "#75A1A0"},
    {u"Olive", "#687A54"},
});

struct GradientPreset {
  std::u16string_view name;
  double hue;
  bool third;
};

inline constexpr auto kGradients = std::to_array<GradientPreset>({
    {u"Dawn", 0.04, false},
    {u"Coast", 0.54, false},
    {u"Dusk", 0.74, false},
    {u"Forest", 0.30, false},
    {u"Aurora", 0.45, true},
    {u"Prism", 0.62, true},
    {u"Orchard", 0.18, true},
    {u"Ember", 0.98, true},
});

inline constexpr double kDefaultSpread = 1.0 / 3;
inline constexpr double kMinSpread = 0.10;
inline constexpr double kMaxSpread = 0.36;

inline std::optional<SpaceBackdropStyle::Gradient> Gradient(
    SpaceGradientResolver resolve,
    double hue,
    double saturation,
    double spread,
    bool third,
    double* resolved_spread = nullptr) {
  SpaceBackdropStyle::Gradient result{{}, 0, third};
  if (!resolve || !resolve(third ? 3 : 2, hue, spread, saturation, -1, 0, 0,
                           &result.hues[0], &result.hues[1], &result.hues[2],
                           &spread, &result.saturation)) {
    return std::nullopt;
  }
  if (resolved_spread)
    *resolved_spread = spread;
  return result;
}

inline std::optional<SkColor> Tint(std::string_view value) {
  unsigned rgb = 0;
  if (value.size() != 7 || value.front() != '#' ||
      !std::ranges::all_of(
          value.substr(1),
          [](char digit) { return base::IsHexDigit(digit); }) ||
      !base::HexStringToUInt(value.substr(1), &rgb)) {
    return std::nullopt;
  }
  return SkColorSetA(rgb, SK_AlphaOPAQUE);
}

inline bool SingleCharacter(std::u16string_view value) {
  base::i18n::BreakIterator iterator(
      value, base::i18n::BreakIterator::BREAK_CHARACTER);
  return iterator.Init() && iterator.Advance() && !iterator.Advance();
}

class IconImage final : public gfx::CanvasImageSource {
 public:
  IconImage(const linux_ui::SpaceIconPreset& icon, SkColor color, int size)
      : CanvasImageSource(gfx::Size(size, size)), icon_(icon), color_(color) {}

  void Draw(gfx::Canvas* canvas) override;

 private:
  const raw_ref<const linux_ui::SpaceIconPreset> icon_;
  const SkColor color_;
};

class SwatchImage final : public gfx::CanvasImageSource {
 public:
  SwatchImage(gfx::Size size,
              SkColor base,
              std::optional<SkColor> tint,
              std::optional<SpaceBackdropStyle::Gradient> gradient,
              bool dark)
      : CanvasImageSource(size),
        base_(base),
        tint_(tint),
        gradient_(std::move(gradient)),
        dark_(dark) {}

  void Draw(gfx::Canvas* canvas) override;

 private:
  const SkColor base_;
  const std::optional<SkColor> tint_;
  const std::optional<SpaceBackdropStyle::Gradient> gradient_;
  const bool dark_;
};

inline void IconImage::Draw(gfx::Canvas* canvas) {
  gfx::PaintVectorIcon(canvas, icons::Vector(icon_->symbol), size_.width(),
                       color_);
}

inline void SwatchImage::Draw(gfx::Canvas* canvas) {
  const auto colors =
      gradient_ ? std::optional(desktop::appearance::SpaceGradientColors(
                      gradient_->hues, gradient_->saturation, dark_,
                      gradient_->third))
                : std::nullopt;
  PaintSpaceBackdrop(canvas, gfx::Rect(size_), base_, tint_, colors, {1, 1});
}

}  // namespace space_editor

// The window owns the draft and destroys this view before releasing it.
class SpaceEditor final : public views::View,
                          private views::TextfieldController,
                          private views::SliderListener {
  METADATA_HEADER(SpaceEditor, views::View)

 public:
  SpaceEditor(SpaceEditorDraft& draft,
              SpaceGradientResolver resolve_gradient,
              base::RepeatingClosure on_valid_edit,
              base::RepeatingClosure on_discard);
  ~SpaceEditor() override;

  void FocusName() {
    name_->RequestFocus();
    name_->SelectAll(false);
  }

  void FocusTheme() {
    ShowTheme(true);
    theme_tab_->RequestFocus();
  }

  bool IsComposingText() const {
    return (name_->HasFocus() && name_->IsIMEComposing()) ||
           (symbol_->HasFocus() && symbol_->IsIMEComposing()) ||
           (tint_->HasFocus() && tint_->IsIMEComposing());
  }

  void SetStatus(std::u16string status) {
    save_status_ = std::move(status);
    discard_->SetVisible(!save_status_.empty());
    UpdateStatus();
  }

  void OnThemeChanged() override;

 private:
  using Orientation = views::BoxLayout::Orientation;
  static constexpr int kChoiceHeight = 34;

  static views::View* Row(views::View* parent) {
    auto* row = parent->AddChildView(std::make_unique<views::View>());
    auto* layout = row->SetLayoutManager(std::make_unique<views::BoxLayout>(
        Orientation::kHorizontal, gfx::Insets(), 6));
    layout->set_cross_axis_alignment(
        views::BoxLayout::CrossAxisAlignment::kCenter);
    return row;
  }

  static views::View* Column(views::View* parent) {
    auto* column = parent->AddChildView(std::make_unique<views::View>());
    column->SetLayoutManager(std::make_unique<views::BoxLayout>(
        Orientation::kVertical, gfx::Insets(), 8));
    return column;
  }

  static views::Label* Label(views::View* parent, std::u16string_view text) {
    auto* label = parent->AddChildView(std::make_unique<views::Label>(text));
    // The rounded card and animated scroll viewport paint on translucent
    // layers.
    label->SetSubpixelRenderingEnabled(false);
    label->SetAutoColorReadabilityEnabled(false);
    label->SetEnabledColor(ui::kColorSysOnSurface);
    label->SetHorizontalAlignment(gfx::ALIGN_LEFT);
    return label;
  }

  static views::MdTextButton* Button(views::View* parent,
                                     std::u16string_view text,
                                     base::RepeatingClosure action) {
    auto* button = parent->AddChildView(
        std::make_unique<views::MdTextButton>(std::move(action), text));
    button->SetTextSubpixelRenderingEnabled(false);
    button->SetEnabledTextColors(ui::ColorVariant(ui::kColorSysOnSurface));
    button->SetStyle(ui::ButtonStyle::kText);
    button->SetCornerRadius(8);
    button->SetFocusBehavior(views::View::FocusBehavior::ALWAYS);
    button->SetRequestFocusOnPress(true);
    return button;
  }

  static views::MdTextButton* Choice(views::View* row,
                                     std::u16string_view text,
                                     std::u16string_view name,
                                     base::RepeatingClosure action,
                                     bool square) {
    auto* button = Button(row, text, std::move(action));
    button->SetMinSize(gfx::Size());
    button->SetCustomPadding(gfx::Insets());
    button->SetPreferredSize(
        gfx::Size(square ? kChoiceHeight : 32, kChoiceHeight));
    button->SetTooltipText(std::u16string(name));
    button->GetViewAccessibility().SetName(std::u16string(name));
    if (!square) {
      static_cast<views::BoxLayout*>(row->GetLayoutManager())
          ->SetFlexForView(button, 1);
    }
    return button;
  }

  views::Textfield* Field(views::View* parent,
                          std::u16string_view name,
                          std::u16string_view value) {
    auto* field = parent->AddChildView(std::make_unique<views::Textfield>());
    field->GetViewAccessibility().SetName(std::u16string(name));
    field->SetText(value);
    field->SetController(this);
    return field;
  }

  void BuildIdentity() {
    auto* identity = Row(identity_);
    identity->SetBorder(views::CreateEmptyBorder(12));
    identity->SetBackground(
        views::CreateRoundedRectBackground(ui::kColorSysSurfaceContainer, 12));
    icon_preview_ = Button(identity, {}, {});
    icon_preview_->SetFocusBehavior(views::View::FocusBehavior::NEVER);
    icon_preview_->SetCanProcessEventsWithinSubtree(false);
    icon_preview_->SetPreferredSize(gfx::Size(52, 52));
    icon_preview_->SetCornerRadius(12);
    icon_preview_->GetViewAccessibility().SetRole(ax::mojom::Role::kImage);
    auto* name_box = Column(identity);
    Label(name_box, u"Name");
    name_ = Field(name_box, u"Space name", draft_->name);
    name_->SetPreferredSize(gfx::Size(180, 30));
    name_->SetFontList(
        name_->GetFontList().DeriveWithWeight(gfx::Font::Weight::SEMIBOLD));
    static_cast<views::BoxLayout*>(identity->GetLayoutManager())
        ->SetFlexForView(name_box, 1);

    auto* icons = Column(identity_);
    icons->SetBorder(views::CreateEmptyBorder(12));
    icons->SetBackground(
        views::CreateRoundedRectBackground(ui::kColorSysSurfaceContainer, 12));
    Label(icons, u"Icon");
    auto* picker = icons->AddChildView(std::make_unique<views::ScrollView>());
    picker->SetBackgroundColor(std::nullopt);
    picker->SetHorizontalScrollBarMode(
        views::ScrollView::ScrollBarMode::kDisabled);
    picker->ClipHeightTo(194, 194);
    picker->GetViewAccessibility().SetName(u"Space icons");
    auto* grid = picker->SetContents(std::make_unique<views::View>());
    grid->SetLayoutManager(std::make_unique<views::BoxLayout>(
        Orientation::kVertical, gfx::Insets(), 6));
    views::View* row = nullptr;
    for (size_t i = 0; i < icon_buttons_.size(); ++i) {
      if (i % 6 == 0)
        row = Row(grid);
      const auto& icon = linux_ui::kSpaceIcons[i];
      icon_buttons_[i] = Choice(row, {}, base::ASCIIToUTF16(icon.name),
                                base::BindRepeating(&SpaceEditor::SetIconPreset,
                                                    base::Unretained(this), i),
                                /*square=*/true);
      static_cast<views::BoxLayout*>(row->GetLayoutManager())
          ->SetFlexForView(icon_buttons_[i], 1);
    }
    symbol_ =
        Field(icons, u"Space symbol",
              space_editor::SingleCharacter(draft_->symbol) ? draft_->symbol
                                                            : std::u16string());
    symbol_->SetPlaceholderText(u"Custom emoji");
  }

  void BuildTheme() {
    auto* appearances = Row(theme_);
    for (size_t i = 0; i < appearance_buttons_.size(); ++i) {
      constexpr std::array<std::u16string_view, 3> labels = {u"Auto", u"Light",
                                                             u"Dark"};
      constexpr std::array<std::optional<bool>, 3> modes = {std::nullopt, false,
                                                            true};
      appearance_buttons_[i] =
          Choice(appearances, labels[i], i ? labels[i] : u"Automatic",
                 base::BindRepeating(&SpaceEditor::SetAppearance,
                                     base::Unretained(this), modes[i]),
                 /*square=*/false);
    }
    theme_preview_ = Button(theme_, {}, {});
    theme_preview_->SetPreferredSize(gfx::Size(300, 58));
    theme_preview_->SetFocusBehavior(views::View::FocusBehavior::NEVER);
    theme_preview_->SetCanProcessEventsWithinSubtree(false);
    theme_preview_->GetViewAccessibility().SetRole(ax::mojom::Role::kImage);
    theme_preview_->GetViewAccessibility().SetName(u"Space theme preview");

    Label(theme_, u"Solid Colors");
    views::View* row = nullptr;
    for (size_t i = 0; i < tint_buttons_.size(); ++i) {
      if (i % 7 == 0)
        row = Row(theme_);
      tint_buttons_[i] =
          Choice(row, i == 0 ? u"◐" : u"", space_editor::kTints[i].name,
                 base::BindRepeating(&SpaceEditor::SetTintPreset,
                                     base::Unretained(this), i),
                 /*square=*/true);
    }
    Label(theme_, u"Gradients");
    auto* gradients = Row(theme_);
    for (size_t i = 0; i < gradient_buttons_.size(); ++i) {
      gradient_buttons_[i] =
          Choice(gradients, {}, space_editor::kGradients[i].name,
                 base::BindRepeating(&SpaceEditor::SetGradientPreset,
                                     base::Unretained(this), i),
                 /*square=*/true);
    }

    auto* gradient_controls = Row(theme_);
    gradient_mode_ = Button(gradient_controls, u"Gradient",
                            base::BindRepeating(&SpaceEditor::SetLastGradient,
                                                base::Unretained(this)));
    remove_color_ = Choice(gradient_controls, u"−", u"Remove Color",
                           base::BindRepeating(&SpaceEditor::ChangeColorCount,
                                               base::Unretained(this), -1),
                           /*square=*/true);
    add_color_ = Choice(gradient_controls, u"+", u"Add Color",
                        base::BindRepeating(&SpaceEditor::ChangeColorCount,
                                            base::Unretained(this), 1),
                        /*square=*/true);

    tint_row_ = Column(theme_);
    Label(tint_row_, u"Custom Solid Color");
    tint_ = Field(tint_row_, u"Space tint",
                  base::ASCIIToUTF16(draft_->backdrop.tint));
    tint_->SetPlaceholderText(u"#RRGGBB");
    hue_ = MakeSlider(u"Hue");
    saturation_ = MakeSlider(u"Saturation");
    spread_ = MakeSlider(u"Spread");
    opacity_ = MakeSlider(u"Opacity");
    if (!resolve_gradient_) {
      for (const auto& button : gradient_buttons_)
        button->SetEnabled(false);
      gradient_mode_->SetEnabled(false);
      hue_.slider->SetEnabled(false);
      saturation_.slider->SetEnabled(false);
      spread_.slider->SetEnabled(false);
    }
  }

  struct SliderRow {
    raw_ptr<views::View> view;
    raw_ptr<views::Slider> slider;
    raw_ptr<views::Label> value;
  };

  SliderRow MakeSlider(std::u16string_view name) {
    auto* row = Row(theme_);
    auto* label = Label(row, name);
    label->SetPreferredSize(gfx::Size(75, 24));
    auto* slider = row->AddChildView(std::make_unique<views::Slider>(
        static_cast<views::SliderListener*>(this)));
    slider->GetViewAccessibility().SetName(std::u16string(name));
    slider->SetRenderingStyle(views::Slider::RenderingStyle::kMinimalStyle);
    auto* value = Label(row, {});
    value->SetPreferredSize(gfx::Size(40, 24));
    value->GetViewAccessibility().SetIsIgnored(true);
    static_cast<views::BoxLayout*>(row->GetLayoutManager())
        ->SetFlexForView(slider, 1);
    return {row, slider, value};
  }

  static void SetSlider(const SliderRow& row,
                        double value,
                        double unit,
                        const char16_t* suffix) {
    row.slider->SetValue(value);
    const auto label = base::NumberToString16(std::lround(unit)) + suffix;
    row.value->SetText(label);
    row.slider->GetViewAccessibility().SetValue(label);
  }

  static void SetIcon(views::MdTextButton* button,
                      const linux_ui::SpaceIconPreset& icon,
                      SkColor color,
                      int size) {
    button->SetImageModel(
        views::Button::STATE_NORMAL,
        ui::ImageModel::FromImageSkia(
            gfx::CanvasImageSource::MakeImageSkia<space_editor::IconImage>(
                icon, color, size)));
  }

  static void SetSwatch(views::MdTextButton* button,
                        gfx::Size size,
                        SkColor base,
                        std::optional<SkColor> tint,
                        std::optional<SpaceBackdropStyle::Gradient> gradient,
                        bool dark) {
    button->SetImageModel(
        views::Button::STATE_NORMAL,
        ui::ImageModel::FromImageSkia(
            gfx::CanvasImageSource::MakeImageSkia<space_editor::SwatchImage>(
                size, base, tint, std::move(gradient), dark)));
  }

  void ShowTheme(bool theme) {
    if (theme_->GetVisible() == theme)
      return;
    identity_->SetVisible(!theme);
    theme_->SetVisible(theme);
    const auto duration =
        gfx::Animation::RichAnimationDuration(base::Milliseconds(240));
    scroll_->SetPaintToLayer();
    auto* layer = scroll_->layer();
    layer->SetFillsBoundsOpaquely(false);
    layer->GetAnimator()->AbortAllAnimations();
    const bool animate =
        !duration.is_zero() && !gfx::Animation::PrefersReducedMotion();
    layer->SetOpacity(animate ? 0.55f : 1.0f);
    if (animate) {
      views::AnimationBuilder().Once().SetDuration(duration).SetOpacity(
          layer, 1.0f, gfx::Tween::EASE_OUT);
    }
    scroll_->ScrollToPosition(scroll_->vertical_scroll_bar(), 0);
    if (theme)
      theme_tab_->RequestFocus();
    else
      identity_tab_->RequestFocus();
    UpdateControls();
    InvalidateLayout();
  }

  void SetAppearance(std::optional<bool> dark) {
    if (draft_->backdrop.dark == dark)
      return;
    draft_->backdrop.dark = dark;
    Publish();
  }

  void SetIconPreset(size_t index) {
    if (symbol_->IsIMEComposing())
      return;
    symbol_->SetText({});
    draft_->symbol = base::ASCIIToUTF16(linux_ui::kSpaceIcons[index].symbol);
    Publish();
  }

  void SetTintPreset(size_t index) {
    SetTint(std::string(space_editor::kTints[index].hex));
  }

  void SetTint(std::string hex) {
    draft_->backdrop.tint = std::move(hex);
    draft_->backdrop.gradient.reset();
    tint_->SetText(base::ASCIIToUTF16(draft_->backdrop.tint));
    Publish();
  }

  void SetGradientPreset(size_t index) {
    const auto& preset = space_editor::kGradients[index];
    SetGradient(preset.hue, 0.70, space_editor::kDefaultSpread, preset.third);
  }

  void SetLastGradient() {
    if (draft_->backdrop.gradient || !last_gradient_)
      return;
    SetGradient(last_gradient_->hues[0], last_gradient_->saturation,
                draft_->gradient_spread, last_gradient_->third);
  }

  void SetGradient(double hue, double saturation, double spread, bool third) {
    const auto gradient =
        space_editor::Gradient(resolve_gradient_, hue, saturation, spread,
                               third, &draft_->gradient_spread);
    if (!gradient)
      return;
    last_gradient_ = gradient;
    draft_->backdrop.gradient = last_gradient_;
    draft_->backdrop.tint.clear();
    tint_->SetText({});
    Publish();
  }

  void ChangeColorCount(int change) {
    if (!resolve_gradient_ || !last_gradient_)
      return;
    const auto& current = draft_->backdrop.gradient;
    const int count = current ? (current->third ? 3 : 2) : 1;
    const int next = count + change;
    if (next < 1 || next > 3)
      return;
    if (next == 1) {
      const SkScalar hsv[] = {static_cast<SkScalar>(current->hues[0] * 360),
                              static_cast<SkScalar>(current->saturation),
                              0.98f};
      const auto color = SkHSVToColor(hsv);
      SetTint(base::StringPrintf("#%02X%02X%02X", SkColorGetR(color),
                                 SkColorGetG(color), SkColorGetB(color)));
      return;
    }
    if (current) {
      SetGradient(current->hues[0], current->saturation,
                  draft_->gradient_spread, next == 3);
      return;
    }
    SkScalar hsv[3];
    SkColorToHSV(space_editor::Tint(draft_->backdrop.tint).value_or(0xff777777),
                 hsv);
    SetGradient(hsv[1] > 0 ? hsv[0] / 360 : last_gradient_->hues[0], hsv[1],
                draft_->gradient_spread, false);
  }

  void ContentsChanged(views::Textfield* field,
                       const std::u16string& value) override;

  void SliderValueChanged(views::Slider* slider,
                          float value,
                          float previous_value,
                          views::SliderChangeReason reason) override;

  void UpdateStatus() {
    std::u16string text = save_status_;
    const auto tint = base::TrimWhitespace(tint_->GetText(), base::TRIM_ALL);
    const auto symbol =
        base::TrimWhitespace(symbol_->GetText(), base::TRIM_ALL);
    if (text.empty() && theme_->GetVisible() && !draft_->backdrop.gradient &&
        !tint.empty() && !tint_->IsIMEComposing() &&
        !space_editor::Tint(base::UTF16ToUTF8(tint))) {
      text = u"Enter a color in #RRGGBB format. The last valid color is kept.";
    } else if (text.empty() && theme_->GetVisible() && !resolve_gradient_) {
      text = u"Gradient editing is unavailable.";
    } else if (text.empty() && identity_->GetVisible()) {
      if (!name_->IsIMEComposing() &&
          base::TrimWhitespace(name_->GetText(), base::TRIM_ALL).empty()) {
        text = u"A blank name keeps the saved name.";
      } else if (name_->GetText().find(u'\0') != std::u16string_view::npos) {
        text = u"Space names cannot contain null characters.";
      } else if (!symbol.empty() && !symbol_->IsIMEComposing() &&
                 (symbol.find(u'\0') != std::u16string_view::npos ||
                  !space_editor::SingleCharacter(symbol))) {
        text = u"Enter one character for the custom symbol.";
      }
    }
    if (text == status_->GetText())
      return;
    status_->SetText(text);
    status_->SetVisible(!text.empty());
    if (!text.empty())
      status_->GetViewAccessibility().AnnouncePolitely(text);
  }

  void SelectChoice(views::MdTextButton* button, bool selected) {
    button->GetViewAccessibility().SetIsSelected(selected);
    const auto* widget = GetWidget();
    const auto* native = widget ? widget->GetNativeTheme() : nullptr;
    const auto* colors = GetColorProvider();
    const bool contrast =
        native &&
        (native->forced_colors() != ui::ColorProviderKey::ForcedColors::kNone ||
         native->preferred_contrast() ==
             ui::NativeTheme::PreferredContrast::kMore);
    button->SetEnabledTextColors(
        contrast ? std::nullopt
                 : std::optional(ui::ColorVariant(ui::kColorSysOnSurface)));
    button->SetStyle(contrast && selected ? ui::ButtonStyle::kTonal
                                          : ui::ButtonStyle::kText);
    if (!colors || contrast) {
      button->SetBgColorOverrideDeprecated(std::nullopt);
      button->SetStrokeColorOverrideDeprecated(std::nullopt);
      return;
    }
    const auto foreground = colors->GetColor(ui::kColorSysOnSurface);
    const auto accent = colors->GetColor(ui::kColorSysPrimary);
    button->SetBgColorOverrideDeprecated(
        selected ? SkColorSetA(accent, 51) : SkColorSetA(foreground, 11));
    button->SetStrokeColorOverrideDeprecated(
        selected ? std::optional(SkColorSetA(accent, 179)) : std::nullopt);
  }

  void UpdateControls() {
    using namespace space_editor;
    const bool show_theme = theme_->GetVisible();
    SelectChoice(theme_tab_, show_theme);
    SelectChoice(identity_tab_, !show_theme);
    const auto& style = draft_->backdrop;
    const auto& gradient = style.gradient;
    if (const auto* colors = GetColorProvider()) {
      const auto base = colors->GetColor(ui::kColorSysSurface);
      SetSwatch(theme_preview_, gfx::Size(288, 48), base, Tint(style.tint),
                gradient, style.dark.value_or(SkColorGetR(base) < 128));
    }
    for (size_t i = 0; i < icon_buttons_.size(); ++i) {
      SelectChoice(icon_buttons_[i],
                   draft_->symbol ==
                       base::ASCIIToUTF16(linux_ui::kSpaceIcons[i].symbol));
    }
    const auto* icon =
        linux_ui::FindSpaceIcon(base::UTF16ToUTF8(draft_->symbol));
    if (const auto* colors = GetColorProvider(); colors && icon) {
      SetIcon(icon_preview_, *icon, colors->GetColor(ui::kColorSysOnSurface),
              24);
    } else {
      icon_preview_->SetImageModel(views::Button::STATE_NORMAL, std::nullopt);
    }
    icon_preview_->SetText(icon ? std::u16string() : draft_->symbol);
    icon_preview_->GetViewAccessibility().SetName(
        u"Space icon preview, " +
        (icon ? base::ASCIIToUTF16(icon->name) : u"Custom"));
    SelectChoice(appearance_buttons_[0], !style.dark.has_value());
    SelectChoice(appearance_buttons_[1], style.dark == false);
    SelectChoice(appearance_buttons_[2], style.dark == true);
    for (size_t i = 0; i < tint_buttons_.size(); ++i) {
      SelectChoice(tint_buttons_[i],
                   !gradient && base::EqualsCaseInsensitiveASCII(
                                    style.tint, kTints[i].hex));
    }
    for (size_t i = 0; i < gradient_buttons_.size(); ++i) {
      const auto& preset = kGradients[i];
      SelectChoice(gradient_buttons_[i],
                   gradient && gradient->third == preset.third &&
                       std::abs(gradient->hues[0] - preset.hue) < 1e-6 &&
                       std::abs(gradient->saturation - 0.70) < 1e-6 &&
                       (!gradient->third || std::abs(draft_->gradient_spread -
                                                     kDefaultSpread) < 1e-6));
    }
    SelectChoice(gradient_mode_, gradient.has_value());
    SelectChoice(remove_color_, false);
    SelectChoice(add_color_, false);
    remove_color_->SetEnabled(resolve_gradient_ && gradient);
    add_color_->SetEnabled(resolve_gradient_ &&
                           (!gradient || !gradient->third));
    tint_row_->SetVisible(!gradient);
    hue_.view->SetVisible(gradient.has_value());
    saturation_.view->SetVisible(gradient.has_value());
    spread_.view->SetVisible(gradient && gradient->third);
    if (gradient) {
      SetSlider(hue_, gradient->hues[0], gradient->hues[0] * 360, u"°");
      SetSlider(saturation_, gradient->saturation, gradient->saturation * 100,
                u"%");
      SetSlider(
          spread_,
          (draft_->gradient_spread - kMinSpread) / (kMaxSpread - kMinSpread),
          draft_->gradient_spread * 100, u"%");
    }
    SetSlider(opacity_, style.opacity, style.opacity * 100, u"%");
    UpdateStatus();
  }

  void Publish() {
    UpdateControls();
    on_valid_edit_.Run();
  }

  const raw_ref<SpaceEditorDraft> draft_;
  const SpaceGradientResolver resolve_gradient_;
  const base::RepeatingClosure on_valid_edit_;
  std::optional<SpaceBackdropStyle::Gradient> last_gradient_;
  std::u16string save_status_;
  raw_ptr<views::ScrollView> scroll_ = nullptr;
  raw_ptr<views::View> identity_ = nullptr;
  raw_ptr<views::View> theme_ = nullptr;
  raw_ptr<views::MdTextButton> identity_tab_ = nullptr;
  raw_ptr<views::MdTextButton> theme_tab_ = nullptr;
  raw_ptr<views::MdTextButton> icon_preview_ = nullptr;
  raw_ptr<views::MdTextButton> theme_preview_ = nullptr;
  raw_ptr<views::MdTextButton> gradient_mode_ = nullptr;
  raw_ptr<views::MdTextButton> remove_color_ = nullptr;
  raw_ptr<views::MdTextButton> add_color_ = nullptr;
  raw_ptr<views::Textfield> name_ = nullptr;
  raw_ptr<views::Textfield> symbol_ = nullptr;
  raw_ptr<views::View> tint_row_ = nullptr;
  raw_ptr<views::Textfield> tint_ = nullptr;
  raw_ptr<views::Label> status_ = nullptr;
  raw_ptr<views::MdTextButton> discard_ = nullptr;
  std::array<raw_ptr<views::MdTextButton>, linux_ui::kSpaceIcons.size()>
      icon_buttons_{};
  std::array<raw_ptr<views::MdTextButton>, 3> appearance_buttons_{};
  std::array<raw_ptr<views::MdTextButton>, std::size(space_editor::kTints)>
      tint_buttons_{};
  std::array<raw_ptr<views::MdTextButton>, std::size(space_editor::kGradients)>
      gradient_buttons_{};
  SliderRow hue_{};
  SliderRow saturation_{};
  SliderRow spread_{};
  SliderRow opacity_{};
};

inline SpaceEditor::SpaceEditor(SpaceEditorDraft& draft,
                                SpaceGradientResolver resolve_gradient,
                                base::RepeatingClosure on_valid_edit,
                                base::RepeatingClosure on_discard)
    : draft_(draft),
      resolve_gradient_(resolve_gradient),
      on_valid_edit_(std::move(on_valid_edit)),
      last_gradient_(draft.backdrop.gradient) {
  if (!last_gradient_) {
    last_gradient_ = space_editor::Gradient(
        resolve_gradient_, 0.61, 0.70, space_editor::kDefaultSpread, false);
  }
  constexpr int radius = 16;
  SetBackground(
      views::CreateRoundedRectBackground(ui::kColorSysSurface, radius));
  SetBorder(
      views::CreateRoundedRectBorder(1, radius, ui::kColorSysNeutralOutline));
  GetViewAccessibility().SetRole(ax::mojom::Role::kDialog);
  GetViewAccessibility().SetName(u"Edit Space");
  GetViewAccessibility().SetIsModal(true);
  auto* layout = SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical, gfx::Insets(14), 10));
  layout->set_cross_axis_alignment(
      views::BoxLayout::CrossAxisAlignment::kStretch);

  auto* header = Row(this);
  auto* heading = Label(header, u"Edit Space");
  heading->GetViewAccessibility().SetRole(ax::mojom::Role::kHeading);
  static_cast<views::BoxLayout*>(header->GetLayoutManager())
      ->SetFlexForView(heading, 1);
  auto* sections = Row(header);
  sections->SetBackground(
      views::CreateRoundedRectBackground(ui::kColorSysSurfaceContainer, 9));
  identity_tab_ = Button(sections, u"Identity",
                         base::BindRepeating(&SpaceEditor::ShowTheme,
                                             base::Unretained(this), false));
  theme_tab_ = Button(sections, u"Theme",
                      base::BindRepeating(&SpaceEditor::ShowTheme,
                                          base::Unretained(this), true));
  for (auto* tab : {identity_tab_.get(), theme_tab_.get()}) {
    tab->SetMinSize(gfx::Size());
    tab->SetCustomPadding(gfx::Insets::VH(0, 4));
    tab->SetPreferredSize(gfx::Size(65, 30));
  }

  scroll_ = AddChildView(std::make_unique<views::ScrollView>());
  scroll_->SetBackgroundColor(std::nullopt);
  scroll_->SetHorizontalScrollBarMode(
      views::ScrollView::ScrollBarMode::kDisabled);
  scroll_->ClipHeightTo(0, std::numeric_limits<int>::max());
  scroll_->GetViewAccessibility().SetName(u"Space editor controls");
  layout->SetFlexForView(scroll_, 1);
  auto* body = scroll_->SetContents(std::make_unique<views::View>());
  body->SetLayoutManager(std::make_unique<views::BoxLayout>(
      views::BoxLayout::Orientation::kVertical));
  identity_ = Column(body);
  theme_ = Column(body);
  BuildIdentity();
  BuildTheme();
  status_ = Label(this, {});
  status_->SetMultiLine(true);
  status_->GetViewAccessibility().SetRole(ax::mojom::Role::kStatus);
  status_->SetVisible(false);
  discard_ = Button(this, u"Discard Unsaved Changes", std::move(on_discard));
  discard_->SetVisible(false);
  theme_->SetVisible(false);
  UpdateControls();
}

inline SpaceEditor::~SpaceEditor() = default;

inline void SpaceEditor::OnThemeChanged() {
  views::View::OnThemeChanged();
  const auto* colors = GetColorProvider();
  if (!colors)
    return;
  const auto color = colors->GetColor(ui::kColorSysOnSurface);
  for (size_t i = 0; i < icon_buttons_.size(); ++i) {
    SetIcon(icon_buttons_[i], linux_ui::kSpaceIcons[i], color, 18);
  }
  const auto base = colors->GetColor(ui::kColorSysSurface);
  const bool dark = SkColorGetR(base) < 128;
  for (size_t i = 0; i < tint_buttons_.size(); ++i) {
    if (auto tint = space_editor::Tint(space_editor::kTints[i].hex)) {
      SetSwatch(tint_buttons_[i], gfx::Size(16, 16), base, tint, std::nullopt,
                dark);
    }
  }
  for (size_t i = 0; i < gradient_buttons_.size(); ++i) {
    const auto& preset = space_editor::kGradients[i];
    SetSwatch(
        gradient_buttons_[i], gfx::Size(21, 16), base, std::nullopt,
        space_editor::Gradient(resolve_gradient_, preset.hue, 0.70,
                               space_editor::kDefaultSpread, preset.third),
        dark);
  }
  UpdateControls();
}

inline void SpaceEditor::ContentsChanged(views::Textfield* field,
                                         const std::u16string& value) {
  if (field->IsIMEComposing())
    return;
  if (value.find(u'\0') != std::u16string::npos) {
    UpdateStatus();
    return;
  }
  auto text = base::TrimWhitespace(value, base::TRIM_ALL);
  if (field == name_ && value != draft_->name) {
    draft_->name = value;
    Publish();
    return;
  } else if (field == symbol_) {
    if (text.empty() && space_editor::SingleCharacter(draft_->symbol))
      text = u"circle.fill";
    if ((text == u"circle.fill" || space_editor::SingleCharacter(text)) &&
        text != draft_->symbol) {
      draft_->symbol = text;
      Publish();
      return;
    }
  } else if (field == tint_ && !draft_->backdrop.gradient) {
    auto hex = base::ToUpperASCII(base::UTF16ToUTF8(text));
    if (space_editor::Tint(hex) && hex != draft_->backdrop.tint) {
      draft_->backdrop.tint = std::move(hex);
      Publish();
      return;
    }
  }
  UpdateStatus();
}

inline void SpaceEditor::SliderValueChanged(views::Slider* slider,
                                            float value,
                                            float,
                                            views::SliderChangeReason reason) {
  if (reason != views::SliderChangeReason::kByUser)
    return;
  if (slider == opacity_.slider) {
    draft_->opacity = value;
    draft_->backdrop.opacity = value;
    Publish();
    return;
  }
  if (const auto& gradient = draft_->backdrop.gradient) {
    using namespace space_editor;
    const double hue = slider == hue_.slider
                           ? std::min<double>(value, std::nextafter(1.0, 0.0))
                           : gradient->hues[0];
    const double saturation =
        slider == saturation_.slider ? value : gradient->saturation;
    const double spread = slider == spread_.slider
                              ? std::lerp(kMinSpread, kMaxSpread, value)
                              : draft_->gradient_spread;
    SetGradient(hue, saturation, spread, gradient->third);
  }
}

}  // namespace aven

#endif  // AVEN_DESKTOP_LINUX_SPACE_EDITOR_H_
