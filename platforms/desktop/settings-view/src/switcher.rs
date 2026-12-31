//! The owner issues a new revision after each accepted or rejected change.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, Align, Choice, ChoiceState, Justify, Ui};
use serde::Deserialize;

struct Menu {
    field: &'static str,
    title: &'static str,
    options: &'static [(&'static str, &'static str)],
}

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
            "Tab switcher",
            |ui, selected, binding| {
                let mut choices = Vec::new();
                for (menu, initial) in MENUS.into_iter().zip(selected) {
                    let state = signal(ChoiceState {
                        items: menu
                            .options
                            .iter()
                            .map(|&(key, label)| Choice {
                                key: key.into(),
                                label: label.into(),
                            })
                            .collect(),
                        selected: Some(initial.clone()),
                    });
                    choices.push((state.clone(), initial.clone()));
                    let live = binding.clone();
                    ui.row(
                        style! {align: Align::Center, justify: Justify::SpaceBetween},
                        |ui| {
                            ui.decorative_text(move || menu.title.into());
                            ui.choice(menu.title, state.clone())
                                .style(move || style! { width: 160, enabled: live.enabled() });
                        },
                    );
                    let action = binding.clone();
                    effect(move || {
                        if let Some(key) =
                            state.with(|s| s.selected.clone()).filter(|k| *k != initial)
                        {
                            untrack(|| action.send(menu.field, &key));
                        }
                    });
                }
                // A menu signal changes immediately, before the edit observer
                // consumes the revision at the end of an outer batch.
                move || {
                    choices.iter().all(|(state, initial)| {
                        state.with(|s| s.selected.as_ref() == Some(initial))
                    })
                }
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
