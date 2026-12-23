//! Image inspector. Coordinates are fractions of the oriented source image.
use eidos::{
    batch, effect, signal, style, untrack, Align, ButtonVariant, Color, ColorScheme, Drawing,
    Justify, Signal, Ui,
};

#[repr(C)]
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Crop {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

const FULL: Crop = Crop {
    x: 0.,
    y: 0.,
    width: 1.,
    height: 1.,
};

#[no_mangle]
pub extern "C" fn aven_folio_crop_preset(target: f64, aspect: f64) -> Crop {
    let width = (target / aspect).min(1.);
    let height = (aspect / target).min(1.);
    Crop {
        x: (1. - width) / 2.,
        y: (1. - height) / 2.,
        width,
        height,
    }
}

#[no_mangle]
pub extern "C" fn aven_folio_crop_drag(base: Crop, grip: u8, dx: f64, dy: f64) -> Crop {
    if grip > 8 || !dx.is_finite() || !dy.is_finite() {
        return base;
    }
    let axis = |a: f64, size: f64, delta: f64, edge: u8| {
        let min = size.min(0.03);
        let b = a + size;
        if grip == 4 {
            return ((a + delta).min(1. - size).max(0.), size);
        }
        let start = if edge == 0 {
            (a + delta).min(b - min).max(0.)
        } else {
            a
        };
        let end = if edge == 2 {
            (b + delta).max(a + min).min(1.)
        } else {
            b
        };
        (start, end - start)
    };
    let (x, width) = axis(base.x, base.width, dx, grip % 3);
    let (y, height) = axis(base.y, base.height, dy, grip / 3);
    Crop {
        x,
        y,
        width,
        height,
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
#[repr(C)]
pub struct Frame {
    crop: Crop,
    width: u32,
    height: u32,
    turns: u8,
    flipped: bool,
}

#[no_mangle]
pub extern "C" fn aven_folio_image_transform(mut frame: Frame, action: u8) -> Frame {
    let Crop {
        x,
        y,
        width,
        height,
    } = frame.crop;
    let left = (1. - (x + width)).max(0.);
    match action {
        0 | 1 => {
            let clockwise = action == 1;
            frame.crop = Crop {
                x: if clockwise {
                    (1. - (y + height)).max(0.)
                } else {
                    y
                },
                y: if clockwise { x } else { left },
                width: height,
                height: width,
            };
            frame.turns = (frame.turns % 4 + if clockwise != frame.flipped { 1 } else { 3 }) % 4;
            std::mem::swap(&mut frame.width, &mut frame.height);
        }
        2 => {
            frame.crop.x = left;
            frame.flipped = !frame.flipped;
        }
        _ => {}
    }
    frame
}

const PRESETS: [(&str, f64); 6] = [
    ("Full", 0.),
    ("1:1", 1.),
    ("4:3", 4. / 3.),
    ("16:9", 16. / 9.),
    ("4:5", 4. / 5.),
    ("9:16", 9. / 16.),
];

#[derive(Clone, PartialEq)]
struct Edit {
    source: [f64; 2],
    frame: Frame,
    locked: bool,
    fields: [String; 2],
}
impl Edit {
    fn read(bytes: &[u8]) -> Result<Self, String> {
        if bytes.len() != 80 {
            return Err("Invalid image snapshot".into());
        }
        let [w, h, x, y, width, height, canvas_w, canvas_h, turns, flip] =
            std::array::from_fn(|i| {
                f64::from_le_bytes(bytes[i * 8..i * 8 + 8].try_into().unwrap())
            });
        let valid_sizes = [w, h, canvas_w, canvas_h]
            .iter()
            .all(|n| (1. ..=u32::MAX as f64).contains(n) && n.fract() == 0.);
        let valid_crop = [x, y].iter().all(|n| (0. ..=1.).contains(n))
            && width > 0.
            && height > 0.
            && x + width <= 1.000001
            && y + height <= 1.000001;
        if !valid_sizes
            || !valid_crop
            || ![0., 1., 2., 3.].contains(&turns)
            || ![0., 1.].contains(&flip)
        {
            return Err("Invalid image geometry".into());
        }
        Ok(Self {
            source: [w, h],
            frame: Frame {
                crop: Crop {
                    x,
                    y,
                    width,
                    height,
                },
                width: canvas_w as u32,
                height: canvas_h as u32,
                turns: turns as u8,
                flipped: flip != 0.,
            },
            locked: true,
            fields: [canvas_w.to_string(), canvas_h.to_string()],
        })
    }

    fn aspect(&self) -> f64 {
        let [w, h] = self.source;
        if self.frame.turns.is_multiple_of(2) {
            w / h
        } else {
            h / w
        }
    }
    fn ratio(&self) -> f64 {
        self.aspect() * self.frame.crop.width / self.frame.crop.height
    }
    fn selected(&self, index: usize) -> bool {
        if self.frame.crop == FULL {
            index == 0
        } else {
            index != 0 && (self.ratio() - PRESETS[index].1).abs() < 0.00001
        }
    }
    fn sync(&mut self) {
        self.fields = [self.frame.width.to_string(), self.frame.height.to_string()];
    }
    fn valid(&self) -> bool {
        self.fields
            .iter()
            .zip([self.frame.width, self.frame.height])
            .all(|(s, n)| s.parse::<u32>() == Ok(n) && (1..=8192).contains(&n))
    }
    fn fit(&mut self, axis: usize) {
        let ratio = self.ratio();
        let bound = |n: f64| n.round().clamp(1., 8192.) as u32;
        if axis == 0 {
            self.frame.height = bound(self.frame.width as f64 / ratio);
            if self.frame.height == 8192 {
                self.frame.width = bound(8192. * ratio);
            }
        } else {
            self.frame.width = bound(self.frame.height as f64 * ratio);
            if self.frame.width == 8192 {
                self.frame.height = bound(8192. / ratio);
            }
        }
        self.sync();
    }
    fn input(&mut self, axis: usize, raw: String) {
        self.fields[axis] = raw;
        let Ok(n @ 1..=8192) = self.fields[axis].parse::<u32>() else {
            return;
        };
        if axis == 0 {
            self.frame.width = n;
        } else {
            self.frame.height = n;
        }
        if self.locked {
            self.fit(axis);
        }
    }
    fn crop(&mut self, crop: Crop) {
        self.frame.crop = crop;
        if self.locked {
            self.fit(0);
        }
    }
    fn action(&mut self, id: usize) {
        match id {
            0 => self.crop(FULL),
            1..=5 => self.crop(aven_folio_crop_preset(PRESETS[id].1, self.aspect())),
            6..=8 => {
                let before = self.frame.crop;
                self.frame = aven_folio_image_transform(self.frame, (id - 6) as u8);
                if self.locked && self.frame.crop != before {
                    self.fit(0);
                } else if id != 8 {
                    self.sync();
                }
            }
            9 => {
                let [w, h] = self.source;
                let scale = 1f64.min(480. / w).min(340. / h);
                self.frame = Frame {
                    crop: FULL,
                    width: (w * scale).round().max(1.) as u32,
                    height: (h * scale).round().max(1.) as u32,
                    turns: 0,
                    flipped: false,
                };
                self.locked = true;
                self.sync();
            }
            _ => {}
        }
    }
    fn intent(&self, include_crop: bool) -> Vec<u8> {
        let Frame {
            crop,
            width,
            height,
            turns,
            flipped,
        } = self.frame;
        let mut data = vec![self.valid() as u8, include_crop as u8, turns, flipped as u8];
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.extend(
            [crop.x, crop.y, crop.width, crop.height]
                .into_iter()
                .flat_map(f64::to_le_bytes),
        );
        data
    }
}

#[derive(Clone)]
struct Inspector {
    state: Signal<Edit>,
    fields: [Signal<String>; 2],
    locked: Signal<bool>,
    intents: eidos::HostIntents,
}

impl Inspector {
    fn apply(&self, include_crop: bool, change: impl FnOnce(&mut Edit)) {
        let mut edit = self.state.get();
        change(&mut edit);
        self.intents.send(edit.intent(include_crop));
        batch(|| {
            for (field, text) in self.fields.iter().zip(&edit.fields) {
                if field.get() != *text {
                    field.set(text.clone());
                }
            }
            if self.locked.get() != edit.locked {
                self.locked.set(edit.locked);
            }
            self.state.set(edit);
        });
    }

    fn dimension(&self, ui: &mut Ui, axis: usize) {
        let label = ["Width", "Height"][axis];
        let field = self.fields[axis].clone();
        let owner = self.clone();
        let input = field.clone();
        let observer = effect(move || {
            let raw = input.get();
            untrack(|| {
                if owner.state.get().fields[axis] != raw {
                    owner.apply(false, |edit| edit.input(axis, raw));
                }
            });
        });
        ui.column(style! {width:86,gap:5}, |ui| {
            ui.text(move || label.to_string())
                .style(|| style! {font_size:12,height:16,opacity:0.76});
            ui.input(["Canvas width", "Canvas height"][axis], field)
                .style(move || {
                    let _keep = &observer;
                    style! {width:86,height:28,font_size:13}
                });
        });
    }

    fn control(&self, ui: &mut Ui, id: usize) {
        let preset = id < 6;
        let title = if preset {
            PRESETS[id].0
        } else {
            ["Rotate left", "Rotate right", "Flip horizontally"][id - 6]
        };
        let label = match id {
            0 => "Show full image".into(),
            1..=5 => format!("Crop to {title}"),
            _ => title.to_string(),
        };
        let owner = self.clone();
        let selected = self.state.clone();
        let image = self.state.clone();
        let scheme = ui.color_scheme();
        let appearance = scheme.clone();
        let action = move || owner.apply(true, |e| e.action(id));
        let build = |ui: &mut Ui| {
            if preset {
                ui.column(style! {gap:4,align:Align::Center}, |ui| {
                    ui.canvas(
                        title,
                        move || {
                            let aspect = if id == 0 {
                                image.get().aspect()
                            } else {
                                PRESETS[id].1
                            } as f32;
                            let w = (18. * aspect).clamp(5., 24.);
                            let h = (24. / aspect).clamp(5., 18.);
                            let mut d = Drawing::new(26., 20.);
                            d.stroke_round_rect(
                                [(26. - w) / 2., (20. - h) / 2., w, h],
                                2.,
                                ink(scheme.get()),
                                1.5,
                            );
                            d
                        },
                        |_| {},
                    )
                    .style(|| style! {width:26,height:20});
                    ui.text(move || title.to_string())
                        .style(|| style! {font_size:11,font_weight:500,height:14});
                });
            } else if id == 8 {
                ui.text(|| "Flip".to_string())
                    .style(|| style! {font_size:13});
            } else {
                ui.canvas(
                    title,
                    move || {
                        let mut d = Drawing::new(18., 18.);
                        if id == 7 {
                            d.transform([-1., 0., 0., 1., 18., 0.]);
                        }
                        let color = ink(scheme.get());
                        d.begin_path()
                            .move_to(2., 8.)
                            .cubic_to([4., 0., 15., 1., 15., 9.])
                            .cubic_to([15., 16., 6., 18., 3., 12.])
                            .stroke_path(color, 1.6)
                            .begin_path()
                            .move_to(2., 3.)
                            .line_to(2., 8.)
                            .line_to(7., 8.)
                            .stroke_path(color, 1.6);
                        d
                    },
                    |_| {},
                )
                .style(|| style! {width:18,height:18});
            }
        };
        let button = if preset {
            let read = selected.clone();
            ui.list_item_content(
                label.clone(),
                move || read.get().selected(id),
                action,
                build,
            )
        } else {
            ui.button_content(label.clone(), action, build)
        };
        button.tooltip(move || label.clone());
        button.style(move || {
            let active = preset && selected.get().selected(id);
            let dark = appearance.get() == Some(ColorScheme::Dark);
            let color = if dark { 0xffffff00u32 } else { 0x00000000 };
            style! {
                width:56,height:if preset{52}else{28},min_height:28,padding:2,
                button_variant:ButtonVariant::Plain,radius:8,
                border_width:if active{1.5}else{0.},border_color:color|140,
                background:color|if active{34}else if preset{12}else{20},hover_background:color|42
            }
        });
    }

    fn render(&self, ui: &mut Ui) {
        ui.column(style! {width:182,height:398,gap:11}, |ui| {
            ui.text(|| "Crop".into())
                .style(|| style! {height:17,font_size:13,font_weight:600});
            ui.column(style! {gap:6}, |ui| {
                for row in 0..3 {
                    ui.row(style! {gap:6}, |ui| {
                        for id in row * 3..row * 3 + 3 {
                            self.control(ui, id);
                        }
                    });
                }
            });
            ui.column(style! {height:1,background:0x88888860}, |_| {});
            ui.text(|| "Size on canvas".into())
                .style(|| style! {height:17,font_size:13,font_weight:600});
            ui.row(style! {gap:10}, |ui| {
                self.dimension(ui, 0);
                self.dimension(ui, 1);
            });
            let owner = self.clone();
            let observer = effect(move || {
                let locked = owner.locked.get();
                untrack(|| {
                    if owner.state.get().locked != locked {
                        owner.apply(false, |edit| {
                            edit.locked = locked;
                            if locked {
                                edit.fit(0);
                            }
                        });
                    }
                });
            });
            ui.toggle("Keep proportions", self.locked.clone())
                .style(move || {
                    let _keep = &observer;
                    style! {height:20}
                });
            let valid = self.state.clone();
            ui.text(move || {
                if valid.get().valid() {
                    String::new()
                } else {
                    "Enter a whole number from 1 to 8,192.".into()
                }
            })
            .style(|| style! {height:32,font_size:12,foreground:0xdf3838ff});
            let reset = self.clone();
            ui.row(
                style! {justify:Justify::Center,grow:1,align:Align::End},
                |ui| {
                    ui.button("Reset all edits", move || {
                        reset.apply(true, |edit| edit.action(9))
                    })
                    .style(|| style! {height:28});
                },
            );
        });
    }
}
fn ink(scheme: Option<ColorScheme>) -> Color {
    Color::rgb(if scheme == Some(ColorScheme::Dark) {
        0xf3f3f3
    } else {
        0x222223
    })
}

fn inspector() -> Ui {
    let mut ui = Ui::new("Image", "dev.aven.folio.image", 182., 398.);
    let active = std::rc::Rc::new(std::cell::OnceCell::<Inspector>::new());
    let ready = signal(false);
    let mounted = ready.clone();
    let incoming = active.clone();
    let intents = ui.host_intents();
    ui.on_snapshot(move |bytes| {
        let edit = Edit::read(bytes)?;
        if let Some(owner) = incoming.get() {
            if owner.state.get().frame.crop != edit.frame.crop {
                owner.apply(false, |draft| draft.crop(edit.frame.crop));
            }
        } else {
            let _ = incoming.set(Inspector {
                fields: edit.fields.clone().map(signal),
                locked: signal(true),
                state: signal(edit),
                intents: intents.clone(),
            });
            mounted.set(true);
        }
        Ok(())
    });
    ui.show_when(
        move || ready.get(),
        move |ui| active.get().unwrap().render(ui),
    );
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_image_create() -> *mut Ui {
    eidos::create_app(inspector)
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{
        eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands,
    };

    fn source() -> Vec<u8> {
        [1000., 500., 0., 0., 1., 1., 400., 200., 0., 0.]
            .into_iter()
            .flat_map(f64::to_le_bytes)
            .collect()
    }

    #[test]
    fn geometry_respects_crop_bounds_and_mirrored_quarter_turns() {
        let mut edit = Edit::read(&source()).unwrap();
        edit.action(1);
        let original = edit.frame;
        assert_eq!(
            original.crop,
            Crop {
                x: 0.25,
                y: 0.,
                width: 0.5,
                height: 1.
            }
        );
        for grip in 0..9 {
            let c = aven_folio_crop_drag(original.crop, grip, 5., -2.);
            assert!(c.x >= 0. && c.y >= 0. && c.x + c.width <= 1. && c.y + c.height <= 1.);
            assert!(c.width >= 0.02999 && c.height >= 0.02999);
        }
        edit.action(8);
        edit.action(7);
        assert_eq!(edit.frame.turns, 3);
        edit.action(6);
        edit.action(8);
        assert_eq!(original, edit.frame);
        edit.action(9);
        assert_eq!((edit.frame.width, edit.frame.height), (480, 240));
        edit.input(1, "8192".into());
        assert_eq!((edit.frame.width, edit.frame.height), (8192, 4096));
        assert!(Edit::read(&[0; 80]).is_err());
    }

    fn bytes(data: &[u8]) -> Bytes {
        Bytes {
            data: data.as_ptr(),
            len: data.len(),
        }
    }

    #[test]
    fn native_inspector_validates_edits_and_routes_preset_reset_and_lock() {
        let app = aven_folio_image_create();
        let mut batch = Commands::default();
        // All slices are borrowed for a single batch, identifiers are copied.
        unsafe {
            assert_eq!(eidos_ui_snapshot(app, bytes(&source())), 1);
            assert_eq!(eidos_ui_updates(app, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let find = |n: &str| {
                commands
                    .iter()
                    .find(|c| {
                        [c.label, c.text].iter().any(|b| {
                            b.len > 0 && std::slice::from_raw_parts(b.data, b.len) == n.as_bytes()
                        })
                    })
                    .unwrap()
                    .id
            };
            let width = find("Canvas width");
            let lock = find("Keep proportions");
            let preset = find("Crop to 1:1");
            let reset = find("Reset all edits");
            for (id, kind, text, expected) in [
                (width, 1, "9000", [0, 400, 200]),
                (width, 1, "500", [1, 500, 250]),
                (preset, 0, "", [1, 500, 500]),
                (lock, 2, "", [1, 500, 500]),
                (width, 1, "625", [1, 625, 500]),
                (reset, 0, "", [1, 480, 240]),
            ] {
                assert_eq!(eidos_ui_event(app, id, kind, bytes(text.as_bytes()), 0), 1);
                assert_eq!(eidos_ui_updates(app, &mut batch), 1);
                let cmds = std::slice::from_raw_parts(batch.data, batch.len);
                let mut events = cmds.iter().filter(|c| c.op == 30);
                let out = events.next().unwrap().text;
                assert!(events.next().is_none());
                let data = std::slice::from_raw_parts(out.data, out.len);
                let num = |i| u32::from_le_bytes(data[i..i + 4].try_into().unwrap());
                assert_eq!([data[0] as u32, num(4), num(8)], expected);
            }
            eidos_ui_destroy(app);
        }
    }
}
