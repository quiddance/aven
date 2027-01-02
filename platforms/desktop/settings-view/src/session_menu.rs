//! One native menu per authorized delivery. Refresh and drop retire tracking.
use crate::{preferences::Object, profiles::valid_text};
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, MenuItem, Orientation, Signal, Ui};
use serde::{de::DeserializeOwned, Deserialize};
use std::rc::Rc;

// Eidos menus.rs encodes a revision, record count and five u32s per record.
pub(super) fn valid_choices<'a>(
    labels: impl ExactSizeIterator<Item = &'a str>,
    fixed: Option<&str>,
    separator: bool,
) -> bool {
    let records = labels.len() + usize::from(fixed.is_some()) + usize::from(separator);
    if records > 256 {
        return false;
    }
    let mut bytes = 8 + 4 + 20 * records + fixed.map_or(0, str::len);
    for label in labels {
        if !valid_text(label, 256) || label.contains(['\u{2028}', '\u{2029}']) {
            return false;
        }
        bytes += label.len();
    }
    bytes <= 64 * 1024
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Space {
    pub name: String,
    pub enabled: bool,
}

pub(super) fn destinations(
    spaces: Vec<Object<Space>>,
    action: &str,
    checked: Option<usize>,
    new: Option<&str>,
) -> Option<Vec<MenuItem<Option<String>>>> {
    let names = spaces.iter().map(|Object(space)| space.name.as_str());
    if !valid_choices(names, new, new.is_some()) {
        return None;
    }
    let mut items = spaces
        .into_iter()
        .enumerate()
        .map(|(index, Object(space))| MenuItem::Action {
            key: Some(format!("{action}|{index}")),
            label: space.name,
            enabled: space.enabled,
            checked: (checked == Some(index)).then_some(true),
        })
        .collect();
    if let Some(label) = new {
        append_new(&mut items, label);
    }
    Some(items)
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
pub(super) struct Primary {
    pub title: String,
    pub enabled: bool,
    pub mac: bool,
    pub shortcut: Option<&'static str>,
}

impl Primary {
    // Eidos split_button enables both halves together. A disabled current
    // Space must leave the independently authorized menu usable.
    fn render(&self, ui: &mut Ui, open: impl Fn() + 'static, chooser: impl FnOnce(&mut Ui)) {
        let mac = self.mac;
        let enabled = self.enabled;
        let title = self.title.clone();
        ui.row(style! {align:Align::Center}, |ui| {
            let primary = ui.button_content(
                title.clone(),
                move || {
                    if enabled {
                        open();
                    }
                },
                |ui| {
                    ui.row(
                        style! {align:Align::Center,gap:6,min_width:0,shrink:1},
                        |ui| {
                            ui.decorative_text(move || title.clone()).style(move || {
                                style! {
                                    max_width:if mac{110}else{160},shrink:1,min_width:0,
                                    font_size:if mac{12}else{13},character_ellipsis:true
                                }
                            });
                            if let Some(shortcut) = self.shortcut {
                                ui.decorative_text(move || shortcut.into())
                                    .style(|| style! {secondary_text:true,font_size:12,shrink:0});
                            }
                        },
                    );
                },
            );
            primary.style(move || style! {
                enabled:enabled,align:Align::Center,height:if mac{30}else{28},shrink:1,min_width:0
            });
            if !mac {
                let tooltip = self.title.clone();
                primary.tooltip(move || tooltip.clone());
            }
            ui.separator(Orientation::Vertical)
                .style(|| style! {width:1,height:16,shrink:0});
            chooser(ui);
        });
    }
}

#[derive(PartialEq)]
pub(super) struct MenuFrame {
    pub version: u8,
    pub session: Id,
    pub revision: u64,
    pub primary: Option<Primary>,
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
                let active = live.clone();
                let send = emit.clone();
                let page = frame.clone();
                // Both buttons may respond before a batched update removes the old opening.
                let dispatch = move |action: &str| {
                    if active.with(|current| current.as_ref().is_some_and(|f| Rc::ptr_eq(f, &page)))
                    {
                        active.set(None);
                        send(
                            format!("1|{}|{}|{action}", page.session.as_str(), page.revision)
                                .as_bytes(),
                        );
                    }
                };
                let select = dispatch.clone();
                let menu = frame.clone();
                let chooser = move |ui: &mut Ui| {
                    ui.menu_button(
                        title,
                        move || menu.items.clone(),
                        move |key| {
                            if let Some(action) = key {
                                select(&action);
                            }
                        },
                    )
                    .style(move || style! {enabled:enabled});
                };
                if let Some(primary) = &frame.primary {
                    primary.render(ui, move || dispatch("primary"), chooser);
                } else {
                    chooser(ui);
                }
            },
        );
        Some(Self {
            session,
            latest: 0,
            current,
        })
    }

    pub fn clear(&self) {
        self.current.set(None);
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
        self.clear();
    }
}
