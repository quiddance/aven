//! Shared Settings results and the Windows header. The Swift owner supplies search results and Back availability.
//! The native search adapter must retain the exact suggestions shown for each event.
mod mac;
pub use mac::{MacEvent, MacSearch};
mod search;
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, ButtonVariant, Justify, SearchSuggestions, Signal, Ui};
use serde::{Deserialize, Deserializer};
use std::rc::Rc;

const ICON_FONT: &str = "ms-appx:///AvenIcons.ttf#Aven Interface Icons";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    back: bool,
    rows: Vec<String>,
    #[serde(default, deserialize_with = "present")]
    empty: Option<String>,
}

fn present<'de, D: Deserializer<'de>>(d: D) -> Result<Option<String>, D::Error> {
    String::deserialize(d).map(Some)
}

impl Frame {
    fn decode(data: &[u8], owner: &Results) -> Option<Self> {
        if data.len() > 32 * 1024 || !data.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(data).ok()?;
        let valid = frame.version == 1
            && frame.window == owner.window
            && frame.session == owner.session
            && frame.revision == owner.latest
            && frame.rows.len() <= 64
            && frame.rows.iter().all(|row| {
                row.len() <= 256 && !row.trim().is_empty() && !row.chars().any(char::is_control)
            })
            && frame
                .empty
                .as_deref()
                .is_none_or(|s| frame.rows.is_empty() && s == "No matching settings");
        valid.then_some(frame)
    }
}

/// Immutable result set. The empty message is informational and has no selectable index.
pub struct Suggestions {
    rows: Vec<String>,
    empty: Option<String>,
}

impl Suggestions {
    pub fn rows(&self) -> &[String] {
        &self.rows
    }
    pub fn empty_message(&self) -> Option<&str> {
        self.empty.as_deref()
    }
}

pub enum Choice {
    /// Also used for Enter on a selected native suggestion.
    Pick(usize),
    /// Bare Enter leaves selection to the owner.
    Enter,
}

type Emit = Rc<dyn Fn(&[u8])>;

#[derive(Clone)]
struct Gate {
    active: Signal<Option<u64>>,
    prefix: String,
    emit: Emit,
}

fn popup(revision: u64, shown: Option<&Suggestions>) -> SearchSuggestions {
    shown.map_or_else(SearchSuggestions::default, |list| SearchSuggestions {
        items: list
            .rows
            .iter()
            .enumerate()
            .map(|(index, label)| eidos::Choice {
                key: format!("{revision}:{index}"),
                label: label.clone(),
            })
            .collect(),
        empty_label: list.empty.clone(),
        open: true,
    })
}

impl Gate {
    fn submit(&self, revision: u64, popup: &Signal<SearchSuggestions>, key: Option<&str>) {
        let action = popup.with(|results| {
            if !results.open || results.items.is_empty() {
                return None;
            }
            match key {
                None => Some("enter".to_owned()),
                Some(key) => results
                    .items
                    .iter()
                    .position(|item| item.key == key)
                    .map(|index| format!("pick:{index}")),
            }
        });
        if let Some(action) = action {
            self.send(revision, &action);
        }
    }

    fn send(&self, revision: u64, action: &str) -> bool {
        if self.active.get() != Some(revision) {
            return false;
        }
        self.active.set(None);
        (self.emit)(format!("{}|{revision}|{action}", self.prefix).as_bytes());
        true
    }
}

struct Results {
    window: Id,
    session: Id,
    latest: u64,
    gate: Gate,
    suggestions: Option<Rc<Suggestions>>,
    back: bool,
}

impl Results {
    fn new(window: &str, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let session = Id::try_from(session.to_owned()).ok()?;
        let gate = Gate {
            active: signal(None),
            prefix: format!("1|{}|{}", window.as_str(), session.as_str()),
            emit: Rc::new(emit),
        };
        Some(Self {
            window,
            session,
            latest: 0,
            gate,
            suggestions: None,
            back: false,
        })
    }

    fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.gate.active.set(None);
        self.suggestions = None;
        let incoming = if revision > self.latest {
            self.latest = revision;
            bytes.and_then(|data| Frame::decode(data, self))
        } else {
            None
        };
        let Some(frame) = incoming else {
            return false;
        };
        if !frame.rows.is_empty() || frame.empty.is_some() {
            self.suggestions = Some(Rc::new(Suggestions {
                rows: frame.rows,
                empty: frame.empty,
            }));
        }
        self.back = frame.back;
        self.gate.active.set(Some(revision));
        true
    }

    /// None means close the native suggestion list.
    fn suggestions(&self) -> Option<Rc<Suggestions>> {
        self.suggestions
            .clone()
            .filter(|_| self.gate.active.get() == Some(self.latest))
    }

    /// Pass the snapshot captured with the native list, never a fresh lookup by title.
    fn choose(&self, shown: &Rc<Suggestions>, choice: Choice) -> bool {
        if shown.rows.is_empty()
            || !self
                .suggestions
                .as_ref()
                .is_some_and(|live| Rc::ptr_eq(live, shown))
        {
            return false;
        }
        match choice {
            Choice::Pick(index) if index < shown.rows.len() => {
                self.gate.send(self.latest, &format!("pick:{index}"))
            }
            Choice::Pick(_) => false,
            Choice::Enter => self.gate.send(self.latest, "enter"),
        }
    }
}

pub struct WindowsHeader {
    results: Results,
    buttons: Signal<Vec<(u64, bool)>>,
    search: Option<search::Search>,
}

impl WindowsHeader {
    /// Mount only the Back slot. Check the packaged regular arrow.left glyph first.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        available: impl Fn(&str) -> bool,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let results = Results::new(window, session, emit)?;
        if !available("arrow.left") {
            return None;
        }
        let buttons = signal(Vec::<(u64, bool)>::new());
        let read = buttons.clone();
        let actions = results.gate.clone();
        // Never retarget a queued native click to a different Back destination.
        ui.for_each_keyed(
            move || read.get(),
            |(revision, _)| *revision,
            move |ui, item| {
                let (revision, back) = item.get();
                let click = actions.clone();
                let active = actions.active.clone();
                let button = ui.button_content(
                    "Back",
                    move || {
                        if back {
                            click.send(revision, "back");
                        }
                    },
                    |ui| {
                        ui.decorative_text(|| "\u{F018}".into()).style(|| {
                            style! {
                                font_family: ICON_FONT,
                                font_size: 16
                            }
                        });
                    },
                );
                button.style(move || {
                    style! {
                        width: 34, height: 32, padding: 0,
                        align: Align::Center, justify: Justify::Center,
                        button_variant: ButtonVariant::Plain,
                        enabled: back && active.get() == Some(revision)
                    }
                });
            },
        );
        Some(Self {
            results,
            buttons,
            search: None,
        })
    }

    /// A missing or rejected frame revokes both paths, including inside a native batch.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        eidos::batch(|| self.deliver(revision, bytes))
    }

    fn deliver(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if !self.results.apply(revision, bytes) {
            if let Some(search) = &self.search {
                search.retire();
            }
            self.buttons.set(Vec::new());
            return false;
        }
        if let Some(search) = &self.search {
            search.present(revision, self.results.suggestions.as_deref());
        }
        self.buttons.set(vec![(revision, self.results.back)]);
        true
    }

    pub fn suggestions(&self) -> Option<Rc<Suggestions>> {
        self.results.suggestions()
    }

    /// Use the handle retained with the original native list.
    pub fn choose(&self, shown: &Rc<Suggestions>, choice: Choice) -> bool {
        self.results.choose(shown, choice)
    }
}

impl Drop for WindowsHeader {
    fn drop(&mut self) {
        if let Some(search) = &self.search {
            search.retire();
        }
        self.results.gate.active.set(None);
        self.buttons.set(Vec::new());
    }
}

/// One explicit Mac search opening. No permanent field, header or native focus effects.
/// Use a fresh owner session per opening and discard this binding on teardown.
pub struct TransientSearch {
    results: Option<Results>,
    stamp: Option<Stamp>,
}

/// Capture with the rendered frame, even when there is no suggestion list.
#[derive(Clone)]
pub struct Stamp(Rc<()>);

impl TransientSearch {
    pub fn open(window: &str, session: &str, emit: impl Fn(&[u8]) + 'static) -> Option<Self> {
        Some(Self {
            results: Some(Results::new(window, session, emit)?),
            stamp: None,
        })
    }

    /// Missing, malformed and stale frames revoke all displayed actions.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        let accepted = self
            .results
            .as_mut()
            .is_some_and(|results| results.apply(revision, bytes));
        self.stamp = accepted.then(|| Stamp(Rc::new(())));
        accepted
    }

    pub fn stamp(&self) -> Option<Stamp> {
        self.stamp.clone()
    }

    fn current(&self, stamp: &Stamp) -> bool {
        self.stamp
            .as_ref()
            .is_some_and(|live| Rc::ptr_eq(&live.0, &stamp.0))
    }

    pub fn suggestions(&self) -> Option<Rc<Suggestions>> {
        self.results.as_ref()?.suggestions()
    }

    /// Retain the original handle across native input delivery.
    pub fn choose(&self, shown: &Rc<Suggestions>, choice: Choice) -> bool {
        self.results
            .as_ref()
            .is_some_and(|results| results.choose(shown, choice))
    }

    pub fn back_available(&self) -> bool {
        self.results.as_ref().is_some_and(|results| {
            results.back && results.gate.active.get() == Some(results.latest)
        })
    }

    pub fn back(&self, stamp: &Stamp) -> bool {
        self.current(stamp)
            && self
                .results
                .as_ref()
                .is_some_and(|results| results.back && results.gate.send(results.latest, "back"))
    }

    /// Native dismissal is out of band. Also accept dismissal after a consumed action.
    pub fn dismiss(&mut self, stamp: &Stamp) -> bool {
        if !self.current(stamp) {
            return false;
        }
        self.stamp = None;
        self.results = None;
        true
    }
}
