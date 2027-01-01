//! The owner binds this presentation to one profile. No profile ID, path or URL is sent back.
use crate::preferences::{present, Binding, Group, Menu};
use aven_desktop_identity::Id;
use eidos::{style, Align, Choice, Icon, Justify, Ui};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "present")]
    engines: Option<Vec<String>>,
    #[serde(default, deserialize_with = "present")]
    selected: Option<usize>,
    #[serde(default, deserialize_with = "present")]
    suggestions: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    manage: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    ask: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    folder: Option<String>,
    #[serde(default, deserialize_with = "present")]
    pages: Option<bool>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    engines: Option<(Vec<String>, usize)>,
    suggestions: Option<bool>,
    manage: bool,
    ask: Option<bool>,
    folder: Option<String>,
    pages: bool,
}

impl Controls {
    fn search(&self) -> bool {
        self.engines.is_some() || self.suggestions.is_some() || self.manage
    }

    fn downloads(&self) -> bool {
        self.ask.is_some() || self.folder.is_some()
    }

    fn heading(&self) -> &'static str {
        if self.search() {
            "Search"
        } else if self.downloads() {
            self.download_heading()
        } else {
            "Browsing data"
        }
    }

    fn download_heading(&self) -> &'static str {
        if self.mac {
            "Tabs and downloads"
        } else {
            "Downloads"
        }
    }
}

fn page_rows(ui: &mut Ui, mac: bool, binding: &Binding) {
    let pages = [
        ("privacy", "Privacy and Security", "lock.fill"),
        ("cookies", "Third-Party Cookies", "lock.shield"),
        (
            "passwords",
            if mac { "Password Manager" } else { "Passwords" },
            "key.fill",
        ),
        (
            "payments",
            if mac {
                "More Payment Methods"
            } else {
                "Credit Cards"
            },
            "creditcard.fill",
        ),
        ("notifications", "Notifications", "bell.fill"),
        (
            "clearData",
            if mac {
                "Clear Other Browsing Data"
            } else {
                "Clear Chromium Browsing Data"
            },
            "trash",
        ),
    ];
    for (key, title, symbol) in pages {
        let action = binding.clone();
        let live = binding.clone();
        ui.row(
            style! {align: Align::Center, justify: Justify::SpaceBetween},
            |ui| {
                if !mac {
                    ui.decorative_text(move || title.into());
                }
                ui.button_content(
                    title,
                    move || action.send("page", key),
                    |ui| {
                        if mac {
                            ui.template_icon(symbol, Icon::Link);
                            ui.decorative_text(move || title.into())
                                .style(|| style! {grow: 1});
                            ui.template_icon("arrow.right", Icon::Forward);
                        } else {
                            ui.decorative_text(|| "Open".into());
                        }
                    },
                )
                .style(move || style! {grow: if mac {1} else {0}, enabled: live.enabled()});
            },
        );
    }
}

fn action_row(
    ui: &mut Ui,
    binding: &Binding,
    title: &'static str,
    label: &'static str,
    caption: String,
    request: (&'static str, &'static str),
) {
    let action = binding.clone();
    let live = binding.clone();
    ui.row(
        style! {align: Align::Center, justify: Justify::SpaceBetween},
        |ui| {
            ui.decorative_text(move || title.into());
            ui.button_content(
                label,
                move || action.send(request.0, request.1),
                |ui| {
                    ui.decorative_text(move || caption.clone())
                        .style(|| style! {shrink: 1, min_width: 0, character_ellipsis: true});
                },
            )
            .style(move || style! {max_width: 240, enabled: live.enabled()});
        },
    );
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let download_heading =
        (controls.search() && controls.downloads()).then(|| controls.download_heading());
    let data_heading = (controls.search() || controls.downloads()) && controls.pages;
    let ready = controls.engines.map(|(labels, selected)| {
        // Labels may repeat. The index identifies a choice only in this revision.
        let items = labels
            .into_iter()
            .enumerate()
            .map(|(index, label)| Choice {
                key: index.to_string(),
                label,
            })
            .collect();
        Menu::mount_choices(
            ui,
            &binding,
            "engine",
            "Search engine",
            items,
            selected.to_string(),
        )
    });
    if controls.manage {
        action_row(
            ui,
            &binding,
            "Manage search engines",
            "Manage search engines",
            "Search Settings…".into(),
            ("manage", "open"),
        );
    }
    if let Some(checked) = controls.suggestions {
        binding.toggle(
            ui,
            "Include search engine suggestions",
            "suggestions",
            checked,
            true,
        );
    }
    if let Some(title) = download_heading {
        ui.text(move || title.into()).accessibility_heading(2);
    }
    if let Some(name) = controls.folder {
        action_row(
            ui,
            &binding,
            "Download location",
            "Choose download location",
            name,
            ("folder", "choose"),
        );
    }
    if let Some(checked) = controls.ask {
        binding.toggle(ui, "Ask where to save each download", "ask", checked, true);
    }
    if data_heading {
        ui.text(|| "Browsing data".into()).accessibility_heading(2);
    }
    if controls.pages {
        page_rows(ui, controls.mac, &binding);
    }
    move || ready.as_ref().is_none_or(|ready| ready())
}

pub struct ProfileControls(Group<Controls>);

impl ProfileControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount(ui, window, session, emit, Controls::heading, render).map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0
            .apply_bounded(revision, bytes, 128 * 1024, |owner, data| {
                let f: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(f.version, f.window, f.session, f.revision)
                    || f.manage == Some(false)
                    || f.pages == Some(false)
                    || f.folder.as_deref().is_some_and(|name| {
                        name.len() > 255
                            || name.trim().is_empty()
                            || matches!(name, "." | "..")
                            || name.contains([':', '/', '\\'])
                            || name.contains(char::is_control)
                    })
                {
                    return None;
                }
                let engines = match (f.engines, f.selected) {
                    (None, None) => None,
                    (Some(labels), Some(index))
                        if labels.len() <= 256
                            && index < labels.len()
                            && labels.iter().all(|label| {
                                label.len() <= 255
                                    && !label.trim().is_empty()
                                    && !label.contains(char::is_control)
                            }) =>
                    {
                        Some((labels, index))
                    }
                    _ => return None,
                };
                let controls = Controls {
                    engines,
                    suggestions: f.suggestions,
                    manage: f.manage == Some(true),
                    mac: match f.style.as_str() {
                        "mac" => true,
                        "windows" => false,
                        _ => return None,
                    },
                    ask: f.ask,
                    folder: f.folder,
                    pages: f.pages == Some(true),
                };
                (controls.search() || controls.downloads() || controls.pages).then_some(controls)
            })
    }
}
