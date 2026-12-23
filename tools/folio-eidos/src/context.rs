//! Selection and media controls. Only the host opens files or changes a player.
use eidos::{signal, style, Align, ButtonVariant, Color, ColorScheme, Drawing, Justify, Ui};

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Debug)]
enum Action {
    Group,
    Ungroup,
    Link,
    Edit,
    Play,
    Show,
    Hide,
}

impl Action {
    fn label(self) -> &'static str {
        match self {
            Self::Group => "Group",
            Self::Ungroup => "Ungroup",
            Self::Link => "Open link",
            Self::Edit => "Edit image",
            Self::Play => "Play",
            Self::Show => "Show player",
            Self::Hide => "Hide player",
        }
    }

    fn intent(self) -> u8 {
        match self {
            Self::Group => 0,
            Self::Ungroup => 1,
            Self::Hide => 3,
            _ => 2,
        }
    }

    fn glyph(self, dark: bool) -> Drawing {
        let mut d = Drawing::new(16., 16.);
        let ink = Color::rgb(if dark { 0xf4f4f4 } else { 0x242426 });
        match self {
            Self::Link => {
                d.line([3., 13.], [13., 3.], ink, 1.7)
                    .begin_path()
                    .move_to(4., 3.)
                    .line_to(13., 3.)
                    .line_to(13., 12.)
                    .stroke_path(ink, 1.7);
            }
            Self::Edit => {
                d.begin_path()
                    .move_to(2., 14.)
                    .line_to(3., 10.)
                    .line_to(11., 2.)
                    .line_to(14., 5.)
                    .line_to(6., 13.)
                    .close_path()
                    .stroke_path(ink, 1.4)
                    .line([9., 4.], [12., 7.], ink, 1.4);
            }
            Self::Play | Self::Show => {
                d.begin_path()
                    .move_to(3., 1.5)
                    .line_to(14., 8.)
                    .line_to(3., 14.5)
                    .close_path()
                    .fill_path(ink);
            }
            Self::Hide => {
                d.fill_round_rect([2., 7., 12., 2.], 1., ink);
            }
            _ => {}
        }
        d
    }
}

#[derive(Clone, PartialEq)]
struct Context {
    action: Action,
    caption: String,
    accessible: String,
}

impl Context {
    fn read(bytes: &[u8]) -> Result<Self, String> {
        let [kind, active @ 0..=1, body @ ..] = bytes else {
            return Err("Invalid selection state".into());
        };
        let action = match (*kind, *active) {
            (0, 0) => Action::Group,
            (0, 1) => Action::Ungroup,
            (1, 0) => Action::Link,
            (2, 0) => Action::Edit,
            (3, 0) => Action::Play,
            (4, 0) => Action::Show,
            (3 | 4, 1) => Action::Hide,
            _ => return Err("Invalid media state".into()),
        };
        let (caption, details) = if *kind == 0 {
            let (count, key) = body.split_at_checked(4).ok_or("Missing selection count")?;
            let count = u32::from_le_bytes(count.try_into().unwrap());
            if count < 2 {
                return Err("Multiple selection required".into());
            }
            (format!("{count} selected"), key)
        } else {
            let name = std::str::from_utf8(body).map_err(|_| "Invalid media name")?;
            (name.to_owned(), body)
        };
        let details = std::str::from_utf8(details).map_err(|_| "Invalid selection label")?;
        if details.contains('\0') {
            return Err("Invalid label".into());
        }
        let mut accessible = action.label().to_owned();
        if !details.is_empty() {
            accessible.push_str(", ");
            accessible.push_str(details);
        }
        Ok(Self {
            action,
            caption,
            accessible,
        })
    }
}

fn surface(compact: bool) -> Ui {
    let mut ui = Ui::new("Folio selection", "dev.aven.folio.selection", 264., 28.);
    let state = signal(None);
    let incoming = state.clone();
    ui.on_snapshot(move |bytes| {
        incoming.set(Some(Context::read(bytes)?));
        Ok(())
    });
    ui.for_each_keyed(
        move || state.get().into_iter().collect(),
        |item| (item.action, item.accessible.clone()),
        move |ui, item| {
            let Context {action, accessible, ..} = item.get();
            let group = matches!(action, Action::Group | Action::Ungroup);
            ui.row(style! { gap: 8, align: Align::Center, height: 28 }, |ui| {
                if group || !compact {
                    ui.text(move || item.get().caption).style(move || {
                        style! {
                            width: if group { 104 } else { 128 }, height: 16,
                            opacity: if group { 0.65 } else { 0.76 }, font_size: if group { 13 } else { 12 }
                        }
                    });
                    ui.column(style! { width: 1, height: 17, background: 0x88888865 }, |_| {});
                }
                let intents = ui.host_intents();
                ui.button_content(
                    accessible,
                    move || { intents.send([action.intent()]); },
                    |ui| {
                        if !group {
                            let scheme = ui.color_scheme();
                            ui.canvas(
                                action.label(),
                                move || action.glyph(scheme.get() == Some(ColorScheme::Dark)),
                                |_| {},
                            )
                            .style(|| style! { width: 16, height: 16 });
                        }
                        ui.text(move || action.label().into())
                            .style(move || style! { font_size: 13, font_weight: if group { 600 } else { 500 } });
                    },
                )
                .style(move || {
                    style! {
                        width: if group { 84 } else { 119 }, height: 28, min_height: 28, gap: 6,
                        padding_x: 4, padding_y: 2, align: Align::Center,
                        justify: Justify::Center, button_variant: ButtonVariant::Plain,
                        radius: 7, hover_background: 0x8080802b
                    }
                });
            });
        },
    );
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_context_create(compact: bool) -> *mut Ui {
    eidos::create_app(|| surface(compact))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn action_tracks_selection_and_player_state() {
        let group = Context::read(&[0, 0, 2, 0, 0, 0, b'G']).unwrap();
        assert_eq!(group.caption, "2 selected");
        assert_eq!(group.accessible, "Group, G");
        assert_eq!(
            Context::read(&[0, 1, 3, 0, 0, 0]).unwrap().action,
            Action::Ungroup
        );
        for (kind, action) in [
            (1, Action::Link),
            (2, Action::Edit),
            (3, Action::Play),
            (4, Action::Show),
        ] {
            assert_eq!(Context::read(&[kind, 0, b'A']).unwrap().action, action);
            assert_eq!(action.intent(), 2);
        }
        for kind in [3, 4] {
            assert_eq!(
                Context::read(&[kind, 1, b'A']).unwrap().action,
                Action::Hide
            );
        }
        for invalid in [
            &[0, 0, 1, 0, 0, 0][..],
            &[1, 1],
            &[2, 0, 0],
            &[3, 0, 255],
            &[4, 2],
        ] {
            assert!(Context::read(invalid).is_err());
        }
    }

    #[test]
    fn mounted_controls_emit_the_displayed_action() {
        use eidos::{
            eidos_ui_destroy, eidos_ui_event, eidos_ui_layout, eidos_ui_snapshot, eidos_ui_updates,
            Bytes, Commands, Frames,
        };
        for compact in [true, false] {
            let app = aven_folio_context_create(compact);
            let mut batch = Commands::default();
            for (input, expected) in [
                (&[3u8, 0, b'M'][..], 2u8),
                (&[3, 1, b'M'], 3),
                (&[0, 0, 3, 0, 0, 0], 0),
                (&[0, 1, 3, 0, 0, 0], 1),
            ] {
                let snapshot = Bytes {
                    data: input.as_ptr(),
                    len: input.len(),
                };
                let width = if expected < 2 {
                    205.
                } else if compact {
                    119.
                } else {
                    264.
                };
                // Each borrowed slice is read before the following Eidos call.
                unsafe {
                    assert_eq!(eidos_ui_snapshot(app, snapshot), 1);
                    assert_eq!(eidos_ui_updates(app, &mut batch), 1);
                    let commands = std::slice::from_raw_parts(batch.data, batch.len);
                    let id = commands
                        .iter()
                        .find(|c| c.kind == 15 && c.label.len > 0)
                        .unwrap()
                        .id;
                    let mut frames = Frames::default();
                    assert_eq!(
                        eidos_ui_layout(app, width, 28., None, std::ptr::null_mut(), &mut frames),
                        1
                    );
                    let entries = std::slice::from_raw_parts(frames.data, frames.len);
                    let button = entries.iter().find(|f| f.id == id).unwrap();
                    assert_eq!(button.x + button.width, width);
                    assert_eq!(button.height, 28.);
                    assert_eq!(eidos_ui_event(app, id, 0, Bytes::default(), 0), 1);
                    assert_eq!(eidos_ui_updates(app, &mut batch), 1);
                    let commands = std::slice::from_raw_parts(batch.data, batch.len);
                    let output = commands.iter().find(|c| c.op == 30).unwrap().text;
                    assert_eq!(
                        std::slice::from_raw_parts(output.data, output.len),
                        &[expected]
                    );
                }
            }
            unsafe { eidos_ui_destroy(app) };
        }
    }
}
