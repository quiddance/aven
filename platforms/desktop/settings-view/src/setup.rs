//! Inactive Getting Started choices. Only the setup owner can change its draft.
mod composition;
pub use composition::SetupPage;
mod navigation;
pub use navigation::SetupNavigation;
mod stage;
mod tour;
pub use tour::SetupTour;
mod ready;
pub use ready::SetupReady;
mod search;
pub use search::SetupSearch;

use crate::preferences::{symbol, Binding, Group, ICON_FONT};
use crate::protection::{ARMOUR_ICON, ARMOUR_TITLE};
use aven_desktop_identity::Id;
use eidos::{signal, style, untrack, Align, ButtonVariant, GridTrack, Justify, Signal, Ui, Wrap};
use serde::Deserialize;
use std::{cell::RefCell, rc::Rc};

#[derive(Clone, Copy, PartialEq)]
pub enum Page {
    Blocking,
    DefaultBrowser,
    Search,
}

impl Page {
    fn windows_title(self) -> &'static str {
        match self {
            Self::Blocking => ARMOUR_TITLE,
            Self::DefaultBrowser => "Open links in Aven",
            Self::Search => "Choose a search engine",
        }
    }

    pub(crate) fn windows_heading(self, ui: &mut Ui) {
        windows_heading(ui, self.windows_title());
    }
}

fn windows_heading(ui: &mut Ui, title: &'static str) -> eidos::Element {
    let heading = ui.text(move || title.into());
    heading.accessibility_heading(1);
    heading.windows_live_polite();
    heading.style(|| style! {font_family:"Georgia",font_size:32,font_weight:600});
    heading
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

#[derive(Clone, PartialEq)]
struct Choices {
    mac: bool,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

pub struct SetupBlocking {
    group: Group<Choices>,
    about: Rc<RefCell<Signal<bool>>>,
}

impl SetupBlocking {
    /// Supply a fresh setup session, independent of regular Privacy controls.
    /// The host measures the available choice row including its padding,
    /// after removing the surrounding panel margins and card border.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        row_width: Signal<f32>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_active(ui, window, session, row_width, signal(None), emit)
    }

    pub(crate) fn mount_active(
        ui: &mut Ui,
        window: &str,
        session: &str,
        row_width: Signal<f32>,
        active: eidos::Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let about = Rc::new(RefCell::new(signal(false)));
        let state = about.clone();
        let group = Group::<Choices>::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui, choices, binding| {
                let mac = choices.mac;
                let content = ui.column(style! {gap:if mac {22}else{16},align:Align::Stretch}, |ui| {
                    if mac {
                        ui.text(|| ARMOUR_TITLE.into())
                            .style(|| style! {font_size:17,font_weight:600});
                    } else {
                        ui.row(style! {}, |ui| symbol(ui, ARMOUR_ICON, 34., false));
                        Page::Blocking.windows_heading(ui);
                        ui.text(|| {
                            "These settings apply to all profiles. Your site exceptions stay in place.".into()
                        })
                            .style(|| style! {font_size:16});
                    }
                    choices.rows(ui, &binding, &row_width);
                    if mac {
                        ui.column(style! {gap:8}, |ui| disclosure(
                            ui,
                            state.borrow().clone(),
                            "About Aven Armour",
                            concat!(
                                "Uses Aven’s filter lists across profiles. Site exceptions are kept. ",
                                "Choices save at the end of setup."
                            ),
                        ));
                    } else {
                        if !choices.enabled {
                            ui.text(|| "Aven Armour is unavailable in this build.".into())
                                .style(|| style! {font_size:14});
                        }
                        ui.text(|| "Setup leaves diagnostic preferences unchanged.".into())
                            .style(|| style! {font_size:14,secondary_text:true});
                    }
                });
                (content, || true)
            },
        )?;
        Some(Self { group, about })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        // Keep disclosure across draft updates, but detach queued old clicks.
        let expanded = untrack(|| self.about.borrow().get());
        let about = &self.about;
        let accepted = self.group.apply(revision, bytes, |owner, bytes| {
            let frame: Frame = serde_json::from_slice(bytes).ok()?;
            if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
                return None;
            }
            let mac = match frame.style.as_str() {
                "mac" if frame.enabled => true,
                "windows" => false,
                _ => return None,
            };
            about.replace(signal(mac && expanded));
            Some(Choices {
                mac,
                ads: frame.ads,
                trackers: frame.trackers,
                enabled: frame.enabled,
            })
        });
        if !accepted {
            about.replace(signal(false));
        }
        accepted
    }
}

// A user edit updates the native control before the owner callback. If a
// sibling already won, restore the last accepted value. The correction has
// its own signal so a radio observer never writes the signal it reads.
fn guarded_choice<T: Copy + PartialEq + 'static>(
    state: Signal<T>,
    binding: Binding,
    available: bool,
    emit: impl Fn(&Binding, T) + 'static,
) -> impl FnMut(T) {
    let mut accepted = untrack(|| state.get());
    let restore = signal(None);
    let correction = restore.clone();
    eidos::effect(move || {
        if let Some(value) = correction.get() {
            state.set(value);
        }
    });
    move |value| {
        if value == accepted {
            return;
        }
        if available && binding.enabled() {
            accepted = value;
            emit(&binding, value);
        } else {
            restore.set(Some(accepted));
        }
    }
}

fn setup_switch(
    ui: &mut Ui,
    binding: &Binding,
    title: &'static str,
    field: &'static str,
    checked: bool,
    available: bool,
) {
    let state = signal(checked);
    let edited = guarded_choice(
        state.clone(),
        binding.clone(),
        available,
        move |action, value| {
            action.send(field, if value { "1" } else { "0" });
        },
    );
    binding.switch_with_action(ui, title, state, available, edited);
}

impl Choices {
    fn rows(&self, ui: &mut Ui, binding: &Binding, row_width: &Signal<f32>) {
        let mac = self.mac;
        // Aven Interface Icons: aven.armour and hand.raised.
        for (title, field, checked, icon, detail) in [
            (
                "Block ads",
                "setupAds",
                self.ads,
                ARMOUR_ICON,
                "A quieter page.",
            ),
            (
                "Block trackers",
                "setupTrackers",
                self.trackers,
                "\u{F0FF}",
                "Less cross-site tracking.",
            ),
        ] {
            let content = |ui: &mut Ui| {
                if mac {
                    ui.decorative_text(move || icon.into()).style(
                        || style! {font_family:ICON_FONT,font_size:22,foreground:0x1A4AE6FF},
                    );
                }
                ui.column(style! {gap:4,grow:1}, |ui| {
                    ui.decorative_text(move || title.into()).style(move || {
                        if mac {
                            style! {font_size:15,font_weight:600}
                        } else {
                            style! {font_size:14}
                        }
                    });
                    if mac {
                        ui.text(move || detail.into())
                            .style(|| style! {font_size:12,secondary_text:true});
                    }
                });
                setup_switch(ui, binding, title, field, checked, self.enabled);
            };
            if mac {
                ui.row(
                    style! {align:Align::Center,justify:Justify::SpaceBetween,wrap:Wrap::Wrap,
                    padding_y:12,gap_x:12,gap_y:8},
                    content,
                );
            } else {
                let width = row_width.clone();
                ui.grid(style! {}, content).style(move || {
                    // WinUI SettingsRow moves the same switch below its label
                    // when the measured row is strictly narrower than 420.
                    let mut columns = vec![GridTrack::fraction(1.)];
                    if width.get() >= 420. {
                        columns.push(GridTrack::default());
                    }
                    style! {align:Align::Center,align_content:Justify::Center,justify_items:Align::Start,
                    padding_y:12,padding_x:16,min_height:56,gap_x:16,gap_y:8,
                    grid_columns:columns}
                });
            }
        }
    }
}

fn disclosure(ui: &mut Ui, expanded: Signal<bool>, title: &'static str, detail: &'static str) {
    let chevron = expanded.clone();
    ui.expander_button(title, expanded.clone(), |ui| {
        ui.row(style! {align:Align::Center,gap:4}, |ui| {
            ui.decorative_text(move || {
                if chevron.get() {
                    "\u{F05D}".into()
                } else {
                    "\u{F063}".into()
                }
            })
            .style(|| style! {font_family:ICON_FONT,font_size:12,secondary_text:true});
            ui.decorative_text(move || title.into())
                .style(|| style! {font_size:12,secondary_text:true});
        });
    })
    .style(|| style! {button_variant:ButtonVariant::Plain,padding:0});
    ui.show_when(
        move || expanded.get(),
        move |ui| {
            ui.text(move || detail.into())
                .style(|| style! {font_size:12,secondary_text:true});
        },
    );
}
