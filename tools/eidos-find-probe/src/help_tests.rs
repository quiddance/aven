use super::*;
use eidos::{eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands};
use std::collections::HashMap;

fn update(ui: &mut Ui, extra: &str, accepted: bool) {
    let json = format!(r#"{{"count":"","previous":true,"next":false,"close":true{extra}}}"#);
    let input = Bytes {
        data: json.as_ptr(),
        len: json.len(),
    };
    assert_eq!(unsafe { eidos_ui_snapshot(ui, input) }, i32::from(accepted));
}

// Copy only identifiers and native tooltips before mutating the root again.
fn drain(ui: &mut Ui) -> HashMap<(u32, u32), String> {
    let mut batch = Commands::default();
    let mut result = HashMap::new();
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        for i in 0..batch.len {
            let command = &*batch.data.add(i);
            if matches!(command.op, 33 | 45) {
                let text = if command.text.len == 0 {
                    String::new()
                } else {
                    String::from_utf8(
                        std::slice::from_raw_parts(command.text.data, command.text.len).to_vec(),
                    )
                    .unwrap()
                };
                assert!(result.insert((command.op, command.id), text).is_none());
            }
        }
    }
    result
}

#[test]
fn localized_help_follows_bindings_and_preserves_button_identity() {
    for presented in [false, true] {
        let mut ui = Ui::new("Find", "space.aven.findprobe", 360., 40.);
        mount(&mut ui, presented);
        let initial = drain(&mut ui);
        let names = ["Find Previous", "Find Next", "Close Find"];
        let buttons = |ui: &Ui| {
            names.map(|name| {
                ui.inspect()
                    .into_iter()
                    .find(|node| {
                        if presented {
                            node.label == name
                        } else {
                            node.text == name
                        }
                    })
                    .unwrap()
                    .id
            })
        };
        let ids = buttons(&ui);
        let defaults = if presented { names } else { [""; 3] };
        for (i, key) in ["find.previous", "find.next", "find.close"]
            .iter()
            .enumerate()
        {
            assert_eq!(initial[&(45, ids[i])], *key);
            assert_eq!(initial[&(33, ids[i])], defaults[i]);
        }
        update(
            &mut ui,
            r#","help":{"previous":"前へ ⇧⌘G","next":"次へ ⌘G","close":"閉じる"}"#,
            true,
        );
        let tips = drain(&mut ui);
        assert_eq!(tips.len(), 3);
        assert_eq!(buttons(&ui), ids);
        for (id, text) in ids.into_iter().zip(["前へ ⇧⌘G", "次へ ⌘G", "閉じる"]) {
            assert_eq!(tips[&(33, id)], text);
        }
        update(
            &mut ui,
            r#","help":{"next":"bad\u0000tip","previous":"invalid"}"#,
            false,
        );
        assert!(drain(&mut ui).is_empty());
        update(&mut ui, r#","help":{"next":"次へ ⌘J","close":""}"#, true);
        let tips = drain(&mut ui);
        assert_eq!(tips[&(33, ids[0])], defaults[0]);
        assert_eq!(tips[&(33, ids[1])], "次へ ⌘J");
        assert_eq!(tips[&(33, ids[2])], "");
        update(&mut ui, "", true);
        let tips = drain(&mut ui);
        assert_eq!(tips[&(33, ids[1])], defaults[1]);
        if presented {
            assert_eq!(tips[&(33, ids[2])], defaults[2]);
        }
        assert_eq!(buttons(&ui), ids);
    }
}
