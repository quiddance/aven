//! Share controls receive only presentation flags and one-based indices into a
//! host-owned menu. The host resolves identities and authorizes every action.
use eidos::{
    signal, style, Align, ButtonVariant, Color, ColorScheme, Drawing, Icon, Justify,
    NativeExtension, Signal, Ui,
};

#[derive(Clone, Copy, Default, PartialEq, Debug)]
struct State {
    enabled: bool,
    public: bool,
    allows_editor: bool,
    editor: bool,
    count: u32,
    selected: u32,
}

impl State {
    fn read(bytes: &[u8], published: bool) -> Result<Self, String> {
        let [enabled @ 0..=1, public @ 0..=1, allows @ 0..=1, editor @ 0..=1, rest @ ..] = bytes
        else {
            return Err("Invalid share controls".into());
        };
        if rest.len() != 8 {
            return Err("Invalid share menu".into());
        }
        let count = u32::from_le_bytes(rest[..4].try_into().unwrap());
        let selected = u32::from_le_bytes(rest[4..].try_into().unwrap());
        if selected > count
            || editor > allows
            || (published && (*public != 0 || selected != 0))
            || (!published && *allows != 0)
        {
            return Err("Invalid share selection".into());
        }
        Ok(Self {
            enabled: *enabled != 0,
            public: *public != 0,
            allows_editor: *allows != 0,
            editor: *editor != 0,
            count,
            selected,
        })
    }
}

#[derive(Clone, Copy)]
#[repr(u8)]
enum Menu {
    Visitor = 0,
    Role = 1,
    Trusted = 2,
}
struct ShareMenu;
impl NativeExtension for ShareMenu {
    const NAME: &'static str = "dev.aven.folio.share-menu";
    const VERSION: u32 = 1;
    type Properties = (Menu, State);
    type Event = u32;
    fn encode(&(menu, state): &Self::Properties) -> Vec<u8> {
        let selected = match menu {
            Menu::Role => state.editor as u32,
            _ => state.selected,
        };
        let mut bytes = vec![menu as u8, state.enabled as u8];
        bytes.extend(selected.to_le_bytes());
        bytes
    }
    fn decode_event(bytes: &[u8]) -> Result<u32, String> {
        bytes
            .try_into()
            .map(u32::from_le_bytes)
            .map_err(|_| "Invalid share menu action".into())
    }
}

fn menu(ui: &mut Ui, state: Signal<State>, kind: Menu) {
    let (label, width) = match kind {
        Menu::Visitor => ("Invite", 248),
        Menu::Role => ("Invite as", 90),
        Menu::Trusted => ("Trusted", 94),
    };
    let read = state.clone();
    let enabled = state.clone();
    let sink = ui.host_intents();
    ui.native::<ShareMenu>(
        label,
        move || (kind, read.get()),
        move |index| {
            let current = state.get();
            if !current.enabled {
                return;
            }
            let action = match kind {
                Menu::Visitor if !current.public && index <= current.count => 2,
                Menu::Role if current.allows_editor && index <= 1 => 4,
                Menu::Trusted if index > 0 && index <= current.count => 5,
                _ => return,
            };
            let mut bytes = vec![action, current.editor as u8];
            bytes.extend(index.to_le_bytes());
            sink.send(bytes);
        },
    )
    .style(move || style! {width:width,height:28,enabled:enabled.get().enabled});
}

fn symbol(ui: &mut Ui, kind: u8) {
    let scheme = ui.color_scheme();
    ui.canvas(
        "Visibility",
        move || {
            let mut d = Drawing::new(20., 20.);
            let ink = Color::rgb(if scheme.get() == Some(ColorScheme::Dark) {
                0xf4f4f5
            } else {
                0x28292c
            });
            match kind {
                0 => {
                    d.stroke_ellipse([6., 2., 8., 8.], ink, 1.5)
                        .begin_path()
                        .move_to(3., 18.)
                        .cubic_to([3., 10., 17., 10., 17., 18.])
                        .stroke_path(ink, 1.5);
                }
                1 => {
                    d.stroke_ellipse([2., 2., 16., 16.], ink, 1.5)
                        .stroke_ellipse([6., 2., 8., 16.], ink, 1.2)
                        .line([2., 10.], [18., 10.], ink, 1.2);
                }
                _ => {
                    d.stroke_round_rect([4., 8., 12., 10.], 2., ink, 1.5)
                        .begin_path()
                        .move_to(6., 8.)
                        .cubic_to([6., 0., 14., 0., 14., 8.])
                        .stroke_path(ink, 1.5);
                }
            };
            d
        },
        |_| {},
    )
    .style(|| style! {width:18,height:18});
}

fn choice(ui: &mut Ui, state: Signal<State>, public: bool) {
    let title = if public {
        "Anyone with the link"
    } else {
        "Invite only"
    };
    let selected = state.clone();
    let click = state.clone();
    let detail = state.clone();
    let mark = state.clone();
    let sink = ui.host_intents();
    let row = ui.list_item_content(
        title,
        move || selected.get().public == public,
        move || {
            if click.get().enabled {
                sink.send([0, public as u8]);
            }
        },
        |ui| {
            ui.row(
                style! {width:30,height:30,radius:15,align:Align::Center,justify:Justify::Center,background:0x8080801c},
                |ui| symbol(ui, public as u8),
            );
            ui.column(style! {width:222,gap:4}, |ui| {
                ui.text(move || title.into()).style(|| style! {font_size:13,font_weight:500,height:17});
                ui.text(move || {
                    if public {
                        "Anyone who has the link can view this Folio."
                    } else if detail.get().selected == 0 {
                        "Verify a new visitor with a code. Invitations expire after 48 hours."
                    } else {
                        "This trusted browser can view the Folio without another code."
                    }
                    .into()
                })
                .style(|| style! {font_size:12,opacity:0.75,height:45});
            });
            ui.icon(Icon::Check)
                .style(move || style! {width:16,height:16,opacity:if mark.get().public==public{1}else{0}});
        },
    );
    row.style(move || {
        let s = state.get();
        style! {width:312,height:82,radius:10,padding:8,gap:12,align:Align::Start,enabled:s.enabled,
        background:if s.public==public{0x80808024}else{0},hover_background:0x80808030,button_variant:ButtonVariant::Plain}
    });
}

fn choices(ui: &mut Ui, state: Signal<State>) {
    ui.column(style! {width:312}, |ui| {
        ui.row(style! {height:30,gap:7,align:Align::Center}, |ui| {
            symbol(ui, 2);
            ui.text(|| "Private · Saved only on this Mac".into()).style(|| style! {font_size:13,opacity:0.75});
        });
        ui.column(style! {height:1,background:0x80808055}, |_| {});
        ui.column(style! {height:10}, |_| {});
        choice(ui, state.clone(), false);
        choice(ui, state.clone(), true);
        let visible = state.clone();
        let pick = state.clone();
        ui.show_when(
            move || {
                let s = visible.get();
                !s.public && s.count > 0
            },
            move |ui| {
                ui.row(style! {height:36,align:Align::Center,justify:Justify::SpaceBetween}, |ui| {
                    ui.text(|| "Invite".into()).style(|| style! {font_size:13});
                    menu(ui, pick.clone(), Menu::Visitor);
                });
            },
        );
        ui.text(|| "Future edits will be shared automatically.".into())
            .style(|| style! {height:28,font_size:11,opacity:0.75});
        let sink = ui.host_intents();
        let click = state.clone();
        let title = state.clone();
        let button = ui.button("Share & Copy Invite", move || {
            let s = click.get();
            if s.enabled {
                let mut bytes = vec![1, s.public as u8];
                bytes.extend(if s.public { 0 } else { s.selected }.to_le_bytes());
                sink.send(bytes);
            }
        });
        button.text(move || if title.get().public { "Share & Copy Link" } else { "Share & Copy Invite" }.into());
        button.style(move || style! {height:34,width:312,enabled:state.get().enabled,button_variant:ButtonVariant::Prominent});
    });
}

fn invitations(ui: &mut Ui, state: Signal<State>) {
    ui.row(style! {width:312,height:30,align:Align::Center,justify:Justify::SpaceBetween}, |ui| {
        let editable = state.clone();
        let view_only = state.clone();
        let role = state.clone();
        ui.column(style! {width:90}, |ui| {
            ui.show_when(move || editable.get().allows_editor, move |ui| menu(ui, role.clone(), Menu::Role));
            ui.show_when(
                move || !view_only.get().allows_editor,
                |ui| {
                    ui.text(|| "Viewer".into()).style(|| style! {width:90,font_size:13,opacity:0.75});
                },
            );
        });
        let visible = state.clone();
        let trusted = state.clone();
        ui.show_when(move || visible.get().count > 0, move |ui| menu(ui, trusted.clone(), Menu::Trusted));
        let sink = ui.host_intents();
        let click = state.clone();
        ui.button("New Invite", move || {
            let s = click.get();
            if s.enabled {
                sink.send([3, s.editor as u8]);
            }
        })
        .style(move || style! {width:108,height:28,enabled:state.get().enabled,button_variant:ButtonVariant::Prominent});
    });
}

fn surface(published: bool) -> Ui {
    let mut ui = Ui::new(
        "Share Folio",
        "dev.aven.folio.share",
        312.,
        if published { 30. } else { 267. },
    );
    let state = signal(State::default());
    let incoming = state.clone();
    ui.on_snapshot(move |bytes| {
        incoming.set(State::read(bytes, published)?);
        Ok(())
    });
    if published {
        invitations(&mut ui, state);
    } else {
        choices(&mut ui, state);
    }
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_sharing_create(published: bool) -> *mut Ui {
    eidos::create_app(|| surface(published))
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{
        eidos_ui_event, eidos_ui_extension_event, eidos_ui_snapshot, eidos_ui_updates, Bytes,
        Commands,
    };

    fn bytes(b: &[u8]) -> Bytes {
        Bytes {
            data: b.as_ptr(),
            len: b.len(),
        }
    }
    fn update(ui: &mut Ui, flags: [u8; 4], count: u8, selected: u8) {
        let mut b = flags.to_vec();
        b.extend(u32::from(count).to_le_bytes());
        b.extend(u32::from(selected).to_le_bytes());
        assert_eq!(unsafe { eidos_ui_snapshot(ui, bytes(&b)) }, 1);
    }
    fn intent(ui: &mut Ui) -> Vec<Vec<u8>> {
        let mut cmds = Commands::default();
        unsafe {
            assert_eq!(eidos_ui_updates(ui, &mut cmds), 1);
            std::slice::from_raw_parts(cmds.data, cmds.len)
                .iter()
                .filter(|c| c.op == 30)
                .map(|c| std::slice::from_raw_parts(c.text.data, c.text.len).to_vec())
                .collect()
        }
    }
    fn node(ui: &Ui, label: &str) -> u32 {
        ui.inspect()
            .iter()
            .find(|n| (n.kind == 3 && n.text == label) || n.label == label)
            .unwrap()
            .id
    }
    fn press(ui: &mut Ui, label: &str) -> Vec<Vec<u8>> {
        let id = node(ui, label);
        assert_eq!(unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) }, 1);
        intent(ui)
    }
    fn choose(ui: &mut Ui, label: &str, index: u32) -> Vec<Vec<u8>> {
        let id = node(ui, label);
        assert_eq!(
            unsafe { eidos_ui_extension_event(ui, id, bytes(&index.to_le_bytes())) },
            1
        );
        intent(ui)
    }

    #[test]
    fn changing_visibility_and_recipient_never_publishes() {
        let mut ui = surface(false);
        update(&mut ui, [1, 0, 0, 0], 2, 0);
        assert!(intent(&mut ui).is_empty());
        assert_eq!(choose(&mut ui, "Invite", 2), [vec![2, 0, 2, 0, 0, 0]]);
        update(&mut ui, [1, 0, 0, 0], 2, 2);
        assert!(ui
            .inspect()
            .iter()
            .any(|n| n.text.contains("without another code")));
        assert_eq!(
            press(&mut ui, "Share & Copy Invite"),
            [vec![1, 0, 2, 0, 0, 0]]
        );
        assert_eq!(press(&mut ui, "Anyone with the link"), [vec![0, 1]]);
        update(&mut ui, [1, 1, 0, 0], 2, 2);
        assert!(!ui.inspect().iter().any(|n| n.label == "Invite"));
        assert_eq!(
            press(&mut ui, "Share & Copy Link"),
            [vec![1, 1, 0, 0, 0, 0]]
        );
    }

    #[test]
    fn removing_editor_capability_removes_picker_and_resets_invites() {
        let mut ui = surface(true);
        update(&mut ui, [1, 0, 1, 0], 2, 0);
        assert_eq!(choose(&mut ui, "Invite as", 1), [vec![4, 0, 1, 0, 0, 0]]);
        update(&mut ui, [1, 0, 1, 1], 2, 0);
        assert_eq!(choose(&mut ui, "Trusted", 2), [vec![5, 1, 2, 0, 0, 0]]);
        assert!(choose(&mut ui, "Trusted", 3).is_empty());
        update(&mut ui, [1, 0, 0, 0], 0, 0);
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != "Invite as" && n.label != "Trusted"));
        assert_eq!(press(&mut ui, "New Invite"), [vec![3, 0]]);
        assert!(State::read(&[1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0], true).is_err());
    }

    #[test]
    fn private_and_published_controls_fit_host_bounds() {
        unsafe extern "C" fn measure(
            _: *mut std::ffi::c_void,
            _: u32,
            _: f32,
            _: f32,
        ) -> eidos::UiSize {
            eidos::UiSize {
                width: 50.,
                height: 18.,
            }
        }
        for (published, flags, height, button) in [
            (false, [1, 0, 0, 0], 303., "Share & Copy Invite"),
            (false, [1, 1, 0, 0], 267., "Share & Copy Link"),
            (true, [1, 0, 1, 0], 30., "New Invite"),
        ] {
            let mut ui = surface(published);
            update(&mut ui, flags, 2, 0);
            assert!(intent(&mut ui).is_empty());
            let id = node(&ui, button);
            let mut frames = eidos::Frames::default();
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_layout(
                        &mut ui,
                        312.,
                        height,
                        Some(measure),
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                let all = std::slice::from_raw_parts(frames.data, frames.len);
                for frame in all {
                    assert!(
                        frame.x >= 0.
                            && frame.y >= 0.
                            && frame.x + frame.width <= 312.
                            && frame.y + frame.height <= height,
                        "{frame:?}"
                    );
                }
                let action = all.iter().find(|f| f.id == id).unwrap();
                assert_eq!(action.width, if published { 108. } else { 312. });
            }
        }
    }
}
