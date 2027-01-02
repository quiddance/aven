//! Selection and validation belong to the enclosing form. This grid observes
//! the committed preset and reports a click without managing a second draft.
use crate::{preferences::symbol, space_presets::PRESETS};
use eidos::{style, untrack, Align, ButtonVariant, Color, ColorScheme, GridTrack, Justify, Ui};

const COLUMNS: usize = 6;

pub(super) fn render(
    ui: &mut Ui,
    mac: bool,
    selected: impl Fn() -> i32 + Clone + 'static,
    enabled: impl Fn() -> bool + Clone + 'static,
    choose: impl Fn(i32) + Clone + 'static,
) {
    let initial = untrack(&selected);
    let scheme = ui.color_scheme();
    if mac {
        ui.decorative_text(|| "Icon".into())
            .style(|| style! {secondary_text:true,font_size:11,font_weight:500});
    }
    let height = if mac { 194 } else { 190 };
    ui.scroll(style! {height:height,shrink:0}, |ui| {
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
                        let tile = ui.selectable_row(
                            name,
                            move || current() == index,
                            move || pick(index),
                            |ui| artwork(ui, mac, key, glyph),
                        );
                        if index == initial {
                            tile.scroll_into_view();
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
                                // Leave the selected accent to the native row.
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

fn artwork(ui: &mut Ui, mac: bool, key: &'static str, glyph: char) {
    #[cfg(target_vendor = "apple")]
    if mac {
        ui.required_template_icon(key, "")
            .style(|| style! {width:16,height:16,shrink:0});
        return;
    }
    #[cfg(not(target_vendor = "apple"))]
    let _ = (mac, key);
    symbol(ui, glyph, 17., false);
}
