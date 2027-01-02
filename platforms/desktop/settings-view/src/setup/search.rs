//! The setup owner supplies the ordered catalog and resolves indices against its draft.
use super::disclosure;
use crate::preferences::{Binding, Group, Object};
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, Align, Signal, Ui};
use serde::Deserialize;
use std::{cell::RefCell, collections::HashSet, rc::Rc};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    engines: Vec<Object<Engine>>,
    selected: usize,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Engine {
    name: String,
    keyword: String,
}

#[derive(Clone, PartialEq)]
struct Search {
    mac: bool,
    labels: Vec<String>,
    selected: usize,
}

impl Search {
    fn decode(owner: &Group<Self>, frame: Frame) -> Option<Self> {
        if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
            return None;
        }
        let mac = match frame.style.as_str() {
            "mac" => true,
            "windows" => false,
            _ => return None,
        };
        if frame.selected >= frame.engines.len() {
            return None;
        }
        let mut names = HashSet::new();
        let mut keywords = HashSet::new();
        let mut labels = Vec::new();
        for Object(Engine { name, keyword }) in frame.engines {
            if name.trim().is_empty()
                || name.trim() != name
                || name.contains(char::is_control)
                || keyword.is_empty()
                || keyword.contains(char::is_whitespace)
                || keyword.contains(char::is_control)
                || !names.insert(name.to_lowercase())
                || !keywords.insert(keyword.to_lowercase())
            {
                return None;
            }
            let separator = if mac { "  " } else { "  ·  " };
            labels.push(format!("{name}{separator}{keyword}"));
        }
        Some(Self {
            mac,
            labels,
            selected: frame.selected,
        })
    }

    fn choices(self, ui: &mut Ui, binding: Binding) -> impl Fn() -> bool {
        let original = self.selected;
        let selected = signal(original);
        let active = binding.clone();
        ui.column(style! {}, |ui| {
            ui.radio_group(
                "Default search engine",
                self.labels.into_iter().enumerate(),
                selected.clone(),
            );
        })
        .style(move || style! {enabled:active.enabled()});
        let current = selected.clone();
        effect(move || {
            let index = selected.get();
            if index != original {
                untrack(|| binding.send("setupSearch", &index.to_string()));
            }
        });
        move || current.get() == original
    }
}

pub struct SetupSearch {
    group: Group<Search>,
    about: Rc<RefCell<Signal<bool>>>,
}

impl SetupSearch {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_active(ui, window, session, signal(None), emit)
    }

    pub(crate) fn mount_active(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: eidos::Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let about = Rc::new(RefCell::new(signal(false)));
        let state = about.clone();
        let group = Group::<Search>::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui, search, binding| {
                let mac = search.mac;
                let mut ready = None;
                let content = ui.column(style! {gap:if mac {22}else{16},align:Align::Stretch}, |ui| {
                    if !mac {
                        super::Page::Search.windows_heading(ui);
                        ui.text(|| concat!(
                            "Your choice applies to your starting profile. Some providers may ",
                            "be unavailable or managed by your organization."
                        ).into()).style(|| style! {font_size:16});
                    }
                    ready = Some(search.choices(ui, binding));
                    if mac {
                        ui.column(style! {gap:8}, |ui| disclosure(
                            ui, state.borrow().clone(), "Where this applies",
                            concat!(
                                "Applies to your current profile and profiles created during onboarding. ",
                                "Save and Continue saves search and blocking choices. ",
                                "Change them anytime in Settings."
                            ),
                        ));
                    }
                });
                (content, ready.expect("choice group builds synchronously"))
            },
        )?;
        Some(Self { group, about })
    }

    pub(super) fn mac(&self) -> Option<bool> {
        self.group.presented(|body| body.mac)
    }

    pub(super) fn ready(&self) -> impl Fn() -> bool + 'static {
        self.group.readiness()
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let expanded = untrack(|| self.about.borrow().get());
        let about = &self.about;
        let accepted = self.group.apply(revision, bytes, |owner, bytes| {
            let frame: Frame = serde_json::from_slice(bytes).ok()?;
            let search = Search::decode(owner, frame)?;
            about.replace(signal(search.mac && expanded));
            Some(search)
        });
        if !accepted {
            about.replace(signal(false));
        }
        accepted
    }
}
