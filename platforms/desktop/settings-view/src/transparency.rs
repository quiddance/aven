//! General → Web transparency. The host owns the preference and nested pane.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{style, Align, Justify, Ui, Wrap};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    enabled: bool,
    readable: bool,
}

pub struct Transparency(Group<(bool, bool)>);

impl Transparency {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::mount(
            ui, window, session, emit,
            |_| "Web transparency",
            |ui, (enabled, readable), binding| {
                binding.toggle(ui, "Make supported websites transparent", "transparency", enabled, readable);
                ui.row(style! {align: Align::Center, justify: Justify::SpaceBetween, gap: 16, wrap: Wrap::Wrap}, |ui| {
                    ui.text(|| "Find supported sites and manage custom rules".into());
                    let action = binding.clone();
                    ui.button("Site Transparency", move || {
                        if readable {
                            action.send("sites", "open");
                        }
                    }).style(move || style! {enabled: readable && binding.enabled()});
                });
                || true
            },
        ).map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            (owner.matches(f.version, f.window, f.session, f.revision)
                && (f.readable || !f.enabled))
                .then_some((f.enabled, f.readable))
        })
    }
}
