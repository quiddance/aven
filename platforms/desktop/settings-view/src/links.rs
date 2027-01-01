//! Glance, Quick View and link routing share a single, owner-scoped Settings revision.
use crate::preferences::{present, Binding, Group, Menu};
use eidos::{style, Align, Icon, Justify, Ui, Wrap};
use serde::Deserialize;

const ARCHIVE: Menu = Menu {
    field: "archive",
    title: "Archive inactive Glance windows after",
    options: &[
        ("0", "Never"),
        ("1", "1 hour"),
        ("6", "6 hours"),
        ("12", "12 hours"),
        ("24", "24 hours"),
        ("168", "7 days"),
        ("720", "30 days"),
    ],
};

fn hover_menu(mac: bool) -> Menu {
    Menu {
        field: "hover",
        title: "Preview links on hover",
        options: if mac {
            &[
                ("shift", "Hold Shift"),
                ("option", "Hold Option"),
                ("control", "Hold Control"),
                ("command", "Hold Command"),
                ("off", "Off"),
            ]
        } else {
            &[
                ("shift", "Shift"),
                ("option", "Alt"),
                ("control", "Control"),
                ("command", "Windows"),
                ("off", "Off"),
            ]
        },
    }
}

#[derive(Clone, Deserialize, PartialEq)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: String,
    session: String,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "present")]
    open_glance: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    global: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    global_disabled: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    shortcut: Option<String>,
    #[serde(default, deserialize_with = "present")]
    modifier: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    external: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    archive: Option<u16>,
    #[serde(default, deserialize_with = "present")]
    hover: Option<String>,
    #[serde(default, deserialize_with = "present")]
    shift: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    pinned: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    websites: Option<bool>,
    #[serde(default, deserialize_with = "present")]
    traffic: Option<bool>,
}

impl Frame {
    fn glance(&self) -> bool {
        self.open_glance.is_some()
            || self.global.is_some()
            || self.modifier.is_some()
            || self.external.is_some()
            || self.archive.is_some()
    }

    fn quick_view(&self) -> bool {
        self.hover.is_some() || self.shift.is_some() || self.pinned.is_some()
    }

    fn first_heading(&self) -> &'static str {
        if self.glance() {
            "Glance"
        } else if self.quick_view() {
            "Quick View"
        } else if self.style == "mac" {
            "Link routing"
        } else if self.websites.is_some() {
            "Website Profiles"
        } else {
            "Traffic Control"
        }
    }

    fn valid(&self) -> bool {
        matches!(self.style.as_str(), "mac" | "windows")
            && (self.glance()
                || self.quick_view()
                || self.websites.is_some()
                || self.traffic.is_some())
            && self.websites != Some(false)
            && self.traffic != Some(false)
            && self.open_glance != Some(false)
            && self
                .global_disabled
                .is_none_or(|disabled| disabled && self.global == Some(false))
            && self.shortcut.as_ref().is_none_or(|key| {
                self.global.is_some()
                    && key.len() <= 128
                    && !key.trim().is_empty()
                    && !key.contains(char::is_control)
            })
            && self.archive.is_none_or(|hours| {
                let key = hours.to_string();
                ARCHIVE.options.iter().any(|(k, _)| *k == key)
            })
            && self.hover.as_ref().is_none_or(|key| {
                hover_menu(self.style == "mac")
                    .options
                    .iter()
                    .any(|(k, _)| k == key)
            })
    }
}

fn render(ui: &mut Ui, frame: Frame, binding: Binding) -> impl Fn() -> bool {
    let mac = frame.style == "mac";
    let second_heading = frame.glance() && frame.quick_view();
    let first = frame.first_heading();
    if frame.open_glance == Some(true) {
        ui.row(style! {align: Align::Center, justify: Justify::SpaceBetween, gap: 12, wrap: Wrap::Wrap}, |ui| {
            if mac {
                ui.template_icon("macwindow.on.rectangle", Icon::Link)
                    .style(|| style! {width: 19, height: 19});
            }
            ui.text(|| "A small window for quick lookups. Move it into a Space to keep it.".into())
                .style(|| style! {grow: 1, shrink: 1, secondary_text: true});
            let action = binding.clone();
            let live = binding.clone();
            ui.button("Open Glance", move || action.send("openGlance", "1"))
                .style(move || style! {enabled: live.enabled()});
        });
    }
    if let Some(checked) = frame.global {
        let title = frame.shortcut.map_or_else(
            || {
                if mac {
                    "Open Glance with a shortcut in any app"
                } else {
                    "Use the Glance shortcut in any app"
                }
                .to_string()
            },
            |key| format!("Open Glance with {key} in any app"),
        );
        binding.toggle(
            ui,
            title,
            "global",
            checked,
            frame.global_disabled != Some(true),
        );
    }
    if let Some(checked) = frame.modifier {
        let keys = if mac { "⌥⌘" } else { "Control + Alt" };
        binding.toggle(
            ui,
            format!("Open Glance when clicking links with {keys} held"),
            "modifier",
            checked,
            true,
        );
    }
    if let Some(checked) = frame.external {
        binding.toggle(
            ui,
            "Links from other apps open in Glance",
            "external",
            checked,
            true,
        );
    }
    let archive = frame
        .archive
        .map(|hours| ARCHIVE.mount(ui, hours.to_string(), &binding));
    if second_heading {
        ui.text(|| "Quick View".into()).accessibility_heading(2);
    }
    let hover = frame
        .hover
        .map(|key| hover_menu(mac).mount(ui, key, &binding));
    if let Some(checked) = frame.shift {
        binding.toggle(
            ui,
            if mac {
                "Open Quick View when clicking links with Shift held"
            } else {
                "Shift-click opens Quick View"
            },
            "shift",
            checked,
            true,
        );
    }
    if let Some(checked) = frame.pinned {
        binding.toggle(
            ui,
            if mac {
                "Preview links that open a new tab or window from pinned tabs"
            } else {
                "Preview new-tab or window links from pinned tabs"
            },
            "pinned",
            checked,
            true,
        );
    }
    let heading = |ui: &mut Ui, name: &'static str| {
        // Group mounted the first available heading as its reveal target.
        if name != first {
            ui.text(move || name.into()).accessibility_heading(2);
        }
    };
    if mac && (frame.websites.is_some() || frame.traffic.is_some()) {
        heading(ui, "Link routing");
    }
    if frame.websites.is_some() {
        if !mac {
            heading(ui, "Website Profiles");
            ui.text(|| "Rules match the exact website host and apply in every Space. Private browsing keeps its own profile.".into())
                .style(|| style! {font_size:12, secondary_text:true});
        }
        launcher(
            ui,
            &binding,
            "websites",
            mac,
            (
                "Choose which profile opens each website.",
                "Website Profiles…",
            ),
            (
                "Open websites with a specific browsing profile",
                "Website Profiles",
            ),
        );
    }
    if frame.traffic.is_some() {
        if !mac {
            heading(ui, "Traffic Control");
        }
        launcher(
            ui,
            &binding,
            "traffic",
            mac,
            (
                "Choose which Space receives links from other apps.",
                "Traffic Control…",
            ),
            (
                "Route links from other apps to Spaces",
                "Manage Traffic Control",
            ),
        );
        if mac {
            ui.text(|| concat!(
                "Traffic Control rules take priority over the default external-link behavior. ",
                "Aven receives external web links when it is your default browser, or when another app explicitly opens them in Aven."
            ).into()).style(|| style! {font_size:12, secondary_text:true});
        }
    }
    move || {
        archive.as_ref().is_none_or(|ready| ready()) && hover.as_ref().is_none_or(|ready| ready())
    }
}

fn launcher(
    ui: &mut Ui,
    binding: &Binding,
    target: &'static str,
    mac: bool,
    mac_labels: (&'static str, &'static str),
    windows_labels: (&'static str, &'static str),
) {
    let (description, name) = if mac { mac_labels } else { windows_labels };
    let title = if mac { name } else { "Manage" };
    let action = binding.clone();
    let live = binding.clone();
    ui.row(
        style! {align:Align::Center, justify:Justify::SpaceBetween, gap:16, wrap:Wrap::Wrap},
        |ui| {
            ui.text(move || description.into())
                .style(|| style! {grow:1, min_width:0, shrink:1});
            ui.button_content(
                name,
                move || action.send("routing", target),
                |ui| {
                    ui.decorative_text(move || title.into());
                },
            )
            .style(move || style! {enabled:live.enabled()});
        },
    );
}

pub struct LinksSettings(Group<Frame>);

impl LinksSettings {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Group::<Frame>::mount(ui, window, session, emit, Frame::first_heading, render).map(Self)
    }

    pub fn reveal(&self, revision: u64) -> bool {
        self.0.reveal(revision)
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.0.apply(revision, bytes, |owner, data| {
            let f: Frame = serde_json::from_slice(data).ok()?;
            let window = f.window.clone().try_into().ok()?;
            let session = f.session.clone().try_into().ok()?;
            (owner.matches(f.version, window, session, f.revision) && f.valid()).then_some(f)
        })
    }
}
