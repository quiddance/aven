//! Owner-filtered Media and Clipboard choices for one Library opening.
//! Only display strings and opaque tokens cross into the presentation.
use super::Id;
use eidos::{batch, signal, style, Align, Color, ColorScheme, Icon, Justify, Signal, Ui, Wrap};
use std::{
    collections::HashSet,
    rc::{Rc, Weak},
};

pub struct MediaFrame<'a> {
    pub opening: &'a str,
    pub revision: u64,
    pub clipboard: Clipboard,
    pub files: Files,
    pub filtered: bool,
}

#[derive(PartialEq)]
pub enum Clipboard {
    Unavailable,
    History {
        paused: bool,
        options: bool,
        rows: Vec<MediaRow>,
    },
}

#[derive(PartialEq)]
pub enum Files {
    Unavailable,
    Recent {
        loading: bool,
        refresh: bool,
        notice: Option<String>,
        rows: Vec<MediaRow>,
    },
}

#[derive(Clone, Copy, PartialEq)]
pub enum MediaKind {
    Text,
    Image,
    Video,
    Audio,
    File,
}

/// Display-only caption and title, never a path or paste payload.
#[derive(PartialEq)]
pub struct MediaRow {
    pub token: u64,
    pub title: String,
    pub detail: String,
    pub kind: MediaKind,
    pub temporary: bool,
    pub selected: bool,
    pub enabled: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaAction {
    Options,
    Refresh,
    Clipboard(u64),
    File(u64),
}

#[derive(PartialEq)]
struct Projection {
    revision: u64,
    filtered: bool,
    clipboard: Clipboard,
    files: Files,
}

impl Projection {
    fn prepare(&mut self) -> bool {
        let mut seen = HashSet::new();
        let mut selected = false;
        let mut validate = |rows: &mut Vec<MediaRow>| {
            rows.iter_mut().all(|row| {
                if row.temporary && row.kind == MediaKind::Text {
                    row.title = "Temporary text".into();
                    row.detail.clear();
                }
                if row.selected && std::mem::replace(&mut selected, true) {
                    return false;
                }
                row.token != 0
                    && seen.insert(row.token)
                    && !row.title.trim().is_empty()
                    && !row.title.contains('\0')
                    && !row.detail.contains('\0')
            })
        };
        if let Clipboard::History { rows, .. } = &mut self.clipboard {
            if !validate(rows) {
                return false;
            }
        }
        match &mut self.files {
            Files::Unavailable => true,
            Files::Recent { notice, rows, .. } => {
                notice
                    .as_ref()
                    .is_none_or(|s| !s.trim().is_empty() && !s.contains('\0'))
                    && validate(rows)
            }
        }
    }
}

struct Owner {
    emit: Box<dyn Fn(u64, MediaAction)>,
    active: Signal<Option<u64>>,
}

pub struct MediaList {
    opening: Id,
    latest: u64,
    owner: Rc<Owner>,
    projection: Signal<Option<Rc<Projection>>>,
}

impl MediaList {
    /// Bind a fresh opening to a single window, profile and search lifetime.
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        emit: impl Fn(u64, MediaAction) + 'static,
    ) -> Option<Self> {
        let opening = Id::try_from(opening.to_owned()).ok()?;
        let owner = Rc::new(Owner {
            emit: Box::new(emit),
            active: signal(None),
        });
        let projection = signal(None::<Rc<Projection>>);
        let weak = Rc::downgrade(&owner);
        let visible = projection.clone();
        let source = projection.clone();
        ui.scroll(style! {grow:1,min_height:0}, |ui| {
            ui.for_each_keyed(
                move || source.get().into_iter().collect(),
                |p| p.revision,
                move |ui, p| {
                    let p = p.get();
                    let Some(owner) = weak.upgrade() else { return };
                    let controls = Controls {
                        owner: weak.clone(),
                        active: owner.active.clone(),
                        revision: p.revision,
                    };
                    ui.style(|| style! {padding_x:12,gap:10});
                    controls.clipboard(ui, &p.clipboard, p.filtered);
                    controls.files(ui, &p.files, p.filtered);
                    // One trailing gap plus this spacer gives the 20-point bottom inset.
                    ui.column(style! {height:10,shrink:0}, |_| {});
                },
            );
        })
        .visible(move || visible.with(Option::is_some));
        Some(Self {
            opening,
            latest: 0,
            owner,
            projection,
        })
    }

    /// A choice consumes the revision. Refresh even when the owner denies it.
    pub fn apply(&mut self, frame: MediaFrame<'_>) -> bool {
        if frame.opening != self.opening.as_str() || frame.revision <= self.latest {
            return false;
        }
        self.latest = frame.revision;
        let mut projection = Projection {
            revision: frame.revision,
            filtered: frame.filtered,
            clipboard: frame.clipboard,
            files: frame.files,
        };
        if !projection.prepare() {
            self.reset_projection();
            return false;
        }
        batch(|| {
            self.owner.active.set(Some(frame.revision));
            self.projection.set(Some(Rc::new(projection)));
        });
        true
    }

    /// Revoke immediately when the owner loses access, closes or changes query.
    /// Permanently retire this opening. Mount a fresh one to resume.
    pub fn clear(&mut self) {
        // No revision can supersede explicit revocation.
        self.latest = u64::MAX;
        self.reset_projection();
    }

    fn reset_projection(&mut self) {
        batch(|| {
            self.owner.active.set(None);
            self.projection.set(None);
        });
    }
}

impl Drop for MediaList {
    fn drop(&mut self) {
        self.clear();
    }
}

struct Controls {
    owner: Weak<Owner>,
    active: Signal<Option<u64>>,
    revision: u64,
}

impl Controls {
    fn button(
        &self,
        ui: &mut Ui,
        action: MediaAction,
        enabled: bool,
        label: String,
        body: impl FnOnce(&mut Ui),
    ) {
        let owner = self.owner.clone();
        let revision = self.revision;
        let button = ui.button_content(
            label,
            move || {
                if let Some(owner) = owner
                    .upgrade()
                    .filter(|o| enabled && o.active.get() == Some(revision))
                {
                    owner.active.set(None);
                    (owner.emit)(revision, action);
                }
            },
            body,
        );
        let key = match action {
            MediaAction::Options => "options".into(),
            MediaAction::Refresh => "refresh".into(),
            MediaAction::Clipboard(token) => format!("clipboard-{token}"),
            MediaAction::File(token) => format!("file-{token}"),
        };
        button.automation_id(format!("Media-{key}"));
        let active = self.active.clone();
        let tokens = ui.tokens();
        let scheme = ui.color_scheme();
        button.style(move || {
            let mut style = tokens.list_item_style();
            style.enabled = Some(enabled && active.get() == Some(revision));
            style.radius = Some(9.);
            let dark = scheme.get() == Some(ColorScheme::Dark);
            match action {
                MediaAction::Options | MediaAction::Refresh => {
                    style.width = Some(if action == MediaAction::Refresh {
                        76.
                    } else {
                        32.
                    });
                    style.height = Some(32.);
                    style.padding_x = Some(4.);
                    style.justify = Some(Justify::Center);
                }
                MediaAction::File(_) | MediaAction::Clipboard(_) => {
                    style.background = Some(Color(if dark { 0xffffff0e } else { 0x0000000e }));
                    if matches!(action, MediaAction::File(_)) {
                        style.width = Some(120.);
                        style.grow = 1.;
                        style.max_width = Some(180.);
                    }
                }
            }
            style
        });
    }

    fn clipboard(&self, ui: &mut Ui, clipboard: &Clipboard, filtered: bool) {
        ui.row(style! {align:Align::Center}, |ui| {
            heading(ui, "Clipboard");
            let enabled = matches!(clipboard, Clipboard::History { options: true, .. });
            self.button(
                ui,
                MediaAction::Options,
                enabled,
                "Clipboard History Options".into(),
                |ui| {
                    ui.template_icon("ellipsis", Icon::More);
                },
            );
        });
        let Clipboard::History { paused, rows, .. } = clipboard else {
            empty(ui, "Clipboard history is unavailable.");
            return;
        };
        caption(
            ui,
            "This session only. Temporary items disappear after 2 minutes.".into(),
        );
        if *paused {
            caption(ui, "Clipboard history is paused.".into());
        }
        if rows.is_empty() {
            empty(
                ui,
                if filtered {
                    "No clipboard matches"
                } else if *paused {
                    "No clipboard items"
                } else {
                    "Copy text, images or files"
                },
            );
        }
        for row in rows {
            self.item(ui, row, MediaAction::Clipboard(row.token));
        }
    }

    fn files(&self, ui: &mut Ui, files: &Files, filtered: bool) {
        ui.row(style! {align:Align::Center}, |ui| {
            heading(ui, "Recent Files");
            let enabled = matches!(
                files,
                Files::Recent {
                    refresh: true,
                    loading: false,
                    ..
                }
            );
            self.button(
                ui,
                MediaAction::Refresh,
                enabled,
                "Refresh Media Folders".into(),
                |ui| {
                    ui.text(|| "Refresh".into());
                },
            );
        });
        let Files::Recent {
            loading,
            notice,
            rows,
            ..
        } = files
        else {
            empty(ui, "Recent files are unavailable.");
            return;
        };
        if let Some(notice) = notice {
            caption(ui, notice.clone());
        }
        if rows.is_empty() {
            empty(
                ui,
                match (*loading, notice.is_some(), filtered) {
                    (true, ..) => "Loading media…",
                    (_, true, true) => "No matches in available files",
                    (_, true, false) => "No available media",
                    (_, false, true) => "No matching files",
                    (_, false, false) => "No recent media",
                },
            );
            return;
        }
        if *loading {
            caption(ui, "Loading media…".into());
        }
        ui.row(style! {gap:10,wrap:Wrap::Wrap}, |ui| {
            for row in rows {
                self.item(ui, row, MediaAction::File(row.token));
            }
        });
    }

    fn item(&self, ui: &mut Ui, row: &MediaRow, action: MediaAction) {
        let (key, kind) = match row.kind {
            MediaKind::Text if row.temporary => ("clock.badge.exclamationmark", "Text"),
            MediaKind::Text => ("text.alignleft", "Text"),
            MediaKind::Image => ("photo", "Image"),
            MediaKind::Video => ("play.circle.fill", "Video"),
            MediaKind::Audio => ("waveform.circle.fill", "Audio"),
            MediaKind::File => ("doc", "File"),
        };
        let file = matches!(action, MediaAction::File(_));
        let detail = [
            row.temporary.then_some("Temporary"),
            Some(kind),
            (!row.detail.is_empty()).then_some(row.detail.as_str()),
        ]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" · ");
        let selected = if row.selected { "Selected, " } else { "" };
        let section = if file { "Recent Files" } else { "Clipboard" };
        let label = format!("{selected}{section}, {}, {detail}", row.title);
        self.button(ui, action, row.enabled, label, |ui| {
            if !file {
                ui.template_icon(key, Icon::Note);
            }
            ui.column(style! {grow:1,shrink:1,min_width:0,gap:5}, |ui| {
                if file {
                    ui.row(
                        style! {height:94,justify:Justify::Center,align:Align::Center},
                        |ui| {
                            ui.template_icon(key, Icon::Note)
                                .style(|| style! {width:24,height:24});
                        },
                    );
                }
                ui.row(style! {gap:4,align:Align::Center}, |ui| {
                    if row.selected {
                        ui.template_icon("checkmark", Icon::Check);
                    }
                    let title = row.title.clone();
                    ui.text(move || title.clone()).style(|| style! {
                        font_size:12,font_weight:500,shrink:1,min_width:0,character_ellipsis:true
                    });
                });
                ui.text(move || detail.clone()).style(|| {
                    style! {
                        font_size:10,secondary_text:true,character_ellipsis:true
                    }
                });
            });
        });
    }
}

fn heading(ui: &mut Ui, title: &'static str) {
    ui.text(move || title.into())
        .style(|| style! {grow:1,font_weight:600,character_ellipsis:true});
}
fn caption(ui: &mut Ui, text: String) {
    ui.text(move || text.clone())
        .style(|| style! {font_size:11,secondary_text:true});
}
fn empty(ui: &mut Ui, text: &'static str) {
    let scheme = ui.color_scheme();
    ui.column(style! {}, |ui| caption(ui, text.into()))
        .style(move || {
            let fill = if scheme.get() == Some(ColorScheme::Dark) {
                0xffffff0au32
            } else {
                0x0000000a
            };
            style! {min_height:72,padding:12,radius:12,justify:Justify::Center,background:fill}
        });
}
