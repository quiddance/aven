//! Inactive lesson presentations. Only the owner may advance the tour.
use super::{
    navigation::Navigation,
    stage::{failure_text, mac_heading, save_failed, Content, Stage},
    windows_heading,
};
use crate::preferences::{present, symbol, Binding};
use aven_desktop_identity::Id;
use eidos::{style, Align, Orientation, Signal, Ui};
use serde::Deserialize;

#[derive(Clone, Copy, PartialEq)]
pub(super) enum Lesson {
    Spaces,
    Pins,
    CommandBar,
    Splits,
    Glance,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    lesson: String,
    replay: bool,
    #[serde(default, deserialize_with = "present")]
    shortcut: Option<String>,
    #[serde(default, deserialize_with = "present")]
    failure: Option<String>,
}

#[derive(Clone, PartialEq)]
struct Tour {
    mac: bool,
    lesson: Lesson,
    replay: bool,
    shortcut: Option<String>,
    failed: bool,
}

pub struct SetupTour(Stage<Tour>);

impl SetupTour {
    /// A new tour (including a replay) requires its own session and mount.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        footer_width: Signal<f32>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Stage::mount(ui, window, session, footer_width, emit).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, bytes| {
            let frame: Frame = serde_json::from_slice(bytes).ok()?;
            if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
                return None;
            }
            let mac = match frame.style.as_str() {
                "mac" if !frame.replay => true,
                "windows" => false,
                _ => return None,
            };
            let lesson = match frame.lesson.as_str() {
                "spaces" => Lesson::Spaces,
                "pins" => Lesson::Pins,
                "commandBar" => Lesson::CommandBar,
                "splits" => Lesson::Splits,
                "glance" => Lesson::Glance,
                _ => return None,
            };
            if let Some(label) = &frame.shortcut {
                if !mac
                    || lesson != Lesson::CommandBar
                    || label.len() > 256
                    || label.trim().is_empty()
                    || label.contains(char::is_control)
                    || label.contains(['\u{2028}', '\u{2029}'])
                {
                    return None;
                }
            }
            Some(Tour {
                mac,
                lesson,
                replay: frame.replay,
                shortcut: frame.shortcut,
                failed: save_failed(mac, frame.failure.as_deref())?,
            })
        })
    }
}

impl Lesson {
    pub(super) fn title(self) -> &'static str {
        match self {
            Self::Spaces => "Spaces and profiles",
            Self::Pins => "Essentials and pins",
            Self::CommandBar => "Command bar",
            Self::Splits => "Split view",
            Self::Glance => "Glance",
        }
    }

    // Generated Aven Interface Icons matching each native lesson's symbol.
    fn glyph(self, mac: bool) -> &'static str {
        match self {
            Self::Spaces if mac => "\u{F04E}",
            Self::Spaces => "\u{F1B0}",
            Self::Pins => "\u{F171}",
            Self::CommandBar => "\u{F132}",
            Self::Splits => "\u{F08D}",
            Self::Glance if mac => "\u{F003}",
            Self::Glance => "\u{F093}",
        }
    }

    fn mac_copy(self, shortcut: Option<&str>) -> (&'static str, String) {
        let (description, instruction) = match self {
            Self::Spaces => (
                "A place for every part of your life. Separate profiles keep sign-ins apart.",
                "Switch Spaces at the bottom of the sidebar.",
            ),
            Self::Pins => (
                "Keep everyday sites close. Organize the rest into pinned folders.",
                "Drag a tab to Essentials or into a pinned folder.",
            ),
            Self::CommandBar => (
                "Tabs, history and the web. One place to find them.",
                "Choose New Tab to open the command bar.",
            ),
            Self::Splits => (
                "Two pages, side by side.",
                "Drag a tab beside an open page.",
            ),
            Self::Glance => (
                "A small window for a quick detour.",
                "Choose New Glance… from the File menu.",
            ),
        };
        let instruction = match shortcut {
            Some(label) => format!("Press {label} to open the command bar."),
            None => instruction.to_owned(),
        };
        (description, instruction)
    }

    fn windows_detail(self) -> &'static str {
        match self {
            Self::Spaces => "Switch Spaces at the bottom of the sidebar. Use separate profiles for different sign-ins.",
            Self::Pins => "Use a tab’s menu to pin it or make it an Essential. Your saved pages stay near the top of the sidebar.",
            Self::CommandBar => "Choose New Tab and start typing. Select a matching open tab or search the web.",
            Self::Splits => "Choose Open in Split View from a tab’s menu to read two pages side by side.",
            Self::Glance => "Choose New Glance from the Aven menu for a separate browsing window.",
        }
    }

    // Settled sample text only. No example exposes an action or a spoken label.
    fn examples(self, ui: &mut Ui, mac: bool) {
        let samples: &'static [&str] = match (mac, self) {
            (true, Self::Spaces) => &["studio.example", "Work", "Project brief", "Studio"],
            (true, Self::Pins) => &["fieldnotes.example", "Weekend", "Trail map"],
            (true, Self::CommandBar) => &[
                "fieldnotes.example",
                "Field Notes",
                "trail",
                "Trail map",
                "Open tab",
                "Search for trail",
                "Web",
            ],
            (true, Self::Splits) => &["Project brief", "References"],
            (true, Self::Glance) => &[
                "studio.example",
                "Studio",
                "fieldnotes.example",
                "Field Notes",
            ],
            (false, Self::Spaces) => &["Personal", "Work"],
            (false, Self::Pins) => &["Open tabs", "Pinned · Project notes"],
            (false, Self::CommandBar) => &["project", "Switch to Project notes"],
            (false, Self::Splits) => &["Project notes", "Reference"],
            (false, Self::Glance) => &["Your browser", "Glance"],
        };
        let cards = |ui: &mut Ui| {
            for (i, &sample) in samples.iter().enumerate() {
                ui.column(
                    style! {min_width:0,shrink:1,padding_x:if mac {0}else{16},
                    padding_y:if mac {0}else{14},radius:8},
                    |ui| {
                        ui.decorative_text(move || sample.into()).style(move || {
                            style! {font_size:if mac {13}else if i==0 {14}else{16}}
                        });
                    },
                );
            }
        };
        ui.column(
            style! {padding:if mac {22}else{20},gap:10,radius:8,min_width:0,shrink:1},
            |ui| {
                if self == Self::Splits {
                    if mac {
                        ui.decorative_text(|| "studio.example".into());
                    }
                    ui.row(style! {gap:if mac {6}else{10}}, cards);
                } else {
                    ui.column(style! {gap:if mac {7}else{10}}, cards);
                }
            },
        );
    }
}

impl Content for Tour {
    // OnboardingView insets the explanation and preview independently.
    const MAC_PADDING: f32 = 0.;
    fn mac(&self) -> bool {
        self.mac
    }
    fn replay(&self) -> bool {
        self.replay
    }
    fn navigation(&self) -> Navigation {
        Navigation::tour(self.mac, self.lesson, self.replay)
    }
    fn body(&self, ui: &mut Ui, _: &Binding) {
        let lesson = self.lesson;
        if self.mac {
            let (detail, instruction) = lesson.mac_copy(self.shortcut.as_deref());
            ui.row(style! {align:Align::Center}, |ui| {
                ui.column(
                    style! {width:292,padding:30,gap:18,shrink:1,min_width:0},
                    |ui| {
                        ui.text(|| "Aven".into())
                            .style(|| style! {font_size:18,font_weight:600});
                        mac_heading(ui, lesson.title(), detail, !self.failed);
                        ui.row(style! {gap:8,align:Align::Center}, |ui| {
                            symbol(ui, lesson.glyph(true), 12., false);
                            ui.text(move || instruction.clone()).style(|| {
                                style! {font_size:12,font_weight:500,foreground:0x1a4ae6ff,
                                shrink:1,min_width:0}
                            });
                        });
                        if self.failed {
                            failure_text(ui).scroll_into_view();
                        }
                    },
                );
                ui.separator(Orientation::Vertical);
                ui.column(
                    style! {grow:1,shrink:1,min_width:0,padding:24,align:Align::Center},
                    |ui| {
                        lesson.examples(ui, true);
                    },
                );
            });
        } else {
            ui.row(style! {}, |ui| symbol(ui, lesson.glyph(false), 34., false));
            ui.text(move || format!("Tour  ·  {} of 5", lesson as usize + 1))
                .style(|| style! {font_size:14,font_weight:600});
            windows_heading(ui, lesson.title()).scroll_into_view();
            ui.text(move || lesson.windows_detail().into())
                .style(|| style! {font_size:16});
            lesson.examples(ui, false);
        }
    }
}
