//! Inactive App Icon picker. Only the owner may preview or commit a selection.
use crate::preferences::{present, symbol, Binding, Group, Object};
use aven_desktop_identity::Id;
use eidos::{
    signal, style, Align, ButtonVariant, Element, GridTrack, Image, ImageFit, ImageSource,
    ImageStatus, Justify, Position, Ui,
};
use serde::Deserialize;

struct Preset {
    key: &'static str,
    title: &'static str,
    bytes: &'static [u8],
}

const PRESETS: [Preset; 4] = [
    Preset {
        key: "ivory",
        title: "Ivory",
        bytes: include_bytes!("../../../../assets/aven-icon/fold/ivory.png"),
    },
    Preset {
        key: "cobalt",
        title: "Cobalt",
        bytes: include_bytes!("../../../../assets/aven-icon/fold/cobalt.png"),
    },
    Preset {
        key: "midnight",
        title: "Midnight",
        bytes: include_bytes!("../../../../assets/aven-icon/fold/midnight.png"),
    },
    Preset {
        key: "ember",
        title: "Ember",
        bytes: include_bytes!("../../../../assets/aven-icon/fold/ember.png"),
    },
];

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Frame {
    version: u8,
    window: Id,
    session: Id,
    revision: u64,
    style: String,
    #[serde(default, deserialize_with = "present")]
    current: Option<String>,
    #[serde(default, deserialize_with = "present")]
    preview: Option<String>,
    enabled: bool,
    choices: Vec<Object<Choice>>,
    can_apply: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Choice {
    preset: String,
    artwork: bool,
}

#[derive(Clone, PartialEq)]
struct Tile {
    index: usize,
    source: Option<ImageSource>,
}

#[derive(Clone, PartialEq)]
struct Controls {
    mac: bool,
    current: Option<usize>,
    preview: Option<usize>,
    enabled: bool,
    tiles: Vec<Tile>,
    can_apply: bool,
}

pub struct IconPresets {
    group: Group<Controls>,
    // Eidos keys registered resources by source identity. Keep the immutable
    // sources across revisions, while letting Eidos retire unused bindings.
    sources: [Option<ImageSource>; PRESETS.len()],
}

impl IconPresets {
    pub fn mount(
        ui: &mut Ui,
        window: &str,
        session: &str,
        emit: impl Fn(&[u8]) + 'static,
    ) -> Option<Self> {
        Some(Self {
            group: Group::mount_with_target(ui, window, session, signal(None), emit, render)?,
            sources: PRESETS.map(|preset| ImageSource::from_static(preset.bytes).ok()),
        })
    }

    pub fn apply(&mut self, revision: u64, bytes: Option<&[u8]>) -> bool {
        self.group.apply(revision, bytes, |owner, bytes| {
            let f: Frame = serde_json::from_slice(bytes).ok()?;
            if !owner.matches(f.version, f.window, f.session, f.revision) {
                return None;
            }
            let mac = match f.style.as_str() {
                "mac" => true,
                "windows" => false,
                _ => return None,
            };
            let index = |name: &str| PRESETS.iter().position(|p| p.key == name);
            let (current, preview) = match (f.current, f.preview) {
                (Some(c), Some(p)) => (Some(index(&c)?), Some(index(&p)?)),
                (None, None) if !mac && !f.enabled => (None, None),
                _ => return None,
            };
            // Strictly increasing indices also cap the row at four distinct tiles.
            let mut tiles = Vec::new();
            let mut next = 0;
            for Object(choice) in f.choices {
                let i = index(&choice.preset)?;
                if i < next || (mac && !choice.artwork) {
                    return None;
                }
                next = i + 1;
                let source = if choice.artwork {
                    Some(self.sources[i].clone()?)
                } else {
                    None
                };
                tiles.push(Tile { index: i, source });
            }
            let available = tiles.iter().any(|t| Some(t.index) == preview);
            if (mac && (tiles.len() != PRESETS.len() || current != preview))
                || (current != preview && !available)
                || f.can_apply != (!mac && f.enabled && available)
            {
                return None;
            }
            Some(Controls {
                mac,
                current,
                preview,
                enabled: f.enabled,
                tiles,
                can_apply: f.can_apply,
            })
        })
    }

    pub fn clear(&mut self) {
        self.apply(0, None);
    }
}

fn render(ui: &mut Ui, controls: Controls, binding: Binding) -> (Element, impl Fn() -> bool) {
    let mac = controls.mac;
    let pane = ui.column(style! {gap:if mac{10}else{12}}, |ui| {
        if let Some(i) = controls.preview.filter(|_| mac) {
            ui.row(style! {justify:Justify::Center}, |ui| {
                artwork(
                    ui,
                    controls.tiles[i].source.clone(),
                    232.,
                    Some(PRESETS[i].title),
                );
            });
        } else {
            ui.text(|| "Select an icon to preview, then choose Apply.".into());
        }
        if !controls.tiles.is_empty() {
            let grid = if mac {
                style! {gap:10,grid_columns:vec![GridTrack::points(80.);4],justify:Justify::Center}
            } else {
                style! {gap:12,grid_columns:vec![GridTrack::fraction(1.);2]}
            };
            ui.grid(grid, |ui| {
                for tile in &controls.tiles {
                    button(ui, tile, &controls, &binding);
                }
            });
        }
        if !mac {
            windows_details(ui, &controls, &binding);
        }
    });
    (pane, || true)
}

fn artwork(ui: &mut Ui, source: Option<ImageSource>, size: f32, description: Option<&'static str>) {
    let missing = signal(source.is_none());
    ui.stack(
        style! {height:size,align:Align::Center,justify_items:Align::Center},
        |ui| {
            if let Some(source) = source {
                let failed = missing.clone();
                ui.image(
                    move || Image {
                        source: source.clone(),
                        fit: ImageFit::Contain,
                        description: description.map(str::to_owned),
                    },
                    move |status| failed.set(matches!(status, ImageStatus::Failed(_))),
                )
                .style(move || style! {width:size,height:size});
            }
            ui.show_when(
                move || missing.get(),
                |ui| {
                    ui.text(|| "Preview unavailable".into())
                        .style(|| style! {font_size:12,secondary_text:true});
                },
            );
        },
    );
}

fn button(ui: &mut Ui, tile: &Tile, controls: &Controls, binding: &Binding) {
    let Preset { title, key, .. } = PRESETS[tile.index];
    let selected = Some(tile.index) == controls.preview;
    let mac = controls.mac;
    let enabled = controls.enabled;
    let label = if selected && !mac {
        format!("{title}, selected")
    } else {
        title.into()
    };
    let live = binding.clone();
    let button = ui.button_content(
        label,
        dispatch(binding, enabled, "select", key),
        |ui| {
            ui.column(
                style! {grow:1,align:Align::Center,justify:Justify::Center,gap:if mac{3}else{10},
                radius:if mac{12}else{7},border_width:if selected{2}else{0},focus_border:selected},
                |ui| {
                    artwork(ui, tile.source.clone(), if mac { 54. } else { 56. }, None);
                    ui.decorative_text(move || title.into()).style(move || {
                        style! {font_size:if mac{11}else{14},font_weight:if mac && selected{600}else{400}}
                    });
                    if selected && !mac {
                        ui.row(style! {position:Position::Absolute,right:10,top:10}, |ui| {
                            symbol(ui, "\u{F074}", 18., false)
                        });
                    }
                },
            );
        },
    );
    if selected && mac {
        button.accessible_details(|| ("Selected".into(), String::new()));
    }
    button.style(move || {
        style! {
            enabled:enabled && live.enabled(),height:if mac{82}else{120},padding:0,
            align:Align::Stretch,radius:if mac{12}else{8},
            button_variant:if mac{ButtonVariant::Plain}else{ButtonVariant::Automatic}
        }
    });
}

fn dispatch(
    binding: &Binding,
    allowed: bool,
    field: &'static str,
    value: &'static str,
) -> impl Fn() + 'static {
    let binding = binding.clone();
    move || {
        if allowed {
            binding.send(field, value);
        }
    }
}

fn windows_details(ui: &mut Ui, c: &Controls, binding: &Binding) {
    if let (Some(current), Some(preview)) = (c.current, c.preview) {
        let mut summary = format!("Current icon · {}", PRESETS[current].title);
        if current != preview {
            summary.push_str(&format!("   ·   Preview {}", PRESETS[preview].title));
        }
        if c.tiles.is_empty() {
            summary.push_str(". No icons are available. Reinstall Aven to restore them.");
        }
        ui.text(move || summary.clone()).windows_live_polite();
    }
    if !c.tiles.is_empty() {
        ui.row(style! {gap:8}, |ui| {
            let mut action = |name: &'static str, title: &'static str, field, enabled| {
                let live = binding.clone();
                let button =
                    ui.button_content(name, dispatch(binding, enabled, field, "1"), |ui| {
                        ui.decorative_text(move || title.into());
                    });
                button.style(move || style! {enabled:enabled && live.enabled()});
                button
            };
            action("Apply icon", "Apply", "apply", c.can_apply);
            if c.tiles[0].index == 0 {
                action("Reset to default", "Reset to default", "reset", c.enabled)
                    .button_accessible_hint(|| "Preview Ivory. Choose Apply to save it.".into());
            }
        });
    }
    ui.text(|| {
        concat!(
            "Changes apply to Aven windows and the running taskbar icon where ",
            "supported. Start and pinned shortcuts may keep their original icon."
        )
        .into()
    })
    .style(|| style! {font_size:13,secondary_text:true});
    if c.current.is_none() {
        ui.text(|| "Could not read the saved icon. Reopen App Icon to retry.".into())
            .windows_live_polite();
    }
}
