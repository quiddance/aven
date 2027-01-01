//! Inactive Profiles header. Only the owner resolves positions into profiles.
use crate::preferences::{choices, Binding, Group};
use aven_desktop_identity::Id;
use eidos::{style, Align, ChoiceState, Element, Justify, MenuItem, Ui, Wrap};
use serde::Deserialize;
use std::rc::Rc;

const TITLE: &str = "Browsing profile";

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    profiles: Vec<String>,
    selected: usize,
    spaces: u32,
    can_remove: bool,
}

// One live choice per delivery. A body action can run before the picker
// observer flushes, so both groups must read the very same selected key.
#[derive(Clone)]
pub(super) struct Selection {
    pub mac: bool,
    state: Rc<eidos::Signal<ChoiceState>>,
    initial: String,
}

impl PartialEq for Selection {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.state, &other.state)
    }
}

impl Selection {
    pub fn unchanged(&self) -> bool {
        self.state
            .with(|s| s.selected.as_ref() == Some(&self.initial))
    }
}

#[derive(Clone, PartialEq)]
struct Header {
    selection: Selection,
    spaces: u32,
    can_remove: bool,
}

pub struct ProfilePicker(Group<Header>);

impl ProfilePicker {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_inner(ui, window, session, eidos::signal(None), emit)
    }

    pub(super) fn mount_inner(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: eidos::Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount_with_target(ui, window, session, active, emit, render).map(Self)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.apply_header(revision, bytes).is_some()
    }

    pub(super) fn apply_header(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
    ) -> Option<Selection> {
        let mut selected = None;
        self.0
            .apply_bounded(revision, bytes, 64 * 1024, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(frame.version, frame.window, frame.session, frame.revision)
                    || frame.profiles.len() > 256
                    || frame.selected >= frame.profiles.len()
                    || frame.profiles.iter().any(|name| {
                        name.len() > 4096
                            || name.trim().is_empty()
                            || name.contains(char::is_control)
                    })
                {
                    return None;
                }
                let mac = match frame.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                let profiles = choices(&frame.profiles, None, frame.selected);
                profiles.validate().ok()?;
                let selection = Selection {
                    mac,
                    initial: profiles.selected.clone()?,
                    state: Rc::new(eidos::signal(profiles)),
                };
                selected = Some(selection.clone());
                Some(Header {
                    selection,
                    spaces: frame.spaces,
                    can_remove: frame.can_remove,
                })
            });
        selected
    }
}

fn render(ui: &mut Ui, header: Header, binding: Binding) -> (Element, impl Fn() -> bool) {
    let Header {
        selection,
        spaces,
        can_remove,
    } = header;
    let mac = selection.mac;
    let picker = |ui: &mut Ui| {
        binding.picker_with_state(ui, "select", TITLE, (*selection.state).clone(), None);
    };
    let menu = |ui: &mut Ui| manage(ui, binding.clone(), can_remove, selection.clone());
    // Mac groups the caption and picker. Windows keeps the picker and menu
    // together when the caption wraps above them.
    let row = if mac {
        ui.row(
            style! {align:Align::Center,gap:12,justify:Justify::SpaceBetween},
            |ui| {
                ui.row(
                    style! {align:Align::Center,gap:12,max_width:260,grow:1,shrink:1,min_width:0},
                    |ui| {
                        ui.decorative_text(|| TITLE.into());
                        picker(ui);
                    },
                );
                menu(ui);
            },
        )
    } else {
        ui.row(
            style! {align:Align::Center,gap_x:12,gap_y:8,wrap:Wrap::Wrap},
            |ui| {
                ui.decorative_text(|| TITLE.into())
                    .style(|| style! {font_weight:600});
                ui.row(
                    style! {grow:1,shrink:1,width:340,min_width:0,align:Align::Center,gap:12},
                    |ui| {
                        picker(ui);
                        menu(ui);
                    },
                );
            },
        )
    };
    ui.text(move || format!("Spaces using this profile: {spaces}"))
        .style(|| style! {secondary_text:true,font_size:12});
    (row, move || selection.unchanged())
}

fn manage(ui: &mut Ui, binding: Binding, can_remove: bool, selection: Selection) {
    // A choice event can precede its observer in the same batch. Recheck
    // the actual selected index before accepting a tracked menu action.
    let active = binding.clone();
    let enabled = move || active.enabled() && selection.unchanged();
    let available = enabled.clone();
    let allowed = enabled.clone();
    ui.menu_button(
        "Manage Profiles",
        move || {
            let live = available();
            let item = |key, label: &str, enabled| MenuItem::Action {
                key,
                label: label.into(),
                enabled,
                checked: None,
            };
            vec![
                item("new", "New Profile…", live),
                item("edit", "Edit Profile…", live),
                MenuItem::Separator,
                item("remove", "Remove Profile…", live && can_remove),
            ]
        },
        move |key| {
            if allowed() && (key != "remove" || can_remove) {
                binding.send("manage", key);
            }
        },
    )
    .style(move || style! {enabled:enabled(),shrink:0});
}
