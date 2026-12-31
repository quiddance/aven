//! The owner issues a new revision after each accepted or rejected change.
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, Align, Choice, ChoiceState, Justify, Signal, Ui};
use serde::Deserialize;
use std::rc::Rc;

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

#[derive(Clone, PartialEq)]
struct Group {
    revision: u64,
    selected: [String; 3],
}

type Emit = Rc<dyn Fn(&[u8])>;

pub struct Switcher {
    emit: Emit,
    window: Id,
    session: Id,
    latest: u64,
    active: Signal<Option<u64>>,
    groups: Signal<Vec<Group>>,
}

impl Switcher {
    /// Mount once per independently bound window and Settings session.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let view = Self {
            emit: Rc::new(emit),
            window: Id::try_from(window.to_owned()).ok()?,
            session: Id::try_from(session.to_owned()).ok()?,
            latest: 0,
            active: signal(None),
            groups: signal(Vec::new()),
        };
        let groups = view.groups.clone();
        let active = view.active.clone();
        let sink = Rc::downgrade(&view.emit);
        let prefix = format!("1|{window}|{session}");
        let send = Rc::new(move |revision, field: &str, key: &str| {
            if active.get() == Some(revision) {
                active.set(None);
                if let Some(emit) = sink.upgrade() {
                    emit(format!("{prefix}|{revision}|{field}|{key}").as_bytes());
                }
            }
        });
        // Value-only updates preserve pending native edits. A new owner revision
        // must instead retire every previous menu and its scoped observer.
        let enabled = view.active.clone();
        ui.for_each_keyed(
            move || groups.get(),
            |g| g.revision,
            move |ui, group| {
                let Group { revision, selected } = group.get();
                ui.text(|| "Tab switcher".into()).accessibility_heading(2);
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
                    let live = enabled.clone();
                    ui.row(
                        style! {align: Align::Center, justify: Justify::SpaceBetween},
                        |ui| {
                            ui.decorative_text(move || menu.title.into());
                            ui.choice(menu.title, state.clone()).style(
                                move || style! { width: 160, enabled: live.get() == Some(revision) },
                            );
                        },
                    );
                    let send = send.clone();
                    effect(move || {
                        if let Some(key) =
                            state.with(|s| s.selected.clone()).filter(|k| *k != initial)
                        {
                            untrack(|| send(revision, menu.field, &key));
                        }
                    });
                }
            },
        );
        Some(view)
    }

    fn decode(&self, data: &[u8]) -> Option<Group> {
        if data.len() > 4096 || !data.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let f: Frame = serde_json::from_slice(data).ok()?;
        let selected = [f.layout, f.count.to_string(), f.scope];
        (f.version == 1
            && f.window == self.window
            && f.session == self.session
            && f.revision == self.latest
            && MENUS
                .iter()
                .zip(&selected)
                .all(|(menu, value)| menu.options.iter().any(|(key, _)| key == value)))
        .then_some(Group {
            revision: f.revision,
            selected,
        })
    }

    /// A clear, replay or rejected frame revokes all three choices.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let group = if revision > self.latest {
            self.latest = revision;
            bytes.and_then(|data| self.decode(data))
        } else {
            None
        };
        let valid = group.is_some();
        eidos::batch(|| {
            self.active.set(valid.then_some(revision));
            self.groups.set(group.into_iter().collect());
        });
        valid
    }
}

impl Drop for Switcher {
    fn drop(&mut self) {
        self.active.set(None);
        self.groups.set(Vec::new());
    }
}
