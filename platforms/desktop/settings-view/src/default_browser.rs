//! Inactive General and Getting Started default browser controls. The owner supplies status and opens system UI.
use crate::preferences::{Binding, Group, ICON_FONT};
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, ButtonVariant, Justify, Ui, Wrap};
use serde::{Deserialize, Deserializer};
use std::cell::Cell;

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Status {
    #[serde(rename = "macOS")]
    Mac,
    Checking,
    Unavailable,
    Neither,
    Http,
    Https,
    Both,
}

impl Status {
    fn message(self) -> Option<&'static str> {
        Some(match self {
            Self::Mac => return None,
            Self::Checking => "Checking the default browser…",
            Self::Unavailable => "Could not check the default browser in Windows.",
            Self::Neither => "Choose Aven for HTTP and HTTPS links in Windows Settings.",
            Self::Http => "Aven opens HTTP links. Choose Aven for HTTPS in Windows Settings.",
            Self::Https => "Aven opens HTTPS links. Choose Aven for HTTP in Windows Settings.",
            Self::Both => "Aven is your default browser for HTTP and HTTPS links.",
        })
    }
}

// Only accept string tags, never externally tagged JSON objects.
fn status<'de, D: Deserializer<'de>>(data: D) -> Result<Status, D::Error> {
    Status::deserialize(serde::de::value::StringDeserializer::new(
        String::deserialize(data)?,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    can_open: bool,
    #[serde(deserialize_with = "status")]
    status: Status,
}

pub struct DefaultBrowser(Group<(Status, bool)>);

impl DefaultBrowser {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let previous = Cell::new(None);
        Group::<(Status, bool)>::mount(
            ui,
            window,
            session,
            emit,
            |_| "Default browser",
            move |ui, (status, can_open), binding| {
                let row = style! {
                    align: Align::Center, justify: Justify::SpaceBetween,
                    gap: 16, wrap: Wrap::Wrap
                };
                ui.row(row, |ui| {
                    ui.text(|| "Open web links in Aven by default.".into());
                    open_button(ui, binding, can_open, Surface::General);
                });
                association(ui, status, None, &previous, Surface::General);
                || true
            },
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            (owner.matches(f.version, f.window, f.session, f.revision)
                && (f.status != Status::Mac || f.can_open))
                .then_some((f.status, f.can_open))
        })
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Surface {
    General,
    MacSetup,
    WindowsSetup,
}

fn open_button(ui: &mut Ui, binding: Binding, can_open: bool, surface: Surface) {
    let (label, title, field) = match surface {
        Surface::General => ("Make Aven the default browser", "Make Default…", "default"),
        _ => ("Make Aven Default…", "Make Aven Default…", "setupDefault"),
    };
    let action = binding.clone();
    ui.button_content(
        label,
        move || {
            if can_open {
                action.send(field, "open");
            }
        },
        |ui| {
            ui.decorative_text(move || title.into());
        },
    )
    .style(move || {
        let mut style = style! {enabled: can_open && binding.enabled()};
        if surface == Surface::MacSetup {
            style.button_variant = ButtonVariant::Prominent;
        }
        style
    });
}

#[derive(Clone, Copy, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
enum Report {
    Nightly,
    RegistrationFailed,
    LaunchFailed,
}

impl Report {
    fn message(self) -> &'static str {
        match self {
            Self::Nightly => "Nightly cannot be set as your default browser.",
            Self::RegistrationFailed => "Could not register Aven for web links. Try again.",
            Self::LaunchFailed => "Could not open Windows default apps settings.",
        }
    }
}

fn report<'de, D: Deserializer<'de>>(data: D) -> Result<Option<Report>, D::Error> {
    Report::deserialize(serde::de::value::StringDeserializer::new(
        String::deserialize(data)?,
    ))
    .map(Some)
}

fn association(
    ui: &mut Ui,
    status: Status,
    report: Option<Report>,
    previous: &Cell<Option<&'static str>>,
    surface: Surface,
) {
    let message = report.map(Report::message).or_else(|| status.message());
    let changed = previous.replace(message) != message;
    if let Some(message) = message {
        let label = ui.text(move || message.into());
        if surface == Surface::WindowsSetup {
            label.windows_live_polite();
        }
        if changed && (report.is_some() || status != Status::Checking) {
            label.windows_announce_polite(message);
        }
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct SetupFrame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "report")]
    report: Option<Report>,
    can_open: bool,
    #[serde(deserialize_with = "status")]
    status: Status,
}

fn mac_setup_label(ui: &mut Ui, current: bool) {
    // Aven Interface Icons: checkmark.circle.fill and globe.
    let (icon, title, detail) = if current {
        (
            "\u{F074}",
            "Aven is your default",
            "You’re all set for links from other apps.",
        )
    } else {
        (
            "\u{F0F0}",
            "Make yourself at home",
            "Open links from mail, messages and other apps here.",
        )
    };
    ui.row(style! {align:Align::Center,gap:8}, |ui| {
        ui.decorative_text(move || icon.into())
            .style(|| style! {font_family:ICON_FONT,font_size:17});
        ui.text(move || title.into())
            .style(|| style! {font_size:17,font_weight:600});
    });
    ui.text(move || detail.into())
        .style(|| style! {font_size:14,secondary_text:true});
}

#[derive(Clone, PartialEq)]
struct SetupValues {
    surface: Surface,
    status: Status,
    report: Option<Report>,
    can_open: bool,
}

/// The wizard owns navigation, OS availability and the actual default request.
pub struct SetupDefaultBrowser(Group<SetupValues>);

impl SetupDefaultBrowser {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_active(ui, window, session, signal(None), emit)
    }

    pub(crate) fn mount_active(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: eidos::Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let previous = Cell::new(None);
        Group::<SetupValues>::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui,
                  SetupValues {
                      surface,
                      status,
                      report,
                      can_open,
                  },
                  binding| {
                let mac = surface == Surface::MacSetup;
                let current = status == Status::Both;
                let content =
                    ui.column(style! {gap:if mac {22}else{16},align:Align::Start}, |ui| {
                        if mac {
                            mac_setup_label(ui, current);
                        } else {
                            crate::setup::Page::DefaultBrowser.windows_heading(ui);
                            ui.text(|| {
                                "Windows lets you choose which browser opens web links.".into()
                            })
                            .style(|| style! {font_size:16});
                            association(ui, status, report, &previous, surface);
                        }
                        if !current {
                            open_button(ui, binding, can_open, surface);
                            if mac {
                                let hint = if can_open {
                                    "macOS will ask you to confirm."
                                } else {
                                    "Available in the full Aven app."
                                };
                                ui.text(move || hint.into())
                                    .style(|| style! {font_size:12,secondary_text:true});
                            }
                        }
                    });
                (content, || true)
            },
        )
        .map(Self)
    }

    pub(crate) fn presentation(&self) -> Option<(bool, bool)> {
        self.0.presented(|body| {
            (
                body.surface == Surface::MacSetup,
                body.status == Status::Both,
            )
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: SetupFrame = serde_json::from_slice(data).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision)
                || (f.status == Status::Both && f.can_open)
            {
                return None;
            }
            let surface = match f.style.as_str() {
                "mac" if matches!(f.status, Status::Neither | Status::Both) => Surface::MacSetup,
                "windows" if f.status != Status::Mac => Surface::WindowsSetup,
                _ => return None,
            };
            if f.report.is_some() && (surface != Surface::WindowsSetup || !f.can_open) {
                return None;
            }
            Some(SetupValues {
                surface,
                status: f.status,
                report: f.report,
                can_open: f.can_open,
            })
        })
    }
}
