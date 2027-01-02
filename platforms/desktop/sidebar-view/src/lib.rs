//! Retained regular-sidebar controls. The parent owns delivery and command validation.
mod clear;
mod counts;
mod empty;
mod folder;
pub mod footer;
pub mod heading;
#[path = "../../components/tab_icon.rs"]
mod icon_slot;
mod new_tab;
mod rename;
mod tab_icon;
mod tab_menu;
#[path = "../../find-ui/src/windows_ink.rs"]
mod windows_ink;
use aven_sidebar_ui::{Id, Key, Row, Sidebar, Snapshot, Tab};
use eidos::{signal, style, GridTrack, Layout, Signal, Ui};
pub use new_tab::mount_new_tab;
pub use rename::RenameExit;
use std::{cell::Cell, rc::Rc};
#[cfg(feature = "visual-probe")]
pub use tab_icon::sample::mount_regular_tab_sample;

#[derive(Clone, PartialEq, Eq, PartialOrd, Ord)]
pub enum Action {
    Activate(String),
    ActivatePane { split: String, tab: String },
    ToggleFolder(String),
    Clear,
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
            Action::Clear => "clear".to_owned(),
            Action::NewTab => "new".to_owned(),
        };
        wire(&self.window, &self.space, &self.presentation, &target)
    }
}

#[derive(Clone, PartialEq)]
struct Control {
    essential_generation: Option<u64>,
    icon_role: Option<tab_icon::Role>,
    plain_expanded: Option<bool>,
    intent: Intent,
    menu: Option<tab_menu::Opening>,
    editor: Option<rename::Editor>,
    title: String,
    label: String,
    status: String,
    active: bool,
    selected: bool,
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
    clear: Option<clear::Grant>,
    empty: Option<empty::Sections>,
}

fn title<'a>(text: &'a str, fallback: &'a str) -> &'a str {
    if text.trim().is_empty() {
        fallback
    } else {
        text
    }
}

impl Item {
    fn essential(&self) -> Option<&Control> {
        self.controls
            .first()
            .filter(|c| c.essential_generation.is_some())
    }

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
                icon_role: tab_icon::Role::for_row(row),
                plain_expanded: None,
                essential_generation: matches!(row, Row::Essential { .. }).then_some(generation),
                menu: None,
                editor: None,
                intent: intent(action),
                title: name.into(),
                label,
                status: status.into(),
                active: tab.active,
                selected: tab.selected,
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
                plain,
                ..
            } => {
                let kind = if *live { "Live Folder" } else { "Folder" };
                let status = if *collapsed { "Collapsed" } else { "Expanded" };
                vec![Control {
                    essential_generation: None,
                    icon_role: None,
                    plain_expanded: plain.then_some(!*collapsed),
                    menu: None,
                    editor: None,
                    intent: intent(Action::ToggleFolder(id.as_str().into())),
                    title: title(name, kind).into(),
                    label: format!("{kind} {}, {status}", title(path, kind)),
                    status: status.into(),
                    active: false,
                    selected: false,
                }]
            }
            Row::NewTab {} => vec![Control {
                essential_generation: None,
                icon_role: None,
                plain_expanded: None,
                menu: None,
                editor: None,
                intent: intent(Action::NewTab),
                title: "New Tab".into(),
                label: "New Tab".into(),
                status: String::new(),
                active: false,
                selected: false,
            }],
            _ => row.tabs().iter().map(tab_control).collect(),
        };
        Self {
            key: (generation, identity),
            depth,
            controls,
            clear: None,
            empty: None,
        }
    }
}

type Emit = Rc<dyn Fn(u64, Intent, Option<tab_menu::Opening>, bool)>;

const TILE_HEIGHT: f32 = 52.;

fn essentials(ui: &mut Ui, items: Signal<Vec<Item>>, send: Emit, decorations: Rc<counts::Binding>) {
    // Keep the original projection intact for menu, editor and Clear indices.
    let rows = items.clone();
    let grid = ui.for_each_keyed_layout(
        Layout::Grid,
        style! {},
        move || rows.with(|rows| rows.iter().filter_map(Item::essential).cloned().collect()),
        |tile| (tile.essential_generation, tile.intent.action.clone()),
        move |ui, tile| {
            let generation = tile.with(|c| c.essential_generation.unwrap());
            button(ui, tile, generation, send.clone(), None, &decorations);
        },
    );
    grid.style(move || {
        let count = items.with(|rows| rows.iter().filter_map(Item::essential).count());
        style! {
            shrink:0, min_width:0, gap:8,
            grid_columns:vec![GridTrack::fraction(1.); count.clamp(1,4)],
            grid_auto_row:GridTrack::points(TILE_HEIGHT)
        }
    });
}

fn button(
    ui: &mut Ui,
    control: Signal<Control>,
    generation: u64,
    emit: Emit,
    menus: Option<&Rc<tab_menu::Binding>>,
    decorations: &counts::Binding,
) {
    let menu = control.clone();
    let active = control.clone();
    let selection = control.clone();
    let tints = decorations.tints.clone();
    let click = control.clone();
    let label = control.clone();
    let status = control.clone();
    let tile = control.with(|c| c.essential_generation.is_some());
    let art = tab_icon::current(&control, decorations.faces.clone());
    let face = art.clone();
    let activate = move || {
        let (intent, opening) = click.with(|item| (item.intent.clone(), item.menu.clone()));
        emit(generation, intent, opening, tile);
    };
    if control.with(|c| c.intent.action == Action::NewTab) {
        return new_tab::mount(ui, decorations.new_tab.clone(), activate);
    }
    let folder = control.with(|c| matches!(c.intent.action, Action::ToggleFolder(_)));
    let plain = folder.then(|| {
        let source = control.clone();
        eidos::memo(move || source.with(|c| c.plain_expanded.is_some()))
    });
    let row = ui.selectable_row(
        label.with(|item| item.label.clone()),
        move || active.with(|item| item.active),
        activate,
        |ui| {
            if tile {
                let tile = counts::Tile::new(&control, decorations, art.unwrap());
                counts::content(ui, control, tile);
            } else if let Some(plain) = &plain {
                folder::content(ui, control, plain.clone());
            } else if let Some(face) = art {
                tab_icon::row_content(ui, control, face, tints.clone());
            } else {
                ui.text(move || control.with(|item| item.title.clone()));
                ui.text(move || status.with(|item| item.status.clone()));
            }
        },
    );
    let tokens = ui.tokens();
    let layout = face.clone();
    row.style(move || {
        let mut style = tokens.list_item_style();
        if tile {
            style.padding_x = Some(0.);
            style.padding_y = Some(0.);
            style.height = Some(TILE_HEIGHT);
            style.shrink = 0.;
        } else if plain.as_ref().is_some_and(|visible| visible.get()) {
            style.height = Some(37.);
            style.padding_x = Some(6.);
            style.padding_y = Some(0.);
            style.gap_x = Some(5.);
            style.shrink = 0.;
        } else if let Some(art) = layout.as_ref().and_then(|face| face.get()) {
            selection
                .with(|item| art.row_style(&mut style, tints.get(), item.active, item.selected));
        }
        style
    });
    if let Some(binding) = menus.filter(|_| menu.with(|c| c.menu.is_some())) {
        binding.attach(ui, &row, menu);
    }
    if let Some(face) = face.filter(|_| tile) {
        tab_icon::bind(&row, label, face);
    } else {
        row.button_accessible_label(move || label.with(|item| item.label.clone()));
    }
}

enum Companion<'a> {
    Menu(tab_menu::Source<'a>),
    Clear(&'a [u8]),
    Rename(&'a [u8]),
}

pub enum Attachment<'a> {
    FolderMenu(&'a [u8]),
    Menu(&'a [u8]),
    Rename(&'a [u8]),
}

pub struct SidebarView {
    items: Signal<Vec<Item>>,
    generation: Cell<u64>,
    clear: clear::Binding,
    counts: Rc<counts::Binding>,
    menus: Option<Rc<tab_menu::Binding>>,
    rename: Option<Rc<rename::Binding>>,
}

impl SidebarView {
    pub fn mount(ui: &mut Ui, emit: impl Fn(Intent) + 'static) -> Self {
        Self::mount_with_heading_slot(ui, emit, None, |_| {}).0
    }

    pub fn mount_with_tab_menu(
        ui: &mut Ui,
        emit: impl Fn(Intent) + 'static,
        menu_emit: impl Fn(&[u8]) + 'static,
    ) -> Self {
        Self::mount_with_heading_slot(ui, emit, Some(Box::new(menu_emit)), |_| {}).0
    }

    /// Opt into both the ordinary tab menu and its owner-addressed inline editor.
    pub fn mount_with_rename(
        ui: &mut Ui,
        emit: impl Fn(Intent) + 'static,
        menu_emit: impl Fn(&[u8]) + 'static,
        edit: impl Fn(&str, u64, &str) -> bool + 'static,
        finish: impl Fn(&[u8]) + 'static,
    ) -> Self {
        Self::mount_with_tab_menu(ui, emit, menu_emit).with_rename(edit, finish)
    }

    /// Enable inline editing for a composed sidebar with a tab menu.
    pub fn with_rename(
        mut self,
        edit: impl Fn(&str, u64, &str) -> bool + 'static,
        finish: impl Fn(&[u8]) + 'static,
    ) -> Self {
        self.rename = Some(rename::Binding::new(self.items.clone(), edit, finish));
        self
    }

    /// Mount the Space heading once in reading order, between Essentials and Space rows.
    pub fn mount_with_heading_slot<T>(
        ui: &mut Ui,
        emit: impl Fn(Intent) + 'static,
        menu_emit: Option<tab_menu::Emit>,
        heading: impl FnOnce(&mut Ui) -> T,
    ) -> (Self, T) {
        Self::mount_with_row_layout(ui, emit, menu_emit, heading, |ui, rows| rows(ui))
    }

    /// Place only the pin and tab list in a caller-owned viewport. Mount the
    /// supplied content once, after the fixed Essentials and Space heading.
    pub fn mount_with_row_layout<T>(
        ui: &mut Ui,
        emit: impl Fn(Intent) + 'static,
        menu_emit: Option<tab_menu::Emit>,
        heading: impl FnOnce(&mut Ui) -> T,
        layout: impl FnOnce(&mut Ui, Box<dyn FnOnce(&mut Ui)>),
    ) -> (Self, T) {
        let items = signal(Vec::<Item>::new());
        let menus = menu_emit.map(|emit| Rc::new(tab_menu::Binding::new(items.clone(), emit)));
        let dismiss = menus.clone();
        let targets = menus.clone();
        let rows = items.clone();
        // A parent may batch an invalidation with other changes before Eidos retires old nodes.
        let current = items.clone();
        let send: Emit = Rc::new(move |generation, intent, opening, tile| {
            let present = intent.action == Action::Clear
                || current.with(|rows| {
                    rows.iter().any(|row| {
                        row.key.0 == generation
                            && row.controls.iter().any(|c| {
                                c.essential_generation.is_some() == tile
                                    && c.editor.is_none()
                                    && c.intent == intent
                                    && c.menu == opening
                            })
                    })
                });
            if present && clear::admit(&current, generation, &intent) {
                if let Some(binding) = &dismiss {
                    binding.revoke(None);
                }
                emit(intent);
            }
        });
        let counts = Rc::new(counts::Binding::new(ui));
        essentials(ui, items.clone(), send.clone(), counts.clone());
        empty::mount(ui, items.clone(), empty::Section::Essentials);
        let heading = heading(ui);
        let decorations = counts.clone();
        layout(
            ui,
            Box::new(move |ui| Self::mount_rows(ui, rows, send, targets, decorations)),
        );
        (
            Self {
                items,
                generation: Cell::new(0),
                clear: clear::Binding::default(),
                counts,
                rename: None,
                menus,
            },
            heading,
        )
    }

    fn mount_rows(
        ui: &mut Ui,
        rows: Signal<Vec<Item>>,
        send: Emit,
        targets: Option<Rc<tab_menu::Binding>>,
        decorations: Rc<counts::Binding>,
    ) {
        empty::mount(ui, rows.clone(), empty::Section::Pins);
        ui.for_each_keyed(
            move || {
                rows.with(|rows| {
                    rows.iter()
                        .filter(|row| row.essential().is_none())
                        .cloned()
                        .collect()
                })
            },
            |item| (item.key.clone(), item.clear.as_ref().map(|c| c.serial)),
            move |ui, item| {
                let generation = item.with(|row| row.key.0);
                if item.with(|row| matches!(row.key.1, Identity::Divider)) {
                    clear::render(ui, item, send.clone());
                    return;
                }
                let depth = item.clone();
                let send = send.clone();
                let menus = targets.clone();
                let decorations = decorations.clone();
                ui.for_each_keyed(
                    move || item.with(|row| row.controls.clone()),
                    // Keep neighbors and the same retry field mounted. A new
                    // session must never inherit another native input binding.
                    |control| {
                        (
                            control.intent.action.clone(),
                            control.menu.is_some(),
                            control.editor.as_ref().map(rename::Editor::key),
                        )
                    },
                    move |ui, control| {
                        if let Some(editor) = control.with(|item| item.editor.clone()) {
                            editor.mount(ui, control.with(|item| item.active));
                        } else {
                            button(
                                ui,
                                control,
                                generation,
                                send.clone(),
                                menus.as_ref(),
                                &decorations,
                            )
                        }
                    },
                )
                .style(
                    move || style! {padding_x: depth.with(|row| f32::from(row.depth.min(6)) * 16.)},
                );
            },
        );
    }

    /// Replace synchronously. Failure or loss of access clears this mount.
    pub fn apply(&self, window: &str, space: &str, delivery: Option<(&str, &[u8])>) -> bool {
        self.replace(window, space, delivery, None, None).is_some()
    }

    /// A sibling interaction retires both menu tracking and any resulting inline editor.
    pub fn retire_tab_menu(&self) {
        if let Some(binding) = &self.menus {
            binding.revoke(None);
        }
        if self.rename.is_some() {
            let index = self.items.with(|rows| {
                rows.iter()
                    .position(|row| row.controls.first().is_some_and(|c| c.editor.is_some()))
            });
            if let Some(index) = index {
                self.items
                    .update(|rows| rows[index].controls[0].editor = None);
            }
        }
    }

    /// Mount on the current ordinary header, using the same host menu channel
    /// as mount_with_tab_menu. Selecting or toggling a row revokes the menu.
    pub fn apply_with_folder_menu(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8], &[u8])>,
    ) -> bool {
        self.apply_companion(window, space, delivery, |bytes| {
            Companion::Menu(tab_menu::Source::Folder(bytes))
        })
    }

    pub fn apply_with_tab_menu(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8], &[u8])>,
    ) -> bool {
        self.apply_companion(window, space, delivery, |bytes| {
            Companion::Menu(tab_menu::Source::Tab(bytes))
        })
    }

    /// Present the revealed divider button for one regular sidebar grant.
    pub fn apply_with_clear(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8], &[u8])>,
    ) -> bool {
        self.apply_companion(window, space, delivery, Companion::Clear)
    }

    pub fn apply_with_rename(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8], &[u8])>,
    ) -> bool {
        self.apply_companion(window, space, delivery, Companion::Rename)
    }

    fn apply_companion<'a>(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8], &'a [u8])>,
        wrap: impl FnOnce(&'a [u8]) -> Companion<'a>,
    ) -> bool {
        let Some((presentation, rows, frame)) = delivery else {
            self.withdraw();
            return false;
        };
        eidos::batch(|| {
            self.replace(
                window,
                space,
                Some((presentation, rows)),
                Some(wrap(frame)),
                None,
            )
            .is_some()
        })
    }

    /// Host ingress only. Eidos #63 has no input-local Escape or settled
    /// focus-loss callback. Do not emulate either with a global shortcut.
    pub fn finish_rename(&self, session: &str, revision: u64, reason: RenameExit) -> bool {
        self.rename
            .as_ref()
            .is_some_and(|binding| binding.finish(session, revision, reason))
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
        self.apply_with_heading_and_menu(view, window, space, delivery, None)
    }

    /// The optional secondary actions share the same row and disclosure presentation.
    pub fn apply_with_heading_and_menu(
        &self,
        view: &heading::HeadingView,
        window: &str,
        space: &str,
        delivery: Option<(heading::Heading, &[u8])>,
        menu: Option<&[u8]>,
    ) -> bool {
        self.apply_with_heading_and_attachment(
            view,
            window,
            space,
            delivery,
            menu.map(Attachment::Menu),
        )
    }

    pub fn apply_with_heading_and_attachment(
        &self,
        view: &heading::HeadingView,
        window: &str,
        space: &str,
        delivery: Option<(heading::Heading, &[u8])>,
        attachment: Option<Attachment<'_>>,
    ) -> bool {
        eidos::batch(|| {
            if let Some((header, bytes)) = delivery {
                let previous =
                    matches!(attachment, Some(Attachment::Rename(_))).then(|| self.items.get());
                if header.window == window
                    && header.space.id == space
                    && self.replace(
                        window,
                        space,
                        Some((&header.presentation, bytes)),
                        attachment.map(|a| match a {
                            Attachment::FolderMenu(b) => {
                                Companion::Menu(tab_menu::Source::Folder(b))
                            }
                            Attachment::Menu(b) => Companion::Menu(tab_menu::Source::Tab(b)),
                            Attachment::Rename(b) => Companion::Rename(b),
                        }),
                        Some(header.platform),
                    ) == Some(header.collapsed)
                    && match previous {
                        Some(rows) => {
                            view.matches(&header) && self.matches_menu(header.platform, rows)
                        }
                        None => view.apply(Some(header)),
                    }
                {
                    return true;
                }
            }
            self.withdraw();
            view.apply(None);
            false
        })
    }

    // A menu handoff replaces only its addressed button. A retry keeps
    // even that field, including its native selection and composition.
    fn matches_menu(&self, platform: footer::Platform, mut prior: Vec<Item>) -> bool {
        let Some(menus) = &self.menus else {
            return false;
        };
        self.items.with(|rows| {
            let Some((index, editor)) = rows
                .iter()
                .enumerate()
                .find_map(|(i, row)| Some((i, row.controls.first()?.editor.as_ref()?)))
            else {
                return false;
            };
            let Some(old) = prior
                .get_mut(index)
                .and_then(|row| row.controls.first_mut())
            else {
                return false;
            };
            old.editor.get_or_insert_with(|| editor.clone());
            editor.matches_menu(menus, platform) && *rows == prior
        })
    }

    fn withdraw(&self) {
        self.items.set(Vec::new());
        self.counts.withdraw();
    }

    fn replace(
        &self,
        window: &str,
        space: &str,
        delivery: Option<(&str, &[u8])>,
        attachment: Option<Companion<'_>>,
        mut platform: Option<footer::Platform>,
    ) -> Option<bool> {
        let Some((token, bytes)) =
            delivery.filter(|(id, _)| id.len() == 36 && Id::try_from((*id).to_owned()).is_ok())
        else {
            self.withdraw();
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
        let Some(snapshot) = sidebar.snapshot() else {
            self.withdraw();
            return None;
        };
        let mut rows: Vec<_> = snapshot
            .rows
            .iter()
            .map(|row| Item::from_row(snapshot, row, self.generation.get(), token))
            .collect();
        if let Some(Companion::Clear(bytes)) = attachment {
            let Some((index, grant)) = self.clear.grant(snapshot, token, bytes) else {
                self.withdraw();
                return None;
            };
            rows[index].clear = Some(grant);
        } else if let Some(Companion::Menu(menu)) = attachment {
            let Some((index, opening)) = self
                .menus
                .as_ref()
                .and_then(|binding| binding.grant(snapshot, token, menu))
            else {
                self.withdraw();
                return None;
            };
            if let Some(host) = opening.folder_platform() {
                if platform.is_some_and(|p| p != host) || !self.counts.accepts(token, host) {
                    self.withdraw();
                    return None;
                }
                platform = Some(host);
            }
            rows[index].controls[0].menu = Some(opening);
        } else if let Some(Companion::Rename(bytes)) = attachment {
            let Some((index, editor)) = self
                .rename
                .as_ref()
                .and_then(|binding| binding.grant(snapshot, token, bytes, self.menus.as_ref()?))
            else {
                self.withdraw();
                return None;
            };
            rows[index].controls[0].editor = Some(editor);
        }
        // Keep empty sections on the required divider. They disappear with the grant
        // and never change owner row indices or the keys of neighboring controls.
        if let Some(divider) = rows.iter_mut().find(|item| item.key.1 == Identity::Divider) {
            let mac = divider.clear.as_ref().map_or_else(
                || platform.map_or(!cfg!(windows), |p| p == footer::Platform::Mac),
                |grant| grant.mac,
            );
            divider.empty = Some(empty::Sections::new(snapshot, mac));
        }
        self.counts.present(same_scope, token, platform, &rows);
        self.items.set(rows);
        Some(snapshot.pins_collapsed)
    }
}

impl Drop for SidebarView {
    fn drop(&mut self) {
        self.withdraw();
    }
}
