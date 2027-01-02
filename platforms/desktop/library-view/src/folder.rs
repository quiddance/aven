//! Regular collapsed-folder preview content for one opening. The caller owns
//! popup placement, matching, tab identities and the choice of first result.
use super::{field::Appearance, text, Id, LibraryField, Object};
use eidos::{batch, signal, style, Memo, Orientation, Signal, SubmitModifiers, Ui};
use serde::Deserialize;
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Member {
    title: String,
    detail: String,
    selected: bool,
    enabled: bool,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Page {
    version: u8,
    session: Id,
    revision: u64,
    generation: u64,
    style: String,
    name: String,
    rows: Vec<Object<Member>>,
}

impl Page {
    fn valid(&self) -> bool {
        self.version == 1
            && matches!(self.style.as_str(), "mac" | "windows")
            && text(&self.name, 4096)
            && self.rows.len() <= 4096
            && self.rows.iter().filter(|r| r.0.selected).count() <= 1
            && self
                .rows
                .iter()
                .all(|Object(row)| text(&row.title, 4096) && text(&row.detail, 4096))
    }

    fn results(&self, ui: &mut Ui, owner: &Rc<Owner>) {
        if self.rows.is_empty() {
            let message = if owner.searching.get() {
                "No matching tabs"
            } else {
                "This folder is empty"
            };
            ui.column(style! {padding:18}, |ui| {
                ui.text(move || message.into())
                    .style(|| style! {secondary_text:true});
            });
            return;
        }
        let height = (self.rows.len() * 46 + 8).min(266);
        ui.scroll(style! {height:height,min_height:0,shrink:1}, |ui| {
            ui.column(style! {padding:4,gap:2}, |ui| {
                for (index, Object(row)) in self.rows.iter().enumerate() {
                    row.render(ui, owner, self, index);
                }
            });
        });
    }
}

impl Member {
    fn render(&self, ui: &mut Ui, owner: &Rc<Owner>, page: &Page, index: usize) {
        let revision = page.revision;
        let weak = Rc::downgrade(owner);
        let (enabled, selected) = (self.enabled, self.selected);
        let title = self.title.clone();
        let detail = self.detail.clone();
        let button = ui.selectable_row(
            format!("{title}, {detail}"),
            move || selected,
            move || {
                if let Some(owner) = weak.upgrade().filter(|_| enabled) {
                    owner.send(revision, &format!("open|{index}"));
                }
            },
            |ui| {
                ui.column(style! {grow:1,shrink:1,min_width:0,gap:2}, |ui| {
                    ui.decorative_text(move || title.clone()).style(move || {
                        style! {font_size:13,font_weight:if selected{500}else{400},character_ellipsis:true}
                    });
                    ui.decorative_text(move || detail.clone()).style(|| {
                        style! {font_size:11,secondary_text:true,character_ellipsis:true}
                    });
                });
            },
        );
        let tokens = ui.tokens();
        let mac = page.style == "mac";
        button.style(move || {
            let mut style = tokens.list_item_style();
            style.enabled = Some(enabled);
            style.height = Some(44.);
            style.radius = Some(if mac { 5. } else { 11. });
            style
        });
    }
}

type Edit = dyn Fn(&str, u64, String) -> bool;
type Emit = dyn Fn(&[u8]);

struct Owner {
    session: Id,
    edit: Box<Edit>,
    emit: Box<Emit>,
    field: RefCell<Option<LibraryField>>,
    composition: RefCell<Option<Memo<bool>>>,
    opening: Signal<Option<(String, String)>>,
    page: Signal<Option<Rc<Page>>>,
    searching: Cell<bool>,
    retired: Cell<bool>,
}

impl Owner {
    fn retire(&self) {
        self.retired.set(true);
        batch(|| {
            self.page.set(None);
            self.opening.set(None);
            if let Some(field) = self.field.take() {
                field.retire();
            }
            self.composition.take();
        });
    }

    fn send(&self, revision: u64, action: &str) -> bool {
        if self.retired.get()
            || !self
                .page
                .with(|p| p.as_ref().is_some_and(|p| p.revision == revision))
            || self
                .composition
                .borrow()
                .as_ref()
                .is_none_or(|ime| ime.get())
        {
            return false;
        }
        self.retire();
        (self.emit)(format!("1|{}|{revision}|{action}", self.session.as_str()).as_bytes());
        true
    }

    fn search(self: &Rc<Self>, ui: &mut Ui, name: &str) {
        let weak = Rc::downgrade(self);
        let appearance = Appearance::Folder(Rc::new(move |input| {
            let Some(owner) = weak.upgrade() else { return };
            owner.composition.replace(Some(input.is_composing()));
            let focused = input.focused();
            let target = weak.clone();
            input.on_submit_once_with_modifiers(move |keys| {
                let Some(owner) = target.upgrade() else {
                    return;
                };
                if keys != SubmitModifiers::default() || !focused.get() {
                    return;
                }
                let revision = owner.page.with(|page| {
                    page.as_ref()
                        .filter(|p| p.rows.iter().any(|r| r.0.enabled))
                        .map(|p| p.revision)
                });
                if let Some(revision) = revision {
                    owner.send(revision, "submit");
                }
            });
        }));
        let target = Rc::downgrade(self);
        let field = LibraryField::prepare(
            ui,
            self.session.as_str(),
            &format!("Search {name}"),
            "",
            true,
            appearance,
            move |generation, query, _| {
                let Some(owner) = target.upgrade() else {
                    return false;
                };
                owner.page.set(None);
                owner.searching.set(!query.is_empty());
                let bounded = query.len() <= 8192 && !query.contains(char::is_control);
                if !(owner.edit)(owner.session.as_str(), generation, query) || !bounded {
                    owner.retire();
                    return false;
                }
                !owner.retired.get()
            },
        )
        .expect("validated opening and folder name");
        field.show();
        self.field.replace(Some(field));
    }
}

pub struct FolderPreview {
    owner: Rc<Owner>,
    latest: u64,
}

impl FolderPreview {
    /// Bind once per opening. Supply filtered results after the synchronous
    /// committed-edit callback returns. Never enqueue the raw search text.
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        edit: impl Fn(&str, u64, String) -> bool + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let owner = Rc::new(Owner {
            session: Id::try_from(session.to_owned()).ok()?,
            edit: Box::new(edit),
            emit: Box::new(emit),
            field: RefCell::new(None),
            composition: RefCell::new(None),
            opening: signal(None),
            page: signal(None),
            searching: Cell::new(false),
            retired: Cell::new(false),
        });
        let opening = owner.opening.clone();
        let weak = Rc::downgrade(&owner);
        ui.for_each_keyed(
            move || opening.get().into_iter().collect(),
            |item| item.clone(),
            move |ui, item| {
                let Some(owner) = weak.upgrade() else { return };
                ui.column(style! {width:240,min_height:0}, |ui| {
                    owner.search(ui, &item.get().1);
                    ui.separator(Orientation::Horizontal);
                    let pages = owner.page.clone();
                    let target = Rc::downgrade(&owner);
                    ui.for_each_keyed(
                        move || pages.get().into_iter().collect(),
                        |page| page.revision,
                        move |ui, item| {
                            if let Some(owner) = target.upgrade() {
                                item.with(|page| page.results(ui, &owner));
                            }
                        },
                    );
                });
            },
        );
        Some(Self { owner, latest: 0 })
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
        if revision <= self.latest
            || owner
                .field
                .borrow()
                .as_ref()
                .is_some_and(LibraryField::admitting)
        {
            return false;
        }
        let Some(Object(page)) = (bytes.len() <= 2 * 1024 * 1024)
            .then(|| serde_json::from_slice::<Object<Page>>(bytes).ok())
            .flatten()
        else {
            owner.retire();
            return false;
        };
        let current = owner
            .field
            .borrow()
            .as_ref()
            .map_or(Some(0), LibraryField::generation);
        if page.session != owner.session || current.is_some_and(|g| page.generation < g) {
            return false;
        }
        let key = (page.style.clone(), page.name.clone());
        if page.revision != revision
            || current != Some(page.generation)
            || !page.valid()
            || owner
                .opening
                .with(|old| old.as_ref().is_some_and(|o| o != &key))
        {
            owner.retire();
            return false;
        }
        self.latest = revision;
        batch(|| {
            owner.opening.set(Some(key));
            owner.page.set(Some(Rc::new(page)));
        });
        true
    }

    /// Explicit dismissal from this host opening only, never a global key.
    pub fn cancel(&self, revision: u64) -> bool {
        self.owner.send(revision, "cancel")
    }
}

impl Drop for FolderPreview {
    fn drop(&mut self) {
        self.owner.retire();
    }
}
