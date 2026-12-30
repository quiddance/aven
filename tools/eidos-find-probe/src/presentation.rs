//! Opt-in field and count probe. The host owns panel chrome and placement.
use eidos::{style, Align, ButtonVariant, Element, Justify, Signal, Ui};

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

const ICON_FAMILY: &str = if WINDOWS {
    "ms-appx:///AvenIcons.ttf#Aven Interface Icons"
} else {
    "Aven Interface Icons"
};

pub fn row(ui: &mut Ui) {
    let viewport = ui.viewport();
    ui.style(move || {
        let compact = WINDOWS && viewport.get().width < 250.;
        style! {align: Align::Center, height: HEIGHT, max_width: 360,
        gap: if compact {4} else {9}, padding_x: if compact {6} else {12},
        padding_y: if WINDOWS {8} else {0}}
    });

    // assets/icons/catalog.json maps E721 to the regular MagnifyingGlass.
    let icon = ui.decorative_text(|| "\u{E721}".into());
    icon.automation_id("find.magnifier");
    if WINDOWS {
        let scheme = ui.color_scheme();
        icon.style(move || {
            style! {
                font_family: ICON_FAMILY, font_size: 14, shrink: 0,
                foreground: primary(scheme.get()) | 184
            }
        });
    } else {
        icon.style(|| style! {font_family: ICON_FAMILY, font_size: 16, opacity: 0.8, shrink: 0});
    }
}

// Standard light and dark BrowserBackground primary, with SidebarStyle alpha.
// High contrast needs native system brushes and remains outside this probe.
fn primary(scheme: Option<eidos::ColorScheme>) -> u32 {
    if scheme == Some(eidos::ColorScheme::Dark) {
        0xf5f7fa00
    } else {
        0x1a202b00
    }
}

fn windows_input_style(scheme: Option<eidos::ColorScheme>) -> eidos::Style {
    let rgb = primary(scheme);
    // SidebarStyle::Apply uses 72% of the primary foreground for hints.
    style! {
        grow: 1, shrink: 1, min_width: 24, min_height: 28, font_size: 13,
        foreground: rgb | 0xff, secondary_placeholder: true, placeholder_color: rgb | 184
    }
}

pub fn input(ui: &mut Ui, draft: Signal<String>) -> Element {
    if !WINDOWS {
        let field = ui.input("Find in page", draft);
        field.plain_input(0, 0);
        field.style(|| style! {grow: 1, shrink: 1, min_width: 0, font_size: 13});
        return field;
    }
    let mut editor = None;
    ui.row(style! {}, |ui| {
        let field = ui.input("Find in page", draft);
        field.plain_input(8, 4);
        let scheme = ui.color_scheme();
        field.style(move || windows_input_style(scheme.get()));
        let focused = field.focused();
        let scheme = ui.color_scheme();
        ui.style(move || {
            let rgb = primary(scheme.get());
            style! {grow: 1, shrink: 1, min_width: 26, padding: 1, align: Align::Center,
            radius: 6, background: rgb | 23, border_width: 1,
            border_color: if focused.get() {rgb | 184} else {0}}
        });
        editor = Some(field);
    });
    editor.expect("row builds its editor synchronously")
}

pub fn count(ui: &Ui, label: &Element, spoken: Signal<String>) {
    label.text_accessible_label(move || spoken.get());
    if WINDOWS {
        let scheme = ui.color_scheme();
        let viewport = ui.viewport();
        label.style(move || {
            style! {font_family: "Consolas", font_size: 11, shrink: 0, character_ellipsis: true,
            foreground: primary(scheme.get()) | 184,
            max_width: if viewport.get().width < 250. {40} else {96}}
        });
    } else {
        label.style(|| style! {font_size: 12, font_weight: 500, tabular_digits: true, shrink: 0});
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
    let glyph = match id {
        "find.previous" => "\u{E70E}",
        "find.next" => "\u{E70D}",
        "find.close" => "\u{E711}",
        _ => unreachable!("unknown Find button"),
    };
    let button = ui.button_content(name, clicked, |ui| {
        let scheme = ui.color_scheme();
        ui.text(move || glyph.to_owned()).style(move || {
            let mut text = style! {font_family: ICON_FAMILY, font_size: if WINDOWS {12} else {16}};
            if WINDOWS {
                text.foreground = Some(eidos::Color(primary(scheme.get()) | 184));
            }
            text
        });
    });
    button.tooltip(move || name.into());
    button.style(move || {
        style! {enabled:enabled.get(),button_variant:ButtonVariant::Plain,
        width: 24, height: 24, min_width: 24, min_height: 24, shrink: 0, padding: 0,
        align:Align::Center,justify:Justify::Center}
    });
    button
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{eidos_ui_destroy, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands};

    #[test]
    fn windows_hint_overrides_secondary_without_dimming_typed_text() {
        use eidos::{Color, ColorScheme};
        for (scheme, hint, text) in [
            (None, 0x1a202bb8, 0x1a202bff),
            (Some(ColorScheme::Light), 0x1a202bb8, 0x1a202bff),
            (Some(ColorScheme::Dark), 0xf5f7fab8, 0xf5f7faff),
        ] {
            let style = windows_input_style(scheme);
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
            let appearance = |node| {
                commands
                    .iter()
                    .rev()
                    .find(|c| c.op == 5 && c.id == node)
                    .unwrap()
                    .appearance
            };
            assert_eq!(appearance(icon).font_size, if WINDOWS { 14. } else { 16. });
            if !WINDOWS {
                assert_eq!(appearance(icon).opacity, 0.8);
            }
            assert_eq!(appearance(id(b"find.count")).mask & (1 << 24) != 0, WINDOWS);
            assert_eq!(appearance(id(b"find.query")).mask & (1 << 25) != 0, WINDOWS);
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
}
