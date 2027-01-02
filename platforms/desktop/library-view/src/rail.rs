//! Inactive Library navigation for a single owner-issued opening.
use super::Id;
use eidos::{batch, signal, style, Align, ButtonVariant, ColorScheme, Justify, Signal, Ui};
use std::rc::Rc;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum RailLayout {
    Mac,
    MacCompact,
    Windows,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum RailSection {
    Media,
    Downloads,
    Spaces,
    Folios,
    Archived,
}

use RailSection::*;
const ORDER: [RailSection; 5] = [Media, Downloads, Spaces, Folios, Archived];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RailAction {
    Back,
    Select(RailSection),
}

pub struct RailFrame<'a> {
    pub opening: &'a str,
    pub revision: u64,
    pub available: &'a [RailSection],
    pub selected: RailSection,
    pub back_help: &'a str,
    pub layout: RailLayout,
}

#[derive(Clone, PartialEq)]
struct Content {
    lifetime: u64,
    revision: u64,
    sections: Vec<RailSection>,
    selected: RailSection,
    help: String,
    layout: RailLayout,
}

struct Dispatch {
    active: Signal<Option<u64>>,
    emit: Box<dyn Fn(u64, RailAction)>,
}

impl Dispatch {
    fn send(&self, revision: u64, action: RailAction) -> bool {
        if self.active.get() != Some(revision) {
            return false;
        }
        self.active.set(None);
        (self.emit)(revision, action);
        true
    }
}

pub struct LibraryRail {
    opening: Id,
    latest: u64,
    content: Signal<Vec<Content>>,
    dispatch: Rc<Dispatch>,
}

impl LibraryRail {
    /// Revalidate the opening and revision in the owner before acting. Reselect
    /// is intentional (for example, to return focus to the Windows search field).
    pub fn mount(
        ui: &mut Ui,
        opening: &str,
        emit: impl Fn(u64, RailAction) + 'static,
    ) -> Option<Self> {
        let view = Self {
            opening: Id::try_from(opening.to_owned()).ok()?,
            latest: 0,
            content: signal(Vec::new()),
            dispatch: Rc::new(Dispatch {
                active: signal(None),
                emit: Box::new(emit),
            }),
        };
        let content = view.content.clone();
        let dispatch = Rc::downgrade(&view.dispatch);
        // Keep focus across selection changes. Replace the group when changing
        // its membership so a removed control cannot target a new destination.
        ui.for_each_keyed_layout(
            eidos::Layout::Row,
            style! {align:Align::Stretch, shrink:0},
            move || content.get(),
            |c| c.lifetime,
            move |ui, current| {
                let Some(dispatch) = dispatch.upgrade() else {
                    return;
                };
                let frame = current.get();
                let windows = frame.layout == RailLayout::Windows;
                let compact = frame.layout == RailLayout::MacCompact;
                let gap = if compact { 4 } else { 14 };
                let height = if compact { 52 } else { 74 };
                let bottom = if windows { 8 } else { 16 };
                let rail = style! {
                    width:80, shrink:0, padding_x:8, padding_y:bottom, grow:1,
                    gap:gap, align:Align::Center
                };
                ui.column(rail, |ui| {
                    if !windows {
                        // Additional clearance under the Mac window controls.
                        ui.column(style! {height:36-gap,shrink:0}, |_| {});
                    }
                    let region = style! {
                        grow:1, shrink:1, min_height:0, width:64, justify:Justify::Center
                    };
                    ui.column(region, |ui| {
                        let sections = |ui: &mut Ui| {
                            ui.column(style! {gap:gap, width:64}, |ui| {
                                for section in frame.sections {
                                    let action = RailAction::Select(section);
                                    control(ui, &dispatch, &current, action, windows, height);
                                }
                            });
                        };
                        ui.scroll(style! {shrink:1, min_height:0, width:64}, sections);
                    });
                    control(ui, &dispatch, &current, RailAction::Back, windows, 32);
                });
            },
        );
        Some(view)
    }

    pub fn update(&mut self, frame: RailFrame<'_>) -> bool {
        if frame.opening != self.opening.as_str() || frame.revision <= self.latest {
            return false;
        }
        self.latest = frame.revision;
        let sections: Vec<_> = ORDER
            .into_iter()
            .filter(|s| frame.available.contains(s))
            .collect();
        eidos::untrack(|| {
            batch(|| {
                self.dispatch.active.set(None);
                if sections.len() != frame.available.len()
                    || !sections.contains(&frame.selected)
                    || frame.back_help.trim().is_empty()
                    || frame.back_help.chars().any(char::is_control)
                {
                    self.content.set(Vec::new());
                    return false;
                }
                let lifetime = self.content.with(|items| {
                    items
                        .first()
                        .filter(|c| c.layout == frame.layout && c.sections == sections)
                        .map_or(frame.revision, |c| c.lifetime)
                });
                self.content.set(vec![Content {
                    lifetime,
                    revision: frame.revision,
                    sections,
                    selected: frame.selected,
                    help: frame.back_help.to_owned(),
                    layout: frame.layout,
                }]);
                self.dispatch.active.set(Some(frame.revision));
                true
            })
        })
    }

    /// Route an owner-resolved dismiss shortcut through the same gate as Back.
    pub fn dismiss(&self) -> bool {
        self.dispatch
            .active
            .get()
            .is_some_and(|r| self.dispatch.send(r, RailAction::Back))
    }

    pub(crate) fn selected(&self) -> Option<RailSection> {
        self.content
            .with(|items| items.first().map(|item| item.selected))
    }

    pub fn retire(&mut self) {
        self.latest = u64::MAX;
        self.dispatch.active.set(None);
        self.content.set(Vec::new());
    }
}

impl Drop for LibraryRail {
    fn drop(&mut self) {
        self.retire();
    }
}

fn control(
    ui: &mut Ui,
    dispatch: &Rc<Dispatch>,
    current: &Signal<Content>,
    action: RailAction,
    windows: bool,
    height: i32,
) {
    // Bundled Aven Interface Icons. See desktop/icons/aven_font_icons.h.
    let (id, label, glyph) = match action {
        RailAction::Select(Media) => ("media", "Media", '\u{F10E}'),
        RailAction::Select(Downloads) => ("downloads", "Downloads", '\u{F009}'),
        RailAction::Select(Spaces) => ("spaces", "Spaces", '\u{F04E}'),
        RailAction::Select(Folios) => (
            "folios",
            "Folios",
            if windows { '\u{F0BA}' } else { '\u{F0C0}' },
        ),
        RailAction::Select(Archived) => ("archived", "Archived Tabs", '\u{F006}'),
        RailAction::Back => ("back", "Back to Browser", '\u{F018}'),
    };
    let back = action == RailAction::Back;
    let click = current.clone();
    let weak = Rc::downgrade(dispatch);
    let send = move || {
        if let Some(dispatch) = weak.upgrade() {
            dispatch.send(click.with(|c| c.revision), action);
        }
    };
    let body = |ui: &mut Ui| {
        let family = if windows {
            "ms-appx:///AvenIcons.ttf#Aven Interface Icons"
        } else {
            "Aven Interface Icons"
        };
        ui.column(style! {gap:7, align:Align::Center}, |ui| {
            ui.decorative_text(move || glyph.to_string()).style(move || {
                style! {font_family:family, font_size:if back {16} else {22}, inset_free_text:true}
            });
            if !back {
                ui.column(style! {align:Align::Center}, |ui| {
                    // Use the two words of Archived Tabs as centered lines.
                    // The containing control owns the entire spoken name.
                    for line in label.split_whitespace() {
                        ui.text(move || line.to_owned()).style(move || {
                            style! {max_width:64, font_size:10, inset_free_text:true,
                            font_weight:if windows {400} else {600}}
                        });
                    }
                });
            }
        });
    };
    let state = current.clone();
    let selected = move || state.with(|c| action == RailAction::Select(c.selected));
    let button = if back {
        let button = ui.button_content(label, send, body);
        let help = current.clone();
        button.tooltip(move || help.with(|c| c.help.clone()));
        button
    } else {
        ui.selectable_row(label, selected.clone(), send, body)
    };
    button.automation_id(format!("library.{id}"));
    let scheme = ui.color_scheme();
    let active = dispatch.active.clone();
    let content = current.clone();
    button.style(move || {
        let ink = if scheme.get() == Some(ColorScheme::Dark) {
            0xffffff00u32
        } else {
            0
        };
        let alpha = if back {
            18
        } else if selected() {
            20
        } else {
            0
        };
        style! {width:if back {32} else {64}, height:height, shrink:0, padding:0,
        align:Align::Center, justify:Justify::Center, radius:if back {8} else {12},
        button_variant:ButtonVariant::Plain, background:ink | alpha,
        enabled:active.get() == Some(content.with(|c| c.revision))}
    });
}
