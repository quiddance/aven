//! Revealed Clear control only. A hidden but keyboard-reachable control needs
//! independent native pointer exclusion and presentation support.
use super::{footer::catalog_icon, Action, Emit, Id, Intent, Item, Row, Snapshot};
use aven_menu_view::{valid_text, Object};
use eidos::{style, Align, ButtonFeedback, ButtonVariant, Color, Orientation, Signal, Ui};
use serde::Deserialize;
use std::cell::RefCell;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    space: Id,
    presentation: Id,
    style: String,
    name: String,
    enabled: bool,
}

#[derive(Clone, PartialEq)]
pub(super) struct Grant {
    pub serial: u64,
    intent: Intent,
    name: String,
    pub(super) mac: bool,
    enabled: bool,
    cleared: bool,
}

#[derive(Default)]
pub(super) struct Binding(RefCell<Option<(Id, u64)>>);

impl Binding {
    pub fn grant(&self, snapshot: &Snapshot, token: &str, bytes: &[u8]) -> Option<(usize, Grant)> {
        if bytes.len() > 32 * 1024 {
            return None;
        }
        let Object(frame): Object<Frame> = serde_json::from_slice(bytes).ok()?;
        let mut last = self.0.borrow_mut();
        if frame.version != 1
            || frame.window != snapshot.window
            || frame.space != snapshot.space
            || frame.presentation.as_str() != token
            || frame.presentation == frame.window
            || frame.presentation == frame.space
            || !matches!(frame.style.as_str(), "mac" | "windows")
            || !valid_text(&frame.name, 4096)
            || last
                .as_ref()
                .is_some_and(|(id, _)| *id == frame.presentation)
        {
            return None;
        }
        let index = snapshot
            .rows
            .windows(2)
            .position(|pair| matches!(pair, [Row::Divider {}, Row::NewTab {}]))?;
        let serial = last.as_ref().map_or(0, |(_, n)| *n).checked_add(1)?;
        *last = Some((frame.presentation, serial));
        Some((
            index,
            Grant {
                serial,
                intent: Intent {
                    window: frame.window.as_str().into(),
                    space: frame.space.as_str().into(),
                    presentation: token.into(),
                    action: Action::Clear,
                },
                name: frame.name,
                mac: frame.style == "mac",
                enabled: frame.enabled,
                cleared: false,
            },
        ))
    }
}

// Consult published grants, even before the keyed controls catch up after a batch.
// A sibling action withdraws Clear. Clear consumes the entire presentation.
pub(super) fn admit(rows: &Signal<Vec<Item>>, generation: u64, intent: &Intent) -> bool {
    let clear = intent.action == Action::Clear;
    let decision = rows.with(|items| {
        let Some((index, grant)) = items
            .iter()
            .enumerate()
            .find_map(|(index, item)| Some((index, item.clear.as_ref()?)))
        else {
            return (!clear).then_some(None);
        };
        if grant.cleared
            || (clear && (!grant.enabled || grant.serial != generation || grant.intent != *intent))
        {
            return None;
        }
        Some(grant.enabled.then_some(index))
    });
    let Some(update) = decision else { return false };
    if let Some(index) = update {
        rows.update(|items| {
            if let Some(current) = &mut items[index].clear {
                current.enabled = false;
                current.cleared = clear;
            }
        });
    }
    true
}

pub(super) fn render(ui: &mut Ui, item: Signal<Item>, send: Emit) {
    let Some(grant) = item.with(|row| row.clear.clone()) else {
        ui.column(style! {height:8}, |_| {});
        return;
    };
    let mac = grant.mac;
    ui.row(
        style! {min_height:20,padding_x:10,gap:8,align:Align::Center},
        |ui| {
            ui.column(style! {grow:1,shrink:1,min_width:0}, |ui| {
                ui.separator(Orientation::Horizontal);
            });
            let button = ui.button_content(
                format!("Clear Tabs in {}", grant.name),
                move || send(grant.serial, grant.intent.clone(), None, false),
                |ui| {
                    // arrow.down and trash (WinUI alias E74B) in Aven's icon catalog.
                    if mac {
                        catalog_icon(ui, || "\u{F012}".into(), 10.);
                    } else {
                        ui.column(style! {width:27}, |ui| {
                            catalog_icon(ui, || "\u{F1CB}".into(), 15.)
                        });
                    }
                    ui.decorative_text(|| "Clear".into()).style(move || {
                        style! {
                            font_size:10,font_weight:if mac{500}else{400},secondary_text:true
                        }
                    });
                },
            );
            button.tooltip(|| "Archive Tabs".into());
            let palette = ui.windows_palette();
            button.button_feedback(move || {
                // SidebarHover and kSidebarButtonHoverOpacity use 8% and
                // 14% of the current foreground for hover and press.
                let rgb = if mac {
                    0
                } else {
                    palette.get()?.foreground.0 & 0xffffff00
                };
                Some(ButtonFeedback {
                    hover: Color(rgb | 20),
                    pressed: Color(rgb | 36),
                    macos_label_foreground: mac,
                    macos_hover_ms: 140,
                })
            });
            button.style(move || {
                let enabled = item.with(|row| row.clear.as_ref().is_some_and(|c| c.enabled));
                style! {enabled:enabled,button_variant:ButtonVariant::Plain,min_height:20,radius:8,
                padding_x:10,padding_y:0,align:Align::Center,gap:if mac{4}else{0}}
            });
        },
    );
}
