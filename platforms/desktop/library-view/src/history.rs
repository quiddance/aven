//! One owner-authorized History sheet. The owner supplies display text and
//! resolves each index against the page it sent. No lookup or deletion here.
use super::{field::Appearance, Id, LibraryField};
use eidos::{
    batch, signal, style, Align, Progress, ProgressOptions, Shortcut, ShortcutEditing, ShortcutKey,
    ShortcutModifiers, Signal, Ui,
};
use serde::{Deserialize, Deserializer};
use std::{cell::Cell, rc::Rc};

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Visit {
    title: String,
    address: String,
    visited: String,
}

// A derived struct alone also accepts positional arrays.
#[derive(PartialEq)]
struct Row(Visit);
impl<'de> Deserialize<'de> for Row {
    fn deserialize<D: Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> serde::de::Visitor<'de> for Named {
            type Value = Row;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("a named visit object")
            }
            fn visit_map<M: serde::de::MapAccess<'de>>(self, map: M) -> Result<Row, M::Error> {
                Visit::deserialize(serde::de::value::MapAccessDeserializer::new(map)).map(Row)
            }
        }
        data.deserialize_map(Named)
    }
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Page {
    version: u8,
    session: Id,
    revision: u64,
    #[serde(default, deserialize_with = "generation")]
    generation: Option<u64>,
    profile: String,
    state: String,
    rows: Vec<Row>,
    earlier: bool,
    clear: bool,
    newer: bool,
    older: bool,
}

// Absence means a non-search sheet. Explicit null is not a generation.
fn generation<'de, D: Deserializer<'de>>(data: D) -> Result<Option<u64>, D::Error> {
    u64::deserialize(data).map(Some)
}

fn text(value: &str, max: usize) -> bool {
    value.len() <= max && !value.trim().is_empty() && !value.contains(char::is_control)
}

impl Page {
    fn decode(data: &[u8], session: &Id, revision: u64) -> Option<Self> {
        if data.len() > 2 * 1024 * 1024 || !data.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let page: Self = serde_json::from_slice(data).ok()?;
        if page.version != 1 || &page.session != session || page.revision != revision {
            return None;
        }
        let valid = match page.state.as_str() {
            "unavailable" => {
                page.profile.is_empty()
                    && page.rows.is_empty()
                    && !page.earlier
                    && !page.clear
                    && !page.newer
                    && !page.older
            }
            "loading" | "failed" => text(&page.profile, 255) && page.rows.is_empty() && !page.older,
            "ready" => {
                text(&page.profile, 255)
                    && page.rows.len() <= 100
                    && (!page.older || page.rows.len() == 100)
                    && page.rows.iter().all(|Row(row)| {
                        text(&row.title, 4096)
                            && text(&row.address, 16384)
                            && text(&row.visited, 255)
                    })
            }
            _ => false,
        };
        valid.then_some(page)
    }

    fn header(ui: &mut Ui, owner: &Rc<Owner>, revision: u64, profile: String) {
        let title = if profile.is_empty() {
            "History".to_owned()
        } else {
            format!("History · {profile}")
        };
        ui.row(style! {align:Align::Center,gap:8}, |ui| {
            let heading = ui.text(move || title.clone());
            heading.style(
                || style! {font_size:22,grow:1,shrink:1,min_width:0,character_ellipsis:true},
            );
            heading.accessibility_heading(1);
            owner.button(ui, revision, "Done", "done", true);
        });
        let live = owner.active.clone();
        ui.shortcut(
            move || Shortcut {
                key: ShortcutKey::Escape,
                modifiers: ShortcutModifiers::None,
                label: "Done".into(),
                enabled: live.get() == Some(revision),
                editing: ShortcutEditing::AllowInTextInput,
            },
            owner.action(revision, "done".into(), true),
        );
    }

    fn results(&self, ui: &mut Ui, owner: &Rc<Owner>) {
        let revision = self.revision;
        ui.style(|| style! {grow:1,shrink:1,min_height:0,gap:14});
        ui.scroll(style! {grow:1,shrink:1,min_height:0}, |ui| {
            let status = match self.state.as_str() {
                "unavailable" => "Profile unavailable",
                "loading" => "Loading History",
                "failed" => "Couldn’t open browsing history.",
                _ if self.rows.is_empty() => "No matching visits in the past 90 days.",
                _ => {
                    for (index, Row(visit)) in self.rows.iter().enumerate() {
                        visit.render(ui, owner, revision, index);
                    }
                    return;
                }
            };
            ui.text(move || status.into());
            if self.state == "loading" {
                let environment = ui.environment();
                ui.progress_with_options(status, move || ProgressOptions {
                    progress: Progress::Indeterminate,
                    decorative: true,
                    animate_indeterminate: environment
                        .get()
                        .is_some_and(|e| e.reduced_motion == Some(false)),
                });
            }
        });
        if self.state == "unavailable" {
            return;
        }
        ui.row(style! {align:Align::Center,gap:8}, |ui| {
            if self.earlier {
                owner.button(ui, revision, "Earlier History", "earlier", true);
            }
            if self.clear {
                owner.button(ui, revision, "Clear Recent History…", "clear", true);
            }
            ui.column(style! {grow:1}, |_| {});
            owner.button(ui, revision, "Newer", "newer", self.newer);
            owner.button(ui, revision, "Older", "older", self.older);
        });
    }
}

impl Visit {
    fn render(&self, ui: &mut Ui, owner: &Rc<Owner>, revision: u64, index: usize) {
        let title = self.title.clone();
        let address = self.address.clone();
        let visited = self.visited.clone();
        let button = ui.button_content(
            format!("{title}, {address}, {visited}"),
            owner.action(revision, format!("open|{index}"), true),
            |ui| {
                ui.column(style! {grow:1,shrink:1,min_width:0,gap:2}, |ui| {
                    ui.decorative_text(move || title.clone())
                        .style(|| style! {character_ellipsis:true});
                    ui.decorative_text(move || address.clone()).style(
                        || style! {font_size:12,secondary_text:true,character_ellipsis:true},
                    );
                });
                ui.decorative_text(move || visited.clone())
                    .style(|| style! {font_size:12,character_ellipsis:true,shrink:1,min_width:0});
            },
        );
        let active = owner.active.clone();
        let tokens = ui.tokens();
        button.style(move || {
            let mut style = tokens.list_item_style();
            style.enabled = Some(active.get() == Some(revision));
            style
        });
    }
}

type Emit = dyn Fn(&[u8]);
struct Owner {
    session: Id,
    active: Signal<Option<u64>>,
    // After access loss only a newer, detail-free status can replace Done.
    unavailable_generation: Cell<Option<u64>>,
    emit: Box<Emit>,
    header: Signal<Option<(u64, String)>>,
    page: Signal<Option<Rc<Page>>>,
}

impl Owner {
    fn action(
        self: &Rc<Self>,
        revision: u64,
        action: String,
        allowed: bool,
    ) -> impl Fn() + 'static {
        let weak = Rc::downgrade(self);
        move || {
            let Some(owner) = weak.upgrade() else { return };
            if allowed && owner.active.get() == Some(revision) {
                owner.active.set(None);
                (owner.emit)(
                    format!("1|{}|{revision}|{action}", owner.session.as_str()).as_bytes(),
                );
            }
        }
    }

    fn button(
        self: &Rc<Self>,
        ui: &mut Ui,
        revision: u64,
        label: &'static str,
        action: &'static str,
        allowed: bool,
    ) {
        let active = self.active.clone();
        ui.button_content(label, self.action(revision, action.into(), allowed), |ui| {
            ui.decorative_text(move || label.into());
        })
        .style(move || style! {enabled:allowed && active.get()==Some(revision)});
    }
}

type Edit = dyn Fn(&str, u64, String) -> bool;

pub struct HistoryView {
    owner: Rc<Owner>,
    latest: u64,
    field: Option<LibraryField>,
}

impl HistoryView {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        Self::build(ui, session, None, emit)
    }

    /// Bind committed text directly to this opening's local owner. A refusal
    /// retires the editor. Supply the new page after the callback returns.
    pub fn mount_with_search(
        ui: &mut Ui,
        session: &str,
        edit: impl Fn(&str, u64, String) -> bool + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::build(ui, session, Some(Box::new(edit)), emit)
    }

    fn build(
        ui: &mut Ui,
        session: &str,
        edit: Option<Box<Edit>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let owner = Rc::new(Owner {
            session: Id::try_from(session.to_owned()).ok()?,
            active: signal(None),
            unavailable_generation: Cell::new(None),
            emit: Box::new(emit),
            header: signal(None),
            page: signal(None),
        });
        let mut field = None;
        let visible = owner.header.clone();
        ui.column(
            style! {grow:1,shrink:1,min_height:0,min_width:0,padding:20,gap:14},
            |ui| {
                let headers = owner.header.clone();
                let weak = Rc::downgrade(&owner);
                ui.for_each_keyed(
                    move || headers.get().into_iter().collect(),
                    |h| h.0,
                    move |ui, item| {
                        if let Some(owner) = weak.upgrade() {
                            let (revision, profile) = item.get();
                            Page::header(ui, &owner, revision, profile);
                        }
                    },
                );
                if let Some(edit) = edit {
                    let weak = Rc::downgrade(&owner);
                    field = LibraryField::prepare(
                        ui,
                        session,
                        "Search history",
                        "",
                        true,
                        Appearance::History,
                        move |generation, text, _| {
                            let Some(owner) = weak.upgrade() else {
                                return false;
                            };
                            // Revoke the entire page before forwarding the edit. The
                            // editor stays mounted for consecutive commits while waiting.
                            owner.active.set(None);
                            owner.page.set(None);
                            // A refused edit never advances the generation. Record
                            // that boundary first so a synchronous dismissal wins.
                            owner.unavailable_generation.set(generation.checked_sub(1));
                            let accepted = edit(owner.session.as_str(), generation, text);
                            if accepted {
                                owner.unavailable_generation.set(None);
                            } else {
                                owner.header.set(None);
                            }
                            accepted
                        },
                    );
                }
                let pages = owner.page.clone();
                let weak = Rc::downgrade(&owner);
                ui.for_each_keyed_layout(
                    eidos::Layout::Column,
                    style! {grow:1,shrink:1,min_height:0},
                    move || pages.get().into_iter().collect(),
                    |page| page.revision,
                    move |ui, page| {
                        if let Some(owner) = weak.upgrade() {
                            page.with(|page| page.results(ui, &owner));
                        }
                    },
                );
            },
        )
        .visible(move || visible.with(Option::is_some));
        Some(Self {
            owner,
            latest: 0,
            field,
        })
    }

    /// Late search results cannot evict a newer draft. Invalid current
    /// deliveries retire the editor and require a fresh sheet session.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let mut next = bytes.and_then(|data| Page::decode(data, &self.owner.session, revision));
        match (&self.field, &next) {
            (Some(field), Some(page)) => {
                let current = match field.generation() {
                    Some(generation) => generation,
                    None if page.state == "unavailable" => {
                        let Some(generation) = self.owner.unavailable_generation.get() else {
                            return false;
                        };
                        generation
                    }
                    None => return false,
                };
                if field.admitting()
                    || page.generation.is_some_and(|g| g < current)
                    || (page.generation == Some(current) && revision > 0 && revision <= self.latest)
                {
                    return false;
                }
                if page.generation != Some(current) {
                    next = None;
                }
            }
            (None, Some(page)) if page.generation.is_some() => next = None,
            _ => {}
        }
        if revision <= self.latest {
            next = None;
        }
        self.latest = self.latest.max(revision);
        let accepted = next.is_some();
        batch(|| {
            self.owner.active.set(accepted.then_some(revision));
            self.owner
                .header
                .set(next.as_ref().map(|p| (revision, p.profile.clone())));
            if let Some(field) = &self.field {
                if next
                    .as_ref()
                    .is_some_and(|page| page.state != "unavailable")
                {
                    field.show();
                } else {
                    self.owner
                        .unavailable_generation
                        .set(next.as_ref().and_then(|page| page.generation));
                    field.retire();
                }
            }
            self.owner.page.set(next.map(Rc::new));
        });
        accepted
    }
}

impl Drop for HistoryView {
    fn drop(&mut self) {
        self.apply(0, None);
    }
}
