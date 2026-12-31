//! Opt-in Site Transparency pane. Filtering and all effects stay with the owner.
use aven_desktop_identity::Id;
use eidos::{
    batch, effect, on_cleanup, signal, style, untrack, Align, Color, ColorScheme, Icon, Signal, Ui,
    VirtualOptions, VirtualSource, Wrap,
};
use serde::{Deserialize, Deserializer};
use std::{cell::Cell, collections::HashSet, rc::Rc};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Platform {
    Mac,
    Windows,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    id: Id,
    host: String,
    badge: String,
}

// A derived struct also accepts positional arrays. Require named row fields.
struct ObjectRow(Row);

impl<'de> Deserialize<'de> for ObjectRow {
    fn deserialize<D: Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> serde::de::Visitor<'de> for Named {
            type Value = ObjectRow;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("a site row object")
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

fn selected<'de, D: Deserializer<'de>>(data: D) -> Result<Option<Id>, D::Error> {
    Id::deserialize(data).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    platform: String,
    count: u64,
    current: bool,
    #[serde(default, deserialize_with = "selected")]
    selected: Option<Id>,
    rows: Vec<ObjectRow>,
}

#[derive(Clone, PartialEq)]
struct Header {
    revision: u64,
    current: bool,
    selected: Option<String>,
    count: u64,
    empty: bool,
}

#[derive(Clone, PartialEq)]
struct Item {
    revision: u64,
    id: Rc<str>,
    host: String,
    badge: &'static str,
    selected: bool,
    index: usize,
    last: bool,
}

impl Frame {
    fn items(self, platform: Platform) -> Option<(Header, Vec<Item>)> {
        let windows = platform == Platform::Windows;
        if self.platform != if windows { "windows" } else { "mac" }
            || (!windows && self.selected.is_some())
            || self.rows.len() > 1_000_000_000
        {
            return None;
        }
        let mut ids = HashSet::new();
        let mut hosts = HashSet::new();
        let mut items = Vec::with_capacity(self.rows.len());
        let count = self.rows.len();
        for (index, ObjectRow(row)) in self.rows.into_iter().enumerate() {
            let host = row.host;
            if host.is_empty()
                || host.contains("..")
                || host.starts_with(['.', '-'])
                || host.ends_with(['.', '-'])
                || !host.bytes().all(|b| {
                    b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'.' | b'-')
                })
                || !hosts.insert(host.clone())
            {
                return None;
            }
            let badge = match row.badge.as_str() {
                "none" => "",
                "custom" => "Custom",
                "off" => "Off",
                "css" if !windows => "Custom CSS",
                "hidden" if !windows => "Hidden elements",
                _ => return None,
            };
            let id: Rc<str> = row.id.as_str().into();
            if !ids.insert(id.clone()) {
                return None;
            }
            items.push(Item {
                revision: self.revision,
                id,
                host,
                badge,
                selected: self.selected.as_ref() == Some(&row.id),
                index,
                last: index + 1 == count,
            });
        }
        let selected = self.selected.map(|v| v.as_str().to_owned());
        if selected
            .as_ref()
            .is_some_and(|id| !ids.contains(id.as_str()))
        {
            return None;
        }
        Some((
            Header {
                revision: self.revision,
                current: self.current,
                selected,
                count: self.count,
                empty: items.is_empty(),
            },
            items,
        ))
    }
}

type Action = dyn Fn(u64, &[u8]);
struct State {
    session: Id,
    platform: Platform,
    generation: Cell<Option<u64>>,
    admitting: Cell<bool>,
    shown: Signal<bool>,
    active: Signal<Option<u64>>,
    header: Signal<Option<Header>>,
    rows: Signal<Vec<Item>>,
    edit: Box<dyn Fn(u64, String) -> bool>,
    action: Box<Action>,
}

impl State {
    fn clear(&self) {
        self.active.set(None);
        self.rows.set(Vec::new());
        self.header.set(None);
    }
    fn retire(&self) {
        self.generation.set(None);
        self.clear();
        self.shown.set(false);
    }
    fn edited(&self, text: String) -> bool {
        let Some(current) = self.generation.get() else {
            return false;
        };
        if self.admitting.replace(true) || current == u64::MAX {
            self.retire();
            return false;
        }
        self.clear();
        let accepted = (self.edit)(current + 1, text);
        self.admitting.set(false);
        if !accepted || self.generation.get() != Some(current) {
            self.retire();
            return false;
        }
        self.generation.set(Some(current + 1));
        true
    }
    fn send(&self, revision: u64, suffix: &str) {
        let Some(generation) = self.generation.get() else {
            return;
        };
        if self.active.get() != Some(revision) {
            return;
        }
        self.active.set(None);
        (self.action)(
            generation,
            format!("1|{}|{revision}|{suffix}", self.session.as_str()).as_bytes(),
        );
    }
    fn button(
        self: &Rc<Self>,
        ui: &mut Ui,
        revision: u64,
        title: &'static str,
        suffix: Option<String>,
    ) {
        let owner = self.clone();
        let active = self.active.clone();
        let enabled = suffix.is_some();
        ui.button(title, move || {
            if let Some(action) = &suffix {
                owner.send(revision, action);
            }
        })
        .style(move || style! {enabled:enabled && active.get()==Some(revision)});
    }

    fn controls(self: &Rc<Self>, ui: &mut Ui) {
        let windows = self.platform == Platform::Windows;
        if windows {
            ui.text(|| {
                concat!(
                    "Search website styles or edit the current site. ",
                    "Subdomains inherit the closest site rule."
                )
                .into()
            });
            ui.text(|| "Search sites".into());
            self.filter(ui);
            self.actions(ui);
        } else {
            ui.row(style! {gap:8, align:Align::Center}, |ui| {
                self.filter(ui);
                self.actions(ui);
            });
            self.status(ui);
        }
        self.list(ui);
        if windows {
            self.status(ui);
            ui.text(|| {
                concat!(
                    "Community website styles by Transparent Zen, MIT licensed. ",
                    "Custom CSS is applied after community styles."
                )
                .into()
            });
        }
    }

    fn filter(self: &Rc<Self>, ui: &mut Ui) {
        let windows = self.platform == Platform::Windows;
        let query = signal(String::new());
        let label = if windows {
            "Search site transparency rules"
        } else {
            "Find a supported or custom site"
        };
        let field = ui.input(label, query);
        field.style(move || {
            if windows {
                style! {min_width:0}
            } else {
                style! {grow:1,shrink:1,min_width:0,secondary_placeholder:true}
            }
        });
        let owner = self.clone();
        field.on_committed_edit(move |text| {
            owner.edited(text);
        });
    }

    fn actions(self: &Rc<Self>, ui: &mut Ui) {
        let windows = self.platform == Platform::Windows;
        let header = self.header.clone();
        let state = self.clone();
        ui.for_each_keyed(
            move || header.get().into_iter().collect(),
            |h| h.revision,
            move |ui, data| {
                let h = data.get();
                let wrap = if windows { Wrap::Wrap } else { Wrap::NoWrap };
                ui.row(style! {gap:8, align:Align::Center, wrap:wrap}, |ui| {
                    if h.current {
                        state.button(
                            ui,
                            h.revision,
                            if windows {
                                "Edit Current Site"
                            } else {
                                "Edit Current Site…"
                            },
                            Some("current".into()),
                        );
                    }
                    state.button(
                        ui,
                        h.revision,
                        if windows { "Add Site" } else { "Add Site…" },
                        Some("add".into()),
                    );
                    if windows {
                        state.button(
                            ui,
                            h.revision,
                            "Edit Selected Site",
                            h.selected.map(|id| format!("edit|{id}")),
                        );
                    }
                });
            },
        );
    }

    fn status(&self, ui: &mut Ui) {
        let windows = self.platform == Platform::Windows;
        let header = self.header.clone();
        ui.for_each_keyed(
            move || header.get().into_iter().collect(),
            |h| h.revision,
            move |ui, data| {
                let h = data.get();
                let count = if windows {
                    format!("{} supported sites", h.count)
                } else if h.count == 0 {
                    "The bundled site styles could not be loaded.".into()
                } else {
                    format!("{} supported sites · Zen Internet styles (MIT)", h.count)
                };
                let empty = |ui: &mut Ui| {
                    if h.empty {
                        ui.text(|| "No sites found".into())
                            .style(|| style! {secondary_text:true});
                    }
                };
                if windows {
                    empty(ui);
                }
                ui.text(move || count.clone())
                    .style(|| style! {secondary_text:true});
                if !windows {
                    empty(ui);
                }
            },
        );
    }

    fn list(self: &Rc<Self>, ui: &mut Ui) {
        let rows = self.rows.clone();
        let windows = self.platform == Platform::Windows;
        let viewport = if windows {
            style! {grow:1,min_height:0,max_height:360}
        } else {
            style! {grow:1,min_height:0}
        };
        // Keep the viewport identity across edits, without reserving empty space.
        ui.column(viewport, |ui| {
            // A delayed native click must never acquire the replacement revision.
            let source = VirtualSource::signal(self.rows.clone(), |i| (i.revision, i.id.clone()));
            let owner = self.clone();
            let hovered = signal(None);
            let list = ui.named_virtual_list(
                "Sites and custom transparency rules",
                style! {grow:1,min_height:0},
                VirtualOptions::default(),
                source,
                move |ui, item| row(ui, item, &owner, hovered.clone()),
            );
            if !windows {
                list.style(|| style! {grow:1,min_height:0,radius:12});
            }
        })
        .visible(move || rows.with(|items| !items.is_empty()));
    }
}

fn row(ui: &mut Ui, item: Signal<Item>, state: &Rc<State>, hovered: Signal<Option<usize>>) {
    let windows = state.platform == Platform::Windows;
    let value = item.get();
    let label = if !windows {
        format!("Edit transparency for {}", value.host)
    } else if value.badge.is_empty() {
        value.host.clone()
    } else {
        format!("{} · {}", value.host, value.badge)
    };
    let target = state.clone();
    let click = item.clone();
    let send = move || {
        let row = click.get();
        let verb = if windows { "select" } else { "edit" };
        target.send(row.revision, &format!("{verb}|{}", row.id));
    };
    let body = |ui: &mut Ui| {
        let host = item.clone();
        ui.decorative_text(move || host.with(|r| r.host.clone()))
            .style(|| style! {grow:1,shrink:1,min_width:0,character_ellipsis:true});
        let badge = item.clone();
        ui.decorative_text(move || badge.with(|r| r.badge.into()))
            .style(|| style! {secondary_text:true});
        if !windows {
            ui.template_icon("chevron.right", Icon::Forward);
        }
    };
    let button = if windows {
        let selected = item.clone();
        ui.selectable_row(label, move || selected.with(|i| i.selected), send, body)
    } else {
        ui.button_content(label, send, body)
    };
    let tokens = ui.tokens();
    let active = state.active.clone();
    let status = item.clone();
    button.style(move || {
        let mut style = tokens.list_item_style();
        style.enabled = Some(active.get() == Some(status.with(|r| r.revision)));
        style
    });
    if !windows {
        let observed = button.button_state();
        let index = value.index;
        let over = hovered.clone();
        effect(move || {
            if observed.get().hovered {
                over.set(Some(index));
            } else if untrack(|| over.get()) == Some(index) {
                over.set(None);
            }
        });
        let cleanup = hovered.clone();
        on_cleanup(move || {
            if cleanup.get() == Some(index) {
                cleanup.set(None);
            }
        });
        if !value.last {
            let scheme = ui.color_scheme();
            ui.row(style! {}, |_| {}).style(move || {
                let hidden = hovered.get().is_some_and(|i| i == index || i == index + 1);
                let color = if scheme.get() == Some(ColorScheme::Dark) {
                    Color(0xffffff24)
                } else {
                    Color(0x00000020)
                };
                style! {height:1,background:color,opacity:if hidden{0.}else{1.}}
            });
        }
    }
}

pub struct SiteList {
    state: Rc<State>,
    latest: u64,
}

impl SiteList {
    /// Mount once per pane opening. Edit text must stay on the owner thread.
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        platform: Platform,
        edit: impl Fn(u64, String) -> bool + 'static,
        action: impl Fn(u64, &[u8]) + 'static,
    ) -> Option<Self> {
        let state = Rc::new(State {
            session: Id::try_from(session.to_owned()).ok()?,
            platform,
            generation: Cell::new(Some(0)),
            admitting: Cell::new(false),
            shown: signal(false),
            active: signal(None),
            header: signal(None),
            rows: signal(Vec::new()),
            edit: Box::new(edit),
            action: Box::new(action),
        });
        let shown = state.shown.clone();
        let weak = Rc::downgrade(&state);
        ui.show_when(
            move || shown.get(),
            move |ui| {
                let Some(state) = weak.upgrade() else {
                    return;
                };
                ui.style(|| style! {grow:1,min_height:0,gap:8});
                state.controls(ui);
            },
        )
        .style(|| style! {grow:1,min_height:0});
        Some(Self { state, latest: 0 })
    }

    /// Pass the generation captured when issuing the query. None revokes the current generation.
    pub fn apply(&mut self, generation: u64, revision: u64, bytes: Option<&[u8]>) -> bool {
        let state = &self.state;
        let Some(current) = state.generation.get() else {
            return false;
        };
        if generation < current {
            return false;
        }
        if bytes.is_some()
            && ((generation == current && revision <= self.latest) || state.admitting.get())
        {
            return false;
        }
        let next = bytes
            .filter(|data| generation == current && data.trim_ascii_start().starts_with(b"{"))
            .and_then(|data| serde_json::from_slice::<Frame>(data).ok())
            .filter(|f| f.version == 1 && f.session == state.session && f.revision == revision)
            .and_then(|f| f.items(state.platform));
        batch(|| {
            let Some((header, rows)) = next else {
                state.retire();
                return false;
            };
            self.latest = revision;
            state.active.set(Some(revision));
            state.header.set(Some(header));
            state.rows.set(rows);
            state.shown.set(true);
            true
        })
    }
}

impl Drop for SiteList {
    fn drop(&mut self) {
        self.state.retire();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{eidos_ui_layout, Frames, UiSize};
    use serde_json::json;
    use std::collections::HashMap;

    unsafe extern "C" fn measure(_: *mut std::ffi::c_void, _: u32, _: f32, _: f32) -> UiSize {
        UiSize {
            width: 100.,
            height: 24.,
        }
    }

    #[test]
    fn platform_order_and_collapsed_empty_list() {
        let session = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
        for platform in [Platform::Mac, Platform::Windows] {
            let windows = platform == Platform::Windows;
            let mut ui = Ui::new("Sites", "space.aven.component", 720., 600.);
            let mut pane =
                SiteList::mount(&mut ui, session, platform, |_, _| false, |_, _| {}).unwrap();
            ui.on_snapshot(|_| Ok(()));
            let mut geometry = HashMap::new();
            for revision in 1..=3 {
                let empty = revision == 2;
                let row = json!({"id":"AAAAAAAA-BBBB-CCCC-DDDD-000000000002","host":"example.test","badge":"none"});
                let body = json!({"version":1,"session":session,"revision":revision,
                    "platform":if windows{"windows"}else{"mac"},"current":true,"count":3,
                    "rows":if empty{vec![]}else{vec![row]}});
                assert!(pane.apply(0, revision, Some(body.to_string().as_bytes())));
                let mut frames = Frames::default();
                // SAFETY: copy each frame before making another call on the owned test UI.
                unsafe {
                    assert_eq!(
                        eidos_ui_layout(
                            &mut ui,
                            720.,
                            600.,
                            Some(measure),
                            std::ptr::null_mut(),
                            &mut frames
                        ),
                        1
                    );
                    for i in 0..frames.len {
                        let frame = *frames.data.add(i);
                        geometry.insert(frame.id, frame);
                    }
                }
                let nodes = ui.inspect();
                let find = |name: &str| {
                    geometry[&nodes
                        .iter()
                        .find(|n| n.label == name || n.text.starts_with(name))
                        .unwrap()
                        .id]
                };
                let field = find(if windows {
                    "Search site transparency rules"
                } else {
                    "Find a supported or custom site"
                });
                let current = find("Edit Current Site");
                let add = find("Add Site");
                assert!(current.x < add.x);
                if windows {
                    assert!(field.y < current.y);
                } else {
                    assert!(field.x < current.x);
                    assert!(
                        field.y < current.y + current.height && current.y < field.y + field.height
                    );
                }
                let count = find("3 supported sites");
                let content = find(if empty {
                    "No sites found"
                } else {
                    "Sites and custom transparency rules"
                });
                if windows {
                    assert!(content.y < count.y);
                } else {
                    assert!(count.y < content.y);
                }
                if empty {
                    assert!(content.y < 200. && count.y < 200.);
                } else {
                    assert!(content.height > 0.);
                }
            }
        }
    }
}
