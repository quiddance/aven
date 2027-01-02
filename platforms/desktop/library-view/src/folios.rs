//! Authorized active Folios only. The Library owner filters and orders entries,
//! checks capabilities and revalidates the opening and revision before acting.
use super::Id;
use eidos::{batch, signal, style, Color, ColorScheme, Icon, Signal, Ui};
use std::{collections::HashSet, rc::Rc};

pub struct FolioFrame<'a> {
    pub opening: &'a str,
    pub revision: u64,
    pub filtered: bool,
    pub can_create: bool,
    pub rows: Vec<FolioRow>,
}

#[derive(PartialEq)]
pub struct FolioRow {
    /// Opaque UUID minted for this opening. Never use a file or document ID.
    pub id: String,
    pub title: String,
    pub selected: bool,
    pub enabled: bool,
}

#[derive(Clone, PartialEq, Debug)]
pub enum FolioAction {
    New,
    Select(String),
}

#[derive(PartialEq)]
struct Content {
    revision: u64,
    filtered: bool,
    can_create: bool,
    rows: Vec<FolioRow>,
}

struct Owner {
    active: Signal<Option<u64>>,
    emit: Box<dyn Fn(u64, FolioAction)>,
}

pub struct FolioList {
    opening: Id,
    latest: u64,
    owner: Rc<Owner>,
    content: Signal<Option<Rc<Content>>>,
}

impl FolioList {
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        emit: impl Fn(u64, FolioAction) + 'static,
    ) -> Option<Self> {
        let opening = Id::try_from(opening.to_owned()).ok()?;
        let owner = Rc::new(Owner {
            active: signal(None),
            emit: Box::new(emit),
        });
        let content = signal(None::<Rc<Content>>);
        let visible = content.clone();
        let section = |ui: &mut Ui, render: fn(&Content, &mut Ui, &Rc<Owner>)| {
            let source = content.clone();
            let weak = Rc::downgrade(&owner);
            ui.for_each_keyed(
                move || source.get().into_iter().collect(),
                |item| item.revision,
                move |ui, item| {
                    if let Some(owner) = weak.upgrade() {
                        item.with(|p| render(p, ui, &owner));
                    }
                },
            );
        };
        // Retire revision-bound controls without replacing the scroll viewport.
        ui.column(style! {grow:1,shrink:1,min_height:0,gap:12}, |ui| {
            section(ui, Content::header);
            ui.scroll(style! {grow:1,min_height:0}, |ui| {
                section(ui, Content::results)
            });
        })
        .visible(move || visible.with(Option::is_some));
        Some(Self {
            opening,
            latest: 0,
            owner,
            content,
        })
    }

    /// Publish a fresh projection after every selection or refusal.
    pub fn apply(&mut self, frame: FolioFrame<'_>) -> bool {
        if frame.opening != self.opening.as_str() || frame.revision <= self.latest {
            return false;
        }
        self.latest = frame.revision;
        let mut seen = HashSet::new();
        if frame.rows.iter().filter(|r| r.selected).count() > 1
            || frame.rows.iter().any(|r| {
                !seen.insert(&r.id)
                    || Id::try_from(r.id.clone()).is_err()
                    || r.title.trim().is_empty()
                    || r.title.chars().any(char::is_control)
            })
        {
            self.publish(None);
            return false;
        }
        self.publish(Some(Content {
            revision: frame.revision,
            filtered: frame.filtered,
            can_create: frame.can_create,
            rows: frame.rows,
        }));
        true
    }

    fn publish(&self, content: Option<Content>) {
        batch(|| {
            self.owner.active.set(content.as_ref().map(|p| p.revision));
            self.content.set(content.map(Rc::new));
        });
    }

    /// Permanently revoke this opening on dismissal or access loss.
    pub fn clear(&mut self) {
        self.latest = u64::MAX;
        self.publish(None);
    }
}

impl Drop for FolioList {
    fn drop(&mut self) {
        self.clear();
    }
}

impl Content {
    fn header(&self, ui: &mut Ui, owner: &Rc<Owner>) {
        ui.style(|| style! {gap:12});
        self.button(ui, owner, None);
        if self.filtered && self.rows.is_empty() {
            ui.text(|| "No matching Folios".into())
                .style(|| style! {secondary_text:true});
        }
    }

    fn results(&self, ui: &mut Ui, owner: &Rc<Owner>) {
        ui.style(|| style! {gap:3});
        for row in &self.rows {
            self.button(ui, owner, Some(row));
        }
    }

    fn button(&self, ui: &mut Ui, owner: &Rc<Owner>, row: Option<&FolioRow>) {
        let (action, title, enabled, key, icon) = match row {
            Some(r) => (
                FolioAction::Select(r.id.clone()),
                r.title.clone(),
                r.enabled,
                format!("Folios-select-{}", r.id),
                ("doc.text", Icon::Note),
            ),
            None => (
                FolioAction::New,
                "New Folio".into(),
                self.can_create,
                "Folios-new".into(),
                ("plus", Icon::Add),
            ),
        };
        let revision = self.revision;
        let target = Rc::downgrade(owner);
        let click = move || {
            if let Some(owner) = target
                .upgrade()
                .filter(|o| enabled && o.active.get() == Some(revision))
            {
                owner.active.set(None);
                (owner.emit)(revision, action.clone());
            }
        };
        let label = title.clone();
        let body = move |ui: &mut Ui| {
            ui.template_icon(icon.0, icon.1);
            ui.text(move || title.clone())
                .style(|| style! {shrink:1,min_width:0,character_ellipsis:true,font_weight:500});
        };
        let selected = row.is_some_and(|r| r.selected);
        let create = row.is_none();
        let button = if create {
            ui.button_content(label, click, body)
        } else {
            ui.selectable_row(label, move || selected, click, body)
        };
        button.automation_id(key);
        let active = owner.active.clone();
        let tokens = ui.tokens();
        let scheme = ui.color_scheme();
        button.style(move || {
            let mut style = tokens.list_item_style();
            style.enabled = Some(enabled && active.get() == Some(revision));
            style.padding_y = Some(10.);
            style.radius = Some(if create { 10. } else { 9. });
            if selected || create {
                let base = if scheme.get() == Some(ColorScheme::Dark) {
                    0xffffff00
                } else {
                    0
                };
                style.background = Some(Color(base | if selected { 28 } else { 15 }));
            }
            style
        });
    }
}
