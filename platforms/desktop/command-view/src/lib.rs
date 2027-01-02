//! Command results for one opening. Hosts may opt into the shared editor.
mod editor;
use aven_command_ui::{CommandRows, Empty, Handle, Row, Split, Status};
pub use editor::{CommandEditor, EditorEvent, EditorInput, EditorPlatform, TabRequest};
use eidos::{
    batch, memo, signal, style, Element, GridFlow, GridTrack, Justify, Layout, Memo, Orientation,
    Signal, Ui, Viewport,
};
use std::{
    cell::{Cell, OnceCell},
    rc::Rc,
};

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

const TILE_HEIGHT: f32 = 52.;
const ROW_HEIGHT: f32 = 43.;
const ROW_GAP: f32 = 3.;
const INSET: f32 = 8.;
const MAC_TILE_INSET: f32 = 12.;
const WINDOWS_TILE_INSET: f32 = 8.;
const WINDOWS_TILE_GAP: f32 = 6.;

#[derive(Clone, Copy, PartialEq)]
struct Geometry {
    tiles: bool,
    results: bool,
    scroll_height: f32,
}

impl Geometry {
    fn allows(self, action: Action) -> bool {
        match action {
            Action::Result(_) => self.results && self.scroll_height.round() > 0.,
            Action::Frequent(_) => self.tiles,
        }
    }

    fn new(platform: EditorPlatform, viewport: Viewport, tile_count: usize, rows: usize) -> Self {
        let natural =
            rows as f32 * ROW_HEIGHT + rows.saturating_sub(1) as f32 * ROW_GAP + 2. * INSET;
        let limit = natural.min(384.);
        let budget = viewport.height * 0.54;
        let tiles = tile_count != 0;
        match platform {
            EditorPlatform::Mac => {
                let strip = if tiles {
                    TILE_HEIGHT + MAC_TILE_INSET
                } else {
                    0.
                };
                Self {
                    tiles,
                    results: rows != 0,
                    scroll_height: limit.min((budget - strip).max(0.)),
                }
            }
            EditorPlatform::Windows => {
                // The regular command panel follows CommandBarWidth. The separate
                // empty-search anchor isn't part of this presentation.
                let panel = (viewport.width - 32.)
                    .max(0.)
                    .min((viewport.width * 0.64).clamp(600., 740.));
                let top = (viewport.height * 0.24).max(32.);
                let available = budget.min(viewport.height - top - 66. - 2.);
                let strip = TILE_HEIGHT + WINDOWS_TILE_INSET;
                let padding = 2. * INSET;
                let tiles = tiles
                    && panel
                        >= 2. * WINDOWS_TILE_INSET
                            + tile_count as f32 * (TILE_HEIGHT + WINDOWS_TILE_GAP)
                    && available >= strip + padding + ROW_HEIGHT;
                let remaining = available - if tiles { strip } else { 0. };
                Self {
                    tiles,
                    results: rows != 0,
                    scroll_height: (limit.min(remaining) - padding).max(0.),
                }
            }
        }
    }
}

enum Group {
    Frequent(EditorPlatform),
    Ranked,
}

fn controls(
    ui: &mut Ui,
    group: Group,
    rows: Signal<Vec<Item>>,
    emit: Rc<dyn Fn(Intent)>,
) -> Element {
    let (layout, container, height) = match group {
        Group::Frequent(platform) => {
            // The fixed track leaves breathing room below the tiles on Mac and above on Windows.
            let (inset, gap, align) = match platform {
                EditorPlatform::Mac => (MAC_TILE_INSET, 8., Justify::Start),
                EditorPlatform::Windows => (WINDOWS_TILE_INSET, WINDOWS_TILE_GAP, Justify::End),
            };
            let strip = style! {
                height:TILE_HEIGHT + inset, shrink:0, padding_x:inset, gap_x:gap,
                grid_rows:vec![GridTrack::points(TILE_HEIGHT)], align_content:align,
                grid_flow:GridFlow::Column, grid_auto_column:GridTrack::fraction(1.)
            };
            (Layout::Grid, strip, TILE_HEIGHT)
        }
        Group::Ranked => (Layout::Column, style! {gap:ROW_GAP}, ROW_HEIGHT),
    };
    ui.for_each_keyed_layout(
        layout,
        container,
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
                style.height = Some(height);
                style.shrink = 0.;
                style.enabled = Some(enabled.with(|row| row.enabled));
                style
            });
            button.button_accessible_label(move || label.with(|row| row.label.clone()));
        },
    )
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
                (EditorPlatform::Windows, Empty::Commands | Empty::Query) => "No matches.".into(),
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

fn warning(split: Option<Split>) -> Option<&'static str> {
    match split {
        Some(Split::Full) => Some("Split View is full (4 pages). Remove a pane to add another."),
        Some(Split::NoPage) => Some("Open a page before creating a split."),
        _ => None,
    }
}

fn split_warning(ui: &mut Ui, split: Signal<Option<Split>>) {
    let visible = split.clone();
    ui.show_when(
        move || warning(visible.get()).is_some(),
        move |ui| {
            let split = split.clone();
            status_row(ui, 12., 8., move || {
                warning(split.get()).unwrap_or_default().into()
            });
        },
    );
}

fn status_row(ui: &mut Ui, size: f32, inset: f32, text: impl Fn() -> String + 'static) {
    ui.row(
        style! {height:ROW_HEIGHT,shrink:0,padding_x:inset,align:eidos::Align::Center},
        |ui| {
            ui.text(text)
                .style(move || style! {font_size:size,secondary_text:true,shrink:1,min_width:0});
        },
    );
}

fn status_rows(ui: &mut Ui, hints: Signal<Vec<Hint>>) {
    let visible = hints.clone();
    ui.for_each_keyed_layout(
        Layout::Column,
        style! {gap:ROW_GAP},
        move || hints.get(),
        |hint| matches!(hint, Hint::History),
        |ui, hint| {
            let (size, inset) = match hint.get() {
                Hint::Empty(_) => (12., 14.),
                Hint::History => (11., 8.),
            };
            status_row(ui, size, inset, move || match hint.get() {
                Hint::Empty(text) => text,
                Hint::History => "Browsing history is temporarily unavailable.".into(),
            });
        },
    )
    .visible(move || visible.with(|items| !items.is_empty()));
}

pub struct CommandView {
    platform: EditorPlatform,
    geometry: OnceCell<Memo<Geometry>>,
    session: Rc<str>,
    model: CommandRows,
    current: Rc<Cell<Option<u64>>>,
    lifetime: u64,
    list: Signal<Vec<Item>>,
    frequent: Signal<Vec<Item>>,
    hints: Signal<Vec<Hint>>,
    split: Signal<Option<Split>>,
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
        Self::prepare_for(session, EditorPlatform::native())
    }

    fn prepare_for(session: &str, platform: EditorPlatform) -> Option<Self> {
        let model = CommandRows::new(session)?;
        let current = Rc::new(Cell::new(None));
        let list = signal(Vec::new());
        let frequent = signal(Vec::new());
        Some(Self {
            platform,
            geometry: OnceCell::new(),
            session: session.into(),
            model,
            current,
            lifetime: 0,
            list,
            frequent,
            hints: signal(Vec::new()),
            split: signal(None),
        })
    }

    /// Attach once, on the UI thread. Previously accepted rows populate the initial controls.
    pub fn attach(&self, ui: &mut Ui, emit: impl Fn(Intent) + 'static) {
        let platform = self.platform;
        let viewport = ui.viewport();
        let list = self.list.clone();
        let hints = self.hints.clone();
        let frequent = self.frequent.clone();
        let split = self.split.clone();
        let geometry = self.geometry.get_or_init(|| {
            memo(move || {
                Geometry::new(
                    platform,
                    viewport.get(),
                    frequent.with(Vec::len),
                    list.with(Vec::len)
                        + hints.with(Vec::len)
                        + usize::from(warning(split.get()).is_some()),
                )
            })
        });
        let active = self.current.clone();
        let shown = geometry.clone();
        // During an Eidos batch, callbacks from the previous revision may still exist.
        let send: Rc<dyn Fn(Intent)> = Rc::new(move |intent| {
            if active.get() == Some(intent.revision) && shown.get().allows(intent.action) {
                emit(intent);
            }
        });
        let separator = |ui: &mut Ui| {
            let shown = geometry.clone();
            ui.separator(Orientation::Horizontal).visible(move || {
                let layout = shown.get();
                layout.results || layout.tiles
            });
        };
        ui.column(style! {}, |ui| {
            if platform == EditorPlatform::Windows {
                separator(ui);
            }
            let shown = geometry.clone();
            controls(
                ui,
                Group::Frequent(platform),
                self.frequent.clone(),
                send.clone(),
            )
            .visible(move || shown.get().tiles);
            if platform == EditorPlatform::Mac {
                separator(ui);
            }
            // Windows keeps the inset fixed. Mac scrolls it with the rows.
            let (outer, inner) = match platform {
                EditorPlatform::Mac => (0., INSET),
                EditorPlatform::Windows => (INSET, 0.),
            };
            let size = geometry.clone();
            let results = geometry.clone();
            ui.column(style! {padding:outer}, |ui| {
                ui.scroll(style! {}, |ui| {
                    ui.column(style! {padding:inner,gap:ROW_GAP}, |ui| {
                        split_warning(ui, self.split.clone());
                        let rows = self.list.clone();
                        controls(ui, Group::Ranked, self.list.clone(), send)
                            .visible(move || rows.with(|items| !items.is_empty()));
                        status_rows(ui, self.hints.clone());
                    });
                })
                .style(move || style! {height:size.get().scroll_height,min_height:0,min_width:0});
            })
            .visible(move || results.get().results);
        });
    }

    /// Deliver every owner revision, including missing frames, synchronously.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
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
        let hints = Hint::from_status(self.platform, rows.status);
        let split = rows.status.and_then(|s| s.split);
        self.current.set(Some(revision));
        batch(|| {
            self.list.set(list);
            self.hints.set(hints);
            self.split.set(split);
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
            && self
                .geometry
                .get()
                .is_some_and(|layout| layout.get().allows(intent.action))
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
            self.split.set(None);
            self.frequent.set(Vec::new());
        });
    }
}

impl Drop for CommandView {
    fn drop(&mut self) {
        self.clear();
    }
}
