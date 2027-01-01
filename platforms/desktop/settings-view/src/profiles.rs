//! The owner binds this presentation to one profile. No profile ID, path or URL is sent back.
use crate::preferences::{present, ActionTitle, Binding, Group, Menu, Object, PageStyle};
use aven_desktop_identity::Id;
use eidos::{style, Align, Choice, Ui};
use serde::Deserialize;

const PROVIDERS: &str = "Command bar search providers";

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Provider {
    name: String,
    #[serde(rename = "queryURL")]
    query_url: String,
}

fn valid_text(value: &str, limit: usize) -> bool {
    value.len() <= limit && !value.trim().is_empty() && !value.contains(char::is_control)
}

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
    #[serde(rename = "customProviders", default, deserialize_with = "present")]
    custom_providers: Option<Vec<Object<Provider>>>,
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
    custom_providers: Option<Vec<Provider>>,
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
        } else if self.custom_providers.is_some() {
            PROVIDERS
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

fn provider_rows(ui: &mut Ui, mac: bool, binding: &Binding, providers: Vec<Provider>) {
    let hint = if mac {
        "Type a provider’s name in the command bar, then press Tab to search with it."
    } else {
        "Type a provider's name in the command bar, then press Tab to search with it."
    };
    ui.text(move || hint.into())
        .style(move || style! {secondary_text:mac, font_size:if mac {12.} else {13.}});
    for (index, Provider { name, query_url }) in providers.into_iter().enumerate() {
        let remove = format!("Remove {name}");
        ui.row(style! {align:Align::Center,gap:12}, |ui| {
            ui.column(style! {grow:1,shrink:1,min_width:0,gap:3}, |ui| {
                ui.text(move || name.clone());
                let address = query_url.clone();
                let label = ui.text(move || address.clone());
                label.style(
                    move || style! {secondary_text:mac,font_size:12,character_ellipsis:true},
                );
                if !mac {
                    label.tooltip(move || query_url.clone());
                }
            });
            binding.remove_button(ui, "removeProvider", index, remove, mac);
        });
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
        let style = if mac {
            PageStyle::Link(symbol)
        } else {
            PageStyle::Open
        };
        binding.page(ui, key, title, style, true);
    }
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> impl Fn() -> bool {
    let search = controls.search();
    let before_downloads = search || controls.custom_providers.is_some();
    let download_heading =
        (before_downloads && controls.downloads()).then(|| controls.download_heading());
    let data_heading = (before_downloads || controls.downloads()) && controls.pages;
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
        binding.action_row(
            ui,
            ActionTitle::Label("Manage search engines"),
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
    if let Some(providers) = controls.custom_providers {
        if search {
            ui.text(|| PROVIDERS.into()).accessibility_heading(2);
        }
        provider_rows(ui, controls.mac, &binding, providers);
    }
    if let Some(title) = download_heading {
        ui.text(move || title.into()).accessibility_heading(2);
    }
    if let Some(name) = controls.folder {
        binding.action_row(
            ui,
            ActionTitle::Label("Download location"),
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
                            && labels.iter().all(|label| valid_text(label, 255)) =>
                    {
                        Some((labels, index))
                    }
                    _ => return None,
                };
                let custom_providers = match f.custom_providers {
                    None => None,
                    Some(rows)
                        if rows.len() <= 256
                            && rows.iter().all(|Object(provider)| {
                                valid_text(&provider.name, 255)
                                    && valid_text(&provider.query_url, 16 * 1024)
                            }) =>
                    {
                        Some(rows.into_iter().map(|Object(row)| row).collect())
                    }
                    _ => return None,
                };
                let controls = Controls {
                    custom_providers,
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
                (controls.search()
                    || controls.custom_providers.is_some()
                    || controls.downloads()
                    || controls.pages)
                    .then_some(controls)
            })
    }
}
