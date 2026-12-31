//! General settings supported by the current window. Absent fields omit controls.
use crate::preferences::{Group, Menu};
use aven_desktop_identity::Id;
use eidos::Ui;
use serde::{Deserialize, Deserializer};

const POSITION: Menu = Menu {
    field: "position",
    title: "Sidebar position",
    options: &[("left", "Left"), ("right", "Right")],
};

// An unsupported control must be omitted. Explicit null is not an option.
fn present<'de, D: Deserializer<'de>, T: Deserialize<'de>>(data: D) -> Result<Option<T>, D::Error> {
    T::deserialize(data).map(Some)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    #[serde(default, deserialize_with = "present")]
    position: Option<String>,
    #[serde(default, rename = "fullURL", deserialize_with = "present")]
    full_url: Option<bool>,
}

#[derive(Clone, PartialEq)]
struct Values {
    title: &'static str,
    position: Option<String>,
    full_url: Option<bool>,
}

pub struct SidebarSettings(Group<Values>);

impl SidebarSettings {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Values>::mount(
            ui,
            window,
            session,
            emit,
            |values| values.title,
            |ui, values, binding| {
                let ready = values.position.map(|key| POSITION.mount(ui, key, &binding));
                if let Some(checked) = values.full_url {
                    binding.toggle(
                        ui,
                        "Show full URL in the address bar",
                        "fullURL",
                        checked,
                        true,
                    );
                }
                move || ready.as_ref().is_none_or(|ready| ready())
            },
        )
        .map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision)
                || f.position
                    .as_ref()
                    .is_some_and(|key| !POSITION.options.iter().any(|(k, _)| k == key))
            {
                return None;
            }
            let title = match (f.position.is_some(), f.full_url.is_some()) {
                (true, true) => "Sidebar and address bar",
                (true, false) => "Sidebar",
                (false, true) => "Address bar",
                (false, false) => return None,
            };
            Some(Values {
                title,
                position: f.position,
                full_url: f.full_url,
            })
        })
    }
}
