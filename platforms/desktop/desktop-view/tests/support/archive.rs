use super::{
    overlays::{layout, Geometry},
    *,
};
use std::{cell::RefCell, rc::Rc};

const ROW: &str = "Restore 東京, archive.invalid · recent";
const BACK: &str = "Back to Browser";
fn field(host: Host) -> &'static str {
    if matches!(host, Host::Mac) {
        "Search Archived Tabs…"
    } else {
        "Search Archived Tabs"
    }
}

fn host_ui(host: Host, edit: impl Fn(u64, &str, u64, &str, bool) -> bool + 'static) -> Ui {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    aven_desktop_view::mount_window_with_archive(&mut ui, WINDOW.into(), host, edit, |_| {
        "recent".into()
    })
    .unwrap();
    ui
}

fn drawer(host: Host, root: u64, generation: u64, revision: u64) -> Value {
    let mut frame = combined(root);
    frame["content"]["commands"] = Value::Null;
    let mut body = serde_json::from_str::<Value>(include_str!(
        "../../../library-view/tests/fixtures/archive-v1.json"
    ))
    .unwrap()["frame"]
        .take();
    body["revision"] = json!(revision);
    body["session"] = json!(format!("AAAAAAAA-BBBB-CCCC-DDDD-0000000001{generation:02}"));
    if generation == 1 {
        body["rows"] = json!([]);
    }
    frame["content"]["archive"] = json!({"opening":OPEN,"style":if matches!(host,Host::Mac){"mac"}else{"windows"},
        "width":420,"generation":generation,"searching":generation==1,"body":body});
    frame
}

#[test]
fn archive_search_restore_back_and_sidebar_are_scoped() {
    for host in [Host::Mac, Host::Windows] {
        let edits = Rc::new(RefCell::new(Vec::new()));
        let log = edits.clone();
        let mut ui = host_ui(host, move |root, opening, generation, text, clear| {
            assert_eq!(opening, OPEN);
            log.borrow_mut()
                .push((root, generation, text.to_owned(), clear));
            true
        });
        assert!(send(&mut ui, &decorations::decorated(host, 1)));
        let tab = node(&ui, "Regular").id;
        let stable = |ui: &Ui| {
            (
                back_button(ui),
                node(ui, "Find in page").id,
                ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id,
            )
        };
        let before = stable(&ui);
        eidos::batch(|| {
            assert!(send(&mut ui, &drawer(host, 2, 0, 1)));
            event(&mut ui, tab, 0, "");
        });
        assert!(drain(&mut ui).is_empty());
        assert_eq!(stable(&ui), before);
        assert!(!ui.inspect().iter().any(|n| n.label == "Regular"));
        let editor = node(&ui, field(host)).id;
        let mut bounds = Geometry::new();
        layout(&mut ui, (900., 700.), &mut bounds);
        assert!(bounds[&before.2].width >= 240.);
        assert_eq!(bounds[&before.2].x, 420.);
        let row = node(&ui, ROW).id;
        let back = node(&ui, BACK).id;
        eidos::batch(|| {
            event(&mut ui, editor, 1, "absent");
            event(&mut ui, row, 0, "");
            event(&mut ui, back, 0, "");
        });
        assert!(drain(&mut ui).is_empty());
        assert!(!send(&mut ui, &drawer(host, 3, 0, 2)));
        assert!(send(&mut ui, &drawer(host, 3, 1, 1)));
        assert_eq!(node(&ui, field(host)).id, editor);
        let clear = node(&ui, "Clear Search").id;
        event(&mut ui, clear, 0, "");
        assert_eq!(
            edits.take(),
            [(2, 1, "absent".into(), false), (3, 2, "".into(), true)]
        );
        assert!(send(&mut ui, &drawer(host, 4, 2, 1)));
        let fresh = node(&ui, ROW).id;
        assert_ne!(fresh, row);
        event(&mut ui, fresh, 0, "");
        event(&mut ui, back, 0, "");
        let intents = drain(&mut ui);
        assert_eq!(intents.len(), 1);
        assert_eq!(intents[0]["kind"], "archive");
        assert_eq!(intents[0]["payload"],format!("1|{OPEN}|2|restore|1|AAAAAAAA-BBBB-CCCC-DDDD-000000000102|1|AAAAAAAA-BBBB-CCCC-DDDD-000000000004"));
        assert!(send(&mut ui, &drawer(host, 5, 2, 2)));
        assert_eq!(node(&ui, BACK).id, back);
        event(&mut ui, back, 0, "");
        event(&mut ui, fresh, 0, "");
        let intents = drain(&mut ui);
        assert_eq!(intents.len(), 1);
        assert_eq!(intents[0]["payload"], format!("1|{OPEN}|2|back"));
    }
}

#[test]
fn coalesced_refresh_and_reopen_keep_only_the_current_controls() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = host_ui(host, |_, _, _, _, _| panic!("retired field"));
        eidos::batch(|| {
            assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
            assert!(send(&mut ui, &drawer(host, 2, 0, 2)));
        });
        let row = node(&ui, ROW).id;
        let old = node(&ui, field(host)).id;
        let back = node(&ui, BACK).id;
        let find = node(&ui, "Find in page").id;
        let mut replacement = drawer(host, 4, 0, 1);
        replacement["content"]["archive"]["opening"] = json!(OTHER);
        replacement["content"]["archive"]["body"]["session"] = json!(TOKEN);
        eidos::batch(|| {
            assert!(send(&mut ui, &decorations::decorated(host, 3)));
            event(&mut ui, row, 0, "");
            assert!(send(&mut ui, &replacement));
            event(&mut ui, old, 1, "stale");
            event(&mut ui, back, 0, "");
        });
        assert!(drain(&mut ui).is_empty());
        assert!(!send(&mut ui, &drawer(host, 5, 0, 3)));
        assert_ne!(row, node(&ui, ROW).id);
        assert_ne!(old, node(&ui, field(host)).id);
        assert_eq!(find, node(&ui, "Find in page").id);
        let new_back = node(&ui, BACK).id;
        event(&mut ui, new_back, 0, "");
        assert_eq!(drain(&mut ui)[0]["payload"], format!("1|{OTHER}|0|back"));
        assert!(send(&mut ui, &decorations::decorated(host, 5)));
        assert_eq!(find, node(&ui, "Find in page").id);
        let tab = node(&ui, "Regular").id;
        event(&mut ui, tab, 0, "");
        assert_eq!(drain(&mut ui)[0]["kind"], "sidebar");
    }
}

#[test]
fn stale_and_invalid_bodies_never_authorize_ambiguous_results() {
    for host in [Host::Mac, Host::Windows] {
        for (key, bad) in [
            ("issue", Value::Null),
            ("style", json!("other")),
            ("width", json!(481)),
            ("searching", json!(true)),
            ("body", json!([])),
            ("body", Value::Null),
            ("rows", json!([{}])),
            (
                "rows",
                json!([[OPEN, "Title", "archive.invalid", 42, true]]),
            ),
        ] {
            let mut ui = host_ui(host, |_, _, _, _, _| false);
            assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
            let row = node(&ui, ROW).id;
            assert!(!send(&mut ui, &drawer(host, 2, 0, 1)));
            assert_eq!(node(&ui, ROW).id, row);
            let mut next = drawer(host, 2, 0, 2);
            let archive = &mut next["content"]["archive"];
            if key == "rows" {
                archive["body"][key] = bad;
            } else {
                archive[key] = bad;
            }
            assert!(!send(&mut ui, &next));
            assert!(!ui
                .inspect()
                .iter()
                .any(|n| n.label == BACK || n.label == ROW));
            event(&mut ui, row, 0, "");
            assert!(drain(&mut ui).is_empty());
        }
    }
}

#[test]
fn denied_edit_and_narrow_page_retire_all_drawer_actions() {
    for host in [Host::Mac, Host::Windows] {
        for resize in [false, true] {
            let mut ui = host_ui(host, |_, _, _, _, _| false);
            assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
            let back = node(&ui, BACK).id;
            if resize {
                layout(&mut ui, (659., 700.), &mut Geometry::new());
            } else {
                let search = node(&ui, field(host)).id;
                event(&mut ui, search, 1, "denied");
            }
            event(&mut ui, back, 0, "");
            assert!(drain(&mut ui).is_empty());
            assert!(!ui
                .inspect()
                .iter()
                .any(|n| n.label == ROW || n.label == BACK));
            assert!(!send(&mut ui, &drawer(host, 2, 0, 2)));
        }
        let mut ui = host_ui(host, |_, _, _, _, _| false);
        layout(&mut ui, (659., 700.), &mut Geometry::new());
        assert!(!send(&mut ui, &drawer(host, 1, 0, 1)));
    }
}

#[test]
fn drawer_interrupts_pending_page_focus_even_without_find() {
    for host in [Host::Mac, Host::Windows] {
        let mut ui = host_ui(host, |_, _, _, _, _| false);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert!(send(&mut ui, &page_frame(1, 7)));
        page_updates(&mut ui, page);
        let mut request = page_frame(2, 7);
        request["content"]["focus_page"] = json!(7);
        assert!(send(&mut ui, &request));
        let mut frame = drawer(host, 3, 0, 1);
        frame["content"]["find"] = Value::Null;
        assert!(send(&mut ui, &frame));
        assert_canceled_focus(&mut ui, page);
    }
}
