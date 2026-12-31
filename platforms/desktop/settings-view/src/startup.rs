//! Inactive General → Startup presentation. Availability comes from the owner.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, Justify, Ui};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    restore: bool,
    warn: bool,
    can_restore: bool,
    can_warn: bool,
}

#[derive(Clone, PartialEq)]
struct Toggle {
    title: &'static str,
    field: &'static str,
    checked: bool,
    available: bool,
}

pub struct Startup(Group<[Toggle; 2]>);

impl Startup {
    /// Mount once per independently supplied Settings session.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount(
            ui,
            window,
            session,
            emit,
            "Startup",
            |ui, items: [Toggle; 2], binding| {
                for Toggle {
                    title,
                    field,
                    checked,
                    available,
                } in items
                {
                    let live = binding.clone();
                    let action = binding.clone();
                    ui.row(
                        style! {align: Align::Center, justify: Justify::SpaceBetween},
                        |ui| {
                            ui.decorative_text(move || title.into());
                            ui.switch_with_action(title, signal(checked), move |value| {
                                if available {
                                    action.send(field, if value { "1" } else { "0" });
                                }
                            })
                            .style(move || style! {enabled: available && live.enabled()});
                        },
                    );
                }
                || true
            },
        )
        .map(Self)
    }

    /// Request a single authorized scroll to the mounted heading without moving focus.
    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    /// A clear, replay or rejected frame retires both switches.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            owner
                .matches(f.version, f.window, f.session, f.revision)
                .then_some([
                    Toggle {
                        title: "Restore browsing windows when Aven opens",
                        field: "restore",
                        checked: f.restore,
                        available: f.can_restore,
                    },
                    Toggle {
                        title: "Warn before quitting",
                        field: "warn",
                        checked: f.warn,
                        available: f.can_warn,
                    },
                ])
        })
    }
}
