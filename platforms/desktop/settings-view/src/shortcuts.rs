//! Visible shortcut rows. The owner retains command identities, filtering and capture.
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{style, Align, ButtonVariant, Justify, Ui};
use serde::{Deserialize, Deserializer};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    customized: bool,
    rows: Vec<ObjectRow>,
}

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    category: String,
    title: String,
    binding: String,
    detail: String,
    customized: bool,
}

// Serde also accepts positional arrays for derived structs.
struct ObjectRow(Row);
impl<'de> Deserialize<'de> for ObjectRow {
    fn deserialize<D: Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> serde::de::Visitor<'de> for Named {
            type Value = ObjectRow;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("a shortcut row object")
            }
            fn visit_map<M: serde::de::MapAccess<'de>>(
                self,
                map: M,
            ) -> Result<ObjectRow, M::Error> {
                Row::deserialize(serde::de::value::MapAccessDeserializer::new(map)).map(ObjectRow)
            }
        }
        data.deserialize_map(Named)
    }
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    customized: bool,
    rows: Vec<Row>,
}

fn valid(text: &str) -> bool {
    !text.trim().is_empty() && !text.chars().any(char::is_control)
}

pub struct ShortcutControls(Group<Controls>);

impl ShortcutControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount(ui, window, session, emit, |_| "Shortcuts", render).map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0
            .apply_bounded(revision, bytes, 1 << 20, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(frame.version, frame.window, frame.session, frame.revision)
                    || frame.rows.len() > 512
                {
                    return None;
                }
                let mac = match frame.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                let mut rows = Vec::with_capacity(frame.rows.len());
                for ObjectRow(row) in frame.rows {
                    if !valid(&row.title)
                        || !valid(&row.category)
                        || (!row.binding.is_empty() && !valid(&row.binding))
                        || (!row.detail.is_empty() && !valid(&row.detail))
                        || (row.customized && !frame.customized)
                    {
                        return None;
                    }
                    rows.push(row);
                }
                Some(Controls {
                    mac,
                    customized: frame.customized,
                    rows,
                })
            })
    }
}

fn caption(ui: &mut Ui, text: String) {
    ui.text(move || text.clone())
        .style(|| style! {secondary_text:true,font_size:12});
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let mac = controls.mac;
    if controls.rows.is_empty() {
        ui.text(|| "No matching shortcuts".into());
    }
    let mut category = None;
    for (index, row) in controls.rows.iter().enumerate() {
        if category != Some(&row.category) {
            category = Some(&row.category);
            let name = row.category.clone();
            ui.text(move || name.clone()).accessibility_heading(3);
        }
        shortcut(ui, mac, row, index, &binding);
    }
    ui.row(
        style! {align:Align::Center,justify:Justify::SpaceBetween,gap:8},
        |ui| {
            caption(ui, "Click a binding to edit it. Escape cancels.".into());
            let enabled = controls.customized;
            let action = binding.clone();
            let title = "Reset All Shortcuts…";
            let label = if mac { title } else { "Reset all shortcuts" };
            ui.button_content(
                label,
                move || {
                    if enabled {
                        action.send("resetAll", "confirm")
                    }
                },
                |ui| {
                    ui.decorative_text(move || title.into());
                },
            )
            .style(move || style! {enabled:enabled && binding.enabled()});
        },
    );
    || true
}

fn shortcut(ui: &mut Ui, mac: bool, row: &Row, index: usize, binding: &Binding) {
    let layout = style! {padding_x:14,padding_y:8,gap:8,align:Align::Center};
    ui.row(layout, |ui| {
        ui.column(style! {grow:1,shrink:1,min_width:0,gap:3}, |ui| {
            let title = row.title.clone();
            ui.text(move || title.clone());
            if !row.detail.is_empty() {
                caption(ui, row.detail.clone());
            }
            if row.customized && (mac || row.detail.is_empty()) {
                caption(ui, "Customized".into());
            }
        });
        let send = |field: &'static str, enabled: bool| {
            let action = binding.clone();
            move || {
                if enabled {
                    action.send(field, &index.to_string())
                }
            }
        };
        let unassigned = row.binding.is_empty();
        let display = if unassigned {
            "Record Shortcut".to_owned()
        } else {
            row.binding.clone()
        };
        let name = if mac {
            format!("Shortcut: {display}")
        } else {
            let value = if unassigned { "unassigned" } else { &display };
            format!("Shortcut: {}, {value}", row.title)
        };
        let live = binding.clone();
        ui.button_content(name, send("record", true), |ui| {
            ui.decorative_text(move || display.clone())
                .style(|| style! {min_width:0,shrink:1,character_ellipsis:true});
        })
        .style(move || style! {width:142,min_height:28,shrink:0,enabled:live.enabled()});

        // Regular arrow.counterclockwise and xmark from desktop/icons/aven_font_icons.h.
        for (field, verb, glyph, size, available) in [
            ("reset", "Reset", "\u{F00F}", 14., row.customized),
            ("disable", "Disable", "\u{F1EC}", 10., true),
        ] {
            let label = format!("{verb} {}", row.title);
            let button = ui.button_content(label, send(field, available), |ui| {
                #[cfg(target_os = "windows")]
                const FAMILY: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";
                #[cfg(not(target_os = "windows"))]
                const FAMILY: &str = "Aven Interface Icons";
                ui.decorative_text(move || glyph.into())
                    .style(move || style! {font_family:FAMILY,font_size:size,secondary_text:true});
            });
            if mac {
                button.tooltip(move || format!("{verb} Shortcut"));
            }
            let side = if mac { 24. } else { 28. };
            let live = binding.clone();
            button.style(move || {
                style! {
                    width:side,height:side,shrink:0,padding_x:0,padding_y:0,
                    align:Align::Center,justify:Justify::Center,button_variant:ButtonVariant::Plain,
                    enabled:available && live.enabled()
                }
            });
        }
    });
}
