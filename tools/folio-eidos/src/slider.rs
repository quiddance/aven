use eidos::{signal, style, Align, Justify, NativeExtension, Ui};

const RADIUS: f64 = 7.;

#[no_mangle]
pub extern "C" fn aven_folio_slider_measure(
    low: u8,
    high: u8,
    original: u8,
    start: f64,
    x: f64,
    width: f64,
) -> u8 {
    if low >= high
        || !(low..=high).contains(&original)
        || ![start, x, width].into_iter().all(f64::is_finite)
    {
        return original;
    }
    let span = f64::from(high - low);
    let length = (width - 2. * RADIUS).max(1.);
    let offset = start - (RADIUS + f64::from(original - low) / span * length);
    let position = if offset.abs() <= RADIUS {
        x - offset
    } else {
        x
    };
    low + (((position - RADIUS) / length).clamp(0., 1.) * span).round() as u8
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Model {
    low: u8,
    high: u8,
    value: u8,
    original: Option<u8>,
}
enum Event {
    Pointer {
        start: f64,
        x: f64,
        width: f64,
        release: bool,
    },
    Cancel,
    Step(bool),
    Set(u8),
}
impl Model {
    // The engine echoes previews in subsequent snapshots. Preserve the
    // original thumb position until release or cancellation.
    fn apply(&mut self, event: Event) -> Option<[u8; 2]> {
        match event {
            Event::Pointer {
                start,
                x,
                width,
                release,
            } => {
                let original = *self.original.get_or_insert(self.value);
                let next =
                    aven_folio_slider_measure(self.low, self.high, original, start, x, width);
                if release {
                    self.original = None;
                    self.value = next;
                    Some([if next == original { 2 } else { 1 }, next])
                } else if self.value != next {
                    self.value = next;
                    Some([0, next])
                } else {
                    None
                }
            }
            Event::Cancel => {
                self.value = self.original.take()?;
                Some([2, self.value])
            }
            Event::Step(up) => self.apply(Event::Set(if up {
                self.value.saturating_add(1)
            } else {
                self.value.saturating_sub(1)
            })),
            Event::Set(value) => {
                if self.original.is_some()
                    || self.value == value
                    || !(self.low..=self.high).contains(&value)
                {
                    return None;
                }
                self.value = value;
                Some([1, value])
            }
        }
    }
}

struct Track;
impl NativeExtension for Track {
    const NAME: &'static str = "dev.eidos.step-track";
    const VERSION: u32 = 1;
    type Properties = (Model, String);
    type Event = Event;
    fn encode((state, unit): &Self::Properties) -> Vec<u8> {
        let mut bytes = vec![state.low, state.high, state.value, RADIUS as u8];
        bytes.extend(unit.as_bytes());
        bytes
    }
    fn decode_event(bytes: &[u8]) -> Result<Event, String> {
        match bytes {
            [kind @ 0..=1, coords @ ..] if coords.len() == 24 => {
                let [start, x, width] =
                    [0, 8, 16].map(|i| f64::from_le_bytes(coords[i..i + 8].try_into().unwrap()));
                if ![start, x, width].into_iter().all(f64::is_finite) || width <= 0. {
                    return Err("Invalid track geometry".into());
                }
                Ok(Event::Pointer {
                    start,
                    x,
                    width,
                    release: *kind == 1,
                })
            }
            [2] => Ok(Event::Cancel),
            [3] => Ok(Event::Step(false)),
            [4] => Ok(Event::Step(true)),
            [5, value] => Ok(Event::Set(*value)),
            _ => Err("Invalid track event".into()),
        }
    }
}

fn slider() -> Ui {
    let mut ui = Ui::new("Measure", "dev.aven.folio.measure", 220., 70.);
    let state = signal(Model {
        low: 0,
        high: 100,
        value: 0,
        original: None,
    });
    let info = signal(None);
    let incoming = state.clone();
    let metadata = info.clone();
    ui.on_snapshot(move |bytes| {
        let [low, high, value, n, text @ ..] = bytes else {
            return Err("Incomplete slider model".into());
        };
        let len = usize::from(*n);
        if low >= high
            || !(low..=high).contains(&value)
            || len == 0
            || len > text.len()
            || text.len() > 255
            || text.contains(&0)
        {
            return Err("Invalid slider model".into());
        }
        let parse = |b: &[u8]| String::from_utf8(b.to_vec()).map_err(|e| e.to_string());
        let config = (parse(&text[..len])?, parse(&text[len..])?);
        let current = incoming.get();
        if metadata.get().is_some()
            && (metadata.get() != Some(config.clone())
                || (*low, *high) != (current.low, current.high))
        {
            return Err("Slider identity changed".into());
        }
        if current.original.is_none() {
            incoming.set(Model {
                low: *low,
                high: *high,
                value: *value,
                original: None,
            });
        }
        metadata.set(Some(config));
        Ok(())
    });
    let ready = info.clone();
    ui.show_when(
        move || ready.get().is_some(),
        move |ui| {
            let (title, unit) = info.get().unwrap();
            let label = title.clone();
            let read = state.clone();
            let edit = state.clone();
            let track = state.clone();
            let suffix = unit.clone();
            let intents = ui.host_intents();
            ui.column(style! {padding_x:16,padding_y:12,width:220,gap:5}, |ui| {
                ui.row(
                    style! {height:15,align:Align::Center,justify:Justify::SpaceBetween},
                    |ui| {
                        ui.text(move || title.clone())
                            .style(|| style! {font_size:12,font_weight:500});
                        ui.text(move || format!("{}{unit}", read.get().value))
                            .style(|| style! {font_size:12,font_weight:500,opacity:0.72});
                    },
                );
                ui.native::<Track>(
                    label,
                    move || (track.get(), suffix.clone()),
                    move |event| {
                        let mut next = edit.get();
                        let intent = next.apply(event);
                        edit.set(next);
                        if let Some(bytes) = intent {
                            intents.send(bytes);
                        }
                    },
                )
                .style(|| style! {width:188,height:26});
            });
        },
    );
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_slider_create() -> *mut Ui {
    eidos::create_app(slider)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn drag_preserves_offset_and_commits_once() {
        let mut m = Model {
            low: 1,
            high: 32,
            value: 3,
            original: None,
        };
        let pointer = |x, release| Event::Pointer {
            start: 16.,
            x,
            width: 188.,
            release,
        };
        assert_eq!(m.apply(pointer(16., false)), None);
        assert_eq!(m.apply(pointer(190., false)), Some([0, 32]));
        assert_eq!(m.apply(pointer(190., false)), None);
        assert_eq!(m.apply(pointer(16., true)), Some([2, 3]));
        assert_eq!(m.apply(pointer(-10., false)), Some([0, 1]));
        assert_eq!(m.apply(Event::Cancel), Some([2, 3]));
        assert_eq!(m.apply(pointer(190., true)), Some([1, 32]));
        assert_eq!(m.apply(Event::Step(true)), None);
        assert_eq!(m.apply(Event::Step(false)), Some([1, 31]));
    }

    #[test]
    fn echoed_preview_preserves_drag_and_updates_readout() {
        let mut ui = slider();
        let bytes = |b: &[u8]| eidos::Bytes {
            data: b.as_ptr(),
            len: b.len(),
        };
        let snapshot = |ui: &mut Ui, n: u8| {
            let mut b = vec![1, 32, n, 9];
            b.extend(b"Thickness pt");
            assert_eq!(unsafe { eidos::eidos_ui_snapshot(ui, bytes(&b)) }, 1);
        };
        snapshot(&mut ui, 3);
        let id = ui
            .inspect()
            .iter()
            .find(|n| n.label == "Thickness")
            .unwrap()
            .id;
        let pointer = |ui: &mut Ui, release: bool, x: f64| {
            let mut b = vec![u8::from(release)];
            for n in [16., x, 188.] {
                b.extend(n.to_le_bytes());
            }
            assert_eq!(
                unsafe { eidos::eidos_ui_extension_event(ui, id, bytes(&b)) },
                1
            );
        };
        pointer(&mut ui, false, 190.);
        assert!(ui.inspect().iter().any(|n| n.text == "32 pt"));
        snapshot(&mut ui, 32);
        pointer(&mut ui, true, 16.);
        assert!(ui.inspect().iter().any(|n| n.text == "3 pt"));
    }
}
