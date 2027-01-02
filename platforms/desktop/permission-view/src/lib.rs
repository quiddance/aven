//! Synthetic permission choices. Only the Swift owner can authorize a decision.
use aven_desktop_identity::Id;
use eidos::{signal, style, Align, Justify, Signal, Ui};
use serde::{Deserialize, Deserializer};
use std::{collections::HashSet, rc::Rc};

#[derive(Clone, Copy)]
pub enum Host {
    Mac,
    Windows,
}

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    token: Id,
    origin: String,
    #[serde(default, deserialize_with = "present")]
    embedding: Option<String>,
    message: String,
    allow: String,
    block: String,
    #[serde(default, deserialize_with = "present")]
    once: Option<String>,
    can_decide: bool,
}

fn present<'de, D: Deserializer<'de>>(d: D) -> Result<Option<String>, D::Error> {
    String::deserialize(d).map(Some)
}

impl Frame {
    fn decode(bytes: &[u8]) -> Option<Self> {
        if bytes.len() > 1 << 20 || !bytes.trim_ascii_start().starts_with(b"{") {
            return None;
        }
        let frame: Self = serde_json::from_slice(bytes).ok()?;
        let single_line = [&frame.origin, &frame.allow, &frame.block]
            .into_iter()
            .chain(&frame.once)
            .all(|s| !s.trim().is_empty() && !s.chars().any(char::is_control));
        let multiline = std::iter::once(&frame.message)
            .chain(&frame.embedding)
            .all(|s| !s.trim().is_empty() && !s.chars().any(|c| c.is_control() && c != '\n'));
        (frame.version == 1 && single_line && multiline).then_some(frame)
    }
}

#[derive(Clone, PartialEq)]
struct Panel {
    revision: u64,
    opening: u64,
    frame: Rc<Frame>,
}

type Emit = Rc<dyn Fn(u64, u64, &[u8])>;

#[derive(Clone)]
struct Gate {
    active: Signal<Option<u64>>,
    emit: Emit,
}

impl Panel {
    fn build(&self, ui: &mut Ui, host: Host, gate: &Gate) {
        let f = &self.frame;
        let mac = matches!(host, Host::Mac);
        let body = if mac {
            style! {gap:8, padding:14, width:336}
        } else {
            style! {gap:10, align:Align::Stretch}
        };
        ui.column(body, |ui| {
            let origin = f.origin.clone();
            let header = ui.text(move || origin.clone());
            if mac {
                header.accessibility_heading(2);
                header.style(|| style! {font_weight:600, font_size:13});
            }
            if let Some(text) = f.embedding.clone() {
                let embedding = ui.text(move || text.clone());
                if mac { embedding.style(|| style! {secondary_text:true, font_size:13}); }
            }
            let message = f.message.clone();
            let request = ui.text(move || message.clone());
            if mac { request.style(|| style! {font_size:13}); }

            let choice = |ui: &mut Ui, title: &str, action: &'static str| {
                let event = format!("1|{}|{}|{action}", f.window.as_str(), f.token.as_str());
                let (revision, opening) = (self.revision, self.opening);
                let click = gate.clone();
                let enabled = gate.active.clone();
                ui.button(title, move || {
                    if click.active.get() == Some(revision) {
                        click.active.set(None);
                        (click.emit)(revision, opening, event.as_bytes());
                    }
                }).style(move || {
                    let enabled = enabled.get() == Some(revision);
                    if mac { style! {enabled:enabled, min_height:28, font_size:12, font_weight:500, shrink:0} }
                    else { style! {enabled:enabled, height:34, align_self:Align::Stretch} }
                });
            };
            let once = |ui: &mut Ui| {
                if let Some(label) = &f.once { choice(ui,label,"allow-once"); }
            };
            match host {
                Host::Mac => {
                    ui.row(style! {gap:6, justify:Justify::End}, |ui| {
                        choice(ui,&f.block,"block");
                        once(ui);
                        choice(ui,&f.allow,"allow");
                    });
                }
                Host::Windows => {
                    choice(ui,&f.allow,"allow");
                    once(ui);
                    choice(ui,&f.block,"block");
                }
            }
        });
    }
}

pub struct PermissionView {
    window: Id,
    revision: u64,
    opening: u64,
    retired: u64,
    seen: HashSet<String>,
    gate: Gate,
    panels: Signal<Vec<Panel>>,
}

impl PermissionView {
    pub fn mount(
        ui: &mut Ui,
        host: Host,
        window: &str,
        emit: impl Fn(u64, u64, &[u8]) + 'static,
    ) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let panels = signal(Vec::<Panel>::new());
        let gate = Gate {
            active: signal(None),
            emit: Rc::new(emit),
        };
        let rows = panels.clone();
        let actions = gate.clone();
        // Native click events carry only a node ID. Never retarget a queued choice.
        ui.for_each_keyed(
            move || rows.get(),
            |panel| panel.revision,
            move |ui, item| {
                item.with(|panel| panel.build(ui, host, &actions));
            },
        );
        Some(Self {
            window,
            revision: 0,
            opening: 0,
            retired: 0,
            seen: HashSet::new(),
            gate,
            panels,
        })
    }

    /// A new revision invalidates every previous node. Empty bytes end the opening.
    pub fn apply(&mut self, revision: u64, opening: u64, bytes: &[u8]) -> bool {
        self.gate.active.set(None);
        self.panels.set(Vec::new());
        if revision <= self.revision {
            return false;
        }
        self.revision = revision;
        if opening == 0 || opening < self.opening {
            return false;
        }
        self.opening = opening;
        if bytes.is_empty() {
            self.retired = opening;
            return true;
        }
        if opening <= self.retired {
            return false;
        }
        let Some(frame) = Frame::decode(bytes) else {
            return false;
        };
        if frame.window != self.window || !self.seen.insert(frame.token.as_str().to_owned()) {
            return false;
        }
        self.gate.active.set(frame.can_decide.then_some(revision));
        self.panels.set(vec![Panel {
            revision,
            opening,
            frame: Rc::new(frame),
        }]);
        true
    }
}

impl Drop for PermissionView {
    fn drop(&mut self) {
        self.gate.active.set(None);
        self.panels.set(Vec::new());
    }
}
