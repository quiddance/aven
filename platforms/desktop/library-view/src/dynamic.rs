//! One ordinary Dynamic Essential preview body. The owner supplies approved
//! display text and keeps service, navigation and account authority.
use super::{field::glyph, text, Id, Object};
use eidos::{batch, signal, style, Align, ButtonVariant, Orientation, Progress, Signal, Style, Ui};
use serde::Deserialize;
use std::{cell::Cell, rc::Rc};

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Entry {
    title: String,
    detail: String,
    start: String,
    join: bool,
}

impl Entry {
    fn render(&self, ui: &mut Ui, owner: &Rc<Owner>, revision: u64, index: usize, mac: bool) {
        let title = self.title.clone();
        let action = format!("open|{index}");
        let link = ui.button_content(
            format!("Open {title}"),
            owner.action(revision, action, true),
            |ui| {
                // Native titles and details allow two lines. Eidos currently
                // offers one-line ellipsis. Keep the full spoken title.
                ui.column(style! {grow:1,min_width:0,shrink:1,gap:if mac{4}else{3}}, |ui| {
                    ui.decorative_text(move || title.clone()).style(move || {
                        style! {font_size:13,font_weight:if mac{500}else{600},character_ellipsis:true}
                    });
                    for line in [&self.detail, &self.start].into_iter().filter(|s| !s.is_empty()) {
                        let line = line.clone();
                        ui.decorative_text(move || line.clone()).style(|| {
                            style! {font_size:12,secondary_text:true,character_ellipsis:true}
                        });
                    }
                });
                if self.join {
                    ui.decorative_text(|| "Join".into())
                        .style(|| style! {font_size:12,font_weight:500});
                } else {
                    glyph(ui, '\u{F027}', if mac {11.} else {12.});
                }
            },
        );
        let mut style = ui.tokens().list_item_style();
        style.padding_x = Some(10.);
        style.padding_y = Some(if mac { 10. } else { 9. });
        owner.bind(link, revision, true, style);
    }
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Page {
    version: u8,
    session: Id,
    revision: u64,
    style: String,
    service: String,
    heading: String,
    state: String,
    refreshing: bool,
    stale: bool,
    age: String,
    message: String,
    entries: Vec<Object<Entry>>,
}

impl Page {
    fn valid(&self) -> bool {
        let ready = !self.entries.is_empty();
        self.version == 1
            && matches!(self.style.as_str(), "mac" | "windows")
            && text(&self.service, 4096)
            && text(&self.heading, 4096)
            && (self.age.is_empty() || text(&self.age, 4096))
            && (ready && self.message.is_empty() || text(&self.message, 4096))
            && (!self.stale || ready)
            && match self.state.as_str() {
                "ready" => ready,
                "loading" => !ready && self.refreshing,
                "empty" | "error" => !ready && !self.refreshing,
                _ => false,
            }
            && self.entries.len() <= 10
            && self.entries.iter().all(|Object(row)| {
                text(&row.title, 4096)
                    && (row.detail.is_empty() || text(&row.detail, 4096))
                    && (row.start.is_empty() || self.style == "mac" && text(&row.start, 4096))
                    && (!row.join || self.style == "mac")
            })
    }

    fn render(&self, ui: &mut Ui, owner: &Rc<Owner>) {
        let mac = self.style == "mac";
        ui.column(style! {max_width:340,min_width:0,min_height:0}, |ui| {
            self.header(ui, owner, mac);
            ui.separator(Orientation::Horizontal);
            let viewport = ui.viewport();
            let list = ui.scroll(style! {}, |ui| {
                ui.column(style! {padding:4,gap:if mac{4}else{2}}, |ui| {
                    for (i, Object(entry)) in self.entries.iter().enumerate() {
                        entry.render(ui, owner, self.revision, i, mac);
                    }
                    if !self.message.is_empty() {
                        let message = self.message.clone();
                        ui.column(style! {padding_x:10,padding_y:if mac{10}else{9}}, |ui| {
                            ui.text(move || message.clone())
                                .style(|| style! {font_size:12,secondary_text:true});
                        });
                    }
                });
            });
            list.style(move || {
                let height = viewport.get().height;
                let limit = if mac {
                    (height - 130.).clamp(90., 340.)
                } else {
                    (height - 150.).clamp(80., 340.)
                };
                style! {max_height:limit,min_height:0,shrink:1}
            });
            ui.separator(Orientation::Horizontal);
            self.footer(ui, owner, mac);
        });
    }

    fn header(&self, ui: &mut Ui, owner: &Rc<Owner>, mac: bool) {
        let service = self.service.clone();
        let heading = self.heading.clone();
        ui.row(
            style! {padding:if mac{14}else{12},align:Align::Center,gap:if mac{10}else{4}},
            |ui| {
                ui.column(
                    style! {grow:1,min_width:0,shrink:1,gap:if mac{3}else{2}},
                    |ui| {
                        let title = ui.text(move || service.clone());
                        title.accessibility_heading(1);
                        title.style(
                            || style! {font_size:14,font_weight:600,character_ellipsis:true},
                        );
                        ui.text(move || heading.clone()).style(
                            || style! {font_size:12,secondary_text:true,character_ellipsis:true},
                        );
                    },
                );
                if self.refreshing {
                    if mac {
                        ui.progress_ring("Updating preview", || Progress::Indeterminate)
                            .style(|| style! {width:16,height:16,shrink:0});
                    } else {
                        ui.text(|| "Updating…".into())
                            .style(|| style! {font_size:11,secondary_text:true});
                    }
                }
                // Regular Aven Interface Icons from desktop/icons/aven_font_icons.h.
                for (label, icon, action, enabled) in [
                    ("Refresh Preview", '\u{F00C}', "refresh", !self.refreshing),
                    ("Customize Preview", '\u{F0A2}', "customize", true),
                ] {
                    let click = owner.action(self.revision, action.into(), enabled);
                    let button = ui.button_content(label, click, |ui| glyph(ui, icon, 14.));
                    button.tooltip(move || label.into());
                    let style = style! {
                        button_variant:ButtonVariant::Plain,width:28,height:28,shrink:0,padding:0
                    };
                    owner.bind(button, self.revision, enabled, style);
                }
            },
        );
    }

    fn footer(&self, ui: &mut Ui, owner: &Rc<Owner>, mac: bool) {
        let label = format!("Open {}", self.service);
        ui.row(style! {padding_x:if mac{14}else{8},padding_y:if mac{14}else{5},gap:4,align:Align::Center}, |ui| {
            let click = owner.action(self.revision, "service".into(), true);
            let open = ui.button_content(label.clone(), click, |ui| {
                ui.decorative_text(move || label.clone()).style(move || {
                    style! {font_size:12,font_weight:if mac{500}else{600},character_ellipsis:true}
                });
            });
            let style = style! {
                button_variant:ButtonVariant::Plain,padding_x:if mac{0}else{6},
                padding_y:if mac{0}else{4},min_width:0,shrink:1
            };
            owner.bind(open, self.revision, true, style);
            ui.column(style! {grow:1}, |_| {});
            if !mac || !self.age.is_empty() {
                let value = owner.age.clone();
                let age = ui.text(move || value.get());
                age.style(move || style! {
                    font_size:if mac{10}else{11},secondary_text:true,
                    min_width:0,shrink:1,character_ellipsis:true
                });
                let stale = self.stale;
                if mac {
                    let help = if stale {
                        "Last successful update; showing saved preview"
                    } else {
                        "Last updated"
                    };
                    age.tooltip(move || help.into());
                } else {
                    let prefix = if stale { "Saved preview updated" } else { "Updated" };
                    let value = owner.age.clone();
                    age.text_accessible_label(move || value.with(|age| {
                        if age.is_empty() {
                            String::new()
                        } else {
                            format!("{prefix} {age} ago")
                        }
                    }));
                }
            }
        });
    }
}

type Emit = dyn Fn(&[u8]);

struct Owner {
    session: Id,
    emit: Box<Emit>,
    page: Signal<Option<Rc<Page>>>,
    active: Signal<Option<u64>>,
    age: Signal<String>,
    retired: Cell<bool>,
}

impl Owner {
    fn bind(&self, button: eidos::Element, revision: u64, enabled: bool, style: Style) {
        let active = self.active.clone();
        button.style(move || {
            let mut style = style.clone();
            style.enabled = Some(enabled && active.get() == Some(revision));
            style
        });
    }

    fn action(
        self: &Rc<Self>,
        revision: u64,
        action: String,
        allowed: bool,
    ) -> impl Fn() + 'static {
        let weak = Rc::downgrade(self);
        move || {
            let Some(owner) = weak.upgrade() else { return };
            if !allowed || owner.active.get() != Some(revision) {
                return;
            }
            if action == "refresh" {
                owner.active.set(None);
            } else {
                owner.retire();
            }
            (owner.emit)(format!("1|{}|{revision}|{action}", owner.session.as_str()).as_bytes());
        }
    }

    fn retire(&self) {
        self.retired.set(true);
        self.active.set(None);
        self.page.set(None);
        self.age.set(String::new());
    }
}

pub struct DynamicEssentialPreview {
    owner: Rc<Owner>,
    latest: u64,
}

impl DynamicEssentialPreview {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        let owner = Rc::new(Owner {
            session: Id::try_from(session.to_owned()).ok()?,
            emit: Box::new(emit),
            page: signal(None),
            active: signal(None),
            age: signal(String::new()),
            retired: Cell::new(false),
        });
        let pages = owner.page.clone();
        let weak = Rc::downgrade(&owner);
        ui.for_each_keyed(
            move || pages.get().into_iter().collect(),
            |page| page.revision,
            move |ui, item| {
                if let Some(owner) = weak.upgrade() {
                    item.with(|page| page.render(ui, &owner));
                }
            },
        );
        Some(Self { owner, latest: 0 })
    }

    /// The host supplies a formatted tick for the current checked Windows preview.
    /// A tick can neither renew the grant nor change the displayed item identities.
    pub fn update_age(&self, session: &str, revision: u64, age: &str) -> bool {
        let owner = &self.owner;
        if owner.session.as_str() != session
            || owner.active.get() != Some(revision)
            || !text(age, 4096)
            || !owner
                .page
                .with(|p| p.as_ref().is_some_and(|p| p.style == "windows"))
        {
            return false;
        }
        owner.age.set(age.to_owned());
        true
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let owner = &self.owner;
        if owner.retired.get() {
            return false;
        }
        let Some(bytes) = bytes else {
            owner.retire();
            return false;
        };
        if revision <= self.latest {
            return false;
        }
        let Some(Object(page)) = (bytes.len() <= 128 * 1024)
            .then(|| serde_json::from_slice::<Object<Page>>(bytes).ok())
            .flatten()
        else {
            owner.retire();
            return false;
        };
        if page.session != owner.session {
            return false;
        }
        if page.revision != revision
            || !page.valid()
            || owner.page.with(|old| {
                old.as_ref().is_some_and(|p| {
                    p.style != page.style || p.service != page.service || p.heading != page.heading
                })
            })
        {
            owner.retire();
            return false;
        }
        self.latest = revision;
        batch(|| {
            owner.active.set(Some(revision));
            owner.age.set(page.age.clone());
            owner.page.set(Some(Rc::new(page)));
        });
        true
    }
}

impl Drop for DynamicEssentialPreview {
    fn drop(&mut self) {
        self.owner.retire();
    }
}
