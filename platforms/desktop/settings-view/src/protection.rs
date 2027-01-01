//! Regular Privacy switches for Windows and the macOS fallback.
//! The owner supplies effective values and applies changes.
use crate::preferences::Group;
use aven_desktop_identity::Id;
use eidos::{style, Ui};
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

#[derive(Clone, PartialEq)]
struct Controls {
    heading: &'static str,
    ads: bool,
    trackers: bool,
    enabled: bool,
}

pub struct ProtectionControls(Group<Controls>);

impl ProtectionControls {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Controls>::mount(
            ui,
            window,
            session,
            emit,
            |controls| controls.heading,
            |ui, controls, binding| {
                binding.toggle(ui, "Block ads", "ads", controls.ads, controls.enabled);
                binding.toggle(
                    ui,
                    "Block trackers",
                    "trackers",
                    controls.trackers,
                    controls.enabled,
                );
                ui.text(|| {
                    "Ads and trackers can overlap. Reload open pages after changing these settings."
                        .into()
                })
                .style(|| style! {secondary_text:true,font_size:13});
                || true
            },
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let frame: Frame = serde_json::from_slice(data).ok()?;
            if !owner.matches(frame.version, frame.window, frame.session, frame.revision) {
                return None;
            }
            let heading = match frame.style.as_str() {
                "mac" => "Content blocking",
                "windows" => "Site protection",
                _ => return None,
            };
            Some(Controls {
                heading,
                ads: frame.ads,
                trackers: frame.trackers,
                enabled: frame.enabled,
            })
        })
    }
}
