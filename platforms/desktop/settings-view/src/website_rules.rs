//! Website Profiles. The owner resolves exact hosts and eligible profiles.
use crate::preferences::{Binding, Group};
use aven_desktop_identity::Id;
use eidos::{
    effect, signal, style, untrack, Align, ButtonVariant, Choice, ChoiceState, Icon, Justify, Ui,
};
use serde::{Deserialize, Deserializer};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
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
    mac: bool,
    profiles: Vec<String>,
    rules: Vec<Rule>,
}

fn valid(text: &str) -> bool {
    text.len() <= 4096 && !text.trim().is_empty() && !text.chars().any(char::is_control)
}

fn choices(profiles: &[String], row: usize, selected: usize) -> ChoiceState {
    ChoiceState {
        items: profiles
            .iter()
            .enumerate()
            .map(|(index, label)| Choice {
                key: format!("{row}:{index}"),
                label: label.clone(),
            })
            .collect(),
        selected: Some(format!("{row}:{selected}")),
    }
}

pub struct WebsiteRules(Group<Controls>);

impl WebsiteRules {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount(ui, window, session, emit, |_| "Website Profiles", render).map(Self)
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
                if profiles.len() > 4096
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
                    || menu_bytes.checked_mul(rules.len())? > 8 << 20
                {
                    return None;
                }
                if let Some(last) = rules.last() {
                    choices(&profiles, rules.len() - 1, last.selected)
                        .validate()
                        .ok()?;
                }
                Some(Controls {
                    mac,
                    profiles,
                    rules,
                })
            })
    }
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let Controls {
        mac,
        profiles,
        rules,
    } = controls;
    ui.text(|| {
        "Open a website with a specific profile in any Space. Rules match the exact host.".into()
    })
    .style(move || style! {secondary_text:mac});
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

                let state = signal(choices(&profiles, row, rule.selected));
                let initial = format!("{row}:{}", rule.selected);
                selections.push((state.clone(), initial.clone()));
                let live = binding.clone();
                ui.choice(picker, state.clone())
                    .style(move || style! {width:160,shrink:0,enabled:live.enabled()});
                let action = binding.clone();
                effect(move || {
                    if let Some(key) = state
                        .with(|s| s.selected.clone())
                        .filter(|key| *key != initial)
                    {
                        untrack(|| action.send("profile", &key));
                    }
                });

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
    move || {
        selections
            .iter()
            .all(|(state, initial)| state.with(|s| s.selected.as_ref() == Some(initial)))
    }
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
