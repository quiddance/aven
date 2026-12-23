use eidos::{
    effect, signal, style, Align, ButtonVariant, Color, Drawing, Justify, NativeExtension, Signal,
    Ui,
};

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Font,
    Size,
    Paper,
}

struct Choice {
    label: String,
    paper: Option<(Color, Color)>,
}

fn options(kind: Kind, mut data: &[u8]) -> Option<Vec<Choice>> {
    let mut items = Vec::new();
    while let Some((&len, rest)) = data.split_first() {
        let (label, rest) = rest.split_at_checked(len.into())?;
        let label = std::str::from_utf8(label).ok()?;
        if label.trim().is_empty() || label.contains('\0') || items.len() >= 64 {
            return None;
        }
        data = rest;
        let paper = if kind == Kind::Paper {
            let [r, g, b, x, y, z, tail @ ..] = rest else {
                return None;
            };
            data = tail;
            Some((
                Color(u32::from_be_bytes([*r, *g, *b, 255])),
                Color(u32::from_be_bytes([*x, *y, *z, 255])),
            ))
        } else {
            None
        };
        items.push(Choice {
            label: label.to_owned(),
            paper,
        });
    }
    (!items.is_empty()).then_some(items)
}

#[derive(Clone, Copy, PartialEq)]
struct State {
    selected: u8,
    dark: bool,
}
impl State {
    fn ink(self, alpha: u8) -> Color {
        Color(if self.dark { 0xffffff00 } else { 0 } | u32::from(alpha))
    }
}

fn swatch(fill: Color, fold: Color, active: bool, hovered: bool, state: State) -> Drawing {
    let mut d = Drawing::new(48., 44.);
    d.begin_path()
        .move_to(9., 4.)
        .line_to(39., 4.)
        .quad_to(44., 4., 44., 9.)
        .line_to(44., 30.)
        .line_to(34., 40.)
        .line_to(9., 40.)
        .quad_to(4., 40., 4., 35.)
        .line_to(4., 9.)
        .quad_to(4., 4., 9., 4.)
        .close_path()
        .fill_path(fill)
        .begin_path()
        .move_to(34., 30.)
        .line_to(44., 30.)
        .line_to(34., 40.)
        .close_path()
        .fill_path(fold);
    if active || hovered {
        d.stroke_round_rect(
            [1., 1., 46., 42.],
            9.,
            state.ink(if active { 220 } else { 97 }),
            1.5,
        );
    }
    if active {
        d.begin_path()
            .move_to(17., 22.)
            .line_to(22., 27.)
            .line_to(31., 16.)
            .stroke_path(Color(0x000000c7), 2.4);
    }
    d
}

fn choice(
    ui: &mut Ui,
    kind: Kind,
    item: &Choice,
    index: u8,
    state: Signal<State>,
    hover: Signal<Option<u8>>,
) {
    let send = ui.host_intents();
    let selected = state.clone();
    let display = state.clone();
    let hovered = hover.clone();
    let label = if kind == Kind::Size {
        format!("{} points", item.label)
    } else {
        item.label.clone()
    };
    let row = ui.list_item_content(
        label,
        move || selected.get().selected == index,
        move || {
            send.send([1, index]);
        },
        |ui| {
            if let Some((fill, fold)) = item.paper {
                ui.canvas(
                    item.label.clone(),
                    move || {
                        let s = display.get();
                        swatch(
                            fill,
                            fold,
                            s.selected == index,
                            hovered.get() == Some(index),
                            s,
                        )
                    },
                    |_| {},
                )
                .style(|| style! { width:48, height:44, shrink:0 });
            } else {
                let name = item.label.clone();
                let family = name.clone();
                ui.text(move || name.clone()).style(move || {
                    if kind == Kind::Font {
                        style! {font_family: family.clone(), font_size:14, grow:1, min_width:0}
                    } else {
                        style! {font_size:13, grow:1}
                    }
                });
                ui.icon(eidos::Icon::Check).style(move || {
                    let checked = display.get().selected == index;
                    style! {width:12, height:12, opacity: if checked {1.} else {0.}}
                });
            }
        },
    );
    let flags = row.button_state();
    let report = ui.host_intents();
    let mut inside = false;
    let observer = effect(move || {
        let next = flags.get().hovered;
        if inside != next {
            inside = next;
            let mut changed = false;
            hover.update(|current| {
                if next || *current == Some(index) {
                    *current = next.then_some(index);
                    changed = true;
                }
            });
            if changed && kind != Kind::Font {
                report.send([if next { 0 } else { 2 }, index]);
            }
        }
    });
    row.style(move || {
        let _keep = &observer;
        let s = state.get();
        if kind == Kind::Paper {
            style! {
                width:48, height:44, shrink:0, align:Align::Center,
                button_variant:ButtonVariant::Plain, background:Color(0), hover_background:Color(0)
            }
        } else {
            let width = if kind == Kind::Font { 192 } else { 118 };
            let fill = s.ink(if s.selected == index { 20 } else { 0 });
            style! {
                width:width, height:28, shrink:0, padding_x:10, radius:6, align:Align::Center,
                button_variant:ButtonVariant::Plain, background:fill, hover_background:s.ink(36)
            }
        }
    });
}

fn choices(kind: Kind, items: Vec<Choice>) -> Ui {
    let count = items.len();
    let (width, height) = match kind {
        Kind::Font => (192., 30. * count as f32 - 2.),
        Kind::Size => (118., 29. * count as f32 - 1.),
        Kind::Paper => (207., 21. + 49. * count.div_ceil(4) as f32),
    };
    let mut ui = Ui::new("Choices", "dev.aven.folio.choices", width, height);
    let state = signal(State {
        selected: 255,
        dark: false,
    });
    let incoming = state.clone();
    ui.on_snapshot(move |data| {
        let [selected, dark @ 0..=1] = data else {
            return Err("Invalid choice state".into());
        };
        if *selected != 255 && usize::from(*selected) >= count {
            return Err("Invalid choice index".into());
        }
        incoming.set(State {
            selected: *selected,
            dark: *dark == 1,
        });
        Ok(())
    });
    let hover = signal(None::<u8>);
    let gap = match kind {
        Kind::Font => 2,
        Kind::Size => 1,
        Kind::Paper => 5,
    };
    ui.column(style! {width:width,height:height,gap:gap}, |ui| {
        if kind == Kind::Paper {
            let names: Vec<_> = items.iter().map(|i| i.label.clone()).collect();
            let h = hover.clone();
            let s = state.clone();
            ui.row(
                style! {height:21,padding_x:4,justify:Justify::SpaceBetween},
                |ui| {
                    ui.text(|| "Note background".into())
                        .style(|| style! {font_size:12,font_weight:500});
                    ui.text(move || {
                        names
                            .get(usize::from(h.get().unwrap_or(s.get().selected)))
                            .cloned()
                            .unwrap_or_default()
                    })
                    .style(|| style! {font_size:12,opacity:0.7});
                },
            );
            for (n, items) in items.chunks(4).enumerate() {
                ui.row(style! {height:44,gap:5}, |ui| {
                    for (i, item) in items.iter().enumerate() {
                        choice(
                            ui,
                            kind,
                            item,
                            (4 * n + i) as u8,
                            state.clone(),
                            hover.clone(),
                        );
                    }
                });
            }
        } else {
            for (i, item) in items.iter().enumerate() {
                choice(ui, kind, item, i as u8, state.clone(), hover.clone());
            }
        }
    });
    ui
}

/// # Safety
/// The caller lends a readable buffer of len bytes for this call only.
#[no_mangle]
pub unsafe extern "C" fn aven_folio_choices_create(
    kind: u8,
    bytes: *const u8,
    len: usize,
) -> *mut Ui {
    let kind = match kind {
        0 => Kind::Font,
        1 => Kind::Size,
        2 => Kind::Paper,
        _ => return std::ptr::null_mut(),
    };
    if bytes.is_null() || len > 16384 {
        return std::ptr::null_mut();
    }
    let data = unsafe { std::slice::from_raw_parts(bytes, len) };
    options(kind, data).map_or(std::ptr::null_mut(), |items| {
        eidos::create_app(|| choices(kind, items))
    })
}

struct Entry;
impl NativeExtension for Entry {
    const NAME: &'static str = "dev.aven.folio.sizeentry";
    const VERSION: u32 = 1;
    type Properties = [u8; 2];
    type Event = (u8, Option<u8>, bool);
    fn encode(props: &Self::Properties) -> Vec<u8> {
        props.to_vec()
    }
    fn decode_event(bytes: &[u8]) -> Result<Self::Event, String> {
        let [op @ 0..=4, text @ ..] = bytes else {
            return Err("Invalid size input".into());
        };
        let raw = std::str::from_utf8(text).map_err(|e| e.to_string())?;
        let digits = raw.trim();
        let size = digits
            .bytes()
            .all(|v| v.is_ascii_digit())
            .then(|| digits.parse::<u8>().ok())
            .flatten()
            .filter(|n| (10..=96).contains(n));
        Ok((*op, size, !raw.is_empty()))
    }
}

fn entry(original: u8, preset: bool) -> Ui {
    let mut ui = Ui::new("Custom size", "dev.aven.folio.sizeentry", 118., 49.);
    ui.on_snapshot(|bytes| {
        if bytes.is_empty() {
            Ok(())
        } else {
            Err("Unexpected size snapshot".into())
        }
    });
    let updates = signal([if preset { 0 } else { original }, 0]);
    let step = updates.clone();
    let invalid = signal(false);
    let hint = invalid.clone();
    let send = ui.host_intents();
    ui.column(style! {width:118,height:49,gap:4}, |ui| {
        ui.row(
            style! {height:30,gap:4,padding_x:8,align:Align::Center},
            |ui| {
                ui.native::<Entry>(
                    "Custom font size in points",
                    move || updates.get(),
                    move |(op, typed, nonempty)| match op {
                        0 => {
                            let mut props = step.get();
                            props[1] = 0;
                            step.set(props);
                            invalid.set(nonempty && typed.is_none());
                            send.send([0, typed.unwrap_or_default()]);
                        }
                        1 => {
                            if let Some(size) = typed {
                                send.send([1, size]);
                            }
                        }
                        2 => {
                            send.send([2, 0]);
                        }
                        _ => {
                            let base = typed.unwrap_or(original);
                            let size = (if op == 3 { base + 1 } else { base - 1 }).clamp(10, 96);
                            invalid.set(false);
                            let mut props = step.get();
                            props[1] = size;
                            step.set(props);
                            send.send([0, size]);
                        }
                    },
                )
                .style(|| style! {width:80,height:24});
                ui.text(|| "pt".into())
                    .style(|| style! {font_size:12,opacity:0.7});
            },
        );
        ui.row(style! {height:15,padding_x:8}, |ui| {
            ui.text(|| "10–96 pt".into())
                .style(move || style! {font_size:11,opacity:if hint.get(){1.}else{0.7}});
        });
    });
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_size_entry_create(original: u8, preset: bool) -> *mut Ui {
    if !(10..=96).contains(&original) {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| entry(original, preset))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn choices_keep_native_selection_and_labels() {
        for (kind, bytes, title) in [
            (Kind::Font, &b"\x04Mono"[..], "Mono"),
            (Kind::Size, &b"\x0210"[..], "10 points"),
            (Kind::Paper, &b"\x03Sky\x01\x02\x03\x04\x05\x06"[..], "Sky"),
        ] {
            let app = choices(kind, options(kind, bytes).unwrap());
            assert!(app
                .inspect()
                .iter()
                .any(|n| n.kind == 15 && n.label == title));
            assert!(options(kind, &bytes[..bytes.len() - 1]).is_none());
        }
    }
    #[test]
    fn whole_point_entry() {
        for (data, expected) in [
            (b"\x00 10 ".as_slice(), Some(10)),
            (b"\x0196", Some(96)),
            (b"\x0197", None),
            (b"\x01+10", None),
            (b"\x0012.0", None),
        ] {
            assert_eq!(Entry::decode_event(data).unwrap().1, expected);
        }
        assert!(Entry::decode_event(&[5]).is_err());
        let _ = entry(12, true);
    }

    fn bytes(b: &[u8]) -> eidos::Bytes {
        eidos::Bytes {
            data: b.as_ptr(),
            len: b.len(),
        }
    }

    fn intents(ui: &mut Ui) -> Vec<Vec<u8>> {
        let mut batch = eidos::Commands::default();
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(ui, &mut batch), 1);
            if batch.len == 0 {
                return vec![];
            }
            std::slice::from_raw_parts(batch.data, batch.len)
                .iter()
                .filter(|c| c.op == 30)
                .map(|c| std::slice::from_raw_parts(c.text.data, c.text.len).to_vec())
                .collect()
        }
    }

    #[test]
    fn preview_leave_and_commit_use_the_displayed_row() {
        let mut app = choices(Kind::Size, options(Kind::Size, b"\x0210\x0212").unwrap());
        let id = app
            .inspect()
            .iter()
            .find(|n| n.label == "12 points")
            .unwrap()
            .id;
        assert_eq!(
            unsafe { eidos::eidos_ui_snapshot(&mut app, bytes(&[0, 1])) },
            1
        );
        assert!(intents(&mut app).is_empty());
        for (event, flag, intent) in [(4, 1, 0), (4, 0, 2), (0, 0, 1)] {
            assert_eq!(
                unsafe {
                    eidos::eidos_ui_event(&mut app, id, event, eidos::Bytes::default(), flag)
                },
                1
            );
            assert_eq!(intents(&mut app), vec![vec![intent, 1]]);
        }
    }

    #[test]
    fn step_and_cancel_do_not_commit() {
        let mut app = entry(24, true);
        let id = app
            .inspect()
            .iter()
            .find(|n| n.label == "Custom font size in points")
            .unwrap()
            .id;
        for (event, expected) in [
            (b"\x03".as_slice(), [0, 25]),
            (b"\x0410", [0, 10]),
            (b"\x0396", [0, 96]),
            (b"\x009", [0, 0]),
            (b"\x0128", [1, 28]),
            (b"\x0228", [2, 0]),
        ] {
            assert_eq!(
                unsafe { eidos::eidos_ui_extension_event(&mut app, id, bytes(event)) },
                1
            );
            assert_eq!(intents(&mut app), vec![expected.to_vec()]);
        }
    }
}
