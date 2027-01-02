//! Passive guidance for a regular sidebar. Drag targeting belongs to the host.
use super::{Item, Row, Snapshot, TILE_HEIGHT};
use eidos::{style, Align, Color, ColorScheme, Justify, Signal, Ui};

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Sections {
    mac: bool,
    essentials: bool,
    pins: bool,
}

impl Sections {
    pub fn new(snapshot: &Snapshot, mac: bool) -> Self {
        Self {
            mac,
            essentials: !snapshot
                .rows
                .iter()
                .any(|row| matches!(row, Row::Essential { .. })),
            // AvenCore projects split anchors in regular rows, even for pinned panes.
            pins: !snapshot.pins_collapsed
                && !snapshot.rows.iter().any(|row| {
                    matches!(
                        row,
                        Row::Pin { .. } | Row::Folder { .. } | Row::FolderPin { .. }
                    )
                }),
        }
    }
}

#[derive(Clone, Copy)]
pub(super) enum Section {
    Essentials,
    Pins,
}

pub(super) fn mount(ui: &mut Ui, items: Signal<Vec<Item>>, section: Section) {
    ui.for_each_keyed(
        move || {
            items.with(|rows| {
                rows.iter()
                    .find_map(|divider| {
                        let empty = divider.empty?;
                        let visible = match section {
                            Section::Essentials => empty.essentials,
                            Section::Pins => empty.pins,
                        };
                        visible.then_some((divider.key.0, empty.mac))
                    })
                    .into_iter()
                    .collect()
            })
        },
        |key| *key,
        move |ui, key| {
            let (_, mac) = key.get();
            let (label, spoken, height) = match section {
                Section::Essentials => (
                    "Drag tabs here for Essentials",
                    "Essentials drop area",
                    TILE_HEIGHT,
                ),
                Section::Pins => (
                    "Drag tabs here to pin",
                    "Pins drop area",
                    if mac { 37. } else { 40. },
                ),
            };
            let scheme = ui.color_scheme();
            let palette = ui.windows_palette();
            let area = ui.row(style! {}, |ui| {
                let text = ui.text(move || label.into());
                let palette = palette.clone();
                text.style(move || {
                    let mut style = style! {font_size:11,secondary_text:true,min_width:0,shrink:1};
                    if let Some(colors) = palette.get().filter(|_| !mac) {
                        style.secondary_text = false;
                        style.foreground = Some(if colors.high_contrast {
                            colors.foreground
                        } else {
                            Color((colors.foreground.0 & 0xffffff00) | 115)
                        });
                    }
                    style
                });
                if !mac {
                    text.text_accessible_label(move || spoken.into());
                }
            });
            area.style(move || {
                let mut style =
                    style! {height:height,shrink:0,align:Align::Center,justify:Justify::Center};
                if matches!(section, Section::Essentials) {
                    // TabSidebar and SidebarStyle use 3.5% of the current foreground.
                    let primary = match palette.get().filter(|_| !mac) {
                        Some(colors) if colors.high_contrast => return style,
                        Some(colors) => colors.foreground.0 & 0xffffff00,
                        None if scheme.get() == Some(ColorScheme::Dark) => 0xffffff00,
                        None => 0,
                    };
                    style.background = Some(Color(primary | 9));
                    style.radius = Some(12.);
                }
                style
            });
            if matches!(section, Section::Pins) {
                ui.column(style! {height:3,shrink:0}, |_| {});
            }
        },
    )
    .style(|| style! {shrink:0});
}
