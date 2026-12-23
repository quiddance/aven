//! Contextual controls. Fixed logical metrics also give native popovers and
//! tooltips the same anchor as the button that opened them.
use eidos::{effect, signal, style, Align, ButtonVariant, Color, Drawing, Justify, Signal, Ui};

#[derive(Clone, Copy, PartialEq, Debug)]
#[repr(u8)]
enum Tool {
    Font = 1,
    Size,
    Bold,
    Italic,
    Underline,
    Strike,
    Left,
    Center,
    Right,
    Top,
    Middle,
    Bottom,
    Text,
    Paper,
    Stroke,
    Width,
    Opacity,
    Border,
    BorderWidth,
    Fill,
    Radius,
    Elbow,
    Curve,
    Path,
    Ink,
    Pattern,
    Ends,
    Label,
    Cancel,
    Prompt,
    Rule,
}
use Tool::*;

impl Tool {
    fn name(self) -> &'static str {
        match self {
            Font => "Font",
            Size => "Font size",
            Bold => "Bold",
            Italic => "Italic",
            Underline => "Underline",
            Strike => "Strikethrough",
            Left => "Align left",
            Center => "Align center",
            Right => "Align right",
            Top => "Align top",
            Middle => "Align middle",
            Bottom => "Align bottom",
            Text => "Text color",
            Paper => "Note background",
            Stroke | Ink => "Stroke color and opacity",
            Width => "Thickness",
            Opacity => "Opacity",
            Border => "Border color",
            BorderWidth => "Border width",
            Fill => "Fill color",
            Radius => "Corners",
            Elbow => "Right angles",
            Curve => "Bézier curve",
            Path => "Edit path",
            Pattern => "Stroke pattern",
            Ends => "Ends",
            Label => "Label",
            Cancel => "Cancel connection",
            Prompt => "Connect",
            Rule => "",
        }
    }
    fn width(self) -> u16 {
        match self {
            Font => 127,
            Size => 63,
            Text => 71,
            Fill => 65,
            Paper | Border | Stroke => 84,
            Width | BorderWidth | Pattern => 80,
            Opacity | Radius => 68,
            Path => 56,
            Ends => 45,
            Label => 74,
            Prompt => 162,
            Rule => 9,
            _ => 28,
        }
    }
    fn selected(self, s: &State) -> bool {
        match self {
            Bold | Italic | Underline | Strike => {
                s.emphasis & (1 << (self as u8 - Bold as u8)) != 0
            }
            Left | Center | Right => s.horizontal == self as u8 - Left as u8,
            Top | Middle | Bottom => s.vertical == self as u8 - Top as u8,
            Elbow | Curve => s.smooth == (self == Curve),
            _ => false,
        }
    }
}

#[derive(Default, Clone, PartialEq)]
struct State {
    dark: bool,
    emphasis: u8,
    horizontal: u8,
    vertical: u8,
    width: u8,
    opacity: u8,
    radius: u8,
    size: u8,
    stroke: u32,
    text: u32,
    fill: u32,
    alpha: u8,
    smooth: bool,
    pattern: u8,
    has_label: bool,
    second: bool,
    font: String,
}
impl State {
    fn read(data: &[u8]) -> Result<Self, String> {
        let [1, dark @ 0..=1, emphasis @ 0..=15, horizontal @ 0..=2, vertical @ 0..=2, width @ 0..=32, opacity @ 0..=100, radius @ 0..=100, size @ 0..=96, r, g, b, tr, tg, tb, fr, fg, fb, alpha @ 0..=100, smooth @ 0..=1, pattern @ 0..=2, has_label @ 0..=1, second @ 0..=1, font @ ..] =
            data
        else {
            return Err("Invalid inspector snapshot".into());
        };
        let font = std::str::from_utf8(font).map_err(|_| "Invalid font")?;
        if font.len() > 128 || font.chars().any(char::is_control) {
            return Err("Invalid font".into());
        }
        let rgb = |a, b, c| u32::from_be_bytes([0, a, b, c]);
        Ok(Self {
            dark: *dark != 0,
            emphasis: *emphasis,
            horizontal: *horizontal,
            vertical: *vertical,
            width: *width,
            opacity: *opacity,
            radius: *radius,
            size: *size,
            stroke: rgb(*r, *g, *b),
            text: rgb(*tr, *tg, *tb),
            fill: rgb(*fr, *fg, *fb),
            alpha: *alpha,
            smooth: *smooth != 0,
            pattern: *pattern,
            has_label: *has_label != 0,
            second: *second != 0,
            font: font.to_owned(),
        })
    }
    fn ink(&self, alpha: u32) -> Color {
        Color(if self.dark { 0xffffff00 } else { 0x10101000 } | alpha)
    }
}

type Rows = &'static [&'static [Tool]];
fn rows(kind: u8, layout: u8) -> Option<Rows> {
    Some(match (kind, layout) {
        (0, 0) => &[&[
            Font, Size, Rule, Bold, Italic, Underline, Strike, Rule, Left, Center, Right, Rule,
            Text,
        ]],
        (1, 0) => &[&[
            Font, Size, Rule, Bold, Italic, Underline, Strike, Rule, Left, Center, Right, Rule,
            Top, Middle, Bottom, Rule, Text,
        ]],
        (2, 0) => &[&[
            Font, Size, Rule, Bold, Italic, Underline, Strike, Rule, Left, Center, Right, Rule,
            Top, Middle, Bottom, Rule, Text, Paper,
        ]],
        (0, 1) => &[
            &[Font, Size, Text],
            &[Bold, Italic, Underline, Strike, Rule, Left, Center, Right],
        ],
        (1, 1) => &[
            &[Font, Size, Text],
            &[
                Bold, Italic, Underline, Strike, Rule, Left, Center, Right, Rule, Top, Middle,
                Bottom,
            ],
        ],
        (2, 1) => &[
            &[Font, Size, Text, Paper],
            &[
                Bold, Italic, Underline, Strike, Rule, Left, Center, Right, Rule, Top, Middle,
                Bottom,
            ],
        ],
        (0, 2) => &[
            &[Font, Size],
            &[Bold, Italic, Underline, Strike, Text],
            &[Left, Center, Right],
        ],
        (1, 2) => &[
            &[Font, Size],
            &[Bold, Italic, Underline, Strike, Text],
            &[Left, Center, Right, Rule, Top, Middle, Bottom],
        ],
        (2, 2) => &[
            &[Font, Size],
            &[Bold, Italic, Underline, Strike],
            &[Left, Center, Right, Rule, Top, Middle, Bottom],
            &[Text, Paper],
        ],
        (3, 0) => &[&[Stroke, Width, Opacity]],
        (3, 1) => &[&[Stroke, Width], &[Opacity]],
        (4, 0) => &[&[Border, BorderWidth, Rule, Fill, Radius]],
        (4, 1) => &[&[Border, BorderWidth], &[Fill, Radius]],
        (5, 0) => &[&[Border, BorderWidth, Rule, Fill]],
        (5, 1) => &[&[Border, BorderWidth], &[Fill]],
        (6, 0) => &[&[
            Elbow, Curve, Path, Rule, Ink, Width, Pattern, Rule, Ends, Label,
        ]],
        (6, 1) => &[
            &[Elbow, Curve, Path, Rule, Ends, Label],
            &[Ink, Width, Pattern],
        ],
        (6, 2) => &[
            &[Elbow, Curve, Path],
            &[Ink, Width, Pattern],
            &[Ends, Label],
        ],
        (7, 0) => &[&[Prompt, Rule, Elbow, Curve, Cancel]],
        (7, 1) => &[&[Prompt], &[Elbow, Curve, Cancel]],
        _ => return None,
    })
}
fn row_width(row: &[Tool]) -> u16 {
    row.iter().map(|t| t.width() + 2).sum::<u16>() - 2
}
fn size(rows: Rows) -> [u16; 2] {
    [
        rows.iter().map(|r| row_width(r)).max().unwrap(),
        rows.len() as u16 * 32 - 4,
    ]
}

fn glyph(tool: Tool, s: &State) -> Drawing {
    let w = tool.width() as f32;
    let mut d = Drawing::new(w, 28.);
    let ink = s.ink(236);
    let mut text = String::new();
    let mut start = 6.;
    match tool {
        Font => text = s.font.clone(),
        Size => text = format!("{} pt", s.size),
        Bold | Italic | Underline | Strike => {
            let letter = match tool {
                Bold => "B",
                Italic => "I",
                Underline => "U",
                _ => "S",
            };
            if tool == Italic {
                d.transform([1., 0., -0.24, 1., 3., 0.]);
            }
            let x = if tool == Italic { 12. } else { 9. };
            d.text([x, 4.], 15., ink, letter);
            if tool == Bold {
                d.text([x + 0.75, 4.], 15., ink, letter);
            }
            if matches!(tool, Underline | Strike) {
                let y = if tool == Underline { 22. } else { 14. };
                d.line([7., y], [21., y], ink, 1.25);
            }
        }
        Left | Center | Right => {
            for i in 0..4 {
                let len = if i % 2 == 0 { 16. } else { 10. };
                let x = match tool {
                    Left => 6.,
                    Right => 22. - len,
                    _ => (28. - len) / 2.,
                };
                d.fill_round_rect([x, 7. + i as f32 * 4., len, 1.6], 0.8, ink);
            }
        }
        Top | Middle | Bottom => {
            let y = match tool {
                Top => 7.,
                Bottom => 21.,
                _ => 14.,
            };
            d.line([6., y], [22., y], ink, 1.6);
            for sign in [-1., 1.] {
                if (tool == Top && sign < 0.) || (tool == Bottom && sign > 0.) {
                    continue;
                }
                let tip = y + sign * 3.;
                d.line([14., 14. + sign * 8.], [14., tip], ink, 1.6);
                for x in [11., 17.] {
                    d.line([x, tip + sign * 3.], [14., tip], ink, 1.5);
                }
            }
        }
        Text | Fill | Paper | Stroke | Ink | Border => {
            let (rgb, opacity, name) = match tool {
                Text => (s.text, 100, "Text"),
                Fill => (s.fill, s.alpha, "Fill"),
                Paper => (s.fill, 100, "Paper"),
                Border => (s.stroke, s.opacity, "Border"),
                Ink => (s.stroke, s.opacity, ""),
                _ => (s.stroke, s.opacity, "Stroke"),
            };
            let color = Color((rgb << 8) | (u32::from(opacity) * 255 / 100));
            let rect = [4., 5., 18., 18.];
            if tool == Paper {
                d.fill_round_rect(rect, 3., color)
                    .stroke_round_rect(rect, 3., s.ink(50), 1.);
                d.begin_path()
                    .move_to(16., 23.)
                    .line_to(16., 17.)
                    .line_to(22., 17.)
                    .close_path()
                    .fill_path(Color(0x00000032));
            } else {
                d.fill_ellipse(rect, color)
                    .stroke_ellipse(rect, s.ink(50), 1.);
            }
            text = name.into();
            start = 26.;
        }
        Width | BorderWidth => {
            let h = (s.width as f32).clamp(1., 12.);
            d.fill_round_rect([4., 14. - h / 2., 16., h], h / 2., ink);
            text = format!("{} pt", s.width);
            start = 24.;
        }
        Opacity => text = format!("{}%", s.opacity),
        Radius => text = format!("{} pt", s.radius),
        Elbow | Curve => {
            d.begin_path().move_to(4., 20.);
            if tool == Curve {
                d.cubic_to([17., 20., 11., 8., 24., 8.]);
            } else {
                d.line_to(11., 20.)
                    .quad_to(14., 20., 14., 17.)
                    .line_to(14., 11.)
                    .quad_to(14., 8., 17., 8.)
                    .line_to(24., 8.);
            }
            d.stroke_path(ink, 1.6)
                .fill_ellipse([2., 18., 4., 4.], ink)
                .fill_ellipse([22., 6., 4., 4.], ink);
        }
        Path => text = "Path".into(),
        Pattern => text = ["Solid", "Dashed", "Dotted"][s.pattern as usize].into(),
        Ends => text = "Ends".into(),
        Label => text = if s.has_label { "Edit label" } else { "Label" }.into(),
        Cancel => {
            d.line([9., 9.], [19., 19.], ink, 1.5)
                .line([9., 19.], [19., 9.], ink, 1.5);
        }
        Prompt | Rule => unreachable!("static elements are mounted separately"),
    }
    if !text.is_empty() {
        let menu = !matches!(tool, Ends | Label);
        if menu {
            d.begin_path()
                .move_to(w - 14., 12.)
                .line_to(w - 10., 16.)
                .line_to(w - 6., 12.)
                .stroke_path(s.ink(170), 1.25);
        }
        d.clip_rect([start, 0., w - start - if menu { 16. } else { 0. }, 28.])
            .text([start, 6.], 12., ink, text);
    }
    d
}

fn mount(ui: &mut Ui, tool: Tool, state: Signal<State>, x: u16, y: u8) {
    let w = tool.width() as f32;
    let read = state.clone();
    if tool == Prompt {
        ui.text(move || {
            if read.get().second {
                "Select the second object".into()
            } else {
                "Select the first object".into()
            }
        })
        .style(move || style! {width:w,font_size:13,shrink:0});
        return;
    }
    if tool == Rule {
        ui.row(
            style! {width:w,height:18,justify:Justify::Center,shrink:0},
            |ui| {
                ui.column(style! {width:1,height:18,background:0x88888855}, |_| {});
            },
        );
        return;
    }
    let draw = move |ui: &mut Ui| {
        ui.canvas(
            tool.name().to_string() + " control",
            move || glyph(tool, &read.get()),
            |_| {},
        )
        .style(move || style! {width:w,height:28,shrink:0});
    };
    let send = ui.host_intents();
    let [lo, hi] = x.to_le_bytes();
    let event = move |op| [op, tool as u8, lo, hi, y, w as u8];
    let press = move || {
        send.send(event(1));
    };
    let button = if matches!(
        tool,
        Bold | Italic
            | Underline
            | Strike
            | Left
            | Center
            | Right
            | Top
            | Middle
            | Bottom
            | Elbow
            | Curve
    ) {
        let selection = state.clone();
        ui.list_item_content(
            tool.name(),
            move || tool.selected(&selection.get()),
            press,
            draw,
        )
    } else {
        ui.button_content(tool.name(), press, draw)
    };
    let value = state.clone();
    button.button_accessible_label(move || {
        let s = value.get();
        let description = match tool {
            Font if !s.font.is_empty() => s.font,
            Size => format!("{} pt", s.size),
            Text => format!("#{:06X}", s.text),
            Fill => format!("#{:06X}, {}%", s.fill, s.alpha),
            Paper => format!("#{:06X}", s.fill),
            Stroke | Ink | Border => format!("#{:06X}, {}%", s.stroke, s.opacity),
            Opacity => format!("{}%", s.opacity),
            Width | BorderWidth => format!("{} pt", s.width),
            Radius => format!("{} pt", s.radius),
            Pattern => ["Solid", "Dashed", "Dotted"][s.pattern as usize].into(),
            Label if s.has_label => return "Edit label".into(),
            _ => return tool.name().into(),
        };
        format!("{}, {description}", tool.name())
    });
    let flags = button.button_state();
    let hover = flags.clone();
    let hints = ui.host_intents();
    let mut inside = false;
    let observer = effect(move || {
        let next = hover.get().hovered;
        if inside != next {
            inside = next;
            hints.send(event(if next { 2 } else { 3 }));
        }
    });
    button.style(move || {
        let _keep = &observer;
        let s = state.get();
        let f = flags.get();
        let alpha = if f.pressed {
            56
        } else if tool.selected(&s) {
            36
        } else if f.hovered {
            20
        } else {
            0
        };
        style! {width:w,height:28,min_width:w,min_height:28,padding:0,shrink:0,align:Align::Center,justify:Justify::Center,
        radius:7,button_variant:ButtonVariant::Plain,background:s.ink(alpha)}
    });
}
fn inspector(rows: Rows) -> Ui {
    let [w, h] = size(rows);
    let mut ui = Ui::new("Inspector", "dev.aven.folio.inspector", w as f32, h as f32);
    let state = signal(State::default());
    let incoming = state.clone();
    ui.on_snapshot(move |bytes| {
        incoming.set(State::read(bytes)?);
        Ok(())
    });
    ui.column(
        style! {width:w as f32,height:h as f32,gap:4,align:Align::Center},
        |ui| {
            for (n, row) in rows.iter().enumerate() {
                let width = row_width(row);
                ui.row(
                    style! {width:width as f32,height:28,gap:2,align:Align::Center},
                    |ui| {
                        let mut x = (w - width) / 2;
                        for &tool in *row {
                            mount(ui, tool, state.clone(), x, n as u8 * 32);
                            x += tool.width() + 2;
                        }
                    },
                );
            }
        },
    );
    ui
}
#[no_mangle]
pub extern "C" fn aven_folio_inspector_create(kind: u8, layout: u8) -> *mut Ui {
    rows(kind, layout).map_or(std::ptr::null_mut(), |r| eidos::create_app(|| inspector(r)))
}
#[no_mangle]
pub extern "C" fn aven_folio_inspector_size(kind: u8, layout: u8, height: bool) -> u16 {
    rows(kind, layout).map_or(0, |r| size(r)[height as usize])
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn adaptive_layout_preserves_every_action() {
        for kind in 0..=7 {
            let mut expected = None;
            let mut previous = u16::MAX;
            for layout in 0..=2 {
                let Some(r) = rows(kind, layout) else {
                    continue;
                };
                let app = inspector(r);
                let mut actions: Vec<_> = app
                    .inspect()
                    .into_iter()
                    .filter(|n| n.kind == 15)
                    .map(|n| n.label)
                    .collect();
                actions.sort();
                assert!(!actions.is_empty());
                assert_eq!(&actions, expected.get_or_insert(actions.clone()));
                assert!(size(r)[0] < previous);
                previous = size(r)[0];
            }
            assert!(previous <= 220);
        }
    }
    #[test]
    fn controls_fit_and_emit_their_own_anchor() {
        use eidos::{eidos_ui_event, eidos_ui_layout, eidos_ui_updates, Bytes, Commands, Frames};
        for kind in 0..=7 {
            for layout in 0..=2 {
                let Some(r) = rows(kind, layout) else {
                    continue;
                };
                let [w, h] = size(r);
                let mut app = inspector(r);
                let mut commands = Commands::default();
                let mut frames = Frames::default();
                unsafe {
                    assert_eq!(eidos_ui_updates(&mut app, &mut commands), 1);
                    assert_eq!(
                        eidos_ui_layout(
                            &mut app,
                            w.into(),
                            h.into(),
                            None,
                            std::ptr::null_mut(),
                            &mut frames
                        ),
                        1
                    );
                    let frames = std::slice::from_raw_parts(frames.data, frames.len);
                    for node in app.inspect().iter().filter(|n| n.kind == 15) {
                        let rect = frames.iter().find(|f| f.id == node.id).unwrap();
                        assert_eq!(rect.height, 28., "{}", node.label);
                        assert!(
                            rect.x >= 0.
                                && rect.x + rect.width <= w as f32
                                && rect.y >= 0.
                                && rect.y + rect.height <= h as f32
                        );
                        for (flags, expected) in [(1, 2), (0, 3)] {
                            assert_eq!(
                                eidos_ui_event(&mut app, node.id, 4, Bytes::default(), flags),
                                1
                            );
                            assert_eq!(eidos_ui_updates(&mut app, &mut commands), 1);
                            let hint = std::slice::from_raw_parts(commands.data, commands.len)
                                .iter()
                                .find(|c| c.op == 30)
                                .unwrap()
                                .text;
                            assert_eq!(
                                std::slice::from_raw_parts(hint.data, hint.len)[0],
                                expected
                            );
                        }
                        assert_eq!(eidos_ui_event(&mut app, node.id, 0, Bytes::default(), 0), 1);
                        assert_eq!(eidos_ui_updates(&mut app, &mut commands), 1);
                        let packet = std::slice::from_raw_parts(commands.data, commands.len)
                            .iter()
                            .find(|c| c.op == 30)
                            .unwrap()
                            .text;
                        let data = std::slice::from_raw_parts(packet.data, packet.len);
                        assert_eq!(data[0], 1);
                        assert!(
                            (f32::from(u16::from_le_bytes([data[2], data[3]])) - rect.x).abs()
                                <= 1.
                        );
                        assert_eq!((data[4] as f32, data[5] as f32), (rect.y, rect.width));
                    }
                }
            }
        }
    }

    #[test]
    fn rejects_bad_snapshots_and_invalid_layouts() {
        assert!(State::read(&[1; 22]).is_err());
        let mut bytes = [0; 23];
        bytes[0] = 1;
        assert!(State::read(&bytes).is_ok());
        bytes[6] = 101;
        assert!(State::read(&bytes).is_err());
        assert!(aven_folio_inspector_create(250, 0).is_null());
    }
}
