//! Inactive name editor. The owner holds the icon, draft and save tickets.
use crate::preferences::Object;
use aven_desktop_identity::Id;
use eidos::{
    batch, signal, style, untrack, ButtonVariant, Justify, Shortcut, ShortcutEditing, ShortcutKey,
    ShortcutModifiers, Signal, Ui,
};
use serde::Deserialize;
use std::rc::Rc;

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Style {
    Mac,
    Windows,
}

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Mode {
    Create,
    Edit,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    session: Id,
    revision: u64,
    style: Style,
    mode: Mode,
    name: String,
    failed: bool,
}

type Validate = dyn Fn(u64, &str) -> Option<u64>;
type Emit = dyn Fn(&[u8]);

#[derive(Clone, Copy, PartialEq)]
enum Target {
    Profile,
    NewSpace,
}

struct Owner {
    target: Target,
    session: Id,
    active: Signal<Option<u64>>,
    validate: Box<Validate>,
    emit: Box<Emit>,
}

impl Owner {
    fn send(&self, revision: u64, action: &str) {
        if self.active.get() == Some(revision) {
            self.active.set(None);
            (self.emit)(format!("1|{}|{revision}|{action}", self.session.as_str()).as_bytes());
        }
    }
}

pub struct ProfileEditor {
    owner: Rc<Owner>,
    latest: u64,
    frame: Signal<Option<Rc<Frame>>>,
}

impl ProfileEditor {
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(ui, session, Target::Profile, validate, emit)
    }

    /// A separate opening with an owner-selected regular profile and Space symbol.
    pub fn mount_new_space(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(ui, session, Target::NewSpace, validate, emit)
    }

    fn mount_for(
        ui: &mut Ui,
        session: &str,
        target: Target,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let owner = Rc::new(Owner {
            target,
            session: Id::try_from(session.to_owned()).ok()?,
            active: signal(None),
            validate: Box::new(validate),
            emit: Box::new(emit),
        });
        let frame = signal(None::<Rc<Frame>>);
        let pages = frame.clone();
        let weak = Rc::downgrade(&owner);
        ui.for_each_keyed_layout(
            eidos::Layout::Column,
            style! {grow:1,shrink:1,min_height:0},
            move || pages.get().into_iter().collect(),
            |frame| frame.revision,
            move |ui, item| {
                if let Some(owner) = weak.upgrade() {
                    let page = item.get();
                    untrack(|| render(ui, &page, owner));
                }
            },
        );
        Some(Self {
            owner,
            latest: 0,
            frame,
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if revision <= self.latest {
            return false;
        }
        self.latest = revision;
        let next = bytes
            .filter(|bytes| bytes.len() <= 64 * 1024)
            .and_then(|bytes| serde_json::from_slice::<Object<Frame>>(bytes).ok())
            .map(|Object(frame)| frame)
            .filter(|frame| {
                frame.version == 1
                    && frame.session == self.owner.session
                    && frame.revision == revision
                    && (self.owner.target == Target::Profile || frame.mode == Mode::Create)
                    && frame.name.len() <= 16384
                    && !frame.name.contains(char::is_control)
                    && (frame.style != Style::Windows || frame.name.encode_utf16().count() <= 4096)
            });
        let valid = next.is_some();
        batch(|| {
            self.owner.active.set(valid.then_some(revision));
            self.frame.set(next.map(Rc::new));
        });
        valid
    }
}

impl Drop for ProfileEditor {
    fn drop(&mut self) {
        batch(|| {
            self.owner.active.set(None);
            self.frame.set(None);
        });
    }
}

const INVALID: &str = "Enter a name. The optional icon can be a preset or one emoji.";
const FAILED: &str =
    "The profile changed or could not be saved. Cancel and reopen this dialog to try again.";

fn render(ui: &mut Ui, page: &Frame, owner: Rc<Owner>) {
    let revision = page.revision;
    let mac = page.style == Style::Mac;
    let space = owner.target == Target::NewSpace;
    let windows_profile = !mac && !space;
    let (title, primary) = match page.mode {
        Mode::Create if space => ("New Space", "Create"),
        Mode::Create => ("New Profile", "Create Profile"),
        Mode::Edit => ("Edit Profile", "Save"),
    };
    let live = owner.active.clone();
    let enabled = move || live.get() == Some(revision);
    ui.column(
        style! {padding:24,gap:20,max_width:460,max_height:if space && mac {620} else {540},grow:1,shrink:1,min_height:0},
        |ui| {
            ui.column(style! {gap:6}, |ui| {
                let heading = ui.text(move || title.into());
                heading.accessibility_heading(1);
                heading.style(|| style! {font_size:22,font_weight:600});
                if mac {
                    let subtitle = if space {
                        "A place for your tabs, pins, and folders."
                    } else {
                        "Keep sign-ins, history, and extensions separate."
                    };
                    ui.text(move || subtitle.into())
                        .style(|| style! {secondary_text:true,font_size:13});
                }
            });
            let text = signal(page.name.clone());
            let feedback = signal("");
            let status = feedback.clone();
            let approval = signal(None);
            let ticket = approval.clone();
            let active = enabled.clone();
            let validator = owner.clone();
            let check = move |name: String| {
                if active() {
                    // Revoke before owner validation, even inside a dispatch batch.
                    ticket.set(None);
                    let token = (validator.validate)(revision, &name).filter(|t| *t != 0);
                    if active() {
                        if windows_profile {
                            status.set(if token.is_some() { "" } else { INVALID });
                        }
                        ticket.set(token.map(|t| (name, t)));
                    }
                }
            };
            check(page.name.clone());
            if page.failed {
                feedback.set(match (owner.target, mac) {
                    (Target::Profile, true) => "The profile could not be saved. Try again.",
                    (Target::Profile, false) => FAILED,
                    (Target::NewSpace, true) => "The Space was not created. Check the profile and VPN connection, then try again.",
                    (Target::NewSpace, false) => "The change was not applied. Please try again.",
                });
            }
            let current = enabled.clone();
            let input = text.clone();
            // The live signal follows preedit, the ticket only follows committed edits.
            let ready = move || {
                approval.with(|result| {
                    let (name, token) = result.as_ref()?;
                    (current() && text.with(|value| value == name)).then_some(*token)
                })
            };
            let token = ready.clone();
            let sender = owner.clone();
            let saving = feedback.clone();
            let save = move || {
                if let Some(ticket) = token() {
                    if windows_profile {
                        saving.set("Saving changes…");
                    }
                    sender.send(revision, &format!("save|{ticket}"));
                }
            };
            ui.scroll(style! {grow:1,shrink:1,min_height:0}, |ui| {
                ui.column(style! {gap:6}, |ui| {
                    if mac || !space {
                        ui.decorative_text(|| "Name".into())
                            .style(move || style! {secondary_text:mac});
                    }
                    let field = ui.input(if windows_profile { "Profile name" } else { "Name" }, input);
                    let active = enabled.clone();
                    field.style(move || style! {enabled:active(),min_width:0});
                    field.on_committed_edit(check);
                    field.on_submit(save.clone());
                    field.request_focus();
                    let visible = feedback.clone();
                    let message = ui.text(move || feedback.get().into());
                    message.visible(move || !visible.get().is_empty());
                    if mac {
                        message.style(|| style! {error_text:true});
                    } else {
                        message.windows_live_polite();
                    }
                });
            });
            let cancel = move || owner.send(revision, "cancel");
            let active = enabled.clone();
            ui.shortcut(
                move || Shortcut {
                    key: ShortcutKey::Escape,
                    modifiers: ShortcutModifiers::None,
                    label: "Cancel".into(),
                    enabled: active(),
                    editing: ShortcutEditing::AllowInTextInput,
                },
                cancel.clone(),
            );
            ui.row(style! {justify:Justify::End,gap:8}, |ui| {
                ui.button("Cancel", cancel)
                    .style(move || style! {enabled:enabled()});
                ui.button(primary, save).style(move || {
                    style! {
                        button_variant:ButtonVariant::Prominent,enabled:ready().is_some()
                    }
                });
            });
        },
    );
}
