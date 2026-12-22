use super::*;
use eidos::{Color, Drawing};

#[derive(Clone, Copy, PartialEq)]
enum Editor {
    List,
    Rename,
    Permissions(usize),
}

pub(super) fn list(ui: &mut Ui, s: Rc<Snapshot>) {
    let edit = signal(Editor::List);
    let current = edit.clone();
    let back = edit.clone();
    let host = ui.host_intents();
    escape(ui, move || {
        if back.get() == Editor::List {
            send(&host, &["done"])
        } else {
            back.set(Editor::List)
        }
    });
    ui.for_each_keyed(
        move || vec![current.get()],
        |v| match v {
            Editor::List => 0,
            Editor::Rename => 1,
            Editor::Permissions(n) => n + 2,
        },
        move |ui, item| match item.get() {
            Editor::List => rows(ui, &s, &edit),
            Editor::Rename => rename(ui, &s, edit.clone()),
            Editor::Permissions(index) => permissions(ui, &s, index, edit.clone()),
        },
    );
}

pub(super) fn icon(ui: &mut Ui, device: &Device) {
    let mobile = matches!(device.platform.as_str(), "iOS" | "iPadOS" | "Android");
    ui.canvas(
        if mobile { "Mobile device" } else { "Computer" },
        move || {
            let mut d = Drawing::new(26., 26.);
            let ink = Color(0x80849bff);
            if mobile {
                d.stroke_round_rect([6., 1.5, 14., 23.], 3., ink, 1.6);
                d.line([11., 21.5], [15., 21.5], ink, 1.4);
            } else {
                d.stroke_round_rect([2., 4., 22., 15.], 2., ink, 1.6);
                d.line([13., 19.], [13., 22.], ink, 1.6);
                d.line([7., 22.], [19., 22.], ink, 1.6);
            }
            d
        },
        |_| {},
    )
    .style(|| style! {width:26,height:26});
}
pub(super) fn disclosure(ui: &mut Ui, id: &str) {
    let open = signal(false);
    let toggle = open.clone();
    let value = id.to_owned();
    ui.row(row(), |ui| {
        ui.button("Device ID", move || toggle.set(!toggle.get()));
        ui.show_when(
            move || open.get(),
            move |ui| {
                note(ui, &value);
                let id = value.clone();
                let system = ui.system();
                ui.button("Copy ID", move || {
                    let _ = system.write_clipboard_text(id.clone(), |_| {});
                });
            },
        );
    });
}

fn rows(ui: &mut Ui, s: &Snapshot, editor: &Signal<Editor>) {
    ui.column(style! {gap:14}, |ui| {
        ui.row(row(), |ui| {
            title(ui, "Manage devices");
            space(ui);
            if s.can_pair {
                button(ui, "Add device…", "pair")
            }
            button(ui, "Done", "done");
        });
        if let Some(notice) = &s.notice {
            notice.show(ui)
        }
        card(ui, |ui| {
            for (i, device) in s.devices.iter().enumerate() {
                if i > 0 {
                    line(ui)
                }
                ui.row(row(), |ui| {
                    icon(ui, device);
                    ui.column(style! {gap:3,grow:1,shrink:1,min_width:120}, |ui| {
                        if i == 0 {
                            label(
                                ui,
                                &if s.name.is_empty() {
                                    s.device.clone()
                                } else {
                                    format!("{} · {}", s.name, s.device)
                                },
                            );
                        } else if device.name.is_empty() {
                            label(ui, "Other device");
                            note(ui, &device.id);
                        } else {
                            label(ui, &device.name);
                            note(ui, &format!("{} · {}", device.model, device.platform));
                        }
                        let rights = access(device.rights);
                        note(ui, &rights);
                    });
                    if i == 0 && s.rename {
                        let edit = editor.clone();
                        ui.button("Rename…", move || edit.set(Editor::Rename));
                    }
                    if s.administer {
                        let edit = editor.clone();
                        ui.button("Permissions…", move || edit.set(Editor::Permissions(i)));
                    }
                });
                disclosure(ui, &device.id);
            }
        });
        ui.row(row(), |ui| {
            note(
                ui,
                &if s.devices.len() == 1 {
                    "1 connected device".into()
                } else {
                    format!("{} connected devices", s.devices.len())
                },
            );
            space(ui);
            button(ui, "Refresh status", "refresh");
        });
    });
}

fn access(rights: u8) -> String {
    if rights == 0 {
        return "No permissions".into();
    }
    ["Administration", "Billing", "Services"]
        .into_iter()
        .enumerate()
        .filter_map(|(i, label)| (rights & (1 << i) != 0).then_some(label))
        .collect::<Vec<_>>()
        .join(", ")
}
pub(super) fn valid_name(name: &str) -> bool {
    name.len() <= 96 && name.trim() == name && !name.chars().any(|c|c.is_control() || matches!(c, '\u{061c}'|'\u{200e}'|'\u{200f}'|'\u{2028}'..='\u{202e}'|'\u{2066}'..='\u{2069}'))
}
fn rename(ui: &mut Ui, s: &Snapshot, edit: Signal<Editor>) {
    let original = s.name.clone();
    let draft = signal(original.clone());
    let read = draft.clone();
    let valid = eidos::memo(move || valid_name(&read.get()) && read.get() != original);
    let submit = valid.clone();
    let host = ui.host_intents();
    ui.column(style! {gap:14}, |ui| {
        heading(
            ui,
            "Rename device",
            "Aven encrypts this name locally. Your system name stays the same.",
        );
        let field = ui.input("Device name", draft.clone());
        let entered = submit.clone();
        let input = draft.clone();
        let reply = host.clone();
        field.on_submit(move || {
            if entered.get() {
                send(&reply, &["rename", &input.get()])
            }
        });
        field.request_focus();
        let hint = draft.clone();
        ui.text(move || {
            if valid_name(&hint.get()) {
                "Leave blank to clear the name."
            } else {
                "Use up to 96 UTF-8 bytes without control characters or surrounding spaces."
            }
            .into()
        })
        .style(|| style! {font_size:13,opacity:0.74});
        ui.row(row(), |ui| {
            space(ui);
            ui.button("Cancel", move || edit.set(Editor::List));
            ui.button("Save", move || {
                if submit.get() {
                    send(&host, &["rename", &draft.get()])
                }
            })
            .style(move || style! {enabled:valid.get()});
        });
    });
}

fn permissions(ui: &mut Ui, s: &Snapshot, index: usize, edit: Signal<Editor>) {
    let d = &s.devices[index];
    let rights = d.rights;
    let another = s
        .devices
        .iter()
        .enumerate()
        .any(|(i, device)| i != index && device.rights & 1 != 0);
    let admin = signal(rights & 1 != 0);
    let billing = signal(rights & 2 != 0);
    let services = signal(rights & 4 != 0);
    let flags = [admin.clone(), billing.clone(), services.clone()];
    let mask = eidos::memo(move || {
        u8::from(admin.get()) | u8::from(billing.get()) << 1 | u8::from(services.get()) << 2
    });
    let current = mask.clone();
    let allow = mask.clone();
    ui.column(style! {gap:15}, |ui| {
        title(
            ui,
            if index == 0 {
                "Permissions for this device"
            } else {
                "Device permissions"
            },
        );
        if !d.name.is_empty() {
            label(ui, &d.name);
            note(ui, &format!("{} · {}", d.model, d.platform));
        }
        note(ui, &d.id);
        line(ui);
        for ((name, detail), flag) in [
            (
                "Administration",
                "Manage devices, permissions and recovery kits.",
            ),
            ("Billing", "Manage subscriptions and payment details."),
            ("Services", "Use the services included in this account."),
        ]
        .into_iter()
        .zip(flags)
        {
            ui.row(row(), |ui| {
                ui.column(style! {gap:3,grow:1,shrink:1,min_width:140}, |ui| {
                    label(ui, name);
                    note(ui, detail)
                });
                ui.switch(name, flag).style(|| style! {width:56,height:28});
            });
        }
        ui.show_when(
            move || !another && current.get() & 1 == 0,
            |ui| note(ui, "At least one device must keep administration access."),
        );
        line(ui);
        ui.row(row(), |ui| {
            if index != 0 && (another || rights & 1 == 0) {
                let system = ui.system();
                let id = d.id.clone();
                let host = ui.host_intents();
                ui.button("Remove device…", move || {
                    let mut dialog = Confirmation::new(
                        "Remove this device?",
                        "It will lose access. Data already on it will remain.",
                    );
                    dialog.accept = "Remove device".into();
                    let target = id.clone();
                    let reply = host.clone();
                    let _ = system.confirm(dialog, move |result| {
                        if matches!(result, Ok(true)) {
                            send(&reply, &["remove", &target])
                        }
                    });
                });
            }
            space(ui);
            ui.button("Cancel", move || edit.set(Editor::List));
            let id = d.id.clone();
            let host = ui.host_intents();
            ui.button("Save permissions", move || {
                send(&host, &["permissions", &id, &mask.get().to_string()])
            })
            .style(move || style! {enabled:allow.get()!=rights && (another || allow.get()&1!=0)});
        });
    });
}
