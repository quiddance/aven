//! Inactive Set Profile submenu. The owner resolves positions and checks access.
use crate::{preferences::Object, profiles::valid_text};
use aven_desktop_identity::Id;
use eidos::{signal, style, MenuItem, Signal, Ui};
use serde::Deserialize;
use std::rc::Rc;

const NEW: &str = "New Profile…";

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    enabled: bool,
    profiles: Vec<String>,
    selected: usize,
}

impl Frame {
    fn valid_menu(&self) -> bool {
        if !self.enabled {
            return self.profiles.is_empty() && self.selected == 0;
        }
        let count = self.profiles.len();
        // Eidos menus.rs counts the separator and New Profile as records.
        // Include the menu revision, record count and five u32s per record.
        count <= 254
            && self.selected < count
            && self
                .profiles
                .iter()
                .all(|label| valid_text(label, 256) && !label.contains(['\u{2028}', '\u{2029}']))
            && 8 + 4
                + 20 * (count + 2)
                + NEW.len()
                + self.profiles.iter().map(String::len).sum::<usize>()
                <= 64 * 1024
    }

    fn items(&self) -> Vec<MenuItem<Option<usize>>> {
        if !self.enabled {
            return Vec::new();
        }
        let mut items: Vec<_> = self
            .profiles
            .iter()
            .enumerate()
            .map(|(index, label)| MenuItem::Action {
                key: Some(index),
                label: label.clone(),
                enabled: true,
                checked: Some(index == self.selected),
            })
            .collect();
        items.push(MenuItem::Separator);
        items.push(MenuItem::Action {
            key: None,
            label: NEW.into(),
            enabled: true,
            checked: None,
        });
        items
    }
}

pub struct SpaceProfile {
    session: Id,
    latest: u64,
    current: Signal<Option<Rc<Frame>>>,
}

impl SpaceProfile {
    pub fn mount(ui: &mut Ui, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        let session = Id::try_from(session.to_owned()).ok()?;
        let current = signal(None::<Rc<Frame>>);
        let pages = current.clone();
        let live = current.clone();
        let emit = Rc::new(emit);
        ui.for_each_keyed(
            move || pages.get().into_iter().collect(),
            |frame| frame.revision,
            move |ui, item| {
                let frame = item.get();
                let enabled = frame.enabled;
                let menu = frame.clone();
                let active = live.clone();
                let send = emit.clone();
                ui.menu_button(
                    "Set Profile",
                    move || menu.items(),
                    move |key| {
                        // The old native menu can respond before a batched refresh
                        // removes its button, even when the labels are identical.
                        if !enabled
                            || key == Some(frame.selected)
                            || !active.with(|page| {
                                page.as_ref().is_some_and(|page| Rc::ptr_eq(page, &frame))
                            })
                        {
                            return;
                        }
                        active.set(None);
                        let action = match key {
                            Some(index) => format!("assign|{index}"),
                            None => "new".into(),
                        };
                        send(
                            format!("1|{}|{}|{action}", frame.session.as_str(), frame.revision)
                                .as_bytes(),
                        );
                    },
                )
                .style(move || style! {enabled:enabled});
            },
        );
        Some(Self {
            session,
            latest: 0,
            current,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if revision <= self.latest {
            return false;
        }
        self.latest = revision;
        let next = bytes
            .filter(|data| data.len() <= 128 * 1024)
            .and_then(|data| serde_json::from_slice::<Object<Frame>>(data).ok())
            .map(|Object(frame)| frame)
            .filter(|frame| {
                frame.version == 1
                    && frame.session == self.session
                    && frame.revision == revision
                    && frame.valid_menu()
            });
        let accepted = next.is_some();
        self.current.set(next.map(Rc::new));
        accepted
    }
}

impl Drop for SpaceProfile {
    fn drop(&mut self) {
        self.current.set(None);
    }
}
