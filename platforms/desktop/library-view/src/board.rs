//! Manage Spaces presentation for one regular window's Library opening.
//! The owner projects visible rows, permissions and display glyphs, and rechecks
//! every intent against the workspace and row revisions behind that projection.
use aven_desktop_identity::Id;
use eidos::{batch, signal, style, Align, Color, ColorScheme, Icon, Justify, Layout, Signal, Ui};
use std::{collections::HashSet, rc::Rc};

pub struct BoardFrame {
    pub session: String,
    pub revision: u64,
    pub cards: Vec<Card>,
    pub can_create: bool,
}

#[derive(Clone, PartialEq)]
pub struct Card {
    pub id: String,
    pub active: bool,
    pub left: bool,
    pub right: bool,
    pub edit: bool,
    pub menu: bool,
    pub content: CardContent,
}

#[derive(Clone, PartialEq)]
pub enum CardContent {
    Locked {
        /// Fresh display name from the owner’s redacted snapshot.
        name: String,
        unlock: bool,
    },
    Open {
        name: String,
        symbol: String,
        profile: String,
        tint: Option<Color>,
        rows: Vec<BoardRow>,
    },
}

#[derive(Clone, PartialEq)]
pub enum BoardRow {
    Tab {
        id: String,
        title: String,
        selected: bool,
        enabled: bool,
    },
    Folder {
        id: String,
        title: String,
        expanded: bool,
        enabled: bool,
    },
    Divider,
}

#[derive(Clone, Debug, PartialEq)]
pub struct BoardIntent {
    pub session: String,
    pub revision: u64,
    pub space: Option<String>,
    pub action: BoardAction,
}

#[derive(Clone, Debug, PartialEq)]
pub enum BoardAction {
    Tab(String),
    Folder(String),
    MoveLeft,
    MoveRight,
    Edit,
    Menu,
    Unlock,
    Create,
}

impl Card {
    fn valid(&self) -> bool {
        if self.name().trim().is_empty() || self.name().contains('\0') {
            return false;
        }
        let CardContent::Open {
            symbol,
            profile,
            rows,
            ..
        } = &self.content
        else {
            return true;
        };
        let mut ids = HashSet::new();
        [symbol, profile].iter().all(|s| !s.contains('\0'))
            && rows.iter().all(|row| match row {
                BoardRow::Tab { id, title, .. } | BoardRow::Folder { id, title, .. } => {
                    ids.insert(id) && Id::try_from(id.clone()).is_ok() && !title.contains('\0')
                }
                BoardRow::Divider => true,
            })
    }

    fn name(&self) -> &str {
        match &self.content {
            CardContent::Locked { name, .. } | CardContent::Open { name, .. } => name,
        }
    }
}

#[derive(Clone)]
struct Dispatch {
    active: Signal<Option<u64>>,
    session: String,
    emit: std::rc::Weak<dyn Fn(BoardIntent)>,
}

impl Dispatch {
    fn button(
        &self,
        ui: &mut Ui,
        revision: u64,
        space: Option<&Card>,
        action: BoardAction,
        enabled: bool,
        body: impl FnOnce(&mut Ui),
    ) {
        let name = space.map_or("", Card::name);
        let (suffix, label) = match &action {
            BoardAction::MoveLeft => ("left", format!("Move {name} Left")),
            BoardAction::MoveRight => ("right", format!("Move {name} Right")),
            BoardAction::Edit => ("edit", format!("Edit {name}")),
            BoardAction::Menu => ("menu", format!("Space Settings for {name}")),
            BoardAction::Unlock => ("unlock", format!("Open to Unlock {name}")),
            BoardAction::Create => ("create", "New Space".into()),
            _ => unreachable!("rows supply their own labels"),
        };
        let key = space.map_or_else(|| suffix.into(), |c| format!("{}-{suffix}", c.id));
        let intent = self.intent(revision, space, action);
        let button = self.control(ui, intent, enabled, label, key, body);
        let active = self.active.clone();
        button.style(move || style! {enabled:enabled && active.get()==Some(revision),height:32});
    }

    fn intent(&self, revision: u64, card: Option<&Card>, action: BoardAction) -> BoardIntent {
        BoardIntent {
            session: self.session.clone(),
            revision,
            space: card.map(|c| c.id.clone()),
            action,
        }
    }

    fn control(
        &self,
        ui: &mut Ui,
        intent: BoardIntent,
        enabled: bool,
        label: String,
        key: String,
        body: impl FnOnce(&mut Ui),
    ) -> eidos::Element {
        let gate = self.clone();
        let button = ui.button_content(
            label,
            move || {
                if enabled && gate.active.get() == Some(intent.revision) {
                    gate.active.set(None);
                    if let Some(emit) = gate.emit.upgrade() {
                        emit(intent.clone());
                    }
                }
            },
            body,
        );
        button.automation_id(format!("Spaces-{key}"));
        button
    }
}

pub struct SpacesBoard {
    _emit: Rc<dyn Fn(BoardIntent)>,
    dispatch: Dispatch,
    latest: u64,
    cards: Signal<Vec<(u64, Rc<Card>)>>,
    create: Signal<Option<(u64, bool)>>,
}

impl SpacesBoard {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(BoardIntent) + 'static) -> Option<Self> {
        Id::try_from(session.to_owned()).ok()?;
        let emit: Rc<dyn Fn(BoardIntent)> = Rc::new(emit);
        let dispatch = Dispatch {
            active: signal(None),
            session: session.to_owned(),
            emit: Rc::downgrade(&emit),
        };
        let cards = signal(Vec::<(u64, Rc<Card>)>::new());
        let create = signal(None::<(u64, bool)>);
        let visible = create.clone();
        ui.row(style! {grow:1,min_height:0,gap:16,padding_x:12}, |ui| {
            let source = cards.clone();
            let send = dispatch.clone();
            ui.for_each_keyed_layout(
                Layout::Row,
                style! {gap:16},
                move || source.get(),
                |(_, card)| {
                    (
                        card.id.clone(),
                        matches!(card.content, CardContent::Locked { .. }),
                    )
                },
                move |ui, entry| column(ui, entry, send.clone()),
            );
            let source = create.clone();
            let send = dispatch.clone();
            ui.for_each_keyed(
                move || source.get().into_iter().collect(),
                |v| v.0,
                move |ui, value| {
                    ui.style(
                        || style! {grow:1,width:64,justify:Justify::Center,align:Align::Center},
                    );
                    let (revision, enabled) = value.get();
                    send.button(ui, revision, None, BoardAction::Create, enabled, |ui| {
                        ui.template_icon("plus", Icon::Add);
                    });
                },
            );
        })
        .visible(move || visible.with(Option::is_some));
        Some(Self {
            _emit: emit,
            dispatch,
            latest: 0,
            cards,
            create,
        })
    }

    /// Supply a fresh projection even after a rejected command. Only malformed newer
    /// projections for this opening revoke the UI. Call clear on access loss.
    pub fn apply(&mut self, frame: BoardFrame) -> bool {
        if frame.session != self.dispatch.session || frame.revision <= self.latest {
            return false;
        }
        self.latest = frame.revision;
        let mut seen = HashSet::new();
        if frame.cards.iter().filter(|c| c.active).count() > 1
            || !frame
                .cards
                .iter()
                .all(|c| seen.insert(&c.id) && Id::try_from(c.id.clone()).is_ok() && c.valid())
        {
            self.reset_projection();
            return false;
        }
        batch(|| {
            self.cards.set(
                frame
                    .cards
                    .into_iter()
                    .map(|c| (frame.revision, Rc::new(c)))
                    .collect(),
            );
            self.create.set(Some((frame.revision, frame.can_create)));
            self.dispatch.active.set(Some(frame.revision));
        });
        true
    }

    /// Permanently retire this opening. Mount a fresh one to resume.
    pub fn clear(&mut self) {
        // No revision can supersede explicit revocation.
        self.latest = u64::MAX;
        self.reset_projection();
    }

    fn reset_projection(&mut self) {
        batch(|| {
            self.dispatch.active.set(None);
            self.cards.set(Vec::new());
            self.create.set(None);
        });
    }
}

impl Drop for SpacesBoard {
    fn drop(&mut self) {
        self.clear();
    }
}

type Entry = Signal<(u64, Rc<Card>)>;

// Retain the card and its scroll position on reorder. Replace command targets
// on revision changes so a delayed native event cannot address a new snapshot.
fn section(
    ui: &mut Ui,
    entry: &Entry,
    send: &Dispatch,
    render: fn(&mut Ui, u64, &Card, &Dispatch),
) {
    let entry = entry.clone();
    let send = send.clone();
    ui.for_each_keyed(
        move || vec![entry.get()],
        |v| v.0,
        move |ui, item| {
            let (revision, card) = item.get();
            render(ui, revision, &card, &send);
        },
    );
}

fn column(ui: &mut Ui, entry: Entry, send: Dispatch) {
    let state = entry.clone();
    let scheme = ui.color_scheme();
    ui.style(move || {
        let primary = if scheme.get() == Some(ColorScheme::Dark) {
            0xffffff00
        } else {
            0
        };
        state.with(|(_, card)| {
            let fill = match card.content {
                CardContent::Open {
                    tint: Some(color), ..
                } => (color.0 & 0xffffff00) | 59,
                _ => primary | 9,
            };
            let border = primary | if card.active { 31 } else { 9 };
            style! {
                width:268, min_width:268, min_height:0, padding:10, gap:8, radius:16,
                background:fill, border_width:1, border_color:border
            }
        })
    });
    section(ui, &entry, &send, header);
    if entry.with(|(_, card)| matches!(card.content, CardContent::Locked { .. })) {
        ui.column(
            style! {grow:1,justify:Justify::Center,align:Align::Center},
            |ui| section(ui, &entry, &send, locked),
        );
    } else {
        ui.scroll(style! {grow:1,min_height:0}, |ui| {
            section(ui, &entry, &send, rows)
        });
    }
    section(ui, &entry, &send, footer);
}

fn header(ui: &mut Ui, revision: u64, card: &Card, send: &Dispatch) {
    ui.row(style! {height:40,gap:8,align:Align::Center}, |ui| {
        let title = card.name().to_owned();
        let profile = if let CardContent::Open {
            symbol, profile, ..
        } = &card.content
        {
            let glyph = symbol.clone();
            ui.text(move || glyph.clone())
                .style(|| style! {width:18,character_ellipsis:true});
            profile.clone()
        } else {
            String::new()
        };
        ui.column(style! {grow:1,shrink:1,min_width:0,gap:2}, |ui| {
            ui.text(move || title.clone())
                .style(|| style! {font_size:12,font_weight:600,character_ellipsis:true});
            let detail = match (card.active, profile.is_empty()) {
                (true, true) => "Active".into(),
                (true, false) => format!("Active · {profile}"),
                _ => profile,
            };
            ui.text(move || detail.clone())
                .style(|| style! {font_size:10,secondary_text:true,character_ellipsis:true});
        });
        send.button(
            ui,
            revision,
            Some(card),
            BoardAction::Edit,
            card.edit,
            |ui| {
                ui.text(|| "Edit".into());
            },
        );
    });
}

fn locked(ui: &mut Ui, revision: u64, card: &Card, send: &Dispatch) {
    if let CardContent::Locked { unlock, .. } = card.content {
        ui.column(style! {gap:12,align:Align::Center}, |ui| {
            ui.text(|| "Private Space Locked".into());
            send.button(
                ui,
                revision,
                Some(card),
                BoardAction::Unlock,
                unlock,
                |ui| {
                    ui.text(|| "Open to Unlock".into());
                },
            );
        });
    }
}

fn footer(ui: &mut Ui, revision: u64, card: &Card, send: &Dispatch) {
    ui.row(style! {gap:8,align:Align::Center}, |ui| {
        for (action, enabled, key, icon) in [
            (BoardAction::MoveLeft, card.left, "arrow.left", Icon::Back),
            (
                BoardAction::MoveRight,
                card.right,
                "arrow.right",
                Icon::Forward,
            ),
        ] {
            send.button(ui, revision, Some(card), action, enabled, |ui| {
                ui.template_icon(key, icon);
            });
        }
        ui.column(style! {grow:1}, |_| {});
        send.button(
            ui,
            revision,
            Some(card),
            BoardAction::Menu,
            card.menu,
            |ui| {
                ui.template_icon("ellipsis", Icon::More);
            },
        );
    });
}

fn rows(ui: &mut Ui, revision: u64, card: &Card, send: &Dispatch) {
    let CardContent::Open { rows, .. } = &card.content else {
        return;
    };
    if rows.iter().all(|r| matches!(r, BoardRow::Divider)) {
        ui.text(|| "No Tabs".into())
            .style(|| style! {secondary_text:true});
        return;
    }
    for row in rows {
        let (action, key, title, enabled, prefix, state) = match row {
            BoardRow::Divider => {
                let scheme = ui.color_scheme();
                ui.row(style! {}, |_| {}).style(move || {
                    let dark = scheme.get() == Some(ColorScheme::Dark);
                    style! {height:1, background:if dark {0xffffff24u32} else {0x00000020}}
                });
                continue;
            }
            BoardRow::Tab {
                id,
                title,
                selected,
                enabled,
            } => (
                BoardAction::Tab(id.clone()),
                format!("tab-{id}"),
                title,
                *enabled,
                selected.then_some(("checkmark", Icon::Check)),
                if *selected { "Selected tab" } else { "Tab" },
            ),
            BoardRow::Folder {
                id,
                title,
                expanded,
                enabled,
            } => (
                BoardAction::Folder(id.clone()),
                format!("folder-{id}"),
                title,
                *enabled,
                Some(if *expanded {
                    ("chevron.down", Icon::Remove)
                } else {
                    ("chevron.right", Icon::Forward)
                }),
                if *expanded {
                    "Collapse folder"
                } else {
                    "Expand folder"
                },
            ),
        };
        let title = if title.trim().is_empty() {
            "Untitled".into()
        } else {
            title.clone()
        };
        let label = format!("{state} {title} in {}", card.name());
        let intent = send.intent(revision, Some(card), action);
        let button = send.control(
            ui,
            intent,
            enabled,
            label,
            format!("{}-{key}", card.id),
            |ui| {
                if let Some((key, icon)) = prefix {
                    ui.template_icon(key, icon);
                }
                ui.text(move || title.clone())
                    .style(|| style! {shrink:1,min_width:0,character_ellipsis:true});
            },
        );
        let tokens = ui.tokens();
        let active = send.active.clone();
        button.style(move || {
            let mut style = tokens.list_item_style();
            style.enabled = Some(enabled && active.get() == Some(revision));
            style.height = Some(37.);
            style
        });
    }
}
