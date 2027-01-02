//! Aven's unmarked FolderIconFace. The 22×24 panels share a lower-left hinge.
//! Four extra units on either side let the projected edges clear the canvas.
use super::Control;
use eidos::{style, Color, ColorScheme, Drawing, Memo, Signal, Ui};

const W: f32 = 22.;
const H: f32 = 24.;
const LEFT: f32 = W * 0.06;
const RIGHT: f32 = W * 0.94;
const BASE: f32 = H * 0.92;
const GUTTER: f32 = 4.;
const WIDTH: f32 = W + GUTTER * 2.;

fn back(d: &mut Drawing, p: f32) {
    let top = H * 0.17;
    let shoulder = H * 0.28;
    let r = 1.5;
    // Project the points before stroking so shear does not change line width.
    let x = |x: f32, y: f32| LEFT + (x - LEFT) * (1. - p * 0.07 / 0.88) + (y - BASE) * p * 0.20;
    d.begin_path()
        .move_to(x(LEFT, top + r), top + r)
        .quad_to(x(LEFT, top), top, x(LEFT + r, top), top)
        .line_to(x(W * 0.35, top), top)
        .line_to(x(W * 0.49, shoulder), shoulder)
        .line_to(x(RIGHT - r, shoulder), shoulder)
        .quad_to(
            x(RIGHT, shoulder),
            shoulder,
            x(RIGHT, shoulder + r),
            shoulder + r,
        )
        .line_to(x(RIGHT, BASE - r), BASE - r)
        .quad_to(x(RIGHT, BASE), BASE, x(RIGHT - r, BASE), BASE)
        .line_to(x(LEFT + r, BASE), BASE)
        .quad_to(LEFT, BASE, x(LEFT, BASE - r), BASE - r)
        .close_path();
}

fn front(d: &mut Drawing, p: f32) {
    let top = H * (0.30 + 0.13 * p);
    let left = LEFT + W * 0.19 * p;
    let right = RIGHT + W * 0.13 * p;
    let base_right = RIGHT - W * 0.07 * p;
    let r = 2.5 - p;
    d.begin_path()
        .move_to(left + r, top)
        .line_to(right - r, top)
        .quad_to(right, top, right, top + r)
        .line_to(base_right, BASE - r)
        .quad_to(base_right, BASE, base_right - r, BASE)
        .line_to(LEFT + r, BASE)
        .quad_to(LEFT, BASE, LEFT, BASE - r)
        .line_to(left, top + r)
        .quad_to(left, top, left + r, top)
        .close_path();
}

fn drawing(progress: f32, ink: Color, surface: Color) -> Drawing {
    let p = progress.clamp(0., 1.);
    let scale = 1. - 0.06 * p;
    let dx = GUTTER + LEFT * (1. - scale);
    let dy = BASE * (1. - scale) - 1. - 0.5 * p;
    let opacity =
        |alpha: f32| Color((ink.0 & 0xffffff00) | ((ink.0 & 255) as f32 * alpha).round() as u32);
    let mut d = Drawing::new(WIDTH, H);
    d.save().transform([scale, 0., 0., scale, dx, dy]);
    back(&mut d, p);
    d.fill_path(opacity(0.08));
    back(&mut d, p);
    d.stroke_path(opacity(1. - 0.25 * p), 1.5);
    front(&mut d, p);
    d.fill_path(surface);
    front(&mut d, p);
    d.stroke_path(ink, 1.5).restore();
    d
}

pub(super) fn content(ui: &mut Ui, control: Signal<Control>, plain: Memo<bool>) {
    let show = plain.clone();
    let state = control.clone();
    let pose = eidos::memo(move || state.with(|c| c.plain_expanded.unwrap_or(false)));
    let holder = ui.show_when(
        move || show.get(),
        move |ui| {
            let scheme = ui.color_scheme();
            let palette = ui.windows_palette();
            let pose = pose.clone();
            // Button content is decorative. The existing row handles all input and speech.
            ui.canvas(
                "Folder",
                move || {
                    let (ink, surface) = match palette.get() {
                        Some(colors) => (colors.foreground, colors.background),
                        None if scheme.get() == Some(ColorScheme::Dark) => {
                            (Color::rgb(0xffffff), Color::rgb(0x1e1e1e))
                        }
                        None => (Color::rgb(0), Color::rgb(0xffffff)),
                    };
                    drawing(if pose.get() { 1. } else { 0. }, ink, surface)
                },
                |_| {},
            )
            .style(|| style! {width:WIDTH,height:H,shrink:0});
        },
    );
    holder.style(|| style! {shrink:0});
    let show = plain.clone();
    holder.visible(move || show.get());
    let title = control.clone();
    let format = plain.clone();
    ui.text(move || title.with(|c| c.title.clone())).style(move || {
        if format.get() {
            style! {font_size:13,font_weight:600,character_ellipsis:true,inset_free_text:true,min_width:0,shrink:1}
        } else {Default::default()}
    });
    ui.text(move || control.with(|c| c.status.clone()))
        .visible(move || !plain.get());
}
