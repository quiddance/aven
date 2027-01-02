//! The owner issues a new revision after each accepted or rejected change.
use crate::preferences::{Group, Menu};
use aven_desktop_identity::Id;
use eidos::Ui;
use serde::Deserialize;

const MENUS: [Menu; 3] = [
    Menu {
        field: "layout",
        title: "View",
        options: &[("list", "List"), ("gallery", "Gallery")],
    },
    Menu {
        field: "count",
        title: "Number of tabs",
        options: &[("3", "3"), ("5", "5"), ("7", "7")],
    },
    Menu {
        field: "scope",
        title: "Include tabs from",
        options: &[
            ("currentSpace", "Current Space"),
            ("allSpaces", "All Spaces"),
        ],
    },
];

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    layout: String,
    count: u8,
    scope: String,
}

pub struct Switcher(Group<[String; 3]>);

impl Switcher {
    /// Mount once per independently bound window and Settings session.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<[String; 3]>::mount(
            ui,
            window,
            session,
            emit,
            |_| "Tab switcher",
            |ui, selected, binding| {
                let choices: Vec<_> = MENUS
                    .into_iter()
                    .zip(selected)
                    .map(|(menu, initial)| menu.mount(ui, initial, &binding))
                    .collect();
                move || choices.iter().all(|ready| ready())
            },
        )
        .map(Self)
    }
    /// Request a single authorized scroll to the mounted heading without moving focus.
    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    /// A clear, replay or rejected frame revokes all three choices.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            let selected = [f.layout, f.count.to_string(), f.scope];
            (owner.matches(f.version, f.window, f.session, f.revision)
                && MENUS
                    .iter()
                    .zip(&selected)
                    .all(|(menu, value)| menu.options.iter().any(|(key, _)| key == value)))
            .then_some(selected)
        })
    }
}
