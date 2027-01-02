//! Final setup proposals. No diagnostics, completion or tour effects.
use super::{
    navigation::Navigation,
    setup_switch,
    stage::{mac_heading, Content, Stage},
    windows_heading,
};
use crate::{
    preferences::{present, Binding},
    protection::{mac_summary, MAC_REPORTING},
};
use aven_desktop_identity::Id;
use eidos::{style, Align, Justify, Orientation, Signal, Ui, Wrap};
use serde::Deserialize;

pub(super) const TITLE: &str = "You’re ready";
const FAILURE: &str = "Couldn’t save setup.";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "present")]
    reporting: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    failure: Option<String>,
}

#[derive(Clone, PartialEq)]
struct Ready {
    mac: bool,
    reporting: Option<bool>,
    failed: bool,
}

pub struct SetupReady(Stage<Ready>);

impl SetupReady {
    /// The host supplies the full footer width, including its margins.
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
            if !owner.matches(frame.version, frame.window, frame.session, frame.revision)
                || frame
                    .failure
                    .as_deref()
                    .is_some_and(|message| message != FAILURE)
            {
                return None;
            }
            let mac = match frame.style.as_str() {
                "mac" => true,
                "windows" if frame.reporting.is_none() && frame.failure.is_none() => false,
                _ => return None,
            };
            Some(Ready {
                mac,
                reporting: frame.reporting,
                failed: frame.failure.is_some(),
            })
        })
    }
}

impl Content for Ready {
    fn mac(&self) -> bool {
        self.mac
    }
    fn navigation(&self) -> Navigation {
        Navigation::ready(self.mac)
    }
    fn body(&self, ui: &mut Ui, binding: &Binding) {
        if self.mac {
            self.mac_body(ui, &self.navigation(), binding);
        } else {
            windows_heading(ui, TITLE);
            ui.text(|| {
                "Take a short tour now or find it later under Help in the Aven menu.".into()
            })
            .style(|| style! {font_size:16});
        }
    }
}

impl Ready {
    fn mac_body(&self, ui: &mut Ui, navigation: &Navigation, binding: &Binding) {
        ui.column(style! {gap:18}, |ui| {
            let title = if self.reporting.is_some() {
                "Make yourself at home."
            } else {
                "Make yourself\nat home."
            };
            mac_heading(ui, title, "Aven is ready for you.");
            let tour = |ui: &mut Ui| {
                ui.text(|| "Want a quick look around?".into())
                    .style(|| style! {font_size:14,foreground:0x635e57ff});
                navigation.button(ui, binding, "Explore Aven", "tour", false);
            };
            if let Some(checked) = self.reporting {
                ui.row(style! {align:Align::Center,gap:14,wrap:Wrap::Wrap}, tour);
                reporting_card(ui, binding, checked);
            } else {
                ui.column(style! {gap:18,align:Align::Start}, tour);
            }
            if self.failed {
                ui.text(|| FAILURE.into())
                    .style(|| style! {font_size:12,error_text:true});
            }
        });
    }
}

fn reporting_card(ui: &mut Ui, binding: &Binding, checked: bool) {
    ui.column(
        style! {padding:16,gap:10,radius:12,background:0xfffcf5a6,
        border_width:0.8,border_color:0xd6d1c7ff},
        |ui| {
            ui.row(
                style! {align:Align::Center,justify:Justify::SpaceBetween,gap:8,wrap:Wrap::Wrap},
                |ui| {
                    ui.decorative_text(|| MAC_REPORTING.into())
                        .style(|| style! {font_size:13,font_weight:600});
                    ui.text(|| "Change anytime in Settings → Privacy.".into())
                        .style(|| style! {font_size:12,foreground:0x635e57ff});
                    setup_switch(ui, binding, MAC_REPORTING, "setupReporting", checked, true);
                },
            );
            ui.separator(Orientation::Horizontal);
            mac_summary(ui);
        },
    );
}
