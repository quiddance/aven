//! Inactive text editor. The owner holds the target, draft and save tickets.
use crate::preferences::{choices, Object};
use crate::profile_picker::valid_profile_labels;
use crate::space_presets::PRESETS;
mod preset_grid;
mod tab_icon;
use aven_desktop_identity::Id;
use eidos::{
    batch, effect, on_cleanup, signal, style, untrack, ButtonVariant, ChoiceState, Justify, Memo,
    Signal, SubmitModifiers, Ui,
};
use serde::Deserialize;
use std::{cell::RefCell, rc::Rc};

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

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Icons {
    selected: i32,
    #[serde(default, deserialize_with = "emoji_text")]
    emoji: Option<String>,
}

// Omission belongs to the preset-only contract. Null is never a text field.
fn emoji_text<'de, D: serde::Deserializer<'de>>(data: D) -> Result<Option<String>, D::Error> {
    String::deserialize(data).map(Some)
}

fn object<'de, D: serde::Deserializer<'de>, T: Deserialize<'de>>(
    data: D,
) -> Result<Option<T>, D::Error> {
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
    #[serde(default, deserialize_with = "object")]
    profiles: Option<Profiles>,
    #[serde(default, deserialize_with = "object")]
    icons: Option<Icons>,
}

const RESET_PROFILE: i32 = -2;
const CIRCLE: i32 = 0;

impl Frame {
    fn valid(&self, owner: &Owner) -> bool {
        match (&self.icons, &owner.has_template) {
            (None, None) => {}
            (Some(icons), Some(check)) => {
                if icons.emoji.is_some() != owner.normalize.is_some() {
                    return false;
                }
                if let (Some(text), Some(normalize)) = (&icons.emoji, &owner.normalize) {
                    if text.contains(char::is_control)
                        || text.len() > 16384
                        || (self.style == Style::Windows
                            && (text.len() > 128 || text.encode_utf16().count() > 64))
                        || (!text.is_empty() && icons.selected != -1)
                        || (self.style == Style::Mac
                            && icons.selected == -1
                            && (text.is_empty() || normalize(text) != *text))
                    {
                        return false;
                    }
                }
                let space = owner.target == Target::NewSpace;
                let minimum = if space {
                    0
                } else if self.style == Style::Mac {
                    -1
                } else {
                    RESET_PROFILE
                };
                if !(minimum..PRESETS.len() as i32).contains(&icons.selected) {
                    return false;
                }
                if self.style == Style::Mac
                    && (!PRESETS.iter().all(|(key, _, _)| check(key))
                        || (space && !preset_grid::CHEVRONS.iter().all(|key| check(key))))
                {
                    return false;
                }
            }
            _ => return false,
        }
        let bounded = |name: &str| {
            name.len() <= 16384
                && !name.contains(char::is_control)
                && (self.style != Style::Windows || name.encode_utf16().count() <= 4096)
        };
        bounded(&self.name)
            && match (owner.target, &self.profiles) {
                (Target::Profile, None) => true,
                (Target::PinnedUrl, None) => {
                    self.mode == Mode::Edit && (!self.failed || self.style == Style::Windows)
                }
                (Target::NewFolder | Target::AssignedProfile, None) => {
                    // The Mac sheet closes after submission. Only Windows retries.
                    self.mode == Mode::Create && (!self.failed || self.style == Style::Windows)
                }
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

type Normalize = dyn Fn(&str) -> String;
type Validate = dyn Fn(u64, &Draft) -> Option<u64>;
type HasTemplate = dyn Fn(&str) -> bool;
type Emit = dyn Fn(&[u8]);

#[derive(Clone, Copy, PartialEq)]
enum Target {
    Profile,
    NewSpace,
    NewFolder,
    AssignedProfile,
    PinnedUrl,
    TabIcon,
}

struct Owner {
    target: Target,
    session: Id,
    active: Signal<Option<u64>>,
    has_template: Option<Box<HasTemplate>>,
    normalize: Option<Box<Normalize>>,
    validate: Box<Validate>,
    emit: Box<Emit>,
    retry: RefCell<Option<Icons>>,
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

/// Read-only rendering for the isolated preset collector. The Apple host must
/// preflight and retain every preset template before transferring this root.
pub fn mount_preset_preview(ui: &mut Ui, mac: bool, selected: usize) {
    assert!(selected < PRESETS.len());
    preset_grid::render(
        ui,
        mac,
        None,
        None,
        move || selected as i32,
        || true,
        |_| {},
    );
}

impl ProfileEditor {
    pub fn mount(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_name(ui, session, Target::Profile, validate, emit)
    }

    /// Only opt in with the current host registry. Mac frames require all
    /// preset images to remain registered for the lifetime of the editor.
    pub fn mount_with_icons(
        ui: &mut Ui,
        session: &str,
        has_template: impl Fn(&str) -> bool + 'static,
        validate: impl Fn(u64, &str, i32) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(
            ui,
            session,
            Target::Profile,
            Some(Box::new(has_template)),
            None,
            move |rev, draft| validate(rev, &draft.fields[0], draft.preset),
            emit,
        )
    }

    /// Profile presets plus the host-normalized committed emoji field.
    pub fn mount_with_emoji(
        ui: &mut Ui,
        session: &str,
        has_template: impl Fn(&str) -> bool + 'static,
        normalize: impl Fn(&str) -> String + 'static,
        validate: impl Fn(u64, &str, i32, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(
            ui,
            session,
            Target::Profile,
            Some(Box::new(has_template)),
            Some(Box::new(normalize)),
            move |rev, draft| validate(rev, &draft.fields[0], draft.preset, &draft.fields[1]),
            emit,
        )
    }

    /// Tab icons have no name field. The owner supplies committed text
    /// normalization and a one-use save ticket for the whole icon draft.
    pub fn mount_tab_icon(
        ui: &mut Ui,
        session: &str,
        normalize: impl Fn(&str) -> String + 'static,
        validate: impl Fn(u64, i32, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let (editor, attach) = Self::prepare_tab_icon(session, normalize, validate, emit)?;
        attach(ui);
        Some(editor)
    }

    /// A window can validate the opening synchronously before Eidos attaches
    /// its keyed child at the end of the current snapshot batch.
    pub fn prepare_tab_icon(
        session: &str,
        normalize: impl Fn(&str) -> String + 'static,
        validate: impl Fn(u64, i32, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<(Self, impl FnOnce(&mut Ui))> {
        Self::prepare_for(
            session,
            Target::TabIcon,
            None,
            Some(Box::new(normalize)),
            move |rev, draft| validate(rev, draft.preset, &draft.fields[1]),
            emit,
        )
    }

    pub fn mount_new_folder(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_name(ui, session, Target::NewFolder, validate, emit)
    }

    /// New Profile from Set Profile on an existing Space.
    pub fn mount_assigned_profile(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_name(ui, session, Target::AssignedProfile, validate, emit)
    }

    /// Edit the saved address of the pin bound to this opening.
    pub fn mount_pinned_url(
        ui: &mut Ui,
        session: &str,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_name(ui, session, Target::PinnedUrl, validate, emit)
    }

    fn mount_name(
        ui: &mut Ui,
        session: &str,
        target: Target,
        validate: impl Fn(u64, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(
            ui,
            session,
            target,
            None,
            None,
            move |rev, draft| validate(rev, &draft.fields[0]),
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
        Self::mount_for(
            ui,
            session,
            Target::NewSpace,
            None,
            None,
            move |rev, draft| validate(rev, &draft.fields[0], draft.selected, &draft.fields[1]),
            emit,
        )
    }

    /// Regular New Space with the existing profile picker and a Space preset.
    pub fn mount_new_space_with_icons(
        ui: &mut Ui,
        session: &str,
        has_template: impl Fn(&str) -> bool + 'static,
        validate: impl Fn(u64, &str, usize, &str, i32) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_for(
            ui,
            session,
            Target::NewSpace,
            Some(Box::new(has_template)),
            None,
            move |rev, draft| {
                validate(
                    rev,
                    &draft.fields[0],
                    draft.selected,
                    &draft.fields[1],
                    draft.preset,
                )
            },
            emit,
        )
    }

    fn mount_for(
        ui: &mut Ui,
        session: &str,
        target: Target,
        has_template: Option<Box<HasTemplate>>,
        normalize: Option<Box<Normalize>>,
        validate: impl Fn(u64, &Draft) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let (editor, attach) =
            Self::prepare_for(session, target, has_template, normalize, validate, emit)?;
        attach(ui);
        Some(editor)
    }

    fn prepare_for(
        session: &str,
        target: Target,
        has_template: Option<Box<HasTemplate>>,
        normalize: Option<Box<Normalize>>,
        validate: impl Fn(u64, &Draft) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<(Self, impl FnOnce(&mut Ui))> {
        let owner = Rc::new(Owner {
            target,
            session: Id::try_from(session.to_owned()).ok()?,
            active: signal(None),
            has_template,
            normalize,
            validate: Box::new(validate),
            emit: Box::new(emit),
            retry: RefCell::new(None),
        });
        let frame = signal(None::<Rc<Frame>>);
        let pages = frame.clone();
        let weak = Rc::downgrade(&owner);
        let attach = move |ui: &mut Ui| {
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
        };
        Some((
            Self {
                owner,
                latest: 0,
                frame,
            },
            attach,
        ))
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if revision <= self.latest {
            return false;
        }
        let next = bytes
            .filter(|bytes| bytes.len() <= 64 * 1024)
            .and_then(|bytes| {
                if self.owner.target == Target::TabIcon {
                    return tab_icon::decode(bytes);
                }
                serde_json::from_slice::<Object<Frame>>(bytes)
                    .ok()
                    .map(|Object(frame)| frame)
            })
            .filter(|frame| {
                frame.version == 1
                    && frame.session == self.owner.session
                    && frame.revision == revision
                    && if self.owner.target == Target::TabIcon {
                        tab_icon::valid(frame, &self.owner, self.latest)
                    } else {
                        frame.valid(&self.owner)
                    }
            });
        self.owner.retry.take();
        self.latest = revision;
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
    preset: i32,
    // The second field is either the inline profile name or the Profile emoji.
    fields: [String; 2],
    selected: usize,
}

// The inline field is recreated when New Profile is selected again. Track
// the current native observer, even when both fields have the same text.
#[derive(Clone)]
struct Composition(Rc<Memo<bool>>);

impl PartialEq for Composition {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

enum Change {
    Selection,
    Field(usize, String),
    Preset(i32),
    Emoji(&'static str),
}

struct Form {
    owner: Rc<Owner>,
    revision: u64,
    mac: bool,
    menu: Option<Signal<ChoiceState>>,
    text: [Signal<String>; 2],
    composition: [Signal<Option<Composition>>; 2],
    emoji_generation: Signal<u64>,
    committed: Signal<Draft>,
    ticket: Signal<Option<u64>>,
    feedback: Signal<&'static str>,
}

impl Form {
    fn new(page: &Frame, owner: Rc<Owner>) -> Rc<Self> {
        let mut draft = Draft {
            preset: page.icons.as_ref().map_or(-1, |icons| icons.selected),
            fields: [
                page.name.clone(),
                page.icons
                    .as_ref()
                    .and_then(|i| i.emoji.clone())
                    .unwrap_or_default(),
            ],
            selected: 0,
        };
        let menu = page.profiles.as_ref().map(|profiles| {
            draft.selected = profiles.selected;
            draft.fields[1] = profiles.new_name.clone();
            let mut labels = profiles.labels.clone();
            labels.push("New Profile…".into());
            signal(choices(&labels, None, draft.selected))
        });
        let form = Rc::new(Self {
            mac: page.style == Style::Mac,
            owner,
            revision: page.revision,
            menu,
            text: draft.fields.clone().map(signal),
            composition: [signal(None), signal(None)],
            emoji_generation: signal(0),
            committed: signal(draft.clone()),
            ticket: signal(None),
            feedback: signal(""),
        });
        form.validate(draft);
        form
    }

    fn windows_profile(&self) -> bool {
        !self.mac && self.owner.target == Target::Profile
    }

    fn windows_tab_icon(&self) -> bool {
        !self.mac && self.owner.target == Target::TabIcon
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
        let token = (self.owner.validate)(self.revision, &draft).filter(|t| *t != 0);
        if self.active() {
            if self.windows_profile() {
                self.feedback
                    .set(if token.is_some() { "" } else { INVALID });
            }
            if self.windows_tab_icon() {
                self.feedback.set("");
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
    fn sync(&self, change: Change) {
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
                Change::Field(1, raw) if self.owner.normalize.is_some() => {
                    let text = (self.owner.normalize.as_ref().unwrap())(&raw);
                    if !text.is_empty() || (self.mac && self.owner.target == Target::TabIcon) {
                        draft.preset = -1;
                    } else if !draft.fields[1].is_empty() {
                        draft.preset = if self.mac { CIRCLE } else { RESET_PROFILE };
                    }
                    self.text[1].set(text.clone());
                    draft.fields[1] = text;
                }
                Change::Field(1, _) if !self.inline() => {
                    self.text[1].set(draft.fields[1].clone());
                    if !switched {
                        return;
                    }
                }
                Change::Field(field, value) => draft.fields[field] = value,
                Change::Emoji(icon) => {
                    self.emoji_generation.set(self.emoji_generation.get() + 1);
                    draft.fields[1] = icon.into();
                    self.text[1].set(icon.into());
                }
                Change::Preset(preset) => {
                    if self.owner.normalize.is_some() {
                        self.emoji_generation.set(self.emoji_generation.get() + 1);
                        draft.fields[1].clear();
                        self.text[1].set(String::new());
                    }
                    if !switched && draft.preset == preset {
                        return;
                    }
                    draft.preset = preset;
                }
                Change::Selection if !switched => return,
                Change::Selection => {}
            }
            draft.selected = selected;
            self.validate(draft);
        });
    }

    fn can_submit(&self) -> bool {
        // Read native state directly: preedit can start without changing
        // the text and Return can come from the other field in the same batch.
        self.committed.with(|draft| {
            let ready = |index: usize| {
                !self.composition[index]
                    .with(|session| session.as_ref().is_some_and(|ime| ime.0.get()))
                    && self.text[index].with(|value| value == &draft.fields[index])
            };
            self.active()
                && self.selection() == Some(draft.selected)
                && ready(0)
                && (!(self.inline() || self.owner.normalize.is_some()) || ready(1))
                && (self.owner.target == Target::PinnedUrl
                    || self.windows_tab_icon()
                    || self.ticket.get().is_some())
        })
    }

    fn save_enabled(&self) -> bool {
        // Mac disables the blank button, but Return still validates the field.
        self.can_submit()
            && (!self.mac
                || self.owner.target != Target::PinnedUrl
                || self.text[0].with(|value| !value.trim().is_empty()))
    }

    fn save(&self) {
        self.sync(Change::Selection);
        if !self.can_submit() {
            return;
        }
        if let Some(ticket) = self.ticket.get() {
            if self.windows_profile() {
                self.feedback.set("Saving changes…");
            }
            if self.windows_tab_icon() {
                self.owner
                    .retry
                    .replace(Some(self.committed.with(|draft| Icons {
                        selected: draft.preset,
                        emoji: Some(draft.fields[1].clone()),
                    })));
            }
            self.owner.send(self.revision, &format!("save|{ticket}"));
        } else {
            // Settled input can be submitted for feedback without a save ticket.
            self.feedback.set(if self.windows_tab_icon() {
                "Choose an icon, enter one emoji or use the website icon."
            } else if self.mac {
                "Enter a valid browser address."
            } else {
                "Enter a full address, such as https://example.com."
            });
        }
    }

    fn field(self: &Rc<Self>, ui: &mut Ui, index: usize) {
        let emoji = index == 1 && self.owner.normalize.is_some();
        let generation = self.emoji_generation.get();
        if emoji {
            // An old native edit may have updated the signal before this batch flushed.
            self.text[1].set(self.committed.with(|draft| draft.fields[1].clone()));
        }
        let label = match self.owner.target {
            _ if emoji => "Emoji",
            Target::PinnedUrl if self.mac => "Name or URL",
            Target::PinnedUrl => "Saved URL",
            _ if index == 1 || self.windows_profile() => "Profile name",
            _ => "Name",
        };
        let field = ui.input(label, self.text[index].clone());
        if emoji {
            // Both hosts center custom icons. WinUI selects on GotFocus with
            // the live control's composition guard, never on a text change.
            field.input_options(true, !self.mac);
            if self.mac {
                field.input_placeholder(|| "☺".into());
            } else if self.owner.target == Target::TabIcon {
                field.input_placeholder(|| "Emoji".into());
            }
        }
        if self.windows_profile() {
            field.windows_max_length(if emoji { 64 } else { 4096 });
        }
        let session = self.composition[index].clone();
        let observer = Composition(Rc::new(field.is_composing()));
        session.set(Some(observer.clone()));
        on_cleanup(move || {
            if session.get().as_ref() == Some(&observer) {
                session.set(None);
            }
        });
        let live = self.clone();
        field.style(move || {
            let mut style = style! {enabled:live.active(),min_width:0};
            if emoji {
                style.width = Some(if live.mac { 56. } else { 68. });
            }
            style
        });
        let edits = self.clone();
        field.on_committed_edit(move |value| {
            if !emoji || generation == edits.emoji_generation.get() {
                edits.sync(Change::Field(index, value));
            }
        });
        let form = self.clone();
        // Field Return takes precedence over dialog keys. In particular a
        // blank Mac pin still validates while the Save button is disabled.
        field.on_submit_once_with_modifiers(move |keys| {
            if keys == SubmitModifiers::default()
                && (index == 0
                    || (emoji && generation == form.emoji_generation.get())
                    || form.inline())
            {
                form.save();
            }
        });
        if index == 0 || (self.windows_tab_icon() && generation == 0) {
            field.request_focus();
        }
    }

    fn icons(self: &Rc<Self>, ui: &mut Ui) {
        if self.owner.target != Target::NewSpace {
            self.grid(ui, || true);
            return;
        }
        let draft = self.committed.clone();
        let live = self.clone();
        let opening = preset_grid::space_button(
            ui,
            self.mac,
            move || draft.with(|d| d.preset as usize),
            move || live.active(),
        );
        // A collapse invalidates queued tile clicks immediately, including
        // a collapse and reopen before Eidos flushes this batch.
        let visible = opening.clone();
        let form = self.clone();
        ui.for_each_keyed(
            move || visible.get().into_iter().collect(),
            |id| *id,
            move |ui, item| {
                let current = opening.clone();
                let id = item.get();
                form.grid(ui, move || current.get() == Some(id));
            },
        );
    }

    fn grid(self: &Rc<Self>, ui: &mut Ui, visible: impl Fn() -> bool + Clone + 'static) {
        let draft = self.committed.clone();
        let live = self.clone();
        let form = self.clone();
        // Preset clicks supersede even queued edits from the previous input.
        // Keep the same native field for all typing and composition updates.
        let emoji = |ui: &mut Ui| {
            let generation = self.emoji_generation.clone();
            let form = self.clone();
            ui.for_each_keyed(
                move || vec![generation.get()],
                |key| *key,
                move |ui, _| form.field(ui, 1),
            );
        };
        if self.mac && self.owner.target == Target::TabIcon {
            tab_icon::mac_grid(ui, self, emoji);
            return;
        }
        let reset = match self.owner.target {
            Target::NewSpace => ("Use Default", CIRCLE),
            Target::TabIcon => ("Use Website Icon", RESET_PROFILE),
            _ => ("Use Default", RESET_PROFILE),
        };
        preset_grid::render(
            ui,
            self.mac,
            (!self.mac).then_some(reset),
            self.owner
                .normalize
                .as_ref()
                .map(|_| &emoji as &dyn Fn(&mut Ui)),
            move || draft.with(|d| d.preset),
            move || live.active(),
            move |preset| {
                if visible() {
                    batch(|| form.sync(Change::Preset(preset)));
                }
            },
        );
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
        effect(move || edits.sync(Change::Selection));
        let selected = self.clone();
        let form = self.clone();
        ui.show_when(
            move || selected.inline(),
            move |ui| {
                ui.style(|| style! {gap:6});
                ui.decorative_text(|| "Profile name".into())
                    .style(move || style! {secondary_text:mac});
                form.text[1].set(form.committed.with(|draft| draft.fields[1].clone()));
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
    let target = owner.target;
    let (title, primary) = match target {
        Target::PinnedUrl => ("Edit Pinned Page", "Save"),
        Target::TabIcon => ("Change Icon", "Save"),
        Target::NewSpace => ("New Space", "Create"),
        Target::NewFolder => ("New Folder", "Create"),
        Target::AssignedProfile => ("New Profile", "Create"),
        Target::Profile if page.mode == Mode::Edit => ("Edit Profile", "Save"),
        Target::Profile => ("New Profile", "Create Profile"),
    };
    let compact = matches!(target, Target::PinnedUrl | Target::TabIcon);
    let width = if compact { 350 } else { 460 };
    let (padding, gap) = if compact && mac { (26, 18) } else { (24, 20) };
    let height = match (target, mac) {
        (Target::NewFolder, true) => 260,
        (Target::NewSpace, true) => 620,
        _ => 540,
    };
    let live = owner.active.clone();
    let enabled = move || live.get() == Some(revision);
    let mut actions = None;
    let panel = ui.column(
        style! {padding:padding,gap:gap,max_width:width,max_height:height,grow:1,shrink:1,min_height:0},
        |ui| {
            ui.column(style! {gap:6}, |ui| {
                let heading = ui.text(move || title.into());
                heading.accessibility_heading(1);
                heading.style(|| style! {font_size:22,font_weight:600});
                let subtitle = match target {
                    Target::NewFolder => Some("Keep related pins together."),
                    Target::AssignedProfile => Some("This Space’s tabs will reopen with separate cookies and sign-ins."),
                    Target::NewSpace => Some("A place for your tabs, pins, and folders."),
                    Target::Profile => Some("Keep sign-ins, history, and extensions separate."),
                    Target::PinnedUrl | Target::TabIcon => None,
                };
                if let Some(subtitle) = subtitle.filter(|_| mac) {
                    ui.text(move || subtitle.into())
                        .style(|| style! {secondary_text:true,font_size:13});
                }
            });
            let form = Form::new(page, owner.clone());
            let feedback = form.feedback.clone();
            if page.failed {
                feedback.set(match (target, mac) {
                    (Target::Profile, true) => "The profile could not be saved. Try again.",
                    (Target::Profile, false) => FAILED,
                    (Target::NewSpace, true) => "The Space was not created. Check the profile and VPN connection, then try again.",
                    (Target::NewFolder | Target::AssignedProfile | Target::PinnedUrl | Target::TabIcon, true) => unreachable!(),
                    (_, false) => "The change was not applied. Please try again.",
                });
            }
            ui.scroll(style! {grow:1,shrink:1,min_height:0}, |ui| {
                let tab = target == Target::TabIcon;
                ui.column(style! {gap:if tab {gap} else {6}}, |ui| {
                    let caption = match (target, mac) {
                        (Target::TabIcon, _) => None,
                        (Target::PinnedUrl, false) => Some("Saved URL"),
                        (Target::PinnedUrl, true) => None,
                        (Target::Profile, _) | (_, true) => Some("Name"),
                        _ => None,
                    };
                    if let Some(caption) = caption {
                        ui.decorative_text(move || caption.into())
                            .style(move || style! {secondary_text:mac});
                    }
                    if !tab { form.field(ui, 0); }
                    if page.icons.is_some() { form.icons(ui); }
                    form.profiles(ui, mac);
                    if !mac && target == Target::AssignedProfile {
                        ui.text(|| "This space’s tabs will reopen in the new profile, with separate cookies and logins.".into())
                            .style(|| style! {secondary_text:true});
                    }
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
            ui.row(style! {justify:Justify::End,gap:8}, |ui| {
                let cancel = ui.button("Cancel", move || owner.send(revision, "cancel"));
                cancel.style(move || style! {enabled:enabled()});
                let saver = form.clone();
                let save = ui.button(primary, move || saver.save());
                save.style(move || {
                    style! {
                        button_variant:ButtonVariant::Prominent,enabled:form.save_enabled()
                    }
                });
                actions = Some((save, cancel));
            });
        },
    );
    let (save, cancel) = actions.expect("Eidos builds the editor synchronously");
    panel.dialog_keys(&save, &cancel);
}
