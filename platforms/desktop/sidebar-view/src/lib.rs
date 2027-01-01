//! Retained regular-sidebar controls. The parent owns delivery and command validation.
pub mod footer;
pub mod heading;
use aven_sidebar_ui::{Id, Key, Row, Sidebar, Snapshot, Tab};
use eidos::{signal, style, Signal, Ui};
use std::{cell::Cell, rc::Rc};

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum Action {
    Activate(String),
    ActivatePane { split: String, tab: String },
    ToggleFolder(String),
    NewTab,
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct Intent {
    pub window: String,
    pub space: String,
    pub action: Action,
    presentation: String,
}

fn wire(window: &str, space: &str, presentation: &str, target: &str) -> Vec<u8> {
    format!("1|{window}|{space}|{presentation}|{target}").into_bytes()
}

impl Intent {
    /// Synchronous v1 payload for the current Swift binding. Only identity fields cross this boundary.
    pub fn wire(&self) -> Vec<u8> {
        let target = match &self.action {
            Action::Activate(id) => format!("tab|{id}"),
            Action::ActivatePane { split, tab } => format!("pane|{split}|{tab}"),
            Action::ToggleFolder(id) => format!("folder|{id}"),
            Action::NewTab => "new".to_owned(),
        };
        wire(&self.window, &self.space, &self.presentation, &target)
    }
}

#[derive(Clone, PartialEq)]
struct Control {
    intent: Intent,
    title: String,
    label: String,
    status: String,
    active: bool,
}

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
enum Identity {
    Tab(String),
    Folder(String),
    Split(String),
    Divider,
    NewTab,
}

#[derive(Clone, PartialEq)]
struct Item {
    key: (u64, Identity),
    depth: u8,
    controls: Vec<Control>,
}

fn title<'a>(text: &'a str, fallback: &'a str) -> &'a str {
    if text.trim().is_empty() {
        fallback
    } else {
        text
    }
}

impl Item {
    fn from_row(snapshot: &Snapshot, row: &Row, generation: u64, presentation: &str) -> Self {
        let window = snapshot.window.as_str();
        let space = snapshot.space.as_str();
        let intent = |action| Intent {
            window: window.into(),
            space: space.into(),
            action,
            presentation: presentation.into(),
        };
        let tab_control = |tab: &Tab| {
            let name = title(&tab.title, "Untitled Tab");
            let mut label = match row {
                Row::Essential { .. } => format!("Essential {name}"),
                Row::Split { .. } => format!("Split View, {name}"),
                _ => name.to_owned(),
            };
            let status = match (tab.active, tab.selected) {
                (true, true) => "Active, in tab selection",
                (true, false) => "Active",
                (false, true) => "In tab selection",
                (false, false) => "",
            };
            if !status.is_empty() {
                label.push_str(", ");
                label.push_str(status);
            }
            let key = tab.id.as_str().to_owned();
            let action = match row {
                Row::Split { id, .. } => Action::ActivatePane {
                    split: id.as_str().into(),
                    tab: key,
                },
                _ => Action::Activate(key),
            };
            Control {
                intent: intent(action),
                title: name.into(),
                label,
                status: status.into(),
                active: tab.active,
            }
        };
        let identity = match row.key() {
            Key::Tab(id) => Identity::Tab(id.as_str().into()),
            Key::Folder(id) => Identity::Folder(id.as_str().into()),
            Key::Split(id) => Identity::Split(id.as_str().into()),
            Key::Divider => Identity::Divider,
            Key::NewTab => Identity::NewTab,
        };
        let depth = match row {
            Row::Folder { depth, .. } | Row::FolderPin { depth, .. } => *depth,
            _ => 0,
        };
        let controls = match row {
            Row::Folder {
                id,
                name,
                path,
                collapsed,
                live,
                ..
            } => {
                let kind = if *live { "Live Folder" } else { "Folder" };
                let status = if *collapsed { "Collapsed" } else { "Expanded" };
                vec![Control {
                    intent: intent(Action::ToggleFolder(id.as_str().into())),
                    title: title(name, kind).into(),
                    label: format!("{kind} {}, {status}", title(path, kind)),
                    status: status.into(),
                    active: false,
                }]
            }
            Row::NewTab {} => vec![Control {
                intent: intent(Action::NewTab),
                title: "New Tab".into(),
                label: "New Tab".into(),
                status: String::new(),
                active: false,
            }],
            _ => row.tabs().iter().map(tab_control).collect(),
        };
        Self {
            key: (generation, identity),
            depth,
            controls,
        }
    }
}

type Emit = Rc<dyn Fn(u64, Intent)>;

fn button(ui: &mut Ui, control: Signal<Control>, generation: u64, emit: Emit) {
    let selected = control.clone();
    let click = control.clone();
    let label = control.clone();
    let status = control.clone();
    let row = ui.list_item_content(
        label.with(|item| item.label.clone()),
        move || selected.with(|item| item.active),
        move || emit(generation, click.with(|item| item.intent.clone())),
        |ui| {
            ui.text(move || control.with(|item| item.title.clone()));
            ui.text(move || status.with(|item| item.status.clone()));
        },
    );
    row.button_accessible_label(move || label.with(|item| item.label.clone()));
}

pub struct SidebarView {
    items: Signal<Vec<Item>>,
    generation: Cell<u64>,
}

impl SidebarView {
    pub fn mount(ui: &mut Ui, emit: impl Fn(Intent) + 'static) -> Self {
        let items = signal(Vec::<Item>::new());
        let rows = items.clone();
        // A parent may batch an invalidation with other changes before Eidos retires old nodes.
        let current = items.clone();
        let send: Emit = Rc::new(move |generation, intent| {
            let present = current.with(|rows| {
                rows.iter().any(|row| {
                    row.key.0 == generation && row.controls.iter().any(|c| c.intent == intent)
                })
            });
            if present {
                emit(intent);
            }
        });
        ui.for_each_keyed(
            move || rows.get(),
            |item| item.key.clone(),
            move |ui, item| {
                let generation = item.with(|row| row.key.0);
                if item.with(|row| matches!(row.key.1, Identity::Divider)) {
                    ui.column(style! {height: 8}, |_| {});
                    return;
                }
                let depth = item.clone();
                let send = send.clone();
                ui.for_each_keyed(
                    move || item.with(|row| row.controls.clone()),
                    |control| control.intent.action.clone(),
                    move |ui, control| button(ui, control, generation, send.clone()),
                )
                .style(
                    move || style! {padding_x: depth.with(|row| f32::from(row.depth.min(6)) * 16.)},
                );
            },
        );
        Self {
            items,
            generation: Cell::new(0),
        }
    }

    /// Replace synchronously. Failure or loss of access clears this mount.
    pub fn apply(&self, window: &str, space: &str, delivery: Option<(&str, &[u8])>) -> bool {
        self.replace(window, space, delivery).is_some()
    }

    /// Publish an opted-in disclosure together with the rows it describes.
    /// Missing permission or an inconsistent selection clears both controls.
    pub fn apply_with_heading(
        &self,
        view: &heading::HeadingView,
        window: &str,
        space: &str,
        delivery: Option<(heading::Heading, &[u8])>,
    ) -> bool {
        eidos::batch(|| {
            if let Some((header, bytes)) = delivery {
                if header.window == window
                    && header.space.id == space
                    && self.replace(window, space, Some((&header.presentation, bytes)))
                        == Some(header.collapsed)
                    && view.apply(Some(header))
                {
                    return true;
                }
            }
            self.items.set(Vec::new());
            view.apply(None);
            false
        })
    }

    fn replace(&self, window: &str, space: &str, delivery: Option<(&str, &[u8])>) -> Option<bool> {
        let Some((token, bytes)) =
            delivery.filter(|(id, _)| id.len() == 36 && Id::try_from((*id).to_owned()).is_ok())
        else {
            self.items.set(Vec::new());
            return None;
        };
        let mut sidebar = Sidebar::default();
        sidebar.replace(window, space, Some(bytes));
        // Separate mount lifetimes even if a lock and a fresh grant share one reactive batch.
        let same_scope = self.items.with(|rows| {
            rows.iter()
                .flat_map(|row| &row.controls)
                .next()
                .is_some_and(|control| {
                    control.intent.window == window && control.intent.space == space
                })
        });
        if !same_scope {
            self.generation.set(self.generation.get().wrapping_add(1));
        }
        let rows = sidebar
            .snapshot()
            .map(|snapshot| {
                snapshot
                    .rows
                    .iter()
                    .map(|row| Item::from_row(snapshot, row, self.generation.get(), token))
                    .collect()
            })
            .unwrap_or_default();
        self.items.set(rows);
        sidebar.snapshot().map(|s| s.pins_collapsed)
    }
}

impl Drop for SidebarView {
    fn drop(&mut self) {
        self.items.set(Vec::new());
    }
}
