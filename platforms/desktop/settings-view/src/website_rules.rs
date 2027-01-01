//! Website Profiles. The owner resolves exact hosts and eligible profiles.
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{
    effect, signal, style, untrack, Align, ButtonVariant, Choice, ChoiceState, Icon, Justify, Ui,
};
use serde::{Deserialize, Deserializer};
use std::rc::Rc;

type Validate = dyn Fn(u64, usize, &str) -> Option<u64>;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(rename = "draftProfile")]
    draft_profile: usize,
    profiles: Vec<String>,
    rules: Vec<ObjectRule>,
}

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Rule {
    host: String,
    selected: usize,
}

// Require named fields, including for nested rules.
struct ObjectRule(Rule);
impl<'de> Deserialize<'de> for ObjectRule {
    fn deserialize<D: Deserializer<'de>>(data: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> serde::de::Visitor<'de> for Named {
            type Value = ObjectRule;
            fn expecting(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                out.write_str("a website rule object")
            }
            fn visit_map<M: serde::de::MapAccess<'de>>(
                self,
                map: M,
            ) -> Result<ObjectRule, M::Error> {
                Rule::deserialize(serde::de::value::MapAccessDeserializer::new(map)).map(ObjectRule)
            }
        }
        data.deserialize_map(Named)
    }
}

#[derive(Clone, PartialEq)]
struct Controls {
    revision: u64,
    draft_profile: usize,
    mac: bool,
    profiles: Vec<String>,
    rules: Vec<Rule>,
}

fn valid(text: &str) -> bool {
    text.len() <= 4096 && !text.trim().is_empty() && !text.chars().any(char::is_control)
}

fn choices(profiles: &[String], row: Option<usize>, selected: usize) -> ChoiceState {
    let key = |index: usize| match row {
        Some(row) => format!("{row}:{index}"),
        None => index.to_string(),
    };
    ChoiceState {
        items: profiles
            .iter()
            .enumerate()
            .map(|(index, label)| Choice {
                key: key(index),
                label: label.clone(),
            })
            .collect(),
        selected: Some(key(selected)),
    }
}

pub struct WebsiteRules(Group<Controls>);

impl WebsiteRules {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        validate: impl Fn(u64, usize, &str) -> Option<u64> + 'static,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let validate = Rc::new(validate);
        Group::mount(
            ui,
            window,
            session,
            emit,
            |_| "Website Profiles",
            move |ui, controls, binding| render(ui, controls, binding, validate.clone()),
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0
            .apply_bounded(revision, bytes, 1 << 20, |owner, data| {
                let frame: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
                    return None;
                }
                let mac = match frame.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                let profiles = frame.profiles;
                let rules: Vec<_> = frame.rules.into_iter().map(|r| r.0).collect();
                if frame.draft_profile >= profiles.len()
                    || profiles.len() > 4096
                    || profiles.iter().any(|p| !valid(p))
                    || rules
                        .iter()
                        .any(|r| !valid(&r.host) || r.selected >= profiles.len())
                    || rules.windows(2).any(|pair| pair[0].host >= pair[1].host)
                {
                    return None;
                }
                // Each mounted picker owns its options. Bound expansion independently
                // of the compact wire representation and validate the longest keys.
                let menu_bytes = profiles.iter().map(|p| p.len() + 64).sum::<usize>();
                if rules.len() > 4096
                    || menu_bytes > 1 << 20
                    || menu_bytes.checked_mul(rules.len() + 1)? > 8 << 20
                {
                    return None;
                }
                choices(&profiles, rules.len().checked_sub(1), frame.draft_profile)
                    .validate()
                    .ok()?;
                Some(Controls {
                    revision,
                    draft_profile: frame.draft_profile,
                    mac,
                    profiles,
                    rules,
                })
            })
    }
}

fn render(
    ui: &mut Ui,
    controls: Controls,
    binding: Binding,
    validate: Rc<Validate>,
) -> impl Fn() -> bool {
    let Controls {
        revision,
        draft_profile,
        mac,
        profiles,
        rules,
    } = controls;
    ui.text(|| {
        "Open a website with a specific profile in any Space. Rules match the exact host.".into()
    })
    .style(move || style! {secondary_text:mac});
    ui.row(style! {align:Align::Center,gap:10}, |ui| {
        draft(
            ui,
            &binding,
            revision,
            choices(&profiles, None, draft_profile),
            validate,
        );
    });
    let viewport = if mac {
        style! {grow:1,min_height:0}
    } else {
        style! {grow:1,min_height:0,max_height:240}
    };
    let mut selections = Vec::new();
    ui.scroll(viewport, |ui| {
        if rules.is_empty() {
            let layout = if mac {
                style! {min_height:100}
            } else {
                style! {padding_y:24}
            };
            ui.column(layout, |ui| {
                ui.row(
                    style! {grow:1,align:Align::Center,justify:Justify::Center},
                    |ui| {
                        ui.text(|| "No website profiles assigned".into())
                            .style(move || style! {secondary_text:mac});
                    },
                );
            });
        }
        for (row, rule) in rules.into_iter().enumerate() {
            let layout = if mac {
                style! {align:Align::Center,padding_x:12,padding_y:6,gap:8}
            } else {
                style! {align:Align::Center,padding_x:10,padding_y:3,gap:10}
            };
            ui.row(layout, |ui| {
                let host = rule.host;
                let picker = format!("Profile for {host}");
                let remove = format!("Remove rule for {host}");
                let text = host.clone();
                let label = ui.text(move || text.clone());
                label.style(|| style! {grow:1,shrink:1,min_width:0,character_ellipsis:true});
                if !mac {
                    label.tooltip(move || host.clone());
                }

                selections.push(binding.picker(
                    ui,
                    "profile",
                    picker,
                    choices(&profiles, Some(row), rule.selected),
                ));
                remove_button(ui, &binding, row, remove, mac);
            });
        }
    });
    ui.row(style! {justify:Justify::End}, |ui| {
        let action = binding.clone();
        ui.button_content(
            "Done",
            move || action.send("done", "1"),
            |ui| {
                ui.decorative_text(|| "Done".into());
            },
        )
        .style(move || style! {enabled:binding.enabled()});
    });
    move || selections.iter().all(|ready| ready())
}

fn remove_button(ui: &mut Ui, binding: &Binding, row: usize, remove: String, mac: bool) {
    let action = binding.clone();
    let button = ui.button_content(
        remove.clone(),
        move || action.send("remove", &row.to_string()),
        |ui| {
            if mac {
                ui.template_icon("minus.circle", Icon::Remove);
            } else {
                ui.template_icon("trash", Icon::Delete);
            }
        },
    );
    let live = binding.clone();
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

fn draft(
    ui: &mut Ui,
    binding: &Binding,
    revision: u64,
    profiles: ChoiceState,
    validate: Rc<Validate>,
) {
    let text = signal(String::new());
    let committed = signal(None);
    let approved = signal(None);
    let field = ui.input("Website host", text.clone());
    let live = binding.clone();
    field.style(move || style! {grow:1,shrink:1,min_width:0,enabled:live.enabled()});
    let edits = committed.clone();
    let pending = approved.clone();
    field.on_committed_edit(move |host| {
        pending.set(None);
        edits.set(Some(host));
    });

    let picker = binding.local_picker(ui, "Profile", profiles);
    let selected = move || picker.with(|state| state.selected.as_ref()?.parse::<usize>().ok());
    let profile = selected.clone();
    let live = binding.clone();
    let result = approved.clone();
    effect(move || {
        let selection = profile();
        let host = committed.get();
        let next = untrack(|| {
            if !live.enabled() {
                return None;
            }
            let index = selection?;
            let host = host?;
            let token = validate(revision, index, &host).filter(|token| *token != 0)?;
            Some((host, index, token))
        });
        result.set(next);
    });

    // A marked edit can change the field without committing. A picker event can
    // also arrive before its validation effect runs in the same dispatch batch.
    let active = binding.clone();
    let current = move || {
        approved.with(|approval| {
            let (host, index, token) = approval.as_ref()?;
            (active.enabled() && selected() == Some(*index) && text.with(|value| value == host))
                .then_some(*token)
        })
    };
    let token = current.clone();
    let action = binding.clone();
    let add = move || {
        if let Some(token) = token() {
            action.send("add", &token.to_string());
        }
    };
    field.on_submit(add.clone());
    ui.button_content("Add", add, |ui| {
        ui.decorative_text(|| "Add".into());
    })
    .style(move || style! {enabled:current().is_some()});
}
