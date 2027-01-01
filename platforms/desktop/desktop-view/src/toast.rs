//! One optional notification. The window owner retains the destination and lifetime.
use crate::host::object;
use aven_sidebar_ui::Id;
use aven_sidebar_view::footer::catalog_icon;
use aven_toolbar_view::Host;
use eidos::{effect, signal, style, untrack, Align, ButtonVariant, Justify, Signal, Ui};
use serde::Deserialize;
use std::{
    cell::Cell,
    rc::{Rc, Weak},
};

#[derive(Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    revision: u64,
    token: Id,
    message: String,
    icon: String,
    actionable: bool,
}

impl Frame {
    fn valid(&self) -> bool {
        let mut icon = self.icon.chars();
        self.version == 1
            && !self.message.trim().is_empty()
            && !self.message.chars().any(char::is_control)
            && matches!(icon.next(), Some('\u{E000}'..='\u{F8FF}'))
            && icon.next().is_none()
    }
}

type Action = dyn Fn(&[u8]) -> bool;
type Presence = dyn Fn(&[u8]);
struct Sink {
    action: Box<Action>,
    presence: Box<Presence>,
}
type Current = Signal<Option<Rc<Frame>>>;

pub struct ToastView {
    window: Id,
    latest: u64,
    current: Current,
    _sink: Rc<Sink>,
}

impl ToastView {
    /// Buttons can retry a rejected delivery. Presence is an ordered,
    /// synchronous update: the owner must apply it before returning or
    /// retire the frame if its transport is lost.
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        host: Host,
        action: impl Fn(&[u8]) -> bool + 'static,
        presence: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        let window = Id::try_from(window.to_owned()).ok()?;
        let current = signal(None::<Rc<Frame>>);
        let source = current.clone();
        let live = current.clone();
        let visible = current.clone();
        let callbacks = Rc::new(Sink {
            action: Box::new(action),
            presence: Box::new(presence),
        });
        let sink = Rc::downgrade(&callbacks);
        let holder = ui.for_each_keyed(
            move || source.get().into_iter().collect(),
            |frame| frame.revision,
            move |ui, frame| render(ui, host, frame.get(), live.clone(), sink.clone()),
        );
        holder.visible(move || visible.with(Option::is_some));
        Some(Self {
            window,
            latest: 0,
            current,
            _sink: callbacks,
        })
    }

    /// The owner advances the revision for each replacement and revocation.
    /// Only a displayed frame returns true. A current failure retires all controls.
    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        if revision <= self.latest {
            return false;
        }
        let data = bytes.filter(|data| data.len() <= 1 << 20);
        let frame = data.and_then(object::<Frame>);
        if let Some(frame) = &frame {
            if frame.window != self.window || frame.revision <= self.latest {
                return false;
            }
        } else {
            // Even an invalid body from another identifiable route cannot clear this one.
            #[derive(Deserialize)]
            struct Route {
                window: Id,
                revision: u64,
            }
            if data
                .and_then(object::<Route>)
                .is_some_and(|r| r.window != self.window || r.revision <= self.latest)
            {
                return false;
            }
        }
        self.latest = revision;
        let next = frame.filter(|f| f.revision == revision && f.valid());
        let shown = next.is_some();
        self.current.set(next.map(Rc::new));
        shown
    }
}

impl Drop for ToastView {
    fn drop(&mut self) {
        self.current.set(None);
    }
}

fn render(ui: &mut Ui, host: Host, frame: Rc<Frame>, current: Current, sink: Weak<Sink>) {
    let prefix = format!(
        "1|{}|{}|{}",
        frame.window.as_str(),
        frame.revision,
        frame.token.as_str()
    );
    // Activation and dismissal compete for the same single successful delivery.
    let used = Rc::new(Cell::new(false));
    let revision = frame.revision;
    let is_current = move || current.with(|f| f.as_ref().is_some_and(|f| f.revision == revision));
    let click = |action: &str| {
        let live = is_current.clone();
        let send = sink.clone();
        let gate = used.clone();
        let payload = format!("{prefix}|{action}");
        move || {
            if !live() || gate.replace(true) {
                return;
            }
            if !send
                .upgrade()
                .is_some_and(|sink| (sink.action)(payload.as_bytes()))
            {
                gate.set(false);
            }
        }
    };
    let panel = style! {
        max_width:420, min_width:0, align:Align::Center, gap:10,
        padding_x:6, padding_y:7, radius:12
    };
    let row = ui.row(panel, |ui| {
        let body = |ui: &mut Ui| {
            let glyph = frame.clone();
            catalog_icon(ui, move || glyph.icon.clone(), 16.);
            let text = frame.clone();
            ui.text(move || text.message.clone()).style(|| {
                style! {
                    font_size:13, font_weight:500, shrink:1,
                    min_width:0, character_ellipsis:true
                }
            });
        };
        let layout = || {
            style! {
                align:Align::Center, gap:10, shrink:1, min_width:0, min_height:24,
                padding_x:0, padding_y:0, button_variant:ButtonVariant::Plain
            }
        };
        if frame.actionable {
            let name = match host {
                Host::Mac => "Show opened tab",
                Host::Windows => "Switch to new tab",
            };
            let button = ui.button_content(name, click("activate"), body);
            button.style(layout);
            if matches!(host, Host::Mac) {
                button.tooltip(|| "Switch to opened tab".into());
            }
        } else {
            ui.row(layout(), body);
        }
        ui.button_content("Dismiss notification", click("dismiss"), |ui| {
            // Semibold xmark from desktop/icons/aven_font_icons.h.
            catalog_icon(ui, || "\u{F1ED}".into(), 10.);
        })
        .style(|| {
            style! {
                width:24, height:24, padding_x:0, padding_y:0, shrink:0,
                align:Align::Center, justify:Justify::Center, button_variant:ButtonVariant::Plain
            }
        });
    });
    // Observe the complete panel without adding a focus stop. Reading both
    // signals preserves the distinction between a pointer exit and a blur.
    let hovered = row.hovered();
    let focused = row.focus_within();
    let mut previous = (false, false);
    effect(move || {
        let next = (hovered.get(), focused.get());
        if next == previous {
            return;
        }
        previous = next;
        untrack(|| {
            if !used.get() && is_current() {
                if let Some(sink) = sink.upgrade() {
                    (sink.presence)(
                        format!("{prefix}|hold|{}|{}", u8::from(next.0), u8::from(next.1))
                            .as_bytes(),
                    );
                }
            }
        });
    });
}
