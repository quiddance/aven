//! Command results for one opening. Hosts may opt into the shared editor.
mod editor;
use aven_command_ui::{CommandRows, Empty, Handle, Row, Status};
pub use editor::{CommandEditor, EditorEvent, EditorInput, EditorPlatform, TabRequest};
use eidos::{batch, signal, style, Layout, Signal, Ui};
use std::{cell::Cell, rc::Rc};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Result(Handle),
    Frequent(Handle),
}

#[derive(Clone, PartialEq, Eq)]
pub struct Intent {
    pub session: Rc<str>,
    pub revision: u64,
    pub action: Action,
}

#[derive(Clone, PartialEq)]
struct Item {
    key: (u64, Handle),
    intent: Intent,
    title: String,
    detail: String,
    hint: String,
    label: String,
    selected: bool,
    enabled: bool,
}

impl Item {
    fn new(row: &Row, lifetime: u64, intent: Intent) -> Self {
        let title = if row.title.trim().is_empty() {
            match intent.action {
                Action::Result(_) => "Command result",
                Action::Frequent(_) => "Frequent site",
            }
        } else {
            &row.title
        };
        let mut label = title.to_owned();
        for field in [&row.detail, &row.hint] {
            if !field.trim().is_empty() && field != title {
                label.push_str(", ");
                label.push_str(field);
            }
        }
        Self {
            key: (lifetime, row.handle),
            intent,
            title: title.into(),
            detail: row.detail.clone(),
            hint: row.hint.clone(),
            label,
            selected: row.selected,
            enabled: row.enabled,
        }
    }
}

fn controls(ui: &mut Ui, layout: Layout, rows: Signal<Vec<Item>>, emit: Rc<dyn Fn(Intent)>) {
    ui.for_each_keyed_layout(
        layout,
        style! {gap: 4},
        move || rows.get(),
        |item| item.key,
        move |ui, item| {
            let selected = item.clone();
            let click = item.clone();
            let label = item.clone();
            let detail = item.clone();
            let title = item.clone();
            let emit = emit.clone();
            let tokens = ui.tokens();
            let enabled = item.clone();
            let button = ui.selectable_row(
                label.with(|row| row.label.clone()),
                move || selected.with(|row| row.selected),
                move || {
                    let intent = click.with(|row| row.enabled.then(|| row.intent.clone()));
                    if let Some(intent) = intent {
                        emit(intent);
                    }
                },
                |ui| {
                    ui.column(style! {grow: 1, shrink: 1, min_width: 0}, |ui| {
                        ui.text(move || title.with(|row| row.title.clone()));
                        ui.text(move || detail.with(|row| row.detail.clone()));
                    });
                    ui.text(move || item.with(|row| row.hint.clone()));
                },
            );
            button.style(move || {
                let mut style = tokens.list_item_style();
                style.enabled = Some(enabled.with(|row| row.enabled));
                style
            });
            button.button_accessible_label(move || label.with(|row| row.label.clone()));
        },
    );
}

#[derive(Clone, PartialEq)]
enum Hint {
    Empty(String),
    History,
}

impl Hint {
    fn from_status(platform: EditorPlatform, status: Option<&Status>) -> Vec<Self> {
        let Some(status) = status else {
            return Vec::new();
        };
        let mut hints = Vec::new();
        if let Some(empty) = &status.empty {
            let text = match (platform, empty) {
                (_, Empty::Provider(name)) => format!("Enter a search for {name}."),
                (EditorPlatform::Mac, Empty::Commands) => "No matching commands.".into(),
                (EditorPlatform::Windows, Empty::Commands | Empty::Query)
                    if !status.history_unavailable =>
                {
                    "No matches.".into()
                }
                _ => "Enter a web address or search.".into(),
            };
            hints.push(Self::Empty(text));
        }
        if status.history_unavailable {
            hints.push(Self::History);
        }
        hints
    }
}

fn status_rows(ui: &mut Ui, hints: Signal<Vec<Hint>>) {
    ui.for_each_keyed(
        move || hints.get(),
        |hint| matches!(hint, Hint::History),
        |ui, hint| {
            let (size, inset) = match hint.get() {
                Hint::Empty(_) => (12., 14.),
                Hint::History => (11., 8.),
            };
            ui.row(
                style! {height:43,shrink:0,padding_x:inset,align:eidos::Align::Center},
                |ui| {
                    ui.text(move || match hint.get() {
                        Hint::Empty(text) => text,
                        Hint::History => "Browsing history is temporarily unavailable.".into(),
                    })
                    .style(
                        move || style! {font_size:size,secondary_text:true,shrink:1,min_width:0},
                    );
                },
            );
        },
    );
}

pub struct CommandView {
    session: Rc<str>,
    model: CommandRows,
    current: Rc<Cell<Option<u64>>>,
    lifetime: u64,
    list: Signal<Vec<Item>>,
    frequent: Signal<Vec<Item>>,
    hints: Signal<Vec<Hint>>,
}

impl CommandView {
    /// Mount once per independently supplied session. Retire the mount on close.
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(Intent) + 'static) -> Option<Self> {
        let view = Self::prepare(session)?;
        view.attach(ui, emit);
        Some(view)
    }

    /// Prepare a scoped receiver before a keyed subtree is constructed.
    pub fn prepare(session: &str) -> Option<Self> {
        let model = CommandRows::new(session)?;
        let current = Rc::new(Cell::new(None));
        let list = signal(Vec::new());
        let frequent = signal(Vec::new());
        Some(Self {
            session: session.into(),
            model,
            current,
            lifetime: 0,
            list,
            frequent,
            hints: signal(Vec::new()),
        })
    }

    /// Attach once, on the UI thread. Previously accepted rows populate the initial controls.
    pub fn attach(&self, ui: &mut Ui, emit: impl Fn(Intent) + 'static) {
        let active = self.current.clone();
        // During an Eidos batch, callbacks from the previous revision may still exist.
        let send: Rc<dyn Fn(Intent)> = Rc::new(move |intent| {
            if active.get() == Some(intent.revision) {
                emit(intent);
            }
        });
        ui.column(style! {}, |ui| {
            controls(ui, Layout::Column, self.list.clone(), send.clone());
            status_rows(ui, self.hints.clone());
            controls(ui, Layout::Row, self.frequent.clone(), send);
        });
    }

    /// Deliver every owner revision, including missing frames, synchronously.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.apply_for(EditorPlatform::native(), revision, bytes)
    }

    fn apply_for(&mut self, platform: EditorPlatform, revision: u64, bytes: Option<&[u8]>) -> bool {
        let previous = self.current.take();
        self.model.replace(revision, bytes);
        let Some(rows) = self.model.rows() else {
            self.clear();
            return false;
        };
        if previous.is_none() {
            self.lifetime = revision;
        }
        let build = |row: &Row, action| {
            Item::new(
                row,
                self.lifetime,
                Intent {
                    session: self.session.clone(),
                    revision,
                    action,
                },
            )
        };
        let list = rows
            .list
            .iter()
            .map(|row| build(row, Action::Result(row.handle)))
            .collect();
        let frequent = rows
            .frequent
            .iter()
            .map(|row| build(row, Action::Frequent(row.handle)))
            .collect();
        let hints = Hint::from_status(platform, rows.status);
        self.current.set(Some(revision));
        batch(|| {
            self.list.set(list);
            self.hints.set(hints);
            self.frequent.set(frequent);
        });
        true
    }

    /// Check a previously emitted intent against the currently enabled controls.
    /// The owner must still validate its browser target before any submission.
    pub fn is_current(&self, intent: &Intent) -> bool {
        let group = match intent.action {
            Action::Result(_) => &self.list,
            Action::Frequent(_) => &self.frequent,
        };
        self.current.get() == Some(intent.revision)
            && group.with(|items| {
                items
                    .iter()
                    .any(|item| item.enabled && item.intent == *intent)
            })
    }

    fn clear(&self) {
        self.current.set(None);
        batch(|| {
            self.list.set(Vec::new());
            self.hints.set(Vec::new());
            self.frequent.set(Vec::new());
        });
    }
}

impl Drop for CommandView {
    fn drop(&mut self) {
        self.clear();
    }
}
