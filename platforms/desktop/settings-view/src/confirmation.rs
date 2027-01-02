//! Inactive Settings confirmations. Only the owner can perform an operation.
use crate::{preferences::Object, profiles::valid_text};
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, ButtonVariant, Justify, Overlay, Scope, Ui, Wrap};
use serde::Deserialize;
use std::{cell::Cell, rc::Rc};

/// Keep the native modal, controls and dismissal observer in one lifetime.
/// Dropping the scope withdraws the prompt without answering on the user's behalf.
fn destructive_dialog(
    ui: &mut Ui,
    title: String,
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
            Overlay::new(title.clone())
                .width(408.)
                .dismiss_on_outside(false),
            open.clone(),
            move |ui| {
                let title = title.clone();
                let heading = ui.text(move || title.clone());
                heading.accessibility_heading(1);
                heading.style(|| style! {font_size:18,font_weight:600});
                body(ui);
                ui.row(style! {gap:8,justify:Justify::End,wrap:Wrap::Wrap}, |ui| {
                    let cancel = visible.clone();
                    ui.button("Cancel", move || cancel.set(false))
                        .request_focus();
                    let prompt = visible.clone();
                    let answer = decision.clone();
                    ui.button(accept, move || {
                        // Dismissal may have won earlier in this dispatch batch.
                        if prompt.get() {
                            answer.set(true);
                            prompt.set(false);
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

enum Target {
    Profile,
    Provider,
    ShortcutReset,
}

fn confirmation(
    ui: &mut Ui,
    session: &str,
    bytes: &[u8],
    target: Target,
    emit: impl Fn(&[u8]) + 'static,
) -> Option<Scope> {
    if bytes.len() > 64 * 1024 {
        return None;
    }
    let Object(frame) = serde_json::from_slice::<Object<Frame>>(bytes).ok()?;
    if frame.version != 1 || frame.session.as_str() != session {
        return None;
    }
    let mac = match frame.style.as_str() {
        "mac" => true,
        "windows" => false,
        _ => return None,
    };
    let name = frame.name;
    let (title, accept, profile, message) = match target {
        Target::Profile => {
            let (profile, message) = if mac && name.is_empty() {
                (
                    None,
                    concat!(
                        "First remove its Spaces, tabs, Glance windows and archived tabs. ",
                        "Removing the profile deletes its local scripts. Site data stays on disk."
                    ),
                )
            } else if !mac && valid_text(&name, 4096) {
                (
                    Some(format!("Browsing profile: {name}")),
                    concat!(
                        "The profile must have no Spaces, tabs, Glance windows or archived tabs. ",
                        "Its site data will stay on disk."
                    ),
                )
            } else {
                return None;
            };
            (
                "Remove this profile from Aven?".into(),
                "Remove Profile",
                profile,
                message,
            )
        }
        Target::Provider => {
            if !valid_text(&name, 255) {
                return None;
            }
            let message = if mac {
                "Its saved search address will be removed from this profile’s command bar."
            } else {
                "Its saved search address will be removed from this profile's command bar."
            };
            (
                format!("Remove “{name}”?"),
                "Remove Provider",
                None,
                message,
            )
        }
        Target::ShortcutReset => {
            if !name.is_empty() {
                return None;
            }
            (
                "Reset all shortcuts?".into(),
                "Reset Shortcuts",
                None,
                "Your custom keyboard bindings will be replaced with Aven’s defaults.",
            )
        }
    };
    Some(destructive_dialog(
        ui,
        title,
        accept,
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
    ))
}

// Keep the target in the trusted mount API, never in the display frame.
macro_rules! prompt {
    ($name:ident, $target:ident) => {
        pub struct $name {
            _dialog: Scope,
        }

        impl $name {
            pub fn mount(
                ui: &mut Ui,
                session: &str,
                frame: &[u8],
                emit: impl Fn(&[u8]) + 'static,
            ) -> Option<Self> {
                Some(Self {
                    _dialog: confirmation(ui, session, frame, Target::$target, emit)?,
                })
            }
        }
    };
}

prompt!(ProfileRemoval, Profile);
prompt!(ProviderRemoval, Provider);
prompt!(ShortcutReset, ShortcutReset);
