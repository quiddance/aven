//! The owner binds this presentation to one profile. Only the opt-in validator
//! receives raw draft text. Action messages carry no profile ID, path or URL.
use crate::preferences::{present, ActionTitle, Binding, Group, Menu, Object, PageStyle};
use crate::profile_picker::Selection;
use aven_desktop_identity::Id;
use eidos::{effect, signal, style, untrack, Align, Choice, Ui};
use serde::Deserialize;
use std::{cell::RefCell, rc::Rc};

pub(super) type ValidateProvider = dyn Fn(u64, &str, &str) -> Option<(u64, bool)>;

const PROVIDERS: &str = "Command bar search providers";

#[derive(Clone, PartialEq, Deserialize)]
#[serde(deny_unknown_fields)]
struct Provider {
    name: String,
    #[serde(rename = "queryURL")]
    query_url: String,
}

pub(super) fn valid_text(value: &str, limit: usize) -> bool {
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
    #[serde(rename = "resumeProviderDraft", default, deserialize_with = "present")]
    resume_provider_draft: Option<u64>,
    #[serde(default, deserialize_with = "present")]
    ask: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    folder: Option<String>,
    #[serde(default, deserialize_with = "present")]
    pages: Option<bool>,
}

#[derive(Clone, PartialEq)]
pub(super) struct ProviderEditor {
    revision: u64,
    mac: bool,
    // Each presentation gets its own slot, even when the text is handed on.
    text: Rc<RefCell<Option<[String; 2]>>>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    selection: Option<Selection>,
    editor: Option<ProviderEditor>,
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

#[derive(Clone, Copy, PartialEq)]
enum Validation {
    Pending,
    Duplicate,
    Invalid,
    Unavailable,
    Approved(u64),
}

impl Validation {
    fn message(self) -> &'static str {
        match self {
            Self::Duplicate => "A provider with this name already exists.",
            Self::Invalid => {
                "Enter a name and an HTTP or HTTPS query URL with {query} in its path or query."
            }
            Self::Unavailable => "Could not validate this provider. Select its profile again.",
            Self::Pending | Self::Approved(_) => "",
        }
    }
}

fn provider_form(
    ui: &mut Ui,
    binding: &Binding,
    editor: ProviderEditor,
    validate: Rc<ValidateProvider>,
) {
    let ProviderEditor {
        revision,
        mac,
        text,
    } = editor;
    let initial = text.borrow().clone();
    let fields = initial.clone().unwrap_or_default().map(signal);
    let committed = signal(initial);
    let result = signal(Validation::Pending);
    for (index, label) in ["Provider name", "Provider query URL"]
        .into_iter()
        .enumerate()
    {
        let field = ui.input(label, fields[index].clone());
        let live = binding.clone();
        field.style(move || style! {min_width:0,enabled:live.enabled()});
        let pending = result.clone();
        let edits = committed.clone();
        let active = binding.clone();
        let retained = text.clone();
        field.on_committed_edit(move |value| {
            if !active.enabled() {
                return;
            }
            // Invalidate synchronously before a queued click in the same batch.
            pending.set(Validation::Pending);
            edits.update(|pair| {
                let values = pair.get_or_insert_with(Default::default);
                values[index] = value;
                // Keep partial drafts for correction. Never fall back to an
                // older pair if the latest edit exceeds the handoff bounds.
                let [name, query] = values;
                let bounded = name.len() <= 255
                    && query.len() <= 16 * 1024
                    && !name.contains(char::is_control)
                    && !query.contains(char::is_control);
                retained.replace(bounded.then(|| values.clone()));
            });
        });
    }
    let draft = committed.clone();
    let live = binding.clone();
    let checked = result.clone();
    effect(move || {
        let Some([name, query]) = draft.get() else {
            return;
        };
        untrack(|| {
            if live.enabled() {
                checked.set(match validate(revision, &name, &query) {
                    None => {
                        text.take();
                        Validation::Unavailable
                    }
                    Some((_, true)) => Validation::Duplicate,
                    Some((0, false)) if !query.is_empty() => Validation::Invalid,
                    Some((0, false)) => Validation::Pending,
                    Some((token, false)) => Validation::Approved(token),
                });
            }
        });
    });

    // Eidos exposes marked text in the live signals, separately from commits.
    // A changing preedit must neither revalidate nor use a previous decision.
    let live = binding.clone();
    let current = move || {
        if live.enabled()
            && committed.with(|draft| {
                draft.as_ref().is_some_and(|[name, query]| {
                    fields[0].with(|v| v == name) && fields[1].with(|v| v == query)
                })
            })
        {
            result.get()
        } else {
            Validation::Pending
        }
    };
    ui.text(|| "Use {query} or %s where the search text goes, for example https://www.youtube.com/results?search_query={query}.".into())
        .style(move || style! {secondary_text:mac,font_size:if mac {12.} else {13.}});
    let read = current.clone();
    let show = current.clone();
    let feedback = ui.text(move || read().message().into());
    feedback.visible(move || !show().message().is_empty());
    if mac {
        let status = current.clone();
        feedback.style(move || {
            let invalid = status() == Validation::Invalid;
            style! {font_size:12,secondary_text:invalid,error_text:!invalid}
        });
    } else {
        feedback.style(|| style! {font_size:13});
        feedback.windows_live_polite();
    }
    let approved = current.clone();
    let action = binding.clone();
    ui.button_content(
        "Add Provider",
        move || {
            if let Validation::Approved(token) = approved() {
                action.send("addProvider", &token.to_string());
            }
        },
        |ui| {
            ui.decorative_text(|| "Add Provider".into());
        },
    )
    .style(move || style! {enabled:matches!(current(), Validation::Approved(_))});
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

fn render(
    ui: &mut Ui,
    controls: Controls,
    binding: Binding,
    validate: Option<Rc<ValidateProvider>>,
) -> impl Fn() -> bool {
    let binding = if let Some(selection) = controls.selection.clone() {
        binding.when(eidos::memo(move || selection.unchanged()))
    } else {
        binding
    };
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
        if let (Some(validate), Some(editor)) = (validate, controls.editor) {
            provider_form(ui, &binding, editor, validate);
        }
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

pub struct ProfileControls {
    group: Group<Controls>,
    can_validate: bool,
    editor: Option<ProviderEditor>,
}

impl ProfileControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Self::mount_inner(ui, window, session, signal(None), None, emit)
    }

    pub(super) fn mount_inner(
        ui: &mut Ui,
        window: &str,
        session: &str,
        active: eidos::Signal<Option<u64>>,
        validate: Option<Rc<ValidateProvider>>,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let can_validate = validate.is_some();
        let group = Group::mount_with_active(
            ui,
            window,
            session,
            active,
            emit,
            Controls::heading,
            move |ui, controls, binding| render(ui, controls, binding, validate.clone()),
        )?;
        Some(Self {
            group,
            can_validate,
            editor: None,
        })
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.group.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let previous = self.take_editor();
        self.apply_with_previous(revision, bytes, previous, None)
    }

    pub(super) fn take_editor(&mut self) -> Option<ProviderEditor> {
        self.editor.take()
    }

    pub(super) fn apply_with_previous(
        &mut self,
        revision: u64,
        bytes: Option<&[u8]>,
        previous: Option<ProviderEditor>,
        selection: Option<Selection>,
    ) -> bool {
        self.group
            .apply_bounded(revision, bytes, 128 * 1024, |owner, data| {
                let f: Frame = serde_json::from_slice(data).ok()?;
                if !owner.matches(f.version, f.window, f.session, f.revision)
                    || f.resume_provider_draft.is_some_and(|prior| {
                        prior == 0 || prior >= revision || f.custom_providers.is_none()
                    })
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
                let mac = match f.style.as_str() {
                    "mac" => true,
                    "windows" => false,
                    _ => return None,
                };
                if selection
                    .as_ref()
                    .is_some_and(|expected| mac != expected.mac)
                {
                    return None;
                }
                self.editor = (self.can_validate && custom_providers.is_some()).then(|| {
                    let initial = previous
                        .filter(|editor| {
                            Some(editor.revision) == f.resume_provider_draft && editor.mac == mac
                        })
                        .and_then(|editor| editor.text.take());
                    ProviderEditor {
                        revision,
                        mac,
                        text: Rc::new(RefCell::new(initial)),
                    }
                });
                let controls = Controls {
                    selection,
                    editor: self.editor.clone(),
                    mac,
                    custom_providers,
                    engines,
                    suggestions: f.suggestions,
                    manage: f.manage == Some(true),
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
