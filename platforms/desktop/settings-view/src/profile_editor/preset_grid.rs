//! Selection and validation belong to the enclosing form. This grid observes
//! the committed preset and reports a click without managing a second draft.
use crate::{preferences::symbol, space_presets::PRESETS};
use eidos::{
    signal, style, untrack, Align, ButtonVariant, Color, ColorScheme, GridTrack, Justify, Signal,
    Ui,
};

const COLUMNS: usize = 6;

pub(super) fn emoji_row(ui: &mut Ui, field: impl FnOnce(&mut Ui)) {
    ui.row(style! {gap:8,shrink:0,align:Align::Center}, |ui| {
        ui.decorative_text(|| "Emoji".into())
            .style(|| style! {grow:1});
        field(ui);
    });
}

fn section(
    ui: &mut Ui,
    mac: bool,
    reset: Option<(&'static str, impl Fn() + 'static)>,
    emoji: Option<&dyn Fn(&mut Ui)>,
    enabled: impl Fn() -> bool + 'static,
    viewport: impl FnOnce(&mut Ui),
) {
    let height = if mac { 194 } else { 190 };
    let scroll = |ui: &mut Ui| {
        ui.scroll(style! {height:height,shrink:0}, viewport)
            .scroll_accessible_label(|| "Icons".into());
    };
    if mac {
        ui.column(style! {gap:10,shrink:0}, |ui| {
            ui.decorative_text(|| "Icon".into())
                .style(|| style! {secondary_text:true,font_size:11,font_weight:500,shrink:0});
            scroll(ui);
            if let Some(field) = emoji {
                ui.separator(eidos::Orientation::Horizontal);
                emoji_row(ui, field);
            }
        });
    } else if let Some((title, reset)) = reset {
        ui.column(style! {gap:10,shrink:0}, |ui| {
            scroll(ui);
            ui.row(style! {shrink:0,gap:6,align:Align::Center}, |ui| {
                ui.button(title, reset)
                    .style(move || style! {enabled:enabled()});
                if let Some(field) = emoji {
                    ui.column(style! {grow:1}, |_| {});
                    field(ui);
                }
            });
        });
    } else {
        scroll(ui);
    }
}

pub(super) fn render(
    ui: &mut Ui,
    mac: bool,
    reset: Option<(&'static str, i32)>,
    emoji: Option<&dyn Fn(&mut Ui)>,
    selected: impl Fn() -> i32 + Clone + 'static,
    enabled: impl Fn() -> bool + Clone + 'static,
    choose: impl Fn(i32) + Clone + 'static,
) {
    let initial = untrack(&selected);
    let scheme = ui.color_scheme();
    let reset = reset.map(|(title, value)| {
        let pick = choose.clone();
        (title, move || pick(value))
    });
    section(ui, mac, reset, emoji, enabled.clone(), |ui| {
        ui.row(style! {}, |ui| {
            let gap = if mac { 6 } else { 5 };
            let grid = ui.grid(
                style! {grow:1,shrink:1,min_width:0,gap:gap,grid_columns:vec![GridTrack::fraction(1.); COLUMNS]},
                |ui| {
                    for (i, &(key, name, glyph)) in PRESETS.iter().enumerate() {
                        let index = i as i32;
                        let current = selected.clone();
                        let pick = choose.clone();
                        let active = enabled.clone();
                        let tile = ui.toggle_button_content(
                            name,
                            move || current() == index,
                            move || pick(index),
                            |ui| artwork(ui, mac, key, glyph, if mac {16.} else {17.}),
                        );
                        if index == initial {
                            tile.scroll_into_view_centered();
                        }
                        tile.tooltip(move || name.into());
                        let palette = scheme.clone();
                        let marked = selected.clone();
                        tile.style(move || {
                            let mut style = style! {
                                height:34,min_width:0,padding:0,align:Align::Center,justify:Justify::Center,
                                enabled:active()
                            };
                            if mac {
                                style.radius = Some(8.);
                                style.button_variant = ButtonVariant::Plain;
                                // The native toggle supplies the selected accent and outline.
                                if marked() != index {
                                    let dark = palette.get() == Some(ColorScheme::Dark);
                                    style.background = Some(Color(if dark { 0xffffff0b } else { 0x0000000b }));
                                }
                            }
                            style
                        });
                    }
                },
            );
            if !mac {
                grid.icon_grid_navigation(COLUMNS as u32);
                // WinUI IconPicker reserves the trailing edge for the scrollbar.
                ui.column(style! {width:10,shrink:0}, |_| {});
            }
        });
    });
}

fn artwork(ui: &mut Ui, mac: bool, key: &'static str, glyph: char, size: f32) {
    #[cfg(target_vendor = "apple")]
    if mac {
        ui.required_template_icon(key, "")
            .style(move || style! {width:size,height:size,shrink:0});
        return;
    }
    #[cfg(not(target_vendor = "apple"))]
    let _ = (mac, key);
    symbol(ui, glyph, size, false);
}

pub(super) const CHEVRONS: [&str; 2] = ["chevron.down", "chevron.up"];

pub(super) fn space_button(
    ui: &mut Ui,
    mac: bool,
    selected: impl Fn() -> usize + 'static,
    active: impl Fn() -> bool + Clone + 'static,
) -> Signal<Option<u64>> {
    const TITLE: &str = "Choose Space icon";
    let opening = signal(None);
    let toggle = opening.clone();
    let live = active.clone();
    let mut next = 0u64;
    let indicator = opening.clone();
    let button = ui.button_content(
        TITLE,
        move || {
            if !live() {
                return;
            }
            if toggle.get().is_some() {
                toggle.set(None);
            } else {
                next += 1;
                toggle.set(Some(next));
            }
        },
        |ui| {
            if mac {
                ui.decorative_text(|| "Icon".into())
                    .style(|| style! {grow:1,font_size:13,secondary_text:true});
                ui.for_each_keyed(
                    move || vec![selected()],
                    |i| *i,
                    |ui, item| {
                        let (key, name, glyph) = PRESETS[item.get()];
                        ui.row(style! {align:Align::Center,gap:8}, |ui| {
                            artwork(ui, true, key, glyph, 13.);
                            ui.decorative_text(move || name.into())
                                .style(|| style! {font_size:13});
                        });
                    },
                );
            } else {
                ui.decorative_text(|| TITLE.into())
                    .style(|| style! {grow:1});
            }
            ui.for_each_keyed(
                move || vec![usize::from(indicator.get().is_some())],
                |i| *i,
                move |ui, item| {
                    let i = item.get();
                    // Regular Aven glyphs in desktop/icons/aven_font_icons.h.
                    artwork(ui, mac, CHEVRONS[i], ['\u{F05D}', '\u{F066}'][i], 10.);
                },
            );
        },
    );
    let state = opening.clone();
    button.accessible_details(move || {
        let value = if state.get().is_some() {
            "Expanded"
        } else {
            "Collapsed"
        };
        (value.into(), String::new())
    });
    button.style(move || {
        style! {
            align:Align::Center,padding:12,gap:8,enabled:active(),
            button_variant:if mac{ButtonVariant::Plain}else{ButtonVariant::Automatic}
        }
    });
    opening
}
