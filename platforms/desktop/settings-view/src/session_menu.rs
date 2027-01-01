//! One native menu per authorized delivery. Refresh and drop retire tracking.
use crate::{preferences::Object, profiles::valid_text};
use aven_desktop_identity::Id;
use eidos::{signal, style, MenuItem, Signal, Ui};
use serde::de::DeserializeOwned;
use std::rc::Rc;

// Eidos menus.rs encodes a revision, record count and five u32s per record.
// Each list includes one fixed action and may separate it from the choices.
pub(super) fn valid_choices<'a>(
    labels: impl ExactSizeIterator<Item = &'a str>,
    fixed: &str,
    separator: bool,
) -> bool {
    let records = labels.len() + 1 + usize::from(separator);
    if records > 256 {
        return false;
    }
    let mut bytes = 8 + 4 + 20 * records + fixed.len();
    for label in labels {
        if !valid_text(label, 256) || label.contains(['\u{2028}', '\u{2029}']) {
            return false;
        }
        bytes += label.len();
    }
    bytes <= 64 * 1024
}

pub(super) fn append_new(items: &mut Vec<MenuItem<Option<String>>>, label: &str) {
    items.push(MenuItem::Separator);
    items.push(MenuItem::Action {
        key: Some("new".into()),
        label: label.into(),
        enabled: true,
        checked: None,
    });
}

#[derive(PartialEq)]
pub(super) struct MenuFrame {
    pub version: u8,
    pub session: Id,
    pub revision: u64,
    // Keys are owner request suffixes. A checked no-op has no request.
    pub items: Vec<MenuItem<Option<String>>>,
}

pub(super) struct SessionMenu {
    session: Id,
    latest: u64,
    current: Signal<Option<Rc<MenuFrame>>>,
}

impl SessionMenu {
    pub fn mount(
        ui: &mut Ui,
        title: &'static str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let session = Id::try_from(session.to_owned()).ok()?;
        let current = signal(None::<Rc<MenuFrame>>);
        let pages = current.clone();
        let live = current.clone();
        let emit = Rc::new(emit);
        ui.for_each_keyed(
            move || pages.get().into_iter().collect(),
            |frame| frame.revision,
            move |ui, item| {
                let frame = item.get();
                let enabled = !frame.items.is_empty();
                let menu = frame.clone();
                let active = live.clone();
                let send = emit.clone();
                ui.menu_button(
                    title,
                    move || menu.items.clone(),
                    move |key| {
                        // The old native menu can respond before a batched refresh
                        // removes its button, even when the labels are identical.
                        let Some(action) = key else {
                            return;
                        };
                        if !active
                            .with(|page| page.as_ref().is_some_and(|page| Rc::ptr_eq(page, &frame)))
                        {
                            return;
                        }
                        active.set(None);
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

    pub fn apply<T: DeserializeOwned>(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        limit: usize,
        project: impl FnOnce(T) -> Option<MenuFrame>,
    ) -> bool {
        if revision <= self.latest {
            return false;
        }
        self.latest = revision;
        let next = bytes
            .filter(|data| data.len() <= limit)
            .and_then(|data| serde_json::from_slice::<Object<T>>(data).ok())
            .and_then(|Object(frame)| project(frame))
            .filter(|frame| {
                frame.version == 1 && frame.session == self.session && frame.revision == revision
            });
        let accepted = next.is_some();
        self.current.set(next.map(Rc::new));
        accepted
    }
}

impl Drop for SessionMenu {
    fn drop(&mut self) {
        self.current.set(None);
    }
}
