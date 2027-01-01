//! Inactive Settings confirmations. Only the owner can perform an operation.
use crate::preferences::Object;
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, ButtonVariant, Justify, Overlay, Scope, Ui, Wrap};
use serde::Deserialize;
use std::{cell::Cell, rc::Rc};

/// Keep the native modal, controls and dismissal observer in one lifetime.
/// Dropping the scope withdraws the prompt without answering on the user's behalf.
fn destructive_dialog(
    ui: &mut Ui,
    title: &'static str,
    accept: &'static str,
    body: impl Fn(&mut Ui) + 'static,
    reply: impl FnOnce(bool) + 'static,
) -> Scope {
    let scope = Scope::new();
    scope.run(|| {
        let open = signal(true);
        let confirmed = Rc::new(Cell::new(false));
        let visible = open.clone();
        let decision = confirmed.clone();
        ui.dialog(
            Overlay::new(title).width(408.).dismiss_on_outside(false),
            open.clone(),
            move |ui| {
                let heading = ui.text(move || title.into());
                heading.accessibility_heading(1);
                heading.style(|| style! {font_size:18,font_weight:600});
                body(ui);
                ui.row(style! {gap:8,justify:Justify::End,wrap:Wrap::Wrap}, |ui| {
                    let cancel = visible.clone();
                    ui.button("Cancel", move || cancel.set(false))
                        .request_focus();
                    let remove = visible.clone();
                    let answer = decision.clone();
                    ui.button(accept, move || {
                        // Dismissal may have won earlier in this dispatch batch.
                        if remove.get() {
                            answer.set(true);
                            remove.set(false);
                        }
                    })
                    .style(|| style! {button_variant:ButtonVariant::Destructive});
                });
            },
        );
        // Native dismissal and Cancel both close without setting confirmed.
        let mut reply = Some(reply);
        effect(move || {
            if !open.get() {
                if let Some(send) = reply.take() {
                    untrack(|| send(confirmed.get()));
                }
            }
        });
    });
    scope
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    style: String,
    name: String,
}

pub struct ProfileRemoval {
    _dialog: Scope,
}

impl ProfileRemoval {
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        frame: &[u8],
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        if frame.len() > 64 * 1024 {
            return None;
        }
        let Object(frame) = serde_json::from_slice::<Object<Frame>>(frame).ok()?;
        if frame.version != 1 || frame.session.as_str() != session {
            return None;
        }
        let name = frame.name;
        let (profile, message) = match frame.style.as_str() {
            "mac" if name.is_empty() => (
                None,
                concat!(
                    "First remove its Spaces, tabs, Glance windows and archived tabs. ",
                    "Removing the profile deletes its local scripts. Site data stays on disk."
                ),
            ),
            "windows"
                if name.len() <= 4096
                    && !name.trim().is_empty()
                    && !name.contains(char::is_control) =>
            {
                (
                    Some(format!("Browsing profile: {name}")),
                    concat!(
                        "The profile must have no Spaces, tabs, Glance windows or archived tabs. ",
                        "Its site data will stay on disk."
                    ),
                )
            }
            _ => return None,
        };
        let dialog = destructive_dialog(
            ui,
            "Remove this profile from Aven?",
            "Remove Profile",
            move |ui| {
                if let Some(label) = profile.clone() {
                    ui.text(move || label.clone());
                }
                ui.text(move || message.into())
                    .style(|| style! {font_size:13,secondary_text:true});
            },
            move |confirmed| {
                let action = if confirmed { "confirm" } else { "cancel" };
                emit(format!("1|{}|{action}", frame.session.as_str()).as_bytes());
            },
        );
        Some(Self { _dialog: dialog })
    }
}
