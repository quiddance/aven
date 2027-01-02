//! One native menu per authorized delivery. Refresh and drop retire tracking.
use aven_desktop_identity::Id;
use aven_menu_view::Object;
use eidos::{signal, style, Align, MenuItem, Orientation, Signal, Ui};
use serde::de::DeserializeOwned;
use std::rc::Rc;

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
