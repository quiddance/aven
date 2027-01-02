//! Owner-selected filters for the regular Downloads header.
use super::{
    frame::{menu_label, Empty},
    Controls,
};
use eidos::{
    signal, style, Align, ButtonVariant, Color, ColorScheme, Justify, MenuItem, Signal, Ui,
};
use serde::Deserialize;
use std::rc::Rc;

pub(super) const ICON: &str = "line.3.horizontal.decrease.circle";
const NAME: &str = "Filter Downloads";
const STATES: [&str; 5] = [
    "All States",
    "In Progress",
    "Completed",
    "Cancelled",
    "Interrupted",
];
const TYPES: [&str; 7] = [
    "All Types",
    "Image",
    "Video",
    "Audio",
    "Document",
    "Archive",
    "Other",
];
const WINDOWS_TYPES: [&str; 7] = [
    "All Types",
    "Images",
    "Video",
    "Audio",
    "Documents",
    "Archives",
    "Other",
];

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Filter {
    profiles: Vec<String>,
    profile: usize,
    status: usize,
    kind: usize,
}

impl Filter {
    pub fn valid(&self) -> bool {
        // At most 146 menu records, well within the native 64 KiB budget.
        self.profiles.len() <= 128
            && self.profiles.iter().all(|s| menu_label(s))
            && self.profile <= self.profiles.len()
            && self.status < STATES.len()
            && self.kind < TYPES.len()
    }
}

type Entry = MenuItem<(u64, String, bool)>;
pub(super) type Header = Signal<Option<Rc<Grant>>>;

#[derive(PartialEq)]
pub(super) struct Grant {
    revision: u64,
    lifetime: u64,
    prefix: String,
    items: Vec<Entry>,
    pub(super) empty: Option<Empty>,
}

impl Grant {
    pub fn new(
        filter: Filter,
        empty: Option<Empty>,
        revision: u64,
        lifetime: u64,
        prefix: &str,
        mac: bool,
    ) -> Rc<Self> {
        let group = |title: &str, verb: &str, labels: Vec<String>, selected: usize| {
            MenuItem::Submenu {
                label: title.into(),
                items: labels
                    .into_iter()
                    .enumerate()
                    .map(|(index, label)| {
                        let checked = selected == index;
                        MenuItem::Action {
                            // Mac Toggle setters only accept changes to true.
                            key: (revision, format!("{verb}.{index}"), !mac || !checked),
                            label,
                            enabled: true,
                            checked: Some(checked),
                        }
                    })
                    .collect(),
            }
        };
        let mut items = vec![MenuItem::Action {
            key: (revision, "reset".into(), true),
            label: "All Downloads".into(),
            enabled: true,
            checked: None,
        }];
        if mac {
            items.push(MenuItem::Separator);
        }
        let labels = std::iter::once("All Profiles".into())
            .chain(filter.profiles)
            .collect();
        items.push(group("Profile", "profile", labels, filter.profile));
        items.push(group(
            "Status",
            "status",
            STATES.map(String::from).into(),
            filter.status,
        ));
        let types = if mac { TYPES } else { WINDOWS_TYPES };
        items.push(group(
            "File Type",
            "kind",
            types.map(String::from).into(),
            filter.kind,
        ));
        Rc::new(Self {
            revision,
            lifetime,
            prefix: format!("{prefix}|filter"),
            items,
            empty,
        })
    }
}

pub(super) fn mount(
    ui: &mut Ui,
    controls: Controls,
    narrow: Signal<bool>,
    field: impl FnOnce(&mut Ui),
) -> Header {
    let header: Header = signal(None);
    let visible = header.clone();
    let current = header.clone();
    ui.row(style! {align:Align::Center,padding_x:12,gap:8}, |ui| {
        ui.column(style! {grow:1,shrink:1,min_width:0}, field);
        ui.show_when(
            move || visible.with(Option::is_some),
            move |ui| {
                mount_button(ui, &controls, &current, narrow.clone());
            },
        );
    });
    header
}

fn mount_button(ui: &mut Ui, controls: &Controls, current: &Header, narrow: Signal<bool>) {
    let mac = controls.host.mac();
    let read = current.clone();
    let selected = current.clone();
    let gate = controls.clone();
    let button = ui.menu_button_content(
        NAME,
        move || read.with(|grant| grant.as_ref().map(|g| g.items.clone()).unwrap_or_default()),
        move |(rev, verb, allowed)| {
            if let Some(grant) = selected.get().filter(|g| allowed && g.revision == rev) {
                gate.dispatch(rev, grant.lifetime, &grant.prefix, &verb);
            }
        },
        |ui| {
            #[cfg(target_vendor = "apple")]
            if mac {
                let compact = narrow.clone();
                ui.required_template_icon(ICON, "");
                ui.show_when(
                    move || !compact.get(),
                    |ui| {
                        ui.text(|| "Filter".into())
                            .style(|| style! {font_size:13,font_weight:500});
                    },
                );
                return;
            }
            ui.decorative_text(|| "\u{F0DB}".into()).style(|| {
                style! {
                    font_family:"ms-appx:///AvenIcons.ttf#Aven Interface Icons",
                    font_size:16, secondary_text:true
                }
            });
        },
    );
    button.tooltip(|| NAME.into());
    let active = controls.active.clone();

    let scheme = ui.color_scheme();
    button.style(move || {
        let mut style = style! {padding:0,align:Align::Center,justify:Justify::Center,
        button_variant:ButtonVariant::Plain, enabled:active.get().is_some()};
        if mac {
            style.height = Some(42.);
            style.radius = Some(12.);
            style.background = Some(Color(if scheme.get() == Some(ColorScheme::Dark) {
                0xffffff0f
            } else {
                0x0000000f
            }));
            if narrow.get() {
                style.width = Some(36.);
            } else {
                style.padding_x = Some(12.);
                style.gap = 6.;
            }
        } else {
            style.width = Some(28.);
            style.height = Some(28.);
        }
        style
    });
}
