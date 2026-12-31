//! General → Updates. Only the host can change preferences or invoke an updater.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{style, Align, Justify, Ui, Wrap};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    automatic: bool,
    can_automatic: bool,
    action: String,
    can_perform: bool,
    status: String,
}

#[derive(Clone, PartialEq)]
struct Values {
    automatic: bool,
    can_automatic: bool,
    action: Option<&'static str>,
    can_perform: bool,
    status: String,
}

pub struct Updates(Group<Values>);

impl Updates {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Values>::mount(
            ui,
            window,
            session,
            emit,
            |_| "Updates",
            |ui, values, binding| {
                binding.toggle(
                    ui,
                    "Download updates automatically",
                    "automatic",
                    values.automatic,
                    values.can_automatic,
                );
                if let Some(action) = values.action {
                    let (name, title) = if action == "check" {
                        ("Check for updates", "Check for Updates")
                    } else {
                        ("Restart to update Aven", "Restart to Update")
                    };
                    ui.row(
                        style! {
                            align: Align::Center, justify: Justify::SpaceBetween,
                            gap: 16, wrap: Wrap::Wrap
                        },
                        |ui| {
                            ui.text(move || values.status.clone()).windows_live_polite();
                            let dispatch = binding.clone();
                            let enabled = values.can_perform;
                            ui.button_content(
                                name,
                                move || {
                                    if enabled {
                                        dispatch.send("updates", action);
                                    }
                                },
                                |ui| {
                                    ui.decorative_text(move || title.into());
                                },
                            )
                            .style(move || style! {enabled: enabled && binding.enabled()});
                        },
                    );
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
        // Allow JSON escaping of all 4096 status bytes plus the envelope.
        self.0
            .apply_bounded(revision, bytes, 32 * 1024, |owner, data| {
                let f: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(f.version, f.window, f.session, f.revision)
                    || f.status.len() > 4096
                    || f.status.contains('\0')
                {
                    return None;
                }
                let action = match f.action.as_str() {
                    "none" if f.status.is_empty() && f.can_automatic && !f.can_perform => None,
                    "check" if !f.status.is_empty() => Some("check"),
                    "restart" if !f.status.is_empty() => Some("restart"),
                    _ => return None,
                };
                Some(Values {
                    automatic: f.automatic,
                    can_automatic: f.can_automatic,
                    action,
                    can_perform: f.can_perform,
                    status: f.status,
                })
            })
    }
}
