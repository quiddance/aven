//! Inactive Settings views. The owner supplies presentation state and admission.
pub mod autofill;
pub mod confirmation;
pub mod default_browser;
pub mod general;
pub mod glance;
pub mod header;
pub mod icon_presets;
pub mod links;
pub mod move_menu;
pub mod panes;
pub mod pinned_url_menu;
mod preferences;
pub mod profile_editor;
mod profile_menu;
pub mod profile_picker;
pub mod profiles;
pub mod protection;
pub mod quick_view;
mod session_menu;
pub mod setup;
pub mod shortcuts;
pub mod sidebar;
pub mod site_list;
mod space_presets;
pub mod space_profile;
pub mod startup;
pub mod switcher;
pub mod traffic;
pub mod transparency;
pub mod updates;
pub mod website_profile_menu;
pub mod website_rules;
use aven_desktop_identity::Id;
use eidos::{signal, Signal, Ui};
use serde::Deserialize;
use std::{cell::Cell, rc::Rc};

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Action {
    Select(u8),
    BackToGeneral,
}

#[derive(Clone, PartialEq, Eq)]
pub struct Intent {
    window: Rc<str>,
    session: Rc<str>,
    revision: u64,
    action: Action,
}

impl Intent {
    pub fn action(&self) -> Action {
        self.action
    }

    pub fn wire(&self) -> Vec<u8> {
        let id = match self.action {
            Action::Select(id) => id,
            Action::BackToGeneral => 0,
        };
        format!("1|{}|{}|{}|{id}", self.window, self.session, self.revision).into_bytes()
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Row {
    id: u8,
    title: String,
    group: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    enabled: bool,
    rows: Vec<Row>,
    selected: u8,
    back: Option<String>,
}

fn label(text: &str) -> bool {
    !text.trim().is_empty() && !text.contains('\0')
}

impl Frame {
    fn valid(&self, view: &SettingsView) -> bool {
        if self.version != 1
            || self.window.as_str() != &*view.window
            || self.session.as_str() != &*view.session
            || self.revision != view.latest
            || self
                .back
                .as_ref()
                .is_some_and(|s| self.selected != 1 || !label(s))
        {
            return false;
        }
        // V1 carries eleven distinct IDs. Only Account (2) can be omitted.
        let mut seen = [false; 12];
        let mut previous = None;
        for row in &self.rows {
            let group = match row.id {
                1..=2 => None,
                3..=8 => Some("Browsing"),
                9..=11 => Some("App"),
                _ => return false,
            };
            if !label(&row.title)
                || group != row.group.as_deref()
                || previous.is_some_and(|id| id >= row.id)
            {
                return false;
            }
            previous = Some(row.id);
            seen[row.id as usize] = true;
        }
        seen[1] && seen[3..].iter().all(|x| *x) && seen.get(self.selected as usize) == Some(&true)
    }
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
enum Key {
    Heading(String),
    Control(Action),
}

#[derive(Clone, PartialEq)]
struct Item {
    lifetime: u64,
    key: Key,
    title: String,
    revision: u64,
    enabled: bool,
    selected: bool,
}

pub struct SettingsView {
    header_owns_back: bool,
    current_section: Option<u8>,
    sink: Rc<dyn Fn(Intent)>,
    window: Rc<str>,
    session: Rc<str>,
    latest: u64,
    lifetime: u64,
    active: Rc<Cell<Option<u64>>>,
    items: Signal<Vec<Item>>,
}

impl SettingsView {
    /// Mount once for an independently supplied window and presentation session.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(Intent) + 'static,
    ) -> Option<Self> {
        Self::mount_sidebar(ui, window, session, false, emit)
    }

    /// Use only alongside a separately mounted WindowsHeader. Its Back button
    /// handles both detail and history while the sidebar still validates v1.
    pub fn mount_with_windows_header(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(Intent) + 'static,
    ) -> Option<Self> {
        Self::mount_sidebar(ui, window, session, true, emit)
    }

    fn mount_sidebar(
        ui: &mut Ui,
        window: &str,
        session: &str,
        header_owns_back: bool,
        emit: impl Fn(Intent) + 'static,
    ) -> Option<Self> {
        Id::try_from(window.to_owned()).ok()?;
        Id::try_from(session.to_owned()).ok()?;
        let view = Self {
            header_owns_back,
            current_section: None,
            sink: Rc::new(emit),
            window: window.into(),
            session: session.into(),
            latest: 0,
            lifetime: 0,
            active: Rc::new(Cell::new(None)),
            items: signal(Vec::new()),
        };
        let rows = view.items.clone();
        let current = view.active.clone();
        let window = view.window.clone();
        let session = view.session.clone();
        let target = Rc::downgrade(&view.sink);
        let send = Rc::new(move |revision, action| {
            if let Some(emit) = target.upgrade().filter(|_| current.get() == Some(revision)) {
                emit(Intent {
                    window: window.clone(),
                    session: session.clone(),
                    revision,
                    action,
                });
            }
        });
        ui.for_each_keyed(
            move || rows.get(),
            |item| (item.lifetime, item.key.clone()),
            move |ui, item| {
                let Key::Control(action) = item.with(|i| i.key.clone()) else {
                    ui.text(move || item.with(|i| i.title.clone()));
                    return;
                };
                let click = item.clone();
                let send = send.clone();
                let clicked = move || {
                    if let Some(revision) = click.with(|i| i.enabled.then_some(i.revision)) {
                        send(revision, action);
                    }
                };
                let label = item.with(|i| i.title.clone());
                let title = item.clone();
                let contents = move |ui: &mut Ui| {
                    ui.text(move || title.with(|i| i.title.clone()));
                };
                let selected = item.clone();
                let button = match action {
                    Action::Select(_) => ui.selectable_row(
                        label,
                        move || selected.with(|i| i.selected),
                        clicked,
                        contents,
                    ),
                    Action::BackToGeneral => ui.button_content(label, clicked, contents),
                };
                let enabled = item.clone();
                let tokens = ui.tokens();
                button.style(move || {
                    let mut style = tokens.list_item_style();
                    style.enabled = Some(enabled.with(|i| i.enabled));
                    style
                });
                button.button_accessible_label(move || item.with(|i| i.title.clone()));
            },
        );
        Some(view)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.current_section = None;
        let previous = self.active.take();
        let frame = if revision > self.latest {
            self.latest = revision;
            bytes
                .and_then(|data| serde_json::from_slice::<Frame>(data).ok())
                .filter(|f| f.valid(self))
        } else {
            None
        };
        let Some(frame) = frame else {
            self.items.set(Vec::new());
            return false;
        };
        if previous.is_none() {
            self.lifetime = revision;
        }
        self.current_section = (frame.enabled && frame.back.is_none()).then_some(frame.selected);
        let item = |key, title, selected| Item {
            lifetime: self.lifetime,
            key,
            title,
            revision,
            enabled: frame.enabled,
            selected,
        };
        let mut items = Vec::new();
        let mut group = None;
        for row in frame.rows {
            if row.group != group {
                group = row.group;
                if let Some(name) = &group {
                    items.push(item(Key::Heading(name.clone()), name.clone(), false));
                }
            }
            items.push(item(
                Key::Control(Action::Select(row.id)),
                row.title,
                row.id == frame.selected,
            ));
        }
        if let Some(back) = frame.back.filter(|_| !self.header_owns_back) {
            items.push(item(Key::Control(Action::BackToGeneral), back, false));
        }
        self.active.set(Some(revision));
        self.items.set(items);
        true
    }
}

impl Drop for SettingsView {
    fn drop(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}
