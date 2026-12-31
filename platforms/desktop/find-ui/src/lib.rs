//! Retained Find controls for an existing Eidos root. The parent owns routing and search.
mod presentation;
use eidos::{batch, signal, style, SubmitModifiers, Ui};
pub use presentation::HEIGHT;
use std::{cell::Cell, rc::Rc};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Appearance {
    Plain,
    Desktop,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FindIntent {
    Edit(String),
    Submit(SubmitModifiers),
    Previous,
    Next,
    Close,
}

#[derive(Default)]
pub struct HelpText {
    pub previous: Option<String>,
    pub next: Option<String>,
    pub close: Option<String>,
}

#[derive(Clone, Default, PartialEq)]
pub struct AcceleratorText {
    pub query: String,
    pub previous: String,
    pub next: String,
}

/// The parent supplies availability. Omit replace_query to preserve editing and selection.
pub struct FindSnapshot {
    pub shown: bool,
    pub select_all: bool,
    pub count: String,
    pub spoken_count: String,
    pub help: HelpText,
    pub accelerator: AcceleratorText,
    /// Includes the native border outside the Eidos viewport.
    pub outer_width: Option<f32>,
    pub previous: bool,
    pub next: bool,
    pub close: bool,
    pub replace_query: Option<String>,
}

/// Format the visible and spoken pair for the currently reviewed English wording.
#[cfg(feature = "localized-counts")]
pub fn match_labels(locale: &str, current: i64, total: i64) -> Result<(String, String), String> {
    if locale != "en-US" || current < 0 || current > total || (current == 0 && total != 0) {
        return Err("Invalid Find match count".into());
    }
    let numbers = eidos::IntegerFormatter::new(locale)?;
    let text = format!("{} of {}", numbers.format(current), numbers.format(total));
    let name = format!("Match {text}");
    Ok((text, name))
}

pub struct FindView {
    update: Box<dyn Fn(FindSnapshot)>,
}

impl FindSnapshot {
    /// Validate before scheduling a deferred mount or changing a live control.
    pub fn validate(&self) -> Result<(), String> {
        if self.outer_width.is_some_and(|w| !w.is_finite() || w <= 0.) {
            return Err("Invalid Find panel width".into());
        }
        if [&self.help.previous, &self.help.next, &self.help.close]
            .into_iter()
            .flatten()
            .chain([
                &self.accelerator.query,
                &self.accelerator.previous,
                &self.accelerator.next,
            ])
            .any(|s| s.contains('\0'))
            || self.count.contains('\0')
            || self.spoken_count.contains('\0')
            || self
                .replace_query
                .as_ref()
                .is_some_and(|q| q.contains('\0'))
        {
            return Err("Invalid Find text".into());
        }

        Ok(())
    }
}

impl FindView {
    /// Validate the entire update before modifying any control.
    pub fn apply(&self, state: FindSnapshot) -> Result<(), String> {
        state.validate()?;
        batch(|| (self.update)(state));
        Ok(())
    }

    /// Mount once. Return false for an undelivered edit to suspend navigation until
    /// the next accepted edit or explicit replacement. Close remains independent.
    pub fn mount(
        ui: &mut Ui,
        appearance: Appearance,
        emit: impl Fn(FindIntent) -> bool + 'static,
    ) -> Self {
        let presented = appearance == Appearance::Desktop;
        let emit = Rc::new(emit);
        let mut result = None;
        let draft = signal(String::new());
        let count = signal(String::new());
        let spoken = signal(String::new());
        let previous = signal(false);
        let next = signal(false);
        let close = signal(false);
        let previous_help = signal(None::<String>);
        let next_help = signal(None::<String>);
        let close_help = signal(None::<String>);

        let outer_width = signal(None);
        let shown = signal(true);
        let visibility = shown.clone();
        let build = |ui: &mut Ui| {
            let field = if presented {
                presentation::row(ui, outer_width.clone());
                presentation::input(ui, draft.clone())
            } else {
                let field = ui.input("Find in page", draft.clone());
                field.style(|| style! {grow: 1, shrink: 1, min_width: 0});
                field
            };
            field.automation_id("find.query");
            #[cfg(feature = "windows-accelerator")]
            let accelerator = signal(AcceleratorText::default());
            #[cfg(feature = "windows-accelerator")]
            if presented {
                let keys = accelerator.clone();
                field.windows_accelerator_key(move || keys.with(|a| a.query.clone()));
            }
            let blocked = Rc::new(Cell::new(false));
            let allowed = Rc::new(Cell::new((false, false)));
            let gate = blocked.clone();
            let permissions = allowed.clone();
            let prev_button = previous.clone();
            let next_button = next.clone();
            let refresh = move || {
                let (back, forward) = permissions.get();
                prev_button.set(back && !gate.get());
                next_button.set(forward && !gate.get());
            };
            let edits = emit.clone();
            let delivery = blocked.clone();
            let update_buttons = refresh.clone();
            field.on_committed_edit(move |query| {
                delivery.set(!edits(FindIntent::Edit(query)));
                update_buttons();
            });
            let submissions = emit.clone();
            let submission = blocked.clone();
            field.on_submit_with_modifiers(move |keys| {
                if !submission.get() {
                    submissions(FindIntent::Submit(keys));
                }
            });

            let display = count.clone();
            let label = ui.text(move || display.get());
            label.automation_id("find.count");
            if presented {
                presentation::count(ui, &label, spoken.clone(), outer_width.clone());
            }
            let nonempty = count.clone();
            label.visible(move || nonempty.with(|text| !text.is_empty()));
            for (name, id, action, enabled, help) in [
                (
                    "Find Previous",
                    "find.previous",
                    FindIntent::Previous,
                    previous.clone(),
                    previous_help.clone(),
                ),
                (
                    "Find Next",
                    "find.next",
                    FindIntent::Next,
                    next.clone(),
                    next_help.clone(),
                ),
                (
                    "Close Find",
                    "find.close",
                    FindIntent::Close,
                    close.clone(),
                    close_help.clone(),
                ),
            ] {
                let clicks = emit.clone();
                let delivery = blocked.clone();
                let clicked = move || {
                    if action == FindIntent::Close || !delivery.get() {
                        clicks(action.clone());
                    }
                };
                let button = if presented {
                    presentation::button(ui, name, id, enabled, clicked)
                } else {
                    let button = ui.button(name, clicked);
                    button.style(move || style! {enabled: enabled.get()});
                    button
                };
                let fallback = if presented { name } else { "" };
                button.tooltip(move || help.get().unwrap_or_else(|| fallback.into()));
                button.automation_id(id);
                #[cfg(feature = "windows-accelerator")]
                if presented && id != "find.close" {
                    let keys = accelerator.clone();
                    button.windows_accelerator_key(move || {
                        keys.with(|a| {
                            if id == "find.previous" {
                                a.previous.clone()
                            } else {
                                a.next.clone()
                            }
                        })
                    });
                }
            }

            result = Some(Self {
                update: Box::new(move |state: FindSnapshot| {
                    allowed.set((state.previous, state.next));
                    if state.replace_query.is_some() {
                        blocked.set(false);
                    }
                    #[cfg(feature = "windows-accelerator")]
                    accelerator.set(state.accelerator);
                    previous_help.set(state.help.previous);
                    next_help.set(state.help.next);
                    close_help.set(state.help.close);
                    outer_width.set(state.outer_width);
                    if let Some(query) = state.replace_query {
                        draft.set(query);
                    }
                    count.set(state.count);
                    spoken.set(state.spoken_count);
                    refresh();
                    close.set(state.close);
                    shown.set(state.shown);
                    if state.select_all {
                        field.focus_and_select_all();
                    }
                }),
            });
        };
        let row = if presented && cfg!(target_os = "windows") {
            ui.grid(style! {}, build)
        } else {
            ui.row(style! {gap: 9, padding: 12}, build)
        };
        row.visible(move || visibility.get());
        result.expect("Eidos builds the Find row synchronously")
    }
}
