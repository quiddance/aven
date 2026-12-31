//! Platform presentation parameters. The host owns panel chrome and placement.
use eidos::{
    style, Align, ButtonVariant, Element, GridPlacement, GridTrack, Justify, Signal, TrackSize, Ui,
};

pub(crate) const WINDOWS: bool = cfg!(target_os = "windows");
pub const HEIGHT: u16 = if WINDOWS { 46 } else { 40 };

#[cfg(not(all(target_os = "macos", feature = "apple-templates")))]
const ICON_FAMILY: &str = if WINDOWS {
    "ms-appx:///AvenIcons.ttf#Aven Interface Icons"
} else {
    "Aven Interface Icons"
};

fn compact(ui: &Ui, outer_width: Signal<Option<f32>>) -> impl Fn() -> bool + 'static {
    let viewport = ui.viewport();
    move || outer_width.get().unwrap_or_else(|| viewport.get().width) < 250.
}

pub fn row(ui: &mut Ui, outer_width: Signal<Option<f32>>) {
    let compact = compact(ui, outer_width);
    ui.style(move || {
        if !WINDOWS {
            let row = style! {align: Align::Center, height: HEIGHT, max_width: 360, gap: 9, padding_x: 12};
            // Keep the trailing controls reachable when the fixed count overflows.
            #[cfg(target_os = "macos")]
            let row = eidos::Style { justify: Some(Justify::End), ..row };
            return row;
        }
        let compact = compact();
        // Match PageFindBar's six columns. The empty count retains its track
        // so hiding the label never removes either neighboring gap.
        let mut columns = vec![GridTrack::default(); 6];
        let intrinsic = GridTrack::minmax(TrackSize::MaxContent, TrackSize::MaxContent);
        columns[0] = intrinsic;
        columns[1] = GridTrack::fraction(1.);
        columns[2] = intrinsic;
        style! {
            grid_columns: columns, align: Align::Center, height: HEIGHT, max_width: 360,
            gap_x: if compact {4} else {9},
            padding_x: if compact {6} else {12}, padding_y: 8
        }
    });

    magnifier(ui).automation_id("find.magnifier");
}

#[cfg(all(target_os = "macos", feature = "apple-templates"))]
fn magnifier(ui: &mut Ui) -> Element {
    let icon = ui.template_icon("magnifier", eidos::Icon::Search);
    icon.style(
        || style! {width: 16, height: 16, shrink: 0, opacity: 0.8, macos_label_foreground: true},
    );
    icon
}

#[cfg(not(all(target_os = "macos", feature = "apple-templates")))]
fn magnifier(ui: &mut Ui) -> Element {
    // assets/icons/catalog.json maps E721 to the regular MagnifyingGlass.
    let icon = ui.decorative_text(|| "\u{E721}".into());
    if WINDOWS {
        let colors = windows_colors(ui);
        icon.style(move || {
            style! {
                grid_column: GridPlacement::at(1, 1), font_family: ICON_FAMILY, font_size: 14, shrink: 0,
                foreground: colors().secondary
            }
        });
    } else {
        icon.style(|| style! {font_family: ICON_FAMILY, font_size: 16, inset_free_text: true, opacity: 0.8, shrink: 0});
    }
    icon
}

// BrowserBackground supplies standard ink. SidebarStyle::Apply replaces
// secondary alpha in high contrast. The WinUI host owns the popup background.
#[derive(Clone, Copy)]
struct WindowsColors {
    primary: u32,
    secondary: u32,
}

impl WindowsColors {
    fn standard(scheme: Option<eidos::ColorScheme>) -> Self {
        let rgb = if scheme == Some(eidos::ColorScheme::Dark) {
            0xf5f7fa00
        } else {
            0x1a202b00
        };
        Self {
            primary: rgb | 255,
            secondary: rgb | 184,
        }
    }

    fn brush(self, alpha: u8) -> u32 {
        (self.primary & 0xffffff00) | u32::from(alpha)
    }
}

fn windows_colors(ui: &Ui) -> impl Fn() -> WindowsColors + 'static {
    let scheme = ui.color_scheme();
    #[cfg(feature = "windows-palette")]
    let palette = ui.windows_palette();
    move || {
        #[cfg(feature = "windows-palette")]
        if let Some(system) = palette.get().filter(|p| p.high_contrast) {
            return WindowsColors {
                primary: system.foreground.0,
                secondary: system.foreground.0 | 255,
            };
        }
        WindowsColors::standard(scheme.get())
    }
}

fn windows_input_style(colors: WindowsColors) -> eidos::Style {
    style! {
        grow: 1, shrink: 1, min_width: 24, min_height: 28, font_size: 13,
        foreground: colors.primary, secondary_placeholder: true, placeholder_color: colors.secondary
    }
}

fn windows_frame_style(colors: WindowsColors, focused: bool) -> eidos::Style {
    style! {grid_column: GridPlacement::at(2, 1), justify_self: Align::Stretch,
    min_width: 0, padding: 1, align: Align::Center,
    radius: 6, background: colors.brush(23), border_width: 1, windows_inner_border_background: true,
    border_color: if focused {colors.secondary} else {0}}
}

pub fn input(ui: &mut Ui, draft: Signal<String>) -> Element {
    if !WINDOWS {
        let field = ui.input("Find in page", draft);
        field.plain_input_content_bounds(0, 0);
        #[cfg(all(target_os = "macos", feature = "apple-templates"))]
        field.style(|| {
            let base = style! {
                grow: 1, shrink: 1, min_width: 0, font_size: 13,
                macos_label_foreground: true, macos_inherit_selection_foreground: true
            };
            #[cfg(feature = "apple-submit-selection")]
            let base = eidos::Style {
                macos_select_all_on_submit: true,
                ..base
            };
            base
        });
        #[cfg(not(all(target_os = "macos", feature = "apple-templates")))]
        field.style(|| style! {grow: 1, shrink: 1, min_width: 0, font_size: 13});
        return field;
    }
    let mut editor = None;
    ui.row(style! {}, |ui| {
        let field = ui.input("Find in page", draft);
        field.plain_input(8, 4);
        let colors = windows_colors(ui);
        field.style(move || windows_input_style(colors()));
        let focused = field.focused();
        let colors = windows_colors(ui);
        ui.style(move || windows_frame_style(colors(), focused.get()));
        editor = Some(field);
    });
    editor.expect("row builds its editor synchronously")
}

pub fn count(ui: &Ui, label: &Element, spoken: Signal<String>, outer_width: Signal<Option<f32>>) {
    label.text_accessible_label(move || spoken.get());
    if WINDOWS {
        let colors = windows_colors(ui);
        let compact = compact(ui, outer_width);
        label.style(move || {
            style! {grid_column: GridPlacement::at(3, 1), font_family: "Consolas", font_size: 11, shrink: 0, character_ellipsis: true,
            foreground: colors().secondary,
            max_width: if compact() {40} else {96}}
        });
    } else {
        #[cfg(all(target_os = "macos", feature = "macos-swiftui-count"))]
        label.macos_swiftui_text();
        label.style(|| style! {font_size: 12, font_weight: 500, tabular_digits: true, inset_free_text: true, shrink: 0});
    }
}

#[cfg(feature = "button-feedback")]
fn feedback(windows: bool, colors: WindowsColors) -> eidos::ButtonFeedback {
    // WinUI's header buttons use 12% rather than the ordinary row's 8%.
    // AppKit resolves the semantic label color, using only the alpha bytes.
    let rgb = if windows { colors.brush(0) } else { 0 };
    eidos::ButtonFeedback {
        hover: eidos::Color(rgb | if windows { 31 } else { 20 }),
        pressed: eidos::Color(rgb | 36),
        macos_label_foreground: !windows,
        macos_hover_ms: 140,
    }
}

pub fn button(
    ui: &mut Ui,
    name: &'static str,
    id: &str,
    enabled: Signal<bool>,
    clicked: impl FnMut() + 'static,
) -> Element {
    // assets/icons/catalog.json maps the regular CaretUp, CaretDown and X.
    let (artwork, column) = match id {
        "find.previous" => (("\u{E70E}", "previous", eidos::Icon::Back), 4),
        "find.next" => (("\u{E70D}", "next", eidos::Icon::Forward), 5),
        "find.close" => (("\u{E711}", "close", eidos::Icon::Close), 6),
        _ => unreachable!("unknown Find button"),
    };
    let button = ui.button_content(name, clicked, |ui| {
        #[cfg(all(target_os = "macos", feature = "apple-templates"))]
        {
            let (_, key, fallback) = artwork;
            ui.template_icon(key, fallback).style(|| style! {width: 16, height: 16});
        }
        #[cfg(not(all(target_os = "macos", feature = "apple-templates")))]
        ui.text(move || artwork.0.to_owned()).style(move || {
            style! {font_family: ICON_FAMILY, font_size: if WINDOWS {12} else {16}, inset_free_text: !WINDOWS}
        });
    });
    #[cfg(feature = "button-feedback")]
    {
        let colors = windows_colors(ui);
        button.button_feedback(move || Some(feedback(WINDOWS, colors())));
    }
    let colors = windows_colors(ui);
    button.style(move || {
        let mut style = style! {enabled: enabled.get(), button_variant: ButtonVariant::Plain,
        width: 24, height: 24, min_width: 24, min_height: 24, shrink: 0, padding: 0,
        align: Align::Center, justify: Justify::Center};
        #[cfg(all(target_os = "macos", feature = "apple-templates"))]
        {
            style.macos_label_foreground = true;
            style.apple_preserve_disabled_content = true;
        }
        #[cfg(feature = "button-feedback")]
        {
            style.radius = Some(8.);
        }
        if WINDOWS {
            style.grid_column = GridPlacement::at(column, 1);
            style.border_width = Some(0.0);
            style.padding_x = Some(0.0);
            style.padding_y = Some(0.0);
            style.foreground = Some(eidos::Color(colors().secondary));
        }
        style
    });
    button
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(feature = "windows-palette")]
    use eidos::Bytes;

    #[cfg(feature = "windows-palette")]
    #[test]
    fn windows_colors_follow_same_theme_contrast_changes_and_restore() {
        use eidos::Color;
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., 46.);
        let colors = windows_colors(&ui);
        assert_eq!(colors().secondary, 0x1a202bb8);
        for (contrast, system, expected, secondary) in [
            (0, 0x339911ff, 0xf5f7faff, 0xf5f7fab8),
            (1, 0xfada22ff, 0xfada22ff, 0xfada22ff),
            (1, 0x362371ff, 0x362371ff, 0x362371ff),
            (0, 0x362371ff, 0xf5f7faff, 0xf5f7fab8),
        ] {
            let bytes: Vec<_> = [2, 2, 1, contrast, system, 0x102030ff]
                .into_iter()
                .flat_map(u32::to_le_bytes)
                .collect();
            // SAFETY: the live UI and environment bytes stay on this thread through the call.
            let result = unsafe {
                eidos::eidos_ui_environment(
                    &mut ui,
                    Bytes {
                        data: bytes.as_ptr(),
                        len: bytes.len(),
                    },
                )
            };
            assert_eq!(result, 1);
            let ink = colors();
            let input = windows_input_style(ink);
            assert_eq!(input.foreground, Some(Color(expected)));
            assert_eq!(input.placeholder_color, Some(Color(secondary)));
            let rgb = expected & 0xffffff00;
            for focused in [false, true] {
                let frame = windows_frame_style(ink, focused);
                assert_eq!(frame.background, Some(Color(rgb | 23)));
                assert_eq!(
                    frame.border_color,
                    Some(Color(if focused { secondary } else { 0 }))
                );
            }
            #[cfg(feature = "button-feedback")]
            {
                let win = feedback(true, ink);
                assert_eq!((win.hover.0, win.pressed.0), (rgb | 31, rgb | 36));
            }
        }
    }

    #[cfg(feature = "button-feedback")]
    #[test]
    fn standard_feedback_preserves_platform_brushes() {
        use eidos::ColorScheme::{Dark, Light};
        let mac = feedback(false, WindowsColors::standard(Some(Dark)));
        assert!(mac.macos_label_foreground);
        assert_eq!(
            (mac.hover.0, mac.pressed.0, mac.macos_hover_ms),
            (20, 36, 140)
        );
        for (scheme, rgb) in [(Light, 0x1a202b00), (Dark, 0xf5f7fa00)] {
            let win = feedback(true, WindowsColors::standard(Some(scheme)));
            assert!(!win.macos_label_foreground);
            assert_eq!((win.hover.0, win.pressed.0), (rgb | 31, rgb | 36));
        }
    }

    #[test]
    fn windows_hint_overrides_secondary_without_dimming_typed_text() {
        use eidos::{Color, ColorScheme};
        for (scheme, hint, text) in [
            (None, 0x1a202bb8, 0x1a202bff),
            (Some(ColorScheme::Light), 0x1a202bb8, 0x1a202bff),
            (Some(ColorScheme::Dark), 0xf5f7fab8, 0xf5f7faff),
        ] {
            let style = windows_input_style(WindowsColors::standard(scheme));
            // Eidos gives the explicit hint precedence over the semantic fallback.
            assert_eq!(style.placeholder_color, Some(Color(hint)));
            assert!(style.secondary_placeholder);
            assert_eq!(style.foreground, Some(Color(text)));
        }
    }

    #[test]
    fn compact_spacing_uses_the_outer_panel_when_supplied() {
        let ui = Ui::new("Find", "space.aven.findprobe", 248., 46.);
        let width = eidos::signal(None);
        let compact = compact(&ui, width.clone());
        assert!(compact());
        width.set(Some(250.));
        assert!(!compact());
        width.set(Some(249.));
        assert!(compact());
        width.set(Some(360.));
        assert!(!compact());
        width.set(None);
        assert!(compact());
    }
}
