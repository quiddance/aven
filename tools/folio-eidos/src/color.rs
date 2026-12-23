use eidos::{signal, ColorAction, ColorChoice, ColorPanel, ColorScheme, DesignTokens, Ui};

const SWATCHES: [u32; 16] = [
    0x000000, 0x253149, 0xd24f53, 0xe68627, 0xf4c343, 0x188268, 0x226acf, 0x865aca, 0xffffff,
    0xd7dbe3, 0xf6b7be, 0xffd5c1, 0xffe597, 0xbfebd9, 0xcde2ff, 0xe3d2ff,
];

fn panel(bytes: &[u8]) -> Result<ColorPanel, String> {
    let [channel @ 0..=3, r, g, b, opacity @ 0..=100, recent @ ..] = bytes else {
        return Err("Invalid color state".into());
    };
    if recent.len() > 24 || recent.len() % 3 != 0 || (*channel == 0 && *opacity != 100) {
        return Err("Invalid color channel or history".into());
    }
    let mut history = Vec::new();
    for chunk in recent.chunks_exact(3) {
        let rgb = u32::from_be_bytes([0, chunk[0], chunk[1], chunk[2]]);
        if !history.contains(&rgb) {
            history.push(rgb);
        }
    }
    Ok(ColorPanel {
        title: format!(
            "{} color",
            ["Text", "Stroke", "Border", "Fill"][*channel as usize]
        ),
        initial: ColorChoice {
            rgb: u32::from_be_bytes([0, *r, *g, *b]),
            opacity: *opacity,
        },
        opacity: *channel != 0,
        sampler: true,
        swatches: SWATCHES.to_vec(),
        recent: history,
    })
}

fn encode(action: ColorAction) -> [u8; 5] {
    let (kind, choice) = match action {
        ColorAction::Preview(color, true) => (0, color),
        ColorAction::Preview(color, false) => (1, color),
        ColorAction::Accept(color) => (2, color),
        ColorAction::SampleScreen(color) => (3, color),
    };
    let [_, r, g, b] = choice.rgb.to_be_bytes();
    [kind, r, g, b, choice.opacity]
}

fn picker() -> Ui {
    let mut ui = Ui::new("Color", "dev.aven.folio.color", 268., 435.);
    let state = signal(None);
    let incoming = state.clone();
    let tokens = ui.tokens();
    ui.on_snapshot(move |bytes| {
        let [dark @ 0..=1, data @ ..] = bytes else {
            return Err("Invalid color appearance".into());
        };
        let config = panel(data)?;
        let mut theme = DesignTokens::new();
        theme.set_color_scheme(Some(if *dark == 1 {
            ColorScheme::Dark
        } else {
            ColorScheme::Light
        }));
        tokens.replace(theme)?;
        if incoming.get().is_none() {
            incoming.set(Some(config));
        }
        Ok(())
    });
    let ready = state.clone();
    ui.show_when(
        move || ready.get().is_some(),
        move |ui| {
            let intents = ui.host_intents();
            ui.color_panel(state.get().unwrap(), move |action| {
                intents.send(encode(action));
            });
        },
    );
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_color_create() -> *mut Ui {
    eidos::create_app(picker)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn snapshot_checks_channel_limits_and_history() {
        for b in [
            &[0, 1, 2, 3, 99][..],
            &[4, 1, 2, 3, 0],
            &[1, 2, 3, 4, 101],
            &[2, 1, 2, 3, 20, 1],
            &[3; 32],
        ] {
            assert!(panel(b).is_err());
        }
        let config = panel(&[2, 1, 2, 3, 0, 5, 6, 7, 5, 6, 7]).unwrap();
        assert_eq!(config.recent, [0x050607]);
        assert_eq!(encode(ColorAction::Accept(config.initial)), [2, 1, 2, 3, 0]);
    }

    #[test]
    fn text_has_no_opacity_and_fill_has_recents() {
        for data in [&[0, 1, 2, 3, 100][..], &[3, 1, 2, 3, 50, 0x33, 0x44, 0x55]] {
            let mut ui = picker();
            let mut snapshot = vec![u8::from(data[0] != 0)];
            snapshot.extend(data);
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_snapshot(
                        &mut ui,
                        eidos::Bytes {
                            data: snapshot.as_ptr(),
                            len: snapshot.len()
                        }
                    ),
                    1
                );
            }
            let tree = ui.inspect();
            assert_eq!(
                tree.iter().any(|n| n.label == "Opacity percent"),
                data[0] != 0
            );
            assert_eq!(tree.iter().any(|n| n.label == "#334455"), data[0] != 0);
            assert!(tree.iter().any(|n| n.text == "010203"));
            unsafe extern "C" fn measure(
                _: *mut std::ffi::c_void,
                _: u32,
                _: f32,
                _: f32,
            ) -> eidos::UiSize {
                eidos::UiSize {
                    width: 80.,
                    height: 20.,
                }
            }
            let mut frames = eidos::Frames::default();
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_updates(&mut ui, &mut eidos::Commands::default()),
                    1
                );
            }
            let height = if data[0] == 0 { 345. } else { 435. };
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_layout(
                        &mut ui,
                        268.,
                        height,
                        Some(measure),
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                let frames = std::slice::from_raw_parts(frames.data, frames.len);
                let frame = |label: &str| {
                    let id = tree
                        .iter()
                        .find(|n| n.label == label || n.text == label)
                        .unwrap()
                        .id;
                    frames.iter().find(|f| f.id == id).unwrap()
                };
                for (marker, field) in [("#", "Hex color"), ("%", "Opacity percent")] {
                    if marker == "%" && data[0] == 0 {
                        continue;
                    }
                    let (label, input) = (frame(marker), frame(field));
                    assert_eq!((label.y, label.height), (input.y, input.height));
                    assert!(label.x + label.width <= input.x || input.x + input.width <= label.x);
                }
                let shade = frame("Saturation and brightness");
                assert_eq!((shade.width, shade.height), (240., 132.));
                let last = frame(if data[0] == 0 { "#E3D2FF" } else { "#334455" });
                assert_eq!(last.y + last.height, height - 14.);
                assert_eq!(last.width, 28.);
            }
        }
    }
}
