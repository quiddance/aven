//! Inactive General → Default browser. The owner supplies status and opens system UI.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{style, Align, Justify, Ui, Wrap};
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
                    let action = binding.clone();
                    ui.button_content(
                        "Make Aven the default browser",
                        move || {
                            if can_open {
                                action.send("default", "open");
                            }
                        },
                        |ui| {
                            ui.decorative_text(|| "Make Default…".into());
                        },
                    )
                    .style(move || style! {enabled: can_open && binding.enabled()});
                });
                let changed = previous.replace(Some(status)) != Some(status);
                if let Some(message) = status.message() {
                    let label = ui.text(move || message.into());
                    if changed && status != Status::Checking {
                        label.windows_announce_polite(message);
                    }
                }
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
