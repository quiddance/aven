//! Owner-scoped Traffic Control draft. The owner resolves rules and destinations.
use crate::preferences::{choices, present, symbol, within_menu_budget, Binding, Group, Object};
use aven_desktop_identity::Id;
use eidos::{
    batch, effect, memo, signal, style, untrack, Align, ButtonVariant, Icon, Justify, Memo, Signal,
    Ui,
};
use serde::{Deserialize, Deserializer};
use std::{cell::OnceCell, rc::Rc};

type EditPattern = dyn Fn(u64, usize, &str) -> Option<(bool, bool)>;
type Preview = dyn Fn(u64, &str) -> Option<String>;
const MAX_DRAFT: usize = 16_384;

const MATCHES: [&str; 4] = ["Host", "URL contains", "URL starts with", "URL equals"];

fn match_index<'de, D: Deserializer<'de>>(data: D) -> Result<usize, D::Error> {
    let label = String::deserialize(data)?;
    MATCHES
        .iter()
        .position(|&item| item == label)
        .ok_or_else(|| serde::de::Error::custom("unknown traffic match"))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    spaces: Vec<String>,
    rules: Vec<Object<Rule>>,
    fallback: usize,
    can_add: bool,
    can_save: bool,
    #[serde(default, deserialize_with = "present")]
    unavailable: Option<String>,
}

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Rule {
    enabled: bool,
    #[serde(rename = "match", deserialize_with = "match_index")]
    kind: usize,
    pattern: String,
    space: usize,
}

#[derive(Clone, PartialEq)]
struct Controls {
    revision: u64,
    mac: bool,
    rules: Vec<Rule>,
    destinations: Vec<String>,
    fallback: usize,
    can_add: bool,
    can_save: bool,
    unavailable: Option<String>,
}

fn label(value: &str) -> bool {
    value.len() <= 4096 && !value.trim().is_empty() && !value.chars().any(char::is_control)
}

pub struct TrafficControl {
    group: Group<Controls>,
    committed: Signal<String>,
}

impl Drop for TrafficControl {
    fn drop(&mut self) {
        self.committed.set(String::new());
    }
}

impl TrafficControl {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        preview: impl Fn(u64, &str) -> Option<String> + 'static,
        edit_pattern: impl Fn(u64, usize, &str) -> Option<(bool, bool)> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let committed = signal(String::new());
        let edit_pattern = Rc::new(edit_pattern);
        let draft = committed.clone();
        let preview = Rc::new(preview);
        let group = Group::mount(
            ui,
            window,
            session,
            emit,
            |_| "Traffic Control",
            move |ui, controls, binding| {
                render(
                    ui,
                    controls,
                    binding,
                    draft.clone(),
                    preview.clone(),
                    edit_pattern.clone(),
                )
            },
        )?;
        Some(Self { group, committed })
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.group.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let mut available = false;
        let accepted = self
            .group
            .apply_bounded(revision, bytes, 1 << 20, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(frame.version, frame.window, frame.session, frame.revision)
                    || frame.spaces.len() > 4094
                    || frame.rules.len() > 4096
                    || !within_menu_budget(&frame.spaces, frame.rules.len(), 160)
                    || !frame.spaces.iter().all(|s| label(s))
                    || frame.can_add && frame.spaces.is_empty()
                {
                    return None;
                }
                let mac = match frame.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                if let Some(reason) = &frame.unavailable {
                    if !label(reason)
                        || !frame.spaces.is_empty()
                        || !frame.rules.is_empty()
                        || frame.fallback != 0
                        || frame.can_add
                        || frame.can_save
                    {
                        return None;
                    }
                }
                let rules: Vec<_> = frame.rules.into_iter().map(|r| r.0).collect();
                if rules.iter().any(|rule| {
                    rule.space >= frame.spaces.len()
                        || rule.pattern.len() > 4096
                        || rule.pattern.chars().any(char::is_control)
                }) {
                    return None;
                }

                // Check the longest row keys and fallback against Eidos limits.
                if let Some(row) = rules.len().checked_sub(1) {
                    choices(&frame.spaces, Some(row), rules[row].space)
                        .validate()
                        .ok()?;
                }
                let destinations: Vec<String> = ["Glance".into(), "Current Space".into()]
                    .into_iter()
                    .chain(frame.spaces)
                    .collect();
                choices(&destinations, None, frame.fallback)
                    .validate()
                    .ok()?;
                available = frame.unavailable.is_none();
                Some(Controls {
                    revision,
                    mac,
                    rules,
                    destinations,
                    fallback: frame.fallback,
                    can_add: frame.can_add,
                    can_save: frame.can_save,
                    unavailable: frame.unavailable,
                })
            });
        if !available {
            self.committed.set(String::new());
        }
        accepted
    }
}

struct Pattern {
    text: Signal<String>,
    accepted: Signal<Option<String>>,
    composing: OnceCell<Memo<bool>>,
}

#[derive(Clone, Copy, PartialEq)]
struct Permissions {
    can_save: bool,
    can_add: bool,
    changes: u64,
}

struct Patterns {
    actions: Binding,
    revision: u64,
    edit: Rc<EditPattern>,
    fields: Rc<Vec<Pattern>>,
    mounted: Signal<bool>,
    permissions: Signal<Permissions>,
    ready: Memo<Option<Permissions>>,
}

impl Patterns {
    fn new(controls: &Controls, binding: &Binding, edit: Rc<EditPattern>) -> Self {
        let fields: Rc<Vec<_>> = Rc::new(
            controls
                .rules
                .iter()
                .map(|rule| Pattern {
                    text: signal(rule.pattern.clone()),
                    accepted: signal(Some(rule.pattern.clone())),
                    composing: OnceCell::new(),
                })
                .collect(),
        );
        let permissions = signal(Permissions {
            can_save: controls.can_save,
            can_add: controls.can_add,
            changes: 0,
        });
        // A matching owner response for one row cannot clear a rejected or
        // composing edit in another. On success invalidate even an unchanged URL.
        let inputs = fields.clone();
        let current = permissions.clone();
        // Row controls read readiness while the list is still being built.
        // Subscribe to every field's native IME state once all inputs exist.
        let mounted = signal(fields.is_empty());
        let complete = mounted.clone();
        let ready = memo(move || {
            (complete.get()
                && inputs.iter().all(|field| {
                    field.composing.get().is_some_and(|ime| !ime.get())
                        && field.accepted.with(|accepted| {
                            field.text.with(|text| accepted.as_ref() == Some(text))
                        })
                }))
            .then(|| current.get())
        });
        let clean = ready.clone();
        Self {
            actions: binding.when(memo(move || clean.get().is_some())),
            revision: controls.revision,
            edit,
            fields,
            mounted,
            permissions,
            ready,
        }
    }

    fn mount(&self, ui: &mut Ui, binding: &Binding, row: usize) {
        let field = &self.fields[row];
        let live = binding.clone();
        let input = ui.input("Pattern", field.text.clone());
        field.composing.get_or_init(|| input.is_composing());
        input.style(move || style! {grow:1,shrink:1,min_width:0,enabled:live.enabled()});
        let live = binding.clone();
        let accepted = field.accepted.clone();
        let permissions = self.permissions.clone();
        let revision = self.revision;
        let edit = self.edit.clone();
        input.on_committed_edit(move |text| {
            if !live.enabled() {
                return;
            }
            let response = edit(revision, row, &text);
            batch(|| {
                if let Some((can_save, can_add)) = response {
                    permissions.update(|p| {
                        p.can_save = can_save;
                        p.can_add = can_add;
                        p.changes += 1;
                    });
                    accepted.set(Some(text));
                } else {
                    accepted.set(None);
                }
            });
        });
    }
}

fn render(
    ui: &mut Ui,
    controls: Controls,
    binding: Binding,
    committed: Signal<String>,
    preview: Rc<Preview>,
    edit_pattern: Rc<EditPattern>,
) -> impl Fn() -> bool {
    let patterns = Patterns::new(&controls, &binding, edit_pattern);
    let ready_to_add = patterns.ready.clone();
    let ready_to_save = patterns.ready.clone();
    let can_add = move || ready_to_add.get().is_some_and(|p| p.can_add);
    let can_save = move || ready_to_save.get().is_some_and(|p| p.can_save);
    let Controls {
        mac,
        rules,
        destinations,
        fallback,
        unavailable,
        ..
    } = controls;
    if mac {
        ui.text(|| {
            "Links from other apps follow the first matching rule, from top to bottom.".into()
        })
        .style(|| style! {secondary_text:true});
    }
    let mut ready = None;
    let mut rows = Vec::new();
    let available = unavailable.is_none();
    let input = signal(if available {
        untrack(|| committed.get())
    } else {
        String::new()
    });
    if let Some(reason) = unavailable {
        ui.text(move || reason.clone());
    } else {
        ui.row(
            style! {align:Align::Center,justify:Justify::SpaceBetween,gap:8},
            |ui| {
                if mac {
                    ui.text(|| "Routing rules".into()).accessibility_heading(3);
                } else {
                    ui.text(|| "Links from other apps use the first matching rule.".into())
                        .style(|| style! {secondary_text:true,shrink:1,min_width:0});
                }
                binding.action(ui, "add", "Add Rule", can_add, || {});
            },
        );
        let viewport = if mac {
            style! {grow:1,min_height:150}
        } else {
            style! {grow:1,min_height:0,max_height:240}
        };
        ui.scroll(viewport, |ui| {
            if rules.is_empty() {
                empty(ui, mac);
                return;
            }
            ui.column(style! {gap:8}, |ui| {
                let count = rules.len();
                for (row, rule) in rules.into_iter().enumerate() {
                    rows.push(rule_row(
                        ui,
                        &binding,
                        mac,
                        (row, count),
                        &patterns,
                        rule,
                        &destinations[2..],
                    ));
                }
            });
        });
        patterns.mounted.set(true);
        ui.row(
            style! {align:Align::Center,justify:Justify::SpaceBetween,gap:16},
            |ui| {
                let label = ui.text(|| "For all other links".into());
                if !mac {
                    label.style(|| style! {width:148, shrink:0});
                }
                ready = Some(patterns.actions.picker(
                    ui,
                    "fallback",
                    "Default destination",
                    choices(&destinations, None, fallback),
                    mac.then_some(220.),
                ));
            },
        );
        preview_field(
            ui,
            &binding,
            &patterns,
            input.clone(),
            committed.clone(),
            preview,
        );
    }
    let close = move || {
        committed.set(String::new());
        input.set(String::new());
    };
    ui.row(style! {justify:Justify::End,gap:8}, |ui| {
        let save =
            |ui: &mut Ui| binding.action(ui, "save", "Save", can_save.clone(), close.clone());
        if available && !mac {
            save(ui);
        }
        binding.action(ui, "cancel", "Cancel", || true, close.clone());
        if available && mac {
            save(ui);
        }
    });
    let clean = patterns.ready;
    move || {
        clean.get().is_some()
            && ready.as_ref().is_none_or(|check| check())
            && rows.iter().all(|check| check())
    }
}

fn preview_field(
    ui: &mut Ui,
    binding: &Binding,
    patterns: &Patterns,
    input: Signal<String>,
    committed: Signal<String>,
    preview: Rc<Preview>,
) {
    let field = ui.input("Test a URL…", input.clone());
    let live = binding.clone();
    field.style(move || style! {min_width:0,enabled:live.enabled()});

    // Keep only committed edits between owner revisions. A fresh revision
    // resolves the retained draft again, never a cached destination.
    let edits = committed.clone();
    let live = binding.clone();
    field.on_committed_edit(move |text| {
        if live.enabled() {
            edits.set(if text.len() <= MAX_DRAFT {
                text
            } else {
                String::new()
            });
        }
    });
    let live = binding.clone();
    let revision = patterns.revision;
    let ready = patterns.ready.clone();
    let resolved = signal(None);
    let update = resolved.clone();
    let available = ready.clone();
    let active = live.clone();
    let mut previous = None;
    effect(move || {
        let Some(status) = available.get() else {
            return;
        };
        if !active.enabled() {
            return;
        }
        let request = (status.changes, committed.get());
        if previous.as_ref() == Some(&request) {
            return;
        }
        let text = &request.1;
        let answer = if text.is_empty() {
            None
        } else {
            untrack(|| preview(revision, text))
                .filter(|name| label(name))
                .map(|name| (text.clone(), format!("Opens in {name}")))
        };
        previous = Some(request);
        update.set(answer);
    });

    // Only committed test URLs reach the owner. Hide the resolved hint
    // while the visible draft differs from the last lookup.
    let hint = memo(move || {
        resolved.with(|answer| {
            let (draft, text) = answer.as_ref()?;
            (live.enabled() && ready.get().is_some() && input.with(|value| value == draft))
                .then(|| text.clone())
        })
    });
    let read = hint.clone();
    let caption = ui.text(move || read.get().unwrap_or_default());
    caption.style(|| style! {secondary_text:true});
    caption.visible(move || hint.with(Option::is_some));
}

fn empty(ui: &mut Ui, mac: bool) {
    if mac {
        ui.column(
            style! {min_height:150,align:Align::Center,justify:Justify::Center,gap:6},
            |ui| {
                symbol(ui, "\u{F0EA}", 22., false);
                ui.text(|| "No routing rules".into());
                ui.text(|| "Links use the default destination below.".into())
                    .style(|| style! {secondary_text:true});
            },
        );
    } else {
        ui.row(
            style! {padding_x:8,padding_y:16,justify:Justify::Center},
            |ui| {
                ui.text(|| "No rules yet. Links use the default destination below.".into())
                    .style(|| style! {secondary_text:true});
            },
        );
    }
}

fn rule_row(
    ui: &mut Ui,
    binding: &Binding,
    mac: bool,
    (row, count): (usize, usize),
    patterns: &Patterns,
    rule: Rule,
    spaces: &[String],
) -> impl Fn() -> bool + 'static {
    let mut pickers = Vec::with_capacity(2);
    let layout = if mac {
        style! {padding:8,gap:8,align:Align::Center}
    } else {
        style! {padding:10,gap:6,align:Align::Center}
    };
    ui.row(layout, |ui| {
        let checked = signal(rule.enabled);
        let action = patterns.actions.clone();
        let live = action.clone();
        ui.checkbox_with_action("Enabled", checked.clone(), move |enabled| {
            if action.enabled() {
                action.send("enabled", &format!("{row}:{}", u8::from(enabled)));
            } else {
                // Activation can precede native disabling in the same batch.
                // Restore the previous mark without sending a second edit.
                checked.set(!enabled);
            }
        })
        .style(move || style! {enabled:live.enabled()});
        pickers.push(patterns.actions.picker(
            ui,
            "match",
            "Match",
            choices(&MATCHES, Some(row), rule.kind),
            Some(if mac { 135. } else { 144. }),
        ));
        patterns.mount(ui, binding, row);
        ui.template_icon("arrow.right", Icon::Forward);
        pickers.push(patterns.actions.picker(
            ui,
            "space",
            "Space",
            choices(spaces, Some(row), rule.space),
            Some(if mac { 145. } else { 148. }),
        ));
        let button = |ui: &mut Ui,
                      field: &'static str,
                      title: &'static str,
                      glyph: &'static str,
                      allowed: bool| {
            let action = patterns.actions.clone();
            let live = patterns.actions.clone();
            let side = if !mac {
                28.
            } else if field == "remove" {
                24.
            } else {
                20.
            };
            let control = ui.button_content(
                title,
                move || {
                    if allowed {
                        action.send(field, &row.to_string());
                    }
                },
                |ui| {
                    symbol(
                        ui,
                        glyph,
                        if mac && field != "remove" { 10. } else { 12. },
                        false,
                    )
                },
            );
            control.tooltip(move || title.into());
            control.style(move || {
                style! {
                    width:side,height:side,padding_x:0,padding_y:0,align:Align::Center,
                    justify:Justify::Center,
                    button_variant:ButtonVariant::Plain,enabled:allowed && live.enabled()
                }
            });
        };
        let moves = |ui: &mut Ui| {
            button(ui, "up", "Move Rule Up", "\u{F024}", row > 0);
            button(ui, "down", "Move Rule Down", "\u{F012}", row + 1 < count);
        };
        if mac {
            ui.column(style! {}, moves);
        } else if count > 1 {
            ui.row(style! {gap:2}, moves);
        }
        button(
            ui,
            "remove",
            "Remove Rule",
            if mac { "\u{F144}" } else { "\u{F1EC}" },
            true,
        );
    });
    move || pickers.iter().all(|ready| ready())
}
