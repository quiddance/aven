use super::*;
use devices::{disclosure, icon, valid_name};
use eidos::{Color, Drawing};
use qrcodegen::{QrCode, QrCodeEcc};

// The provider accepts eight digits. Grouping changes only their presentation.
const PAIRING_GROUPS: &[usize] = &[4, 4];

unsafe extern "C" {
    fn aven_kit_pairing_code(bytes: *const u8, size: usize) -> bool;
    fn aven_kit_pairing_invitation(bytes: *const u8, size: usize) -> bool;
}

pub(super) fn valid_code(input: &str) -> bool {
    // SAFETY: the validator borrows the exact UTF-8 slice for this call only.
    unsafe { aven_kit_pairing_code(input.as_ptr(), input.len()) }
}

fn invitation(input: &str) -> bool {
    // SAFETY: the validator borrows the exact UTF-8 slice for this call only.
    unsafe { aven_kit_pairing_invitation(input.as_ptr(), input.len()) }
}

fn qr(ui: &mut Ui, bytes: &[u8]) {
    let Ok(matrix) = QrCode::encode_binary(bytes, QrCodeEcc::Medium) else {
        note(
            ui,
            "Couldn’t display the code. Cancel and try a new invitation.",
        );
        return;
    };
    let side = matrix.size();
    let width = (side + 8) as f32;
    let mut image = Drawing::new(width, width);
    image.fill_rect([0., 0., width, width], Color(0xffffffff));
    for y in 0..side {
        let mut x = 0;
        while x < side {
            if !matrix.get_module(x, y) {
                x += 1;
                continue;
            }
            let start = x;
            while x < side && matrix.get_module(x, y) {
                x += 1
            }
            image.fill_rect(
                [(start + 4) as f32, (y + 4) as f32, (x - start) as f32, 1.],
                Color(0x000000ff),
            );
        }
    }
    let pixels = (228. / width).floor() * width;
    ui.canvas("Private pairing QR code", move || image.clone(), |_| {})
        .style(move || style! {width:pixels,height:pixels,align_self:Align::Center});
}

pub(super) fn view(ui: &mut Ui, s: &Snapshot, clock: Signal<u32>) {
    use Screen::*;
    let step = s.screen;
    let name = signal(s.name.clone());
    let shared = name.clone();
    let has_info = !s.peer.model.is_empty() && matches!(step, Join | Choose);
    let can_share =
        eidos::memo(move || !has_info || (!shared.get().is_empty() && valid_name(&shared.get())));
    let input = signal(s.code.clone());
    let read = input.clone();
    let allowed = can_share.clone();
    let valid = eidos::memo(move || match step {
        EnterCode => valid_code(&read.get()),
        Join => allowed.get() && invitation(&read.get()),
        _ => false,
    });
    let submit = {
        let host = ui.host_intents();
        let ok = valid.clone();
        let value = input.clone();
        let local = name.clone();
        move || {
            if ok.get() {
                send(&host, &["submit", &value.get(), &local.get()]);
                value.set(String::new())
            }
        }
    };
    let stopped = matches!(step, Waiting | Finishing);
    let ended = matches!(step, Paired | Expired | Failed | Uncertain | Interrupted);
    let exit = if stopped { "interrupt" } else { "leave" };
    let host = ui.host_intents();
    escape(ui, move || send(&host, &[exit]));
    if matches!(step, EnterCode | DisplayCode) {
        code_panel(ui, clock, input, valid, submit, s);
        return;
    }
    card(ui, |ui| {
        pairing_header(ui, clock);
        line(ui);
        let (title,detail)=match step{
            Preparing=>("Reading device details…","Review the name before sharing."),
            Choose=>("What are you pairing?","Have the other device nearby. You’ll review access before it connects."),
            Join=>("Pair this device","On your other computer, open Manage devices, choose Add device, then Computer. Paste the invitation below."),
            Invitation=>("Send the invitation","On your other computer, choose Use invitation in Settings. Paste the link there to request a code."),
            Qr=>("Scan with your other device","In Aven on your phone or tablet, open Settings and scan this code to request access."),
            Approve=>("Allow this device?","Only approve a request you just started on your other device."),
            Waiting=>("Waiting for approval","Approve this device on your other computer. Leave both windows open."),
            Connecting=>("Connecting…","Keep both devices nearby."),
            Verifying=>("Checking the code…","Keep both windows open."),
            Finishing=>("Adding the device…","Wait for confirmation before closing this window."),
            Paired=>("Device paired","Refresh to see the updated device list. The new device has Services access only."),
            Expired=>("Invitation expired","Start again with a new invitation. The old link or code can’t be reused."),
            Uncertain=>("Check your connected devices","Approval may have completed. Refresh on the original computer and remove any unused device before trying again."),
            Failed=>("Couldn’t pair the device","Check both connections and start again with a new invitation."),
            Interrupted=>("Pairing stopped","Aven cleared the pairing details. Start again with a new invitation."),
            _=>return,
        };
        ui.row(row(), |ui| {
            if matches!(
                step,
                Connecting | Verifying | Waiting | Preparing | Finishing
            ) {
                busy(ui)
            }
            heading(ui, title, detail);
        });
        match step {
            Choose => {
                for (action, text, desc) in [
                    (
                        "computer",
                        "Computer",
                        "Use a link and an eight-digit code.",
                    ),
                    ("mobile", "Phone or tablet", "Scan a QR code with Aven."),
                ] {
                    let enabled = can_share.clone();
                    let host = ui.host_intents();
                    let local = name.clone();
                    ui.row(row(), |ui| {
                        ui.button(text, move || send(&host, &[action, &local.get()]))
                            .style(
                                move || style! {enabled:enabled.get(),min_width:145,min_height:32},
                            );
                        note(ui, desc);
                    });
                }
            }
            Join => {
                let field = ui.input("Invitation link", input.clone());
                field.style(|| style! {min_height:32});
                field.on_submit(submit.clone());
                field.request_focus();
                let ok = valid.clone();
                ui.text(move || {
                    if input.get().is_empty() || ok.get() {
                        "Only use an invitation from your own computer.".into()
                    } else {
                        "Enter the complete Aven invitation link.".into()
                    }
                })
                .style(|| style! {opacity:0.76,font_size:13});
            }
            Invitation => {
                button(
                    ui,
                    if s.copied {
                        "Invitation copied"
                    } else {
                        "Copy invitation link"
                    },
                    "copyInvitation",
                );
                note(
                    ui,
                    "Keep Aven active. The code will appear here when the other computer connects.",
                );
            }
            Qr => {
                qr(ui, &s.qr);
                note(
                    ui,
                    "Keep this code private. You’ll approve the device here.",
                )
            }
            Approve => {
                if !s.peer.name.is_empty() {
                    ui.row(row(), |ui| {
                        icon(ui, &s.peer);
                        heading(
                            ui,
                            &s.peer.name,
                            &format!("{} · {}", s.peer.model, s.peer.platform),
                        );
                    });
                    disclosure(ui, &s.peer.id);
                } else {
                    label(ui, &s.peer.id)
                }
                label(ui, "Services only");
                note(ui,"This device can use services. It can’t manage devices or billing. Browsing data stays on this device.");
            }
            _ => {}
        }
        if has_info {
            line(ui);
            label(ui, "Shared name");
            ui.input("Shared name", name);
            let text = format!(
                "The other device will see this name and your model ({} · {}).",
                s.peer.model, s.peer.platform
            );
            ui.text(move || {
                if can_share.get() {
                    text.clone()
                } else {
                    "Use a short name without surrounding spaces or control characters.".into()
                }
            })
            .style(|| style! {font_size:13,opacity:0.74});
        }
        line(ui);
        ui.row(row(), |ui| {
            if ended {
                space(ui);
                button(
                    ui,
                    if matches!(step, Paired | Uncertain) {
                        "Refresh status"
                    } else {
                        "Back to Account"
                    },
                    exit,
                );
            } else {
                button(
                    ui,
                    if stopped {
                        "Stop waiting"
                    } else if step == Approve {
                        "Decline"
                    } else {
                        "Cancel"
                    },
                    exit,
                );
                space(ui);
                if step == Approve {
                    let id = s.peer.id.clone();
                    let host = ui.host_intents();
                    ui.button("Allow Services", move || send(&host, &["approve", &id]));
                } else if step == Join {
                    ui.button("Continue", submit)
                        .style(move || style! {enabled:valid.get(),min_width:92,min_height:30});
                }
            }
        });
    });
}

fn pairing_header(ui: &mut Ui, clock: Signal<u32>) {
    ui.row(style! {align:Align::Center,gap:6}, |ui| {
        ui.text(|| "Device pairing".into())
            .style(|| style! {font_size:14,min_height:20,grow:1});
        let ticking = clock.clone();
        ui.show_when(
            move || ticking.get() > 0,
            move |ui| {
                let remaining = clock.clone();
                ui.text(move || {
                    let t = remaining.get();
                    format!("{}:{:02}", t / 60, t % 60)
                })
                .style(|| style! {font_size:14,min_height:20,width:44,opacity:0.76});
            },
        );
    });
}

fn code_panel(
    ui: &mut Ui,
    clock: Signal<u32>,
    value: Signal<String>,
    valid: eidos::Memo<bool>,
    submit: impl FnMut() + Clone + 'static,
    snapshot: &Snapshot,
) {
    let sending = snapshot.screen == Screen::DisplayCode;
    let rejected = !sending && snapshot.code_rejected;
    let viewport = ui.viewport();
    let panel = style! {gap:18,padding:20,radius:14,background:0x8585950fu32,border_width:1,border_color:0x85859532u32};
    ui.column(panel, |ui| {
        pairing_header(ui, clock);
        line(ui);
        let (heading, instruction) = if sending {
            (
                "Enter this code on the other computer",
                "Keep this code private. You’ll approve the device here.",
            )
        } else {
            (
                "Enter the pairing code",
                "Use the eight digits shown on your other computer.",
            )
        };
        ui.column(style! {gap:7}, |ui| {
            ui.text(move || heading.into())
                .style(|| style! {font_size:22,min_height:28});
            let digits = value.clone();
            let show_error = eidos::memo(move || rejected && digits.get().is_empty());
            let error_text = show_error.clone();
            ui.text(move || {
                if error_text.get() {
                    "Incorrect code. Check the other computer and try again.".into()
                } else {
                    instruction.into()
                }
            })
            .style(move || {
                if show_error.get() {
                    style! {font_size:14,foreground:0xc44140ffu32,min_height:20}
                } else {
                    style! {font_size:14,opacity:0.76,min_height:20}
                }
            });
        });

        let cells = if sending {
            ui.otp_display("Pairing code", value, PAIRING_GROUPS)
        } else {
            let field = ui.otp_input("Eight-digit pairing code", value, PAIRING_GROUPS);
            field.on_submit(submit.clone());
            field.request_focus();
            field
        };
        cells.style(move || {
            style! {
                align_self:Align::Start,
                width:(viewport.get().width-40.).clamp(1.,396.),
                height:54
            }
        });

        ui.row(style! { gap:12, align:Align::Center }, |ui| {
            if !sending {
                ui.button("Continue", submit).style(move || {
                    style! {
                        enabled:valid.get(),min_width:116,min_height:34,radius:8,
                        background:if valid.get(){0x5044d3ffu32}else{0x85859526u32},
                        foreground:if valid.get(){0xffffffffu32}else{0x888a97ffu32}
                    }
                });
            }
            let host = ui.host_intents();
            ui.button("Cancel", move || send(&host, &["leave"]))
                .style(|| style! {min_width:88,min_height:34,radius:8,background:0x8585951fu32});
        });
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn verify_input_shape() {
        assert!(valid_code("03821564"));
        assert!(!valid_code("3821564"));
        assert!(invitation(&format!(
            "aven://pair/v1#abc.{}.123",
            "a".repeat(43)
        )));
        assert!(!invitation("aven://pair/v1#abc.b.1"));
    }

    #[test]
    fn validate_exact_bytes_before_submission() {
        assert!(!valid_code("١٢٣٤"));
        assert!(!valid_code("1234\x00678"));
        let link = format!("aven://pair/v1#_.{}.1", "-".repeat(43));
        let limit = format!("{link}{}", "0".repeat(512 - link.len()));
        assert!(invitation(&limit));
        assert!(!invitation(&format!("{limit}0")));
        assert!(!invitation(&link.replace("aven:", "other:")));
        assert!(!invitation(&link.replace('_', "é")));
        assert!(!invitation(&link.replace('_', "\0")));
        assert!(!invitation(&format!("{link}.2")));
    }
}
