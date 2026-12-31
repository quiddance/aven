//! Opt-in field and count probe. The host owns panel chrome and placement.
use eidos::{
    style, Align, ButtonVariant, Element, GridPlacement, GridTrack, Justify, Signal, TrackSize, Ui,
};

const WINDOWS: bool = cfg!(target_os = "windows");
const HEIGHT: u16 = if WINDOWS { 46 } else { 40 };

#[no_mangle]
pub extern "C" fn aven_find_presented_create() -> *mut Ui {
    eidos::create_app(|| {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
        super::mount(&mut ui, true);
        ui
    })
}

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
    use eidos::{eidos_ui_destroy, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands};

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
    fn feedback_only_targets_the_three_presented_buttons_when_requested() {
        for presented in [true, false] {
            let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
            super::super::mount(&mut ui, presented);
            let nodes = ui.inspect();
            let mut batch = Commands::default();
            // Read the borrowed commands before any subsequent UI calls.
            let commands = unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
                assert!(batch.len > 0);
                std::slice::from_raw_parts(batch.data, batch.len)
            };
            let mut names = commands
                .iter()
                .filter(|c| c.op == 50)
                .map(|c| {
                    assert_eq!(c.checked, if WINDOWS { 1 } else { 2 });
                    nodes.iter().find(|n| n.id == c.id).unwrap().label.as_str()
                })
                .collect::<Vec<_>>();
            names.sort_unstable();
            if presented && cfg!(feature = "button-feedback") {
                assert_eq!(names, ["Close Find", "Find Next", "Find Previous"]);
            } else {
                assert!(names.is_empty());
            }
        }
    }

    #[cfg(all(target_os = "macos", feature = "apple-templates"))]
    #[test]
    fn templates_keep_named_buttons_and_native_label_colors() {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., 40.);
        super::super::mount(&mut ui, true);
        let nodes = ui.inspect();
        let mut batch = Commands::default();
        // Inspect borrowed appearance commands before any further UI calls.
        let commands = unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert!(batch.len > 0);
            std::slice::from_raw_parts(batch.data, batch.len)
        };
        for (label, image) in [
            ("Find in page", None),
            ("Find Previous", Some("back:previous")),
            ("Find Next", Some("forward:next")),
            ("Close Find", Some("close:close")),
        ] {
            let node = nodes.iter().find(|n| n.label == label).unwrap();
            let mask = commands
                .iter()
                .rev()
                .find(|c| c.op == 5 && c.id == node.id)
                .unwrap()
                .appearance
                .mask;
            assert_ne!(mask & (1 << 29), 0, "{label}");
            assert_eq!(mask & (1 << 28) != 0, image.is_some(), "{label}");
            if let Some(expected) = image {
                let icon = nodes.iter().find(|n| n.parent == Some(node.id)).unwrap();
                assert_eq!(icon.text, expected);
                assert!(icon.label.is_empty());
            }
        }
    }

    #[test]
    fn only_the_mac_template_query_inherits_selection_foreground() {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., HEIGHT.into());
        super::super::mount(&mut ui, true);
        let mut batch = Commands::default();
        // Read the borrowed appearance commands before calling the UI again.
        let commands = unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert!(batch.len > 0);
            std::slice::from_raw_parts(batch.data, batch.len)
        };
        let query = commands.iter().find(|c| c.op == 46).unwrap().id;
        let enabled = cfg!(all(target_os = "macos", feature = "apple-templates"));
        let mut inherited = None;
        let mut selects = None;
        for command in commands.iter().filter(|c| c.op == 5) {
            let inherits = command.appearance.mask & (1 << 30) != 0;
            let on_submit = command.appearance.mask & (1 << 31) != 0;
            if command.id == query {
                selects = Some(on_submit);
                inherited = Some(inherits);
            } else {
                assert!(!inherits);
                assert!(!on_submit);
            }
        }
        assert_eq!(inherited, Some(enabled));
        assert_eq!(
            selects,
            Some(enabled && cfg!(feature = "apple-submit-selection"))
        );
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
    fn magnifier_is_decorative_and_separate_from_the_spoken_count() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // The factory result and borrowed batch stay on this thread until teardown.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let id = |name: &[u8]| {
                commands
                    .iter()
                    .find(|c| {
                        c.op == 45
                            && c.text.len == name.len()
                            && std::slice::from_raw_parts(c.text.data, c.text.len) == name
                    })
                    .unwrap()
                    .id
            };
            let icon = id(b"find.magnifier");
            let appearance = |node| {
                commands
                    .iter()
                    .rev()
                    .find(|c| c.op == 5 && c.id == node)
                    .unwrap()
                    .appearance
            };
            if cfg!(all(target_os = "macos", feature = "apple-templates")) {
                let nodes = (*root).inspect();
                let image = nodes.iter().find(|n| n.id == icon).unwrap();
                assert_eq!(image.kind, 16);
                assert_eq!(image.text, "search:magnifier");
                assert!(image.label.is_empty());
                assert_ne!(appearance(icon).mask & (1 << 29), 0);
                assert!(!commands.iter().any(|c| c.op == 48));
            } else {
                assert_eq!(
                    commands
                        .iter()
                        .filter(|c| c.op == 48)
                        .map(|c| c.id)
                        .collect::<Vec<_>>(),
                    [icon]
                );
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.id == icon && n.text == "\u{E721}"));
                assert_eq!(appearance(icon).font_size, if WINDOWS { 14. } else { 16. });
            }
            if !WINDOWS {
                assert_eq!(appearance(icon).opacity, 0.8);
            }
            assert_eq!(appearance(id(b"find.count")).mask & (1 << 24) != 0, WINDOWS);
            assert_eq!(appearance(id(b"find.query")).mask & (1 << 25) != 0, WINDOWS);
            eidos_ui_destroy(root);
        }
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn trailing_controls_stay_in_place_as_the_count_grows_and_clears() {
        // Exercise Eidos layout with deterministic intrinsic widths, independent of AppKit fonts.
        unsafe extern "C" fn measure(
            ctx: *mut std::ffi::c_void,
            id: u32,
            _: f32,
            _: f32,
        ) -> eidos::UiSize {
            let (count, width) = *ctx.cast::<(u32, f32)>();
            eidos::UiSize {
                width: if id == count { width } else { 32. },
                height: 16.,
            }
        }

        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // The root, measurement context and JSON live through each synchronous call.
        // Read borrowed command and frame batches before mutating the root again.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let count = commands.iter().find(|c| c.op == 47).unwrap().id;
            let nodes = (*root).inspect();
            let buttons = ["Close Find", "Find Next", "Find Previous"]
                .map(|name| nodes.iter().find(|n| n.label == name).unwrap().id);
            let mut layout = std::collections::BTreeMap::new();
            for width in [360., 276.] {
                for (text, intrinsic) in [
                    ("1 of 2", 36.),
                    ("123,456,789 of 987,654,321", 180.),
                    ("", 0.),
                ] {
                    let json =
                        format!(r#"{{"count":"{text}","previous":true,"next":true,"close":true}}"#);
                    assert_eq!(
                        eidos_ui_snapshot(
                            root,
                            Bytes {
                                data: json.as_ptr(),
                                len: json.len()
                            }
                        ),
                        1
                    );
                    let mut context: (u32, f32) = (count, intrinsic);
                    let mut frames = eidos::Frames::default();
                    for _ in 0..2 {
                        assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                        assert_eq!(
                            eidos::eidos_ui_layout(
                                root,
                                width,
                                HEIGHT.into(),
                                Some(measure),
                                std::ptr::from_mut(&mut context).cast(),
                                &mut frames
                            ),
                            1
                        );
                        if frames.len != 0 {
                            break;
                        }
                    }
                    assert!(frames.len > 0);
                    // Layout returns only changed frames.
                    for f in std::slice::from_raw_parts(frames.data, frames.len) {
                        layout.insert(f.id, *f);
                    }
                    let frame = |id| layout[&id];
                    if !text.is_empty() {
                        assert_eq!(frame(count).width, intrinsic);
                    }
                    for (id, inset) in buttons.into_iter().zip([12., 45., 78.]) {
                        let button = frame(id);
                        assert_eq!(button.x + button.width, width - inset, "{width} {text}");
                    }
                }
            }
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn content_buttons_keep_their_native_target_size() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // Use the actual Eidos layout engine without native text measurement.
        // Drain viewport-driven changes before reading the borrowed frame batch.
        unsafe {
            let mut frames = eidos::Frames::default();
            for _ in 0..2 {
                assert_eq!(eidos_ui_updates(root, &mut Commands::default()), 1);
                assert_eq!(
                    eidos::eidos_ui_layout(
                        root,
                        360.,
                        HEIGHT.into(),
                        None,
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                if frames.len != 0 {
                    break;
                }
            }
            assert!(frames.len > 0);
            let layout = std::slice::from_raw_parts(frames.data, frames.len);
            #[cfg(all(target_os = "macos", feature = "apple-templates"))]
            for node in (*root).inspect().iter().filter(|n| n.kind == 16) {
                let frame = layout.iter().find(|f| f.id == node.id).unwrap();
                assert_eq!((frame.width, frame.height), (16., 16.), "{}", node.text);
            }
            for label in ["Find Previous", "Find Next", "Close Find"] {
                let node = (*root)
                    .inspect()
                    .into_iter()
                    .find(|n| n.label == label)
                    .unwrap();
                let target = layout.iter().find(|f| f.id == node.id).unwrap();
                assert_eq!((target.width, target.height), (24., 24.), "{label}");
            }
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn host_names_the_count_independently_and_can_clear_the_name() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // This factory result stays on its creating thread. Read borrowed
        // commands before the next call and destroy the root exactly once.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            let initial = std::slice::from_raw_parts(batch.data, batch.len);
            let field = initial.iter().find(|c| c.op == 46).unwrap();
            assert_eq!(field.index, if WINDOWS { 0x40008 } else { 0 });
            let count = initial.iter().find(|c| c.op == 47).unwrap().id;
            for (extra, status, expected) in [
                (r#","spoken_count":"Match 1 of 3""#, 1, Some("Match 1 of 3")),
                (r#","spoken_count":"bad\u0000name""#, 0, None),
                ("", 1, Some("")),
            ] {
                let json = format!(
                    r#"{{"count":"1 of 3","previous":true,"next":true,"close":true{extra}}}"#
                );
                let bytes = Bytes {
                    data: json.as_ptr(),
                    len: json.len(),
                };
                assert_eq!(eidos_ui_snapshot(root, bytes), status);
                assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                let mut observed = None;
                for index in 0..batch.len {
                    let cmd = &*batch.data.add(index);
                    assert_ne!(cmd.op, 30);
                    if cmd.op == 47 {
                        assert_eq!(cmd.id, count);
                        assert!(observed.is_none());
                        observed = Some(if cmd.text.len == 0 {
                            &[][..]
                        } else {
                            std::slice::from_raw_parts(cmd.text.data, cmd.text.len)
                        });
                    }
                }
                assert_eq!(observed, expected.map(str::as_bytes));
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.id == count && n.text == "1 of 3"));
            }
            eidos_ui_destroy(root);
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

    #[test]
    fn presented_editor_requests_content_bounds_only_on_mac() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // EIDOS_PLAIN_INPUT carries the content-bounds flag in checked.
        // Read the borrowed commands on the owning thread before teardown.
        unsafe {
            let mut batch = Commands::default();
            assert_eq!(eidos_ui_updates(root, &mut batch), 1);
            assert!(batch.len > 0);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let field = commands.iter().find(|c| c.op == 46).unwrap();
            assert_eq!(field.checked, u8::from(!WINDOWS));
            eidos_ui_destroy(root);
        }
    }

    #[test]
    fn invalid_panel_width_preserves_the_editor_and_generation() {
        let root = aven_find_presented_create();
        assert!(!root.is_null());
        // Keep each payload alive through its call. Drain before the next
        // snapshot so a rejected update cannot hide a partial UI change.
        unsafe {
            let apply = |data: &str, expected| {
                let payload = Bytes {
                    data: data.as_ptr(),
                    len: data.len(),
                };
                assert_eq!(eidos_ui_snapshot(root, payload), expected);
                let mut batch = Commands::default();
                assert_eq!(eidos_ui_updates(root, &mut batch), 1);
                if expected == 0 {
                    assert_eq!(batch.len, 0);
                }
            };
            apply(
                r#"{"generation":1,"outer_width":250,"count":"1 of 2","previous":true,"next":true,"close":true,"replace_query":"first"}"#,
                1,
            );
            for width in ["0", "-1", "1e100"] {
                apply(
                    &format!(
                        r#"{{"generation":2,"outer_width":{width},"count":"","previous":false,"next":false,"close":false,"shown":false,"replace_query":"other"}}"#
                    ),
                    0,
                );
                assert!((*root)
                    .inspect()
                    .iter()
                    .any(|n| n.label == "Find in page" && n.text == "first"));
            }
            apply(
                r#"{"generation":1,"outer_width":249,"count":"2 of 2","previous":true,"next":true,"close":true}"#,
                1,
            );
            eidos_ui_destroy(root);
        }
    }
}
