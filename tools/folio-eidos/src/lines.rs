//! Connector popovers. A label draft lives for one popover, independent of selection updates.
use eidos::{effect, signal, style, Align, ButtonVariant, Justify, Ui};

fn options(ui: &mut Ui, page: u8) {
    let state = signal([0u8; 6]);
    let incoming = state.clone();
    ui.on_snapshot(move |data| {
        let [start @ 0..=4,end @ 0..=4,pattern @ 0..=2,count @ 0..=64,custom @ 0..=1,smooth @ 0..=1] = data else {
            return Err("Invalid connector properties".into());
        };
        incoming.set([*start, *end, *pattern, *count, *custom, *smooth]);
        Ok(())
    });
    let sets: &[(&str, &[&str])] = match page {
        24 => &[("", &["Add bend", "Remove last bend", "Reset path"])],
        26 => &[("", &["Solid", "Dashed", "Dotted"])],
        _ => &[
            ("Start", &["None", "Arrow", "Dot", "Diamond", "Bar"]),
            ("End", &["None", "Arrow", "Dot", "Diamond", "Bar"]),
        ],
    };
    ui.row(style! {padding:8,gap:6}, |ui| {
        for (column, &(name, items)) in sets.iter().enumerate() {
            ui.column(style! {gap:2,width:if page==27{106}else{171}}, |ui| {
                if !name.is_empty() {
                    ui.text(move || name.into())
                        .style(|| style! {font_size:12,font_weight:600,padding:4,height:24});
                }
                for (i, &item) in items.iter().enumerate() {
                    let selected = state.clone();
                    let send = ui.host_intents();
                    let press = move || { send.send([column as u8, i as u8]); };
                    let button = if page == 24 {
                        ui.button(item, press)
                    } else {
                        let read = state.clone();
                        let index = if page == 26 { 2 } else { column };
                        ui.list_item_content(format!("{name} {item}").trim(), move || read.get()[index] == i as u8,
                            press, |ui| { ui.text(move || item.into()).style(||style!{font_size:13}); })
                    };
                    button.style(move || {
                        let s = selected.get();
                        let enabled = page != 24 || match i {
                            0 => s[3] < 64, 1 => s[3] > 0, _ => s[4] != 0 || s[3] > 0,
                        };
                        let active = match page {
                            26 => s[2] == i as u8, 27 => s[column] == i as u8, _ => false,
                        };
                        style!{enabled:enabled,height:28,min_height:28,padding:0,radius:6,font_size:13,
                            justify:Justify::Center,align:Align::Center,background:if active{0x88888845}else{0},
                            hover_background:0x88888830,button_variant:ButtonVariant::Plain}
                    });
                }
                if page == 24 {
                    let read = state.clone();
                    ui.text(move || if read.get()[5] == 0 {
                        "Drag a segment to move it.".into()
                    } else {
                        "Drag a point to move it.".into()
                    }).style(|| style! {font_size:11,opacity:0.8,height:17});
                    for line in ["Double-click to add a bend.", "Option-click to remove it."] {
                        ui.text(move || line.into()).style(|| style! {font_size:11,opacity:0.8,height:17});
                    }
                }
            });
        }
    });
}

fn valid(value: &str) -> bool {
    value.chars().take(161).count() <= 160 && !value.chars().any(char::is_control)
}

fn label(ui: &mut Ui) {
    let text = signal(String::new());
    let follow = signal(false);
    let ready = signal(false);
    let (initial, orientation, mounted) = (text.clone(), follow.clone(), ready.clone());
    ui.on_snapshot(move |bytes| {
        let [mode @ 0..=1, raw @ ..] = bytes else {
            return Err("Invalid label mode".into());
        };
        let value = std::str::from_utf8(raw).map_err(|_| "Invalid label")?;
        if !valid(value) {
            return Err("Invalid label text".into());
        }
        if !mounted.get() {
            initial.set(value.to_owned());
            orientation.set(*mode != 0);
            mounted.set(true);
        }
        Ok(())
    });
    let send = ui.host_intents();
    let message = move |op: u8, value: &str, mode: bool| {
        let mut bytes = vec![op, mode as u8];
        if op < 2 {
            if !valid(value) {
                return;
            }
            bytes.extend(value.as_bytes());
        }
        send.send(bytes);
    };
    ui.column(style! {width:284,padding:14,gap:10}, |ui| {
        let field = ui.input("Connection label", text.clone());
        let (t, f, m) = (text.clone(), follow.clone(), message.clone());
        let mut started = false;
        let changes = effect(move || {
            if !ready.get() { return; }
            let value = t.get();
            let mode = f.get();
            if started { m(0, &value, mode); }
            started = true;
        });
        field.style(move || {
            let _keep = &changes;
            style! {height:30}
        });
        let (t, f, m) = (text.clone(), follow.clone(), message.clone());
        field.on_submit(move || m(1, &t.get(), f.get()));
        field.request_focus();
        ui.row(style! {gap:4}, |ui| {
            for (mode, title) in [(false, "Horizontal"), (true, "Follow path")] {
                let (read, write, active) = (follow.clone(), follow.clone(), follow.clone());
                ui.list_item_content(title, move || active.get() == mode, move || write.set(mode), |ui| {
                    ui.text(move || title.into()).style(||style! {font_size:12});
                }).style(move || style! {
                    width:126,height:28,min_height:28,padding:0,radius:6,button_variant:ButtonVariant::Plain,
                    align:Align::Center,justify:Justify::Center,
                    background:if read.get()==mode{0x88888845}else{0},hover_background:0x8888882b});
            }
        });
        let read = text.clone();
        ui.text(move || if valid(&read.get()) {
            "Drag the label along the line to move it.".into()
        } else {
            "Use one line of up to 160 characters.".into()
        }).style(|| style! {font_size:11,height:16,opacity:0.8});
        ui.row(style! {justify:Justify::SpaceBetween,align:Align::Center}, |ui| {
            for (op, title) in [(3, "Remove"), (2, "Cancel"), (1, "Done")] {
                let (t, f, m, read) = (text.clone(), follow.clone(), message.clone(), text.clone());
                ui.button(title, move || m(op, &t.get(), f.get())).style(move || {
                    let enabled = match op { 3 => !read.get().is_empty(), 1 => valid(&read.get()), _ => true };
                    style! {width:80,height:30,min_height:30,enabled:enabled,
                        button_variant:if op==1{ButtonVariant::Prominent}else{ButtonVariant::Automatic}}
                });
            }
        });
    });
}

fn panel(page: u8) -> Ui {
    let mut ui = Ui::new("Connection", "dev.aven.folio.line", 284., 192.);
    if page == 28 {
        label(&mut ui);
    } else {
        options(&mut ui, page);
    }
    ui
}
#[no_mangle]
pub extern "C" fn aven_folio_line_create(page: u8) -> *mut Ui {
    if !matches!(page, 24 | 26..=28) {
        return std::ptr::null_mut();
    }
    eidos::create_app(|| panel(page))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn oversized_label_cannot_commit_a_partial_edit() {
        use eidos::{eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands};
        let mut ui = panel(28);
        let mut batch = Commands::default();
        let raw = |s: &[u8]| Bytes {
            data: s.as_ptr(),
            len: s.len(),
        };
        let input = ui.inspect().into_iter().find(|n| n.kind == 4).unwrap().id;
        unsafe {
            assert_eq!(eidos_ui_snapshot(&mut ui, raw(&[0])), 1);
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert_eq!(eidos_ui_event(&mut ui, input, 1, raw(&[b'a'; 161]), 0), 1);
            assert_eq!(eidos_ui_event(&mut ui, input, 3, Bytes::default(), 0), 1);
            assert_eq!(eidos_ui_updates(&mut ui, &mut batch), 1);
            assert!(std::slice::from_raw_parts(batch.data, batch.len)
                .iter()
                .all(|cmd| cmd.op != 30));
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.text.contains("160 characters")));
        }
    }

    #[test]
    fn live_label_echo_does_not_reset_draft() {
        let mut ui = panel(28);
        for (data, result) in [(&[0, b'a'][..], 1), (&[1, b'b'][..], 1), (&[1, 0][..], 0)] {
            unsafe {
                assert_eq!(
                    eidos::eidos_ui_snapshot(
                        &mut ui,
                        eidos::Bytes {
                            data: data.as_ptr(),
                            len: data.len()
                        }
                    ),
                    result
                );
            }
        }
        assert!(ui.inspect().iter().any(|node| node.text == "a"));
    }
}
