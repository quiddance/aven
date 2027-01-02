//! Inactive Profiles header. Only the owner resolves positions into profiles.
use crate::preferences::{choices, Binding, Group};
use aven_desktop_identity::Id;
use eidos::{
    style, Align, ChoiceState, ColorScheme, Element, GridPlacement, GridTrack, Justify, MenuItem,
    Ui,
};
use serde::Deserialize;
use std::rc::Rc;

const TITLE: &str = "Browsing profile";

pub(super) fn valid_profile_labels(labels: &[String]) -> bool {
    (1..=256).contains(&labels.len())
        && labels.iter().all(|name| {
            name.len() <= 4096 && !name.trim().is_empty() && !name.contains(char::is_control)
        })
}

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
        Self::mount_inner(ui, window, session, 0., eidos::signal(None), emit)
    }

    pub(super) fn mount_inner(
        ui: &mut Ui,
        window: &str,
        session: &str,
        sidebar_width: f32,
        active: eidos::Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui, header, binding| render(ui, header, binding, sidebar_width),
        )
        .map(Self)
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
                    || !valid_profile_labels(&frame.profiles)
                    || frame.selected >= frame.profiles.len()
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

fn render(
    ui: &mut Ui,
    header: Header,
    binding: Binding,
    sidebar_width: f32,
) -> (Element, impl Fn() -> bool) {
    let Header {
        selection,
        spaces,
        can_remove,
    } = header;
    let mac = selection.mac;
    let picker = |ui: &mut Ui| {
        binding.picker_with_state(
            ui,
            "select",
            TITLE,
            (*selection.state).clone(),
            (!mac).then_some(160.),
        );
    };
    let menu = |ui: &mut Ui| manage(ui, binding.clone(), can_remove, selection.clone());
    let count = move || format!("Spaces using this profile: {spaces}");
    let row = if mac {
        ui.style(|| style! {padding_x:28});
        let scheme = ui.color_scheme();
        let card = ui.column(style! {}, |ui| {
            ui.row(
                style! {align:Align::Center,gap:12,justify:Justify::SpaceBetween},
                |ui| {
                    ui.row(
                        style! {align:Align::Center,gap:12,max_width:260,grow:1,shrink:1,min_width:0},
                        |ui| {
                            ui.decorative_text(|| TITLE.into()).style(|| style! {inset_free_text:true});
                            picker(ui);
                        },
                    );
                    menu(ui);
                },
            );
            ui.text(count).style(|| style! {secondary_text:true,font_size:10,inset_free_text:true});
        });
        card.style(move || {
            let primary = if scheme.get() == Some(ColorScheme::Dark) {
                0xffffff00
            } else {
                0
            };
            // SettingsGroup uses primary at 3.5% and 7.5% opacity.
            style! {padding_x:14,padding_y:12,gap:10,radius:12,
            background:primary | 9,border_width:1,border_color:primary | 19}
        });
        card
    } else {
        // The standalone collector already removes the Settings margins.
        // In the combined root only the fixed sidebar precedes this pane.
        let viewport = ui.viewport();
        let narrow = eidos::memo(move || viewport.get().width - sidebar_width < 480.);
        let caption = narrow.clone();
        let grid = ui.grid(style! {}, |ui| {
            ui.decorative_text(|| TITLE.into())
                .style(|| style! {font_size:14,font_weight:600});
            ui.row(
                style! {align:Align::Center,gap:12,justify:Justify::SpaceBetween},
                |ui| {
                    picker(ui);
                    menu(ui);
                },
            );
            ui.text(count).style(move || {
                let span = if caption.get() { 1 } else { 2 };
                style! {secondary_text:true,font_size:12,grid_column:GridPlacement::span(span)}
            });
        });
        grid.style(move || {
            let flexible = GridTrack::fraction(1.);
            // WinUI's empty second row still contributes its 8-unit spacing
            // above the StackPanel's own 8-unit gap in the wide layout.
            if narrow.get() {
                style! {gap_y:8,grid_columns:vec![flexible]}
            } else {
                style! {align:Align::Center,gap_x:12,gap_y:16,grid_columns:vec![GridTrack::default(),flexible]}
            }
        });
        grid
    };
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
