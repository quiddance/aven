//! Inactive address action. Aven owns the label, security decision and native editor.
use aven_desktop_identity::Id;
use eidos::{signal, Signal, Ui};
use serde::Deserialize;
use std::{cell::Cell, rc::Rc};

#[derive(Clone, Copy)]
pub enum Host {
    Mac,
    Windows,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    token: Id,
    label: String,
    hint: String,
}

impl Frame {
    fn decode(bytes: &[u8]) -> Option<Self> {
        if bytes.len() > 1 << 20 || !bytes.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(bytes).ok()?;
        (frame.version == 1
            && !frame.label.trim().is_empty()
            && !frame.label.chars().any(char::is_control)
            && matches!(frame.hint.as_str(), "" | "Connection is not secure"))
        .then_some(frame)
    }

    fn name(&self, host: Host) -> String {
        match host {
            Host::Mac => "Address bar".into(),
            Host::Windows if self.hint.is_empty() => self.label.clone(),
            Host::Windows => format!("Not secure, {}", self.label),
        }
    }
}

#[derive(Clone, PartialEq)]
struct Item {
    lifetime: u64,
    revision: u64,
    label: String,
    name: String,
    hint: String,
    event: String,
}

pub struct AddressView {
    host: Host,
    window: Id,
    revision: u64,
    context: u64,
    token: Option<Id>,
    active: Rc<Cell<Option<u64>>>,
    items: Signal<Vec<Item>>,
}

impl AddressView {
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let items = signal(Vec::<Item>::new());
        let rows = items.clone();
        let active = Rc::new(Cell::new(None));
        let current = active.clone();
        let emit = Rc::new(emit);
        ui.for_each_keyed(
            move || rows.get(),
            |item| item.lifetime,
            move |ui, item| {
                let live = current.clone();
                let send = emit.clone();
                let click = item.clone();
                let title = item.clone();
                let button = ui.button_content(
                    item.with(|b| b.name.clone()),
                    move || {
                        let event = click
                            .with(|b| (live.get() == Some(b.revision)).then(|| b.event.clone()));
                        if let Some(event) = event {
                            live.set(None);
                            send(event.as_bytes());
                        }
                    },
                    move |ui| {
                        ui.text(move || title.with(|b| b.label.clone()));
                    },
                );
                if matches!(host, Host::Windows) {
                    let tooltip = item.clone();
                    button.tooltip(move || tooltip.with(|b| b.label.clone()));
                }
                let label = item.clone();
                button.button_accessible_label(move || label.with(|b| b.name.clone()));
                button.button_accessible_hint(move || item.with(|b| b.hint.clone()));
            },
        );
        Some(Self {
            host,
            window,
            revision: 0,
            context: 0,
            token: None,
            active,
            items,
        })
    }

    /// Increase revision on every delivery and context on every target change.
    /// Rejection or absence clears the old action, even inside an outer Eidos batch.
    pub fn apply(&mut self, revision: u64, context: u64, bytes: Option<&[u8]>) -> bool {
        self.active.set(None);
        let newer = revision > self.revision;
        let frame = bytes
            .filter(|_| newer && context > 0 && context >= self.context)
            .and_then(Frame::decode)
            .filter(|f| f.window == self.window && Some(&f.token) != self.token.as_ref());
        let same = context == self.context;
        if newer {
            self.revision = revision;
            self.context = self.context.max(context);
        }
        let Some(frame) = frame else {
            self.items.set(Vec::new());
            return false;
        };
        let lifetime = self.items.with(|items| {
            items
                .first()
                .filter(|_| same)
                .map_or(revision, |b| b.lifetime)
        });
        let item = Item {
            lifetime,
            revision,
            event: format!(
                "1|{}|{}|edit-current",
                self.window.as_str(),
                frame.token.as_str()
            ),
            name: frame.name(self.host),
            label: frame.label,
            hint: match self.host {
                Host::Windows if frame.hint.is_empty() => "Open Location".into(),
                _ => frame.hint,
            },
        };
        self.token = Some(frame.token);
        self.active.set(Some(revision));
        self.items.set(vec![item]);
        true
    }
}

impl Drop for AddressView {
    fn drop(&mut self) {
        self.active.set(None);
        self.items.set(Vec::new());
    }
}
