//! The owner binds this presentation to one profile. No profile ID, path or URL is sent back.
use crate::preferences::{present, Binding, Group};
use aven_desktop_identity::Id;
use eidos::{style, Align, Icon, Justify, Ui};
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
    ask: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    folder: Option<String>,
    #[serde(default, deserialize_with = "present")]
    pages: Option<bool>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    ask: Option<bool>,
    folder: Option<String>,
    pages: bool,
}

impl Controls {
    fn downloads(&self) -> bool {
        self.ask.is_some() || self.folder.is_some()
    }

    fn heading(&self) -> &'static str {
        if !self.downloads() {
            "Browsing data"
        } else if self.mac {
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

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let second_heading = controls.downloads() && controls.pages;
    if let Some(name) = controls.folder {
        let action = binding.clone();
        let live = binding.clone();
        ui.row(
            style! {align: Align::Center, justify: Justify::SpaceBetween},
            |ui| {
                ui.decorative_text(|| "Download location".into());
                ui.button_content(
                    "Choose download location",
                    move || action.send("folder", "choose"),
                    |ui| {
                        ui.decorative_text(move || name.clone())
                            .style(|| style! {shrink: 1, min_width: 0, character_ellipsis: true});
                    },
                )
                .style(move || style! {max_width: 240, enabled: live.enabled()});
            },
        );
    }
    if let Some(checked) = controls.ask {
        binding.toggle(ui, "Ask where to save each download", "ask", checked, true);
    }
    if second_heading {
        ui.text(|| "Browsing data".into()).accessibility_heading(2);
    }
    if controls.pages {
        page_rows(ui, controls.mac, &binding);
    }
    || true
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
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision)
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
            let controls = Controls {
                mac: match f.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                },
                ask: f.ask,
                folder: f.folder,
                pages: f.pages == Some(true),
            };
            (controls.downloads() || controls.pages).then_some(controls)
        })
    }
}
