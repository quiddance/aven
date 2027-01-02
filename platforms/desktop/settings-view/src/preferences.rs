//! One independently scoped, single-use presentation of a Settings group.
use aven_desktop_identity::Id;
use eidos::{
    effect, on_cleanup, signal, style, untrack, Align, ButtonVariant, Choice, ChoiceState, Element,
    Icon, Justify, Memo, Signal, Ui, Wrap,
};
use std::cell::RefCell;
use std::rc::{Rc, Weak};

pub(super) use aven_menu_view::{present, Object};

type Sink = dyn Fn(&[u8]);

#[derive(Clone)]
pub(super) struct Binding {
    active: Signal<Option<u64>>,
    ready: Option<Memo<bool>>,
    revision: u64,
    prefix: Rc<str>,
    sink: Weak<Sink>,
}

impl Binding {
    pub fn when(&self, ready: Memo<bool>) -> Self {
        Self {
            ready: Some(ready),
            ..self.clone()
        }
    }

    pub fn enabled(&self) -> bool {
        self.active.get() == Some(self.revision)
            && self.ready.as_ref().is_none_or(|ready| ready.get())
    }
    pub fn send(&self, field: &str, value: &str) {
        if self.enabled() {
            self.active.set(None);
            if let Some(emit) = self.sink.upgrade() {
                emit(format!("{}|{field}|{value}", self.prefix).as_bytes());
            }
        }
    }
}

struct Heading {
    revision: u64,
    element: Element,
    ready: Box<dyn Fn() -> bool>,
}

pub(super) struct Group<T: Clone + PartialEq + 'static> {
    window: Id,
    session: Id,
    latest: u64,
    active: Signal<Option<u64>>,
    items: Signal<Vec<(u64, T)>>,
    emit: Rc<Sink>,
    heading: Rc<RefCell<Option<Heading>>>,
}

impl<T: Clone + PartialEq + 'static> Group<T> {
    pub fn mount<F: Fn() -> bool + 'static>(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
        title: impl Fn(&T) -> &'static str + 'static,
        render: impl Fn(&mut Ui, T, Binding) -> F + 'static,
    ) -> Option<Self> {
        Self::mount_with_active(ui, window, session, signal(None), emit, title, render)
    }

    /// Sections delivered in lockstep can share a single-use revision.
    pub fn mount_with_active<F: Fn() -> bool + 'static>(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
        title: impl Fn(&T) -> &'static str + 'static,
        render: impl Fn(&mut Ui, T, Binding) -> F + 'static,
    ) -> Option<Self> {
        Self::mount_with_target(
            ui,
            window,
            session,
            active,
            emit,
            move |ui, values, binding| {
                let title = title(&values);
                let element = ui.text(move || title.into());
                element.accessibility_heading(2);
                (element, render(ui, values, binding))
            },
        )
    }

    /// Let an inline group supply its own reveal target instead of a heading.
    pub fn mount_with_target<F: Fn() -> bool + 'static>(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: Signal<Option<u64>>,
        emit: impl Fn(&[u8]) + 'static,
        render: impl Fn(&mut Ui, T, Binding) -> (Element, F) + 'static,
    ) -> Option<Self> {
        let view = Self {
            window: Id::try_from(window.to_owned()).ok()?,
            session: Id::try_from(session.to_owned()).ok()?,
            latest: 0,
            active,
            items: signal(Vec::new()),
            emit: Rc::new(emit),
            heading: Rc::default(),
        };
        let heading = view.heading.clone();
        view.region(ui, move |ui, values, binding| {
            let revision = binding.revision;
            let (element, ready) = render(ui, values, binding);
            heading.replace(Some(Heading {
                revision,
                element,
                ready: Box::new(ready),
            }));
            let mounted = heading.clone();
            on_cleanup(move || {
                // Replacement can mount before the prior revision is disposed.
                mounted.borrow_mut().take_if(|h| h.revision == revision);
            });
        });
        Some(view)
    }

    /// Mount another part of this same presentation (such as its fixed footer).
    pub fn region(&self, ui: &mut Ui, render: impl Fn(&mut Ui, T, Binding) + 'static) {
        let items = self.items.clone();
        let active = self.active.clone();
        let sink = Rc::downgrade(&self.emit);
        let prefix = format!("1|{}|{}", self.window.as_str(), self.session.as_str());
        // Value-only edits preserve queued native events. Retire the controls
        // and their observers when the owner replaces the revision.
        ui.for_each_keyed(
            move || items.get(),
            |(revision, _)| *revision,
            move |ui, item| {
                let (revision, values) = item.get();
                render(
                    ui,
                    values,
                    Binding {
                        active: active.clone(),
                        ready: None,
                        revision,
                        prefix: format!("{prefix}|{revision}").into(),
                        sink: sink.clone(),
                    },
                );
            },
        );
    }

    /// Read validated data inside a batch, before either group renders.
    pub fn presented<R>(&self, read: impl FnOnce(&T) -> R) -> Option<R> {
        untrack(|| {
            self.items
                .with(|items| items.first().map(|(_, item)| read(item)))
        })
    }

    /// Check the current decoded revision even if a sibling renders first.
    pub fn readiness(&self, check: fn(&T) -> bool) -> impl Fn() -> bool + 'static {
        let items = self.items.clone();
        move || items.with(|items| items.first().is_some_and(|(_, value)| check(value)))
    }

    pub fn reveal(&self, revision: u64) -> bool {
        if untrack(|| self.active.get()) != Some(revision) {
            return false;
        }
        let Some(heading) = self
            .heading
            .borrow_mut()
            .take_if(|h| h.revision == revision && untrack(|| (h.ready)()))
        else {
            return false;
        };
        heading.element.scroll_into_view();
        true
    }

    pub fn matches(&self, version: u8, window: Id, session: Id, revision: u64) -> bool {
        version == 1 && window == self.window && session == self.session && revision == self.latest
    }
    pub fn apply(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        decode: impl FnOnce(&Self, &[u8]) -> Option<T>,
    ) -> bool {
        self.apply_bounded(revision, bytes, 4096, decode)
    }

    pub fn apply_bounded(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        limit: usize,
        decode: impl FnOnce(&Self, &[u8]) -> Option<T>,
    ) -> bool {
        let next = if revision > self.latest {
            self.latest = revision;
            bytes
                .filter(|b| b.len() <= limit && b.trim_ascii_start().starts_with(b"{"))
                .and_then(|b| decode(self, b))
        } else {
            None
        };
        let accepted = next.is_some();
        eidos::batch(|| {
            self.active.set(accepted.then_some(revision));
            self.items
                .set(next.into_iter().map(|values| (revision, values)).collect());
        });
        accepted
    }
}

impl<T: Clone + PartialEq + 'static> Drop for Group<T> {
    fn drop(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}

// Each rule owns its menu, plus one more for the draft or fallback.
// Limit expanded data independently of the compact owner frame.
pub(super) fn within_menu_budget(labels: &[String], rows: usize, overhead: usize) -> bool {
    let bytes = overhead + labels.iter().map(|label| label.len() + 64).sum::<usize>();
    bytes <= 1 << 20
        && bytes
            .checked_mul(rows + 1)
            .is_some_and(|total| total <= 8 << 20)
}

pub(super) fn choices(
    labels: &[impl AsRef<str>],
    row: Option<usize>,
    selected: usize,
) -> ChoiceState {
    let key = |index: usize| match row {
        Some(row) => format!("{row}:{index}"),
        None => index.to_string(),
    };
    ChoiceState {
        items: labels
            .iter()
            .enumerate()
            .map(|(index, label)| Choice {
                key: key(index),
                label: label.as_ref().to_owned(),
            })
            .collect(),
        selected: Some(key(selected)),
    }
}

pub(super) struct Menu {
    pub field: &'static str,
    pub title: &'static str,
    pub options: &'static [(&'static str, &'static str)],
}

impl Menu {
    pub fn mount(self, ui: &mut Ui, initial: String, binding: &Binding) -> impl Fn() -> bool {
        let items = self
            .options
            .iter()
            .map(|&(key, label)| Choice {
                key: key.into(),
                label: label.into(),
            })
            .collect();
        Self::mount_choices(ui, binding, self.field, self.title, items, initial)
    }

    pub fn mount_choices(
        ui: &mut Ui,
        binding: &Binding,
        field: &'static str,
        title: &'static str,
        items: Vec<Choice>,
        initial: String,
    ) -> impl Fn() -> bool {
        let choices = ChoiceState {
            items,
            selected: Some(initial),
        };
        let mut ready = None;
        ui.row(
            style! {align: Align::Center, justify: Justify::SpaceBetween},
            |ui| {
                ui.decorative_text(move || title.into());
                ready = Some(binding.picker(ui, field, title, choices, Some(160.)));
            },
        );
        ready.expect("row builds its picker synchronously")
    }
}

// Regular Aven Interface Icons from desktop/icons/aven_font_icons.h.
#[cfg(target_os = "windows")]
pub(super) const ICON_FONT: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";
#[cfg(not(target_os = "windows"))]
pub(super) const ICON_FONT: &str = "Aven Interface Icons";

pub(super) fn symbol(ui: &mut Ui, glyph: impl ToString + 'static, size: f32, secondary: bool) {
    ui.decorative_text(move || glyph.to_string())
        .style(move || style! {font_family:ICON_FONT,font_size:size,secondary_text:secondary});
}

impl Binding {
    pub fn local_picker(
        &self,
        ui: &mut Ui,
        name: impl Into<String>,
        choices: ChoiceState,
        width: Option<f32>,
    ) -> Signal<ChoiceState> {
        let state = signal(choices);
        self.bind_choice(ui, name, state.clone(), width);
        state
    }

    fn bind_choice(
        &self,
        ui: &mut Ui,
        name: impl Into<String>,
        state: Signal<ChoiceState>,
        width: Option<f32>,
    ) {
        let live = self.clone();
        ui.choice(name, state).style(move || match width {
            Some(width) => style! {width:width,shrink:0,enabled:live.enabled()},
            None => style! {grow:1,shrink:1,min_width:0,enabled:live.enabled()},
        });
    }

    pub fn picker(
        &self,
        ui: &mut Ui,
        field: impl Into<String>,
        name: impl Into<String>,
        choices: ChoiceState,
        width: Option<f32>,
    ) -> impl Fn() -> bool + 'static {
        let selected = choices.selected.clone();
        let original = signal(choices);
        self.picker_with_state(ui, field, name, original.clone(), width);
        move || original.with(|s| s.selected == selected)
    }

    pub fn picker_with_state(
        &self,
        ui: &mut Ui,
        field: impl Into<String>,
        name: impl Into<String>,
        state: Signal<ChoiceState>,
        width: Option<f32>,
    ) {
        let field = field.into();
        let initial = untrack(|| state.with(|choices| choices.selected.clone()));
        self.bind_choice(ui, name, state.clone(), width);

        // A selection queued in the same batch as a draft edit can arrive
        // before native disabling takes effect. Restore the owner selection
        // on suspension without observing or replaying the attempted change.
        if let Some(ready) = self.ready.clone() {
            let menu = state.clone();
            let saved = initial.clone();
            effect(move || {
                if !ready.get() && untrack(|| menu.with(|s| s.selected != saved)) {
                    menu.update(|s| s.selected = saved.clone());
                }
            });
        }
        let action = self.clone();
        effect(move || {
            if let Some(key) = state
                .with(|s| s.selected.clone())
                .filter(|k| Some(k) != initial.as_ref())
            {
                untrack(|| action.send(&field, &key));
            }
        });
    }
}

#[derive(Clone, Copy)]
pub(super) enum PageStyle {
    Plain,
    Link(&'static str),
    Open,
}

pub(super) enum ActionTitle {
    // The control's own label already names this setting.
    Label(&'static str),
    // The explanation adds information to the button's accessible name.
    Description(&'static str),
}

impl Binding {
    pub fn remove_button(
        &self,
        ui: &mut Ui,
        field: &'static str,
        row: usize,
        remove: String,
        mac: bool,
    ) {
        let action = self.clone();
        let button = ui.button_content(
            remove.clone(),
            move || action.send(field, &row.to_string()),
            |ui| {
                if mac {
                    ui.template_icon("minus.circle", Icon::Remove);
                } else {
                    ui.template_icon("trash", Icon::Delete);
                }
            },
        );
        let live = self.clone();
        if mac {
            button.style(move || {
                style! {
                    width:28,height:28,padding_x:0,padding_y:0,align:Align::Center,
                    justify:Justify::Center,button_variant:ButtonVariant::Plain,enabled:live.enabled()
                }
            });
        } else {
            button.tooltip(move || remove.clone());
            button.style(move || style! {enabled:live.enabled()});
        }
    }

    pub fn action(
        &self,
        ui: &mut Ui,
        field: &'static str,
        title: &'static str,
        allowed: impl Fn() -> bool + Clone + 'static,
        before_send: impl Fn() + 'static,
    ) {
        let action = self.clone();
        let check = allowed.clone();
        let live = self.clone();
        ui.button_content(
            title,
            move || {
                if check() && action.enabled() {
                    before_send();
                    action.send(field, "1");
                }
            },
            |ui| {
                if field == "add" {
                    ui.template_icon("plus", Icon::Add);
                }
                ui.decorative_text(move || title.into());
            },
        )
        .style(move || style! {enabled:allowed() && live.enabled()});
    }

    pub fn action_row(
        &self,
        ui: &mut Ui,
        title: ActionTitle,
        label: &'static str,
        caption: String,
        request: (&'static str, &'static str),
    ) {
        let action = self.clone();
        let live = self.clone();
        let compact = matches!(title, ActionTitle::Label(_));
        let row = if compact {
            style! {align: Align::Center, justify: Justify::SpaceBetween}
        } else {
            style! {align: Align::Center, justify: Justify::SpaceBetween, gap: 16, wrap: Wrap::Wrap}
        };
        ui.row(row, |ui| {
            match title {
                ActionTitle::Label(name) => {
                    ui.decorative_text(move || name.into());
                }
                ActionTitle::Description(description) => {
                    ui.text(move || description.into())
                        .style(|| style! {grow: 1, min_width: 0, shrink: 1});
                }
            }
            ui.button_content(
                label,
                move || action.send(request.0, request.1),
                |ui| {
                    let text = ui.decorative_text(move || caption.clone());
                    if compact {
                        text.style(|| style! {shrink: 1, min_width: 0, character_ellipsis: true});
                    }
                },
            )
            .style(move || {
                if compact {
                    style! {max_width: 240, enabled: live.enabled()}
                } else {
                    style! {enabled: live.enabled()}
                }
            });
        });
    }

    pub fn page(
        &self,
        ui: &mut Ui,
        key: &'static str,
        title: &'static str,
        presentation: PageStyle,
        available: bool,
    ) {
        let action = self.clone();
        let live = self.clone();
        let open = move || {
            if available {
                action.send("page", key);
            }
        };
        ui.row(
            style! {align: Align::Center, justify: Justify::SpaceBetween},
            |ui| {
                let button = match presentation {
                    PageStyle::Plain => ui.button(title, open),
                    PageStyle::Link(symbol) => ui.button_content(title, open, |ui| {
                        ui.template_icon(symbol, Icon::Link);
                        ui.decorative_text(move || title.into())
                            .style(|| style! {grow: 1});
                        ui.template_icon("arrow.right", Icon::Forward);
                    }),
                    PageStyle::Open => {
                        ui.decorative_text(move || title.into());
                        ui.button_content(title, open, |ui| {
                            ui.decorative_text(|| "Open".into());
                        })
                    }
                };
                let expand = matches!(presentation, PageStyle::Link(_));
                button.style(move || {
                    style! {
                        grow: if expand {1} else {0}, enabled: available && live.enabled()
                    }
                });
            },
        );
    }

    pub fn toggle(
        &self,
        ui: &mut Ui,
        title: impl Into<String>,
        field: &'static str,
        checked: bool,
        available: bool,
    ) {
        let title = title.into();
        let label = title.clone();
        ui.row(
            style! {align: Align::Center, justify: Justify::SpaceBetween},
            |ui| {
                ui.decorative_text(move || label.clone());
                self.switch(ui, title, field, checked, available);
            },
        );
    }

    pub fn switch(
        &self,
        ui: &mut Ui,
        title: impl Into<String>,
        field: &'static str,
        checked: bool,
        available: bool,
    ) {
        let action = self.clone();
        self.switch_with_action(ui, title, signal(checked), available, move |value| {
            if available {
                action.send(field, if value { "1" } else { "0" });
            }
        });
    }

    pub fn switch_with_action(
        &self,
        ui: &mut Ui,
        title: impl Into<String>,
        state: Signal<bool>,
        available: bool,
        edited: impl FnMut(bool) + 'static,
    ) {
        let live = self.clone();
        ui.switch_with_action(title, state, edited)
            .style(move || style! {enabled: available && live.enabled()});
    }
}
