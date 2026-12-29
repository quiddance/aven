//! Shared image geometry and draft actions for the Eidos and WinUI inspectors.
#[repr(C)]
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Crop {
    pub(super) x: f64,
    pub(super) y: f64,
    pub(super) width: f64,
    pub(super) height: f64,
}

const FULL: Crop = Crop {
    x: 0.,
    y: 0.,
    width: 1.,
    height: 1.,
};

#[unsafe(no_mangle)]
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

#[unsafe(no_mangle)]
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
    pub(super) crop: Crop,
    pub(super) width: u32,
    pub(super) height: u32,
    pub(super) turns: u8,
    pub(super) flipped: bool,
}

#[unsafe(no_mangle)]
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

pub(super) const PRESETS: [(&str, f64); 6] = [
    ("Full", 0.),
    ("1:1", 1.),
    ("4:3", 4. / 3.),
    ("16:9", 16. / 9.),
    ("4:5", 4. / 5.),
    ("9:16", 9. / 16.),
];

#[derive(Clone, PartialEq)]
pub(super) struct Edit {
    source: [f64; 2],
    pub(super) frame: Frame,
    pub(super) locked: bool,
    pub(super) fields: [String; 2],
}
impl Edit {
    pub(super) fn new(source: [u32; 2], frame: Frame, locked: bool) -> Option<Self> {
        let Crop {
            x,
            y,
            width,
            height,
        } = frame.crop;
        let valid_crop = [x, y].iter().all(|n| (0. ..=1.).contains(n))
            && width > 0.
            && height > 0.
            && x + width <= 1.000001
            && y + height <= 1.000001;
        if source.contains(&0)
            || frame.width == 0
            || frame.height == 0
            || frame.turns > 3
            || !valid_crop
        {
            return None;
        }
        Some(Self {
            source: source.map(f64::from),
            frame,
            locked,
            fields: [frame.width.to_string(), frame.height.to_string()],
        })
    }

    pub(super) fn set_lock(&mut self, locked: bool) {
        self.locked = locked;
        if locked {
            self.fit(0);
        }
    }

    pub(super) fn aspect(&self) -> f64 {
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
    pub(super) fn selected(&self, index: usize) -> bool {
        if self.frame.crop == FULL {
            index == 0
        } else {
            index != 0 && (self.ratio() - PRESETS[index].1).abs() < 0.00001
        }
    }
    fn sync(&mut self) {
        self.fields = [self.frame.width.to_string(), self.frame.height.to_string()];
    }
    pub(super) fn valid(&self) -> bool {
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
    pub(super) fn input(&mut self, axis: usize, raw: String) {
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
    pub(super) fn crop(&mut self, crop: Crop) {
        self.frame.crop = crop;
        if self.locked {
            self.fit(0);
        }
    }
    pub(super) fn action(&mut self, id: usize) {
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
}
