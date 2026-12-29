//! One synchronous step of the native Windows inspector. The caller keeps
//! the draft and any incomplete text fields. Only Done changes the document.
#[path = "../src/image_draft.rs"]
mod draft;
use draft::{Edit, Frame, aven_folio_crop_drag};

/// # Safety
/// Both pointers must refer to distinct, initialized, writable values for
/// the duration of this call. Neither pointer is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn aven_folio_image_step(
    frame: *mut Frame,
    source_width: u32,
    source_height: u32,
    locked: *mut bool,
    command: u32,
    x: f64,
    y: f64,
) -> bool {
    let (Some(frame), Some(locked)) = (unsafe { (frame.as_mut(), locked.as_mut()) }) else {
        return false;
    };
    let Some(mut edit) = Edit::new([source_width, source_height], *frame, *locked) else {
        return false;
    };
    match command {
        0..=9 => edit.action(command as usize),
        10 => edit.set_lock(!edit.locked),
        11..=12 => edit.input((command - 11) as usize, x.to_string()),
        20..=28 if x.is_finite() && y.is_finite() => {
            let crop = aven_folio_crop_drag(frame.crop, (command - 20) as u8, x, y);
            // A saved custom size can differ from the source aspect. Reopening
            // starts locked, but a click or a clamped drag must not resize it.
            // Axis subtraction can round the untouched extent by one ULP.
            let prior = frame.crop;
            let delta = [
                crop.x - prior.x,
                crop.y - prior.y,
                crop.width - prior.width,
                crop.height - prior.height,
            ];
            if delta.into_iter().any(|v| v.abs() > 1e-12) {
                edit.crop(crop);
            }
        }
        30..=35 => return edit.selected((command - 30) as usize),
        40 => {
            // A very thin preset may be previewed and reset even if the
            // pinned Canvas Media::valid cannot persist it.
            let c = frame.crop;
            return edit.valid()
                && c.width >= 0.001
                && c.height >= 0.001
                && c.x + c.width <= 1.0000001
                && c.y + c.height <= 1.0000001;
        }
        _ => return false,
    }
    if !edit.valid() {
        return false;
    }
    *frame = edit.frame;
    *locked = edit.locked;
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    use draft::Crop;

    fn initial() -> Frame {
        Frame {
            crop: Crop {
                x: 0.,
                y: 0.,
                width: 1.,
                height: 1.,
            },
            width: 400,
            height: 200,
            turns: 0,
            flipped: false,
        }
    }

    fn step(f: &mut Frame, lock: &mut bool, action: u32, x: f64, y: f64) -> bool {
        unsafe { aven_folio_image_step(f, 1000, 500, lock, action, x, y) }
    }

    #[test]
    fn preset_drag_flip_and_turn_preserve_the_oriented_crop() {
        let mut f = initial();
        let mut lock = true;
        for preset in 0..6 {
            assert!(step(&mut f, &mut lock, preset, 0., 0.));
            let saved = f;
            for query in 0..6 {
                assert_eq!(step(&mut f, &mut lock, 30 + query, 0., 0.), preset == query);
            }
            assert_eq!(saved, f);
        }
        assert!(step(&mut f, &mut lock, 1, 0., 0.));
        assert_eq!((f.crop.x, f.crop.width, f.height), (0.25, 0.5, 400));
        assert!(step(&mut f, &mut lock, 24, -1., 1.));
        assert_eq!((f.crop.x, f.crop.y), (0., 0.));
        assert!(step(&mut f, &mut lock, 28, 0., -0.5));
        assert_eq!((f.crop.height, f.height), (0.5, 200));
        assert!(step(&mut f, &mut lock, 8, 0., 0.));
        assert!(f.flipped);
        assert_eq!(f.crop.x, 0.5);
        let mirrored = f;
        assert!(step(&mut f, &mut lock, 7, 0., 0.));
        assert_eq!((f.turns, f.crop.y, f.width, f.height), (3, 0.5, 200, 400));
        assert!(step(&mut f, &mut lock, 6, 0., 0.));
        assert_eq!(mirrored, f);
    }

    #[test]
    fn stationary_crop_preserves_a_custom_display_size() {
        let mut lock = true;
        let saved = Frame {
            height: 333,
            ..initial()
        };
        let mut f = saved;
        for (command, dx, dy) in [
            (24, 0., 0.),
            (24, 0.01, 0.),
            (20, -0.25, -0.1),
            (28, 0., 0.),
        ] {
            assert!(step(&mut f, &mut lock, command, dx, dy));
            assert_eq!(f, saved);
        }
        assert!(step(&mut f, &mut lock, 28, 0., -0.5));
        assert_eq!(f.height, 100);
        f = saved;
        f.crop.x = 0.2;
        f.crop.width = 0.6;
        f.height = 310;
        let fractional = f;
        assert!(step(&mut f, &mut lock, 21, 0., -0.01));
        assert_eq!(f, fractional);
    }

    #[test]
    fn invalid_input_is_atomic_and_reset_restores_proportions() {
        let mut f = initial();
        let mut lock = true;
        for (cmd, value) in [
            (11, 0.),
            (11, 1.5),
            (11, 8193.),
            (12, f64::NAN),
            (20, f64::INFINITY),
            (99, 0.),
        ] {
            assert!(!step(&mut f, &mut lock, cmd, value, 0.));
            assert_eq!(f, initial());
            assert!(lock);
        }
        assert!(step(&mut f, &mut lock, 10, 0., 0.));
        assert!(step(&mut f, &mut lock, 11, 655., 0.));
        assert_eq!((f.width, f.height), (655, 200));
        assert!(step(&mut f, &mut lock, 10, 0., 0.));
        assert_eq!((f.width, f.height), (655, 328));
        assert!(step(&mut f, &mut lock, 12, 8192., 0.));
        assert_eq!((f.width, f.height), (8192, 4096));
        assert!(step(&mut f, &mut lock, 10, 0., 0.));
        assert!(step(&mut f, &mut lock, 7, 0., 0.));
        assert!(step(&mut f, &mut lock, 9, 0., 0.));
        assert!(lock);
        assert_eq!(
            f,
            Frame {
                width: 480,
                height: 240,
                ..initial()
            }
        );
    }

    #[test]
    fn a_tiny_preset_can_be_replaced_but_cannot_be_applied() {
        let mut f = initial();
        let mut lock = true;
        let mut invoke =
            |cmd| unsafe { aven_folio_image_step(&mut f, 5000, 1, &mut lock, cmd, 0., 0.) };
        assert!(invoke(1));
        assert!(!invoke(40));
        assert!(invoke(0));
        assert!(invoke(40));
        assert_eq!(f.crop, initial().crop);
        f.crop.width = f64::NAN;
        assert!(!step(&mut f, &mut lock, 40, 0., 0.));
    }
}
