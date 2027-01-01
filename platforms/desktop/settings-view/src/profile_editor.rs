//! Inactive name editor. The owner holds the icon, draft and save tickets.
use crate::preferences::{choices, Object};
use crate::profile_picker::valid_profile_labels;
use aven_desktop_identity::Id;
use eidos::{
    batch, effect, signal, style, untrack, ButtonVariant, ChoiceState, Justify, Shortcut,
    ShortcutEditing, ShortcutKey, ShortcutModifiers, Signal, Ui,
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
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Profiles {
    labels: Vec<String>,
    selected: usize,
    new_name: String,
}

fn profiles<'de, D: serde::Deserializer<'de>>(data: D) -> Result<Option<Profiles>, D::Error> {
    Object::deserialize(data).map(|Object(value)| Some(value))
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
    #[serde(default, deserialize_with = "profiles")]
    profiles: Option<Profiles>,
}

impl Frame {
    fn valid(&self, target: Target) -> bool {
        let bounded = |name: &str| {
            name.len() <= 16384
                && !name.contains(char::is_control)
                && (self.style != Style::Windows || name.encode_utf16().count() <= 4096)
        };
        bounded(&self.name)
            && match (target, &self.profiles) {
                (Target::Profile, None) => true,
                (Target::NewSpace, Some(p)) => {
                    self.mode == Mode::Create
                        && valid_profile_labels(&p.labels)
                        && p.selected <= p.labels.len()
                        && bounded(&p.new_name)
                }
                _ => false,
            }
    }
}

type Validate = dyn Fn(u64, &str, usize, &str) -> Option<u64>;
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
        Self::mount_for(
            ui,
            session,
            Target::Profile,
            move |rev, name, _, _| validate(rev, name),
            emit,
        )
    }

    /// A separate opening with regular profile choices and an owner-selected symbol.
    pub fn mount_new_space(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str, usize, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(ui, session, Target::NewSpace, validate, emit)
    }

    fn mount_for(
        ui: &mut Ui,
        session: &str,
        target: Target,
        validate: impl Fn(u64, &str, usize, &str) -> Option<u64> + 'static,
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
                    && frame.valid(self.owner.target)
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

#[derive(Clone, PartialEq)]
struct Draft {
    names: [String; 2],
    selected: usize,
}

struct Form {
    owner: Rc<Owner>,
    revision: u64,
    windows_profile: bool,
    menu: Option<Signal<ChoiceState>>,
    text: [Signal<String>; 2],
    committed: Signal<Draft>,
    ticket: Signal<Option<u64>>,
    feedback: Signal<&'static str>,
}

impl Form {
    fn new(page: &Frame, owner: Rc<Owner>) -> Rc<Self> {
        let mut draft = Draft {
            names: [page.name.clone(), String::new()],
            selected: 0,
        };
        let menu = page.profiles.as_ref().map(|profiles| {
            draft.selected = profiles.selected;
            draft.names[1] = profiles.new_name.clone();
            let mut labels = profiles.labels.clone();
            labels.push("New Profile…".into());
            signal(choices(&labels, None, draft.selected))
        });
        let form = Rc::new(Self {
            windows_profile: page.style == Style::Windows && owner.target == Target::Profile,
            owner,
            revision: page.revision,
            menu,
            text: draft.names.clone().map(signal),
            committed: signal(draft.clone()),
            ticket: signal(None),
            feedback: signal(""),
        });
        form.validate(draft);
        form
    }

    fn active(&self) -> bool {
        self.owner.active.get() == Some(self.revision)
    }

    fn selection(&self) -> Option<usize> {
        match &self.menu {
            None => Some(0),
            Some(menu) => menu.with(|s| s.selected.as_deref()?.parse().ok()),
        }
    }

    fn validate(&self, draft: Draft) {
        if !self.active() {
            return;
        }
        // Revoke synchronously before a queued submit in the same dispatch.
        self.ticket.set(None);
        self.committed.set(draft.clone());
        let token = (self.owner.validate)(
            self.revision,
            &draft.names[0],
            draft.selected,
            &draft.names[1],
        )
        .filter(|t| *t != 0);
        if self.active() {
            if self.windows_profile {
                self.feedback
                    .set(if token.is_some() { "" } else { INVALID });
            }
            self.ticket.set(token);
        }
    }

    fn inline(&self) -> bool {
        self.menu
            .as_ref()
            .is_some_and(|menu| self.selection() == Some(menu.with(|state| state.items.len() - 1)))
    }

    // Choice effects can run after edits and Return in the same batch. Sample
    // the live selection on each path and validate the resulting tuple once.
    fn sync(&self, change: Option<(usize, String)>) {
        let Some(selected) = self.selection() else {
            return;
        };
        untrack(|| {
            if !self.active() {
                return;
            }
            let mut draft = self.committed.get();
            let switched = selected != draft.selected;
            // A queued inline edit can update its live signal after switching
            // away. Keep the hidden draft at the last committed value.
            match change {
                Some((1, _)) if !self.inline() => {
                    self.text[1].set(draft.names[1].clone());
                    if !switched {
                        return;
                    }
                }
                Some((field, value)) => draft.names[field] = value,
                None if !switched => return,
                None => {}
            }
            draft.selected = selected;
            self.validate(draft);
        });
    }

    fn ready(&self) -> Option<u64> {
        let token = self.ticket.get()?;
        // Live signals include preedit. Only committed values acquire tickets.
        self.committed.with(|draft| {
            (self.active()
                && self.selection() == Some(draft.selected)
                && self.text[0].with(|value| value == &draft.names[0])
                && (!self.inline() || self.text[1].with(|value| value == &draft.names[1])))
            .then_some(token)
        })
    }

    fn save(&self) {
        self.sync(None);
        if let Some(ticket) = self.ready() {
            if self.windows_profile {
                self.feedback.set("Saving changes…");
            }
            self.owner.send(self.revision, &format!("save|{ticket}"));
        }
    }

    fn field(self: &Rc<Self>, ui: &mut Ui, index: usize) {
        let label = if index == 1 || self.windows_profile {
            "Profile name"
        } else {
            "Name"
        };
        let field = ui.input(label, self.text[index].clone());
        let live = self.clone();
        field.style(move || style! {enabled:live.active(),min_width:0});
        let edits = self.clone();
        field.on_committed_edit(move |value| edits.sync(Some((index, value))));
        let form = self.clone();
        field.on_submit(move || {
            if index == 0 || form.inline() {
                form.save();
            }
        });
        if index == 0 {
            field.request_focus();
        }
    }

    fn profiles(self: &Rc<Self>, ui: &mut Ui, mac: bool) {
        let Some(menu) = &self.menu else {
            return;
        };
        let live = self.clone();
        ui.decorative_text(|| "Profile".into())
            .style(move || style! {secondary_text:mac});
        ui.choice("Profile", menu.clone())
            .style(move || style! {min_width:0,enabled:live.active()});
        let edits = self.clone();
        effect(move || edits.sync(None));
        let selected = self.clone();
        let form = self.clone();
        ui.show_when(
            move || selected.inline(),
            move |ui| {
                ui.style(|| style! {gap:6});
                ui.decorative_text(|| "Profile name".into())
                    .style(move || style! {secondary_text:mac});
                form.text[1].set(form.committed.with(|draft| draft.names[1].clone()));
                form.field(ui, 1);
                if mac {
                    ui.text(|| "Created together with this Space.".into())
                        .style(|| style! {secondary_text:true,font_size:12});
                }
            },
        );
    }
}

fn render(ui: &mut Ui, page: &Frame, owner: Rc<Owner>) {
    let revision = page.revision;
    let mac = page.style == Style::Mac;
    let space = owner.target == Target::NewSpace;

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
            let form = Form::new(page, owner.clone());
            let feedback = form.feedback.clone();
            if page.failed {
                feedback.set(match (owner.target, mac) {
                    (Target::Profile, true) => "The profile could not be saved. Try again.",
                    (Target::Profile, false) => FAILED,
                    (Target::NewSpace, true) => "The Space was not created. Check the profile and VPN connection, then try again.",
                    (Target::NewSpace, false) => "The change was not applied. Please try again.",
                });
            }
            ui.scroll(style! {grow:1,shrink:1,min_height:0}, |ui| {
                ui.column(style! {gap:6}, |ui| {
                    if mac || !space {
                        ui.decorative_text(|| "Name".into())
                            .style(move || style! {secondary_text:mac});
                    }
                    form.field(ui, 0);
                    form.profiles(ui, mac);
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
                let saver = form.clone();
                ui.button(primary, move || saver.save()).style(move || {
                    style! {
                        button_variant:ButtonVariant::Prominent,enabled:form.ready().is_some()
                    }
                });
            });
        },
    );
}
