//! Folio camera controls. The native host supplies the catalog artwork,
//! keyboard bindings, material plate and platform menu tracking.
use eidos::{signal, style, Align, NativeExtension, Ui};

const LEVELS: [f64; 12] = [0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 1., 1.25, 1.5, 2., 3., 4.];
const PRESETS: [u16; 7] = [25, 50, 75, 125, 150, 200, 400];

#[no_mangle]
pub extern "C" fn aven_folio_zoom_step(zoom: f64, increase: bool) -> f64 {
    let mut levels = LEVELS.into_iter();
    if increase {
        levels.find(|level| *level > zoom + 0.0001)
    } else {
        levels.rfind(|level| *level < zoom - 0.0001)
    }
    .unwrap_or_default()
}

// Intersect the direction ray with the inset pane, clearing both palettes.
// NaN means the host should unmount the floating return control.
#[no_mangle]
pub extern "C" fn aven_folio_direction_coordinate(
    dx: f64,
    dy: f64,
    width: f64,
    height: f64,
    tools_height: f64,
    vertical: bool,
) -> f64 {
    if width <= 64.
        || height <= 64.
        || (dx == 0. && dy == 0.)
        || ![dx, dy, width, height, tools_height]
            .iter()
            .all(|n| n.is_finite())
    {
        return f64::NAN;
    }
    let (cx, cy) = (width / 2., height / 2.);
    let ratio = (dx.abs() / (cx - 32.)).max(dy.abs() / (cy - 32.));
    let x = cx + dx / ratio;
    if !vertical {
        return x;
    }
    let top = if x > width - 210. { 84. } else { 32. };
    (cy + dy / ratio)
        .max(top)
        .min((height - tools_height - 28.).max(32.))
}

#[derive(Clone, Copy, PartialEq)]
struct Camera {
    percent: u16,
    target: f64,
    angle: f64,
}

impl Camera {
    fn read(bytes: &[u8]) -> Result<Self, String> {
        let mut numbers = bytes
            .chunks_exact(8)
            .map(|b| f64::from_le_bytes(b.try_into().unwrap()));
        if bytes.len() != 32 || !numbers.clone().all(f64::is_finite) {
            return Err("Invalid Folio camera snapshot".into());
        }
        let [zoom, target, x, y] = std::array::from_fn(|_| numbers.next().unwrap());
        if zoom <= 0. || target <= 0. {
            return Err("Invalid Folio zoom".into());
        }
        Ok(Self {
            percent: (zoom * 100.).round() as u16,
            target,
            angle: y.atan2(x),
        })
    }
}

#[derive(Clone, Copy, PartialEq)]
#[repr(u8)]
enum Control {
    Out,
    Menu,
    In,
    Divider,
    Center,
    Return,
}

impl Control {
    fn enabled(self, camera: Camera) -> bool {
        match self {
            Self::In | Self::Out => aven_folio_zoom_step(camera.target, self == Self::In) > 0.,
            Self::Divider => false,
            _ => true,
        }
    }

    // A zero event presses a button. Menu events are one-based indices.
    fn intent(self, camera: Camera, event: u8) -> Option<Vec<u8>> {
        if !self.enabled(camera) {
            return None;
        }
        match (self, event) {
            (Self::Out, 0) => Some(vec![0]),
            (Self::In, 0) => Some(vec![1]),
            (Self::Center | Self::Return, 0) => Some(vec![2]),
            (Self::Menu, 1) => Some(vec![3]),
            (Self::Menu, 2) => Some(vec![4]),
            (Self::Menu, i @ 3..) => PRESETS.get(usize::from(i - 3)).map(|p| {
                let [lo, hi] = p.to_le_bytes();
                vec![5, lo, hi]
            }),
            _ => None,
        }
    }
}

impl NativeExtension for Control {
    const NAME: &'static str = "dev.aven.folio.navigation";
    const VERSION: u32 = 1;
    type Properties = (Control, Camera);
    type Event = u8;

    fn encode(&(control, camera): &Self::Properties) -> Vec<u8> {
        let size = match control {
            Self::Out | Self::In => 16,
            Self::Menu => 12,
            Self::Center => 18,
            Self::Return => 20,
            Self::Divider => 0,
        };
        let mut props = vec![control as u8, size, control.enabled(camera) as u8];
        match control {
            Self::Menu => {
                props.extend(camera.percent.to_le_bytes());
                props.extend(PRESETS.into_iter().flat_map(u16::to_le_bytes));
            }
            Self::Return => props.extend(camera.angle.to_le_bytes()),
            _ => {}
        }
        props
    }

    fn decode_event(bytes: &[u8]) -> Result<u8, String> {
        match bytes {
            [index] => Ok(*index),
            _ => Err("Expected a Folio navigation action".into()),
        }
    }
}

fn navigation(direction: bool) -> Ui {
    use Control::*;
    let (name, width, controls): (_, _, &[_]) = if direction {
        (
            "dev.aven.folio.direction",
            28.,
            &[(Return, "Return to content", 28)],
        )
    } else {
        (
            "dev.aven.folio.navigation",
            149.,
            &[
                (Out, "Zoom out", 28),
                (Menu, "Zoom", 52),
                (In, "Zoom in", 28),
                (Divider, "", 9),
                (Center, "Recenter canvas", 28),
            ],
        )
    };
    let mut ui = Ui::new("Canvas navigation", name, width, 28.);
    let camera = signal(Camera {
        percent: 100,
        target: 1.,
        angle: 0.,
    });
    let incoming = camera.clone();
    ui.on_snapshot(move |bytes| {
        incoming.set(Camera::read(bytes)?);
        Ok(())
    });
    ui.row(style! { gap: 1, align: Align::Center }, |ui| {
        for &(control, label, width) in controls {
            let props = camera.clone();
            let state = camera.clone();
            let enabled = camera.clone();
            let intents = ui.host_intents();
            ui.native::<Control>(
                label,
                move || (control, props.get()),
                move |event| {
                    if let Some(intent) = control.intent(state.get(), event) {
                        intents.send(intent);
                    }
                },
            )
            .style(move || {
                style! {
                    width: width, height: if control == Divider { 16 } else { 28 },
                    shrink: 0, enabled: control.enabled(enabled.get())
                }
            });
        }
    });
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_navigation_create() -> *mut Ui {
    eidos::create_app(|| navigation(false))
}

#[no_mangle]
pub extern "C" fn aven_folio_direction_create() -> *mut Ui {
    eidos::create_app(|| navigation(true))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pending_target_controls_steps_but_display_uses_the_frame() {
        let bytes: Vec<_> = [1.254, 4., 0., -1.]
            .into_iter()
            .flat_map(f64::to_le_bytes)
            .collect();
        let camera = Camera::read(&bytes).unwrap();
        assert_eq!(camera.percent, 125);
        assert_eq!(camera.angle, -std::f64::consts::FRAC_PI_2);
        assert_eq!(Control::In.intent(camera, 0), None);
        assert_eq!(aven_folio_zoom_step(camera.target, false), 3.);
        assert_eq!(aven_folio_zoom_step(0.01, false), 0.);
        assert_eq!(aven_folio_zoom_step(1.24999, true), 1.5);
        assert_eq!(Control::Menu.intent(camera, 9), Some(vec![5, 144, 1]));
        assert_eq!(Control::Menu.intent(camera, 10), None);
        assert_eq!(
            Control::Return.intent(camera, 0),
            Control::Center.intent(camera, 0)
        );
        assert!(Camera::read(&bytes[..31]).is_err());
        assert!(Camera::read(&[0; 32]).is_err());
        assert!(Camera::read(&[255; 32]).is_err());
    }

    #[test]
    fn native_menu_and_arrow_emit_camera_intents() {
        use eidos::{
            eidos_ui_destroy, eidos_ui_extension_event, eidos_ui_updates, Bytes, Commands,
        };
        for (app, control, selection, expected) in [
            (
                aven_folio_navigation_create(),
                Control::Menu,
                9u8,
                &[5u8, 144, 1][..],
            ),
            (
                aven_folio_direction_create(),
                Control::Return,
                0u8,
                &[2u8][..],
            ),
        ] {
            // Each batch is borrowed only until the next operation on this UI.
            unsafe {
                let mut batch = Commands::default();
                assert_eq!(eidos_ui_updates(app, &mut batch), 1);
                let commands = std::slice::from_raw_parts(batch.data, batch.len);
                let id = commands
                    .iter()
                    .find(|c| {
                        let props = c.native_extension.properties;
                        c.kind == 9 && props.len > 0 && *props.data == control as u8
                    })
                    .unwrap()
                    .id;
                let event = Bytes {
                    data: &selection,
                    len: 1,
                };
                assert_eq!(eidos_ui_extension_event(app, id, event), 1);
                assert_eq!(eidos_ui_updates(app, &mut batch), 1);
                let commands = std::slice::from_raw_parts(batch.data, batch.len);
                let payload = commands.iter().find(|c| c.op == 30).unwrap().text;
                assert_eq!(
                    std::slice::from_raw_parts(payload.data, payload.len),
                    expected
                );
                eidos_ui_destroy(app);
            }
        }
    }

    #[test]
    fn arrow_clears_both_plates() {
        let edge = |x, y, v| aven_folio_direction_coordinate(x, y, 320., 320., 104., v);
        assert!(edge(0., 0., false).is_nan());
        assert_eq!(edge(-1., 0., false), 32.);
        assert_eq!(edge(1., -1., true), 84.);
        assert_eq!(edge(0., 1., true), 188.);
    }
}
