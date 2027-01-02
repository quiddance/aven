use aven_library_view::DynamicEssentialPreview;
use eidos::{batch, eidos_ui_event, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const REFRESH: &str = "Refresh Preview";
const ITEM: &str = "Open Report";
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, DynamicEssentialPreview, Log) {
    let mut ui = Ui::new("Preview", "space.aven.component", 340., 480.);
    let log = Log::default();
    let events = log.clone();
    let view = DynamicEssentialPreview::mount(&mut ui, SESSION, move |bytes| {
        events
            .borrow_mut()
            .push(String::from_utf8(bytes.to_vec()).unwrap());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, log)
}

fn frame(style: &str, revision: u64) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"style":style,
    "service":"Calendar","heading":"Upcoming","refreshing":false,"age":"2 min","state":"ready",
    "stale":false,"message":"","entries":[
        {"title":"Report","detail":"First","join":style=="mac"},
        {"title":"Report","detail":"","join":false}]})
}

fn apply(view: &mut DynamicEssentialPreview, data: &Value) -> bool {
    view.apply(
        data["revision"].as_u64().unwrap(),
        Some(data.to_string().as_bytes()),
    )
}

fn buttons(ui: &Ui, label: &str) -> Vec<u32> {
    ui.inspect()
        .iter()
        .filter(|n| n.kind == 15 && n.label == label)
        .map(|n| n.id)
        .collect()
}

fn visible(ui: &Ui, text: &str) -> bool {
    ui.inspect().iter().any(|n| n.text == text)
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the UI and empty event live through this synchronous dispatch.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn loading_empty_and_error_keep_the_service_actions() {
    for style in ["mac", "windows"] {
        for (name, action) in [
            ("Open Calendar", "service"),
            ("Customize Preview", "customize"),
        ] {
            let (mut ui, mut view, log) = mount();
            for (state, message, revision) in [
                ("loading", "Reading…", 1),
                ("empty", "All done", 2),
                ("error", "Check account", 3),
            ] {
                let mut page = frame(style, revision);
                page["entries"] = json!([]);
                page["age"] = json!("");
                page["refreshing"] = json!(state == "loading");
                page["message"] = json!(message);
                page["state"] = json!(state);
                assert!(apply(&mut view, &page));
                for text in ["Calendar", "Upcoming", message] {
                    assert!(visible(&ui, text));
                }
                assert!(buttons(&ui, ITEM).is_empty());
                assert_eq!(
                    visible(&ui, "Updating…"),
                    style == "windows" && revision == 1
                );
                if revision == 1 {
                    let refresh = buttons(&ui, REFRESH)[0];
                    click(&mut ui, refresh);
                    assert!(log.borrow().is_empty());
                }
            }
            let button = buttons(&ui, name)[0];
            click(&mut ui, button);
            click(&mut ui, button);
            assert_eq!(*log.borrow(), [format!("1|{SESSION}|3|{action}")]);
            assert!(!apply(&mut view, &frame(style, 4)));
            assert!(buttons(&ui, name).is_empty());
        }
    }
}

#[test]
fn refresh_replaces_the_grant_and_duplicate_rows_are_positional() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, log) = mount();
        let first = frame(style, 1);
        assert!(apply(&mut view, &first));
        assert_eq!(visible(&ui, "Join"), style == "mac");
        assert!(visible(&ui, "First"));
        let old = buttons(&ui, ITEM);
        assert_eq!(old.len(), 2);
        let refresh = buttons(&ui, REFRESH)[0];
        batch(|| {
            click(&mut ui, refresh);
            click(&mut ui, old[1]);
            click(&mut ui, refresh);
        });
        assert_eq!(*log.borrow(), [format!("1|{SESSION}|1|refresh")]);
        let mut reading = frame(style, 2);
        reading["refreshing"] = json!(true);
        assert!(apply(&mut view, &reading));
        let previous = buttons(&ui, ITEM);
        let refresh = buttons(&ui, REFRESH)[0];
        click(&mut ui, refresh);
        let mut page = frame(style, 3);
        page["message"] = json!("Saved preview");
        page["stale"] = json!(true);
        batch(|| {
            assert!(apply(&mut view, &page));
            click(&mut ui, previous[1]);
        });
        assert!(visible(&ui, "Saved preview"));
        assert!(visible(&ui, "2 min"));
        assert!(!apply(&mut view, &first));
        let mut foreign = frame(style, 4);
        foreign["session"] = json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000002");
        assert!(!apply(&mut view, &foreign));
        let current = buttons(&ui, ITEM);
        assert_eq!(current.len(), 2);
        click(&mut ui, current[1]);
        click(&mut ui, current[0]);
        assert_eq!(
            *log.borrow(),
            [
                format!("1|{SESSION}|1|refresh"),
                format!("1|{SESSION}|3|open|1")
            ]
        );
    }
}

#[test]
fn malformed_or_withdrawn_pages_revoke_existing_actions() {
    let page = frame("windows", 2);
    let mut cases = vec![
        None,
        Some(vec![b' '; 128 * 1024 + 1]),
        Some(b"[]".to_vec()),
        Some(
            page.to_string()
                .replace("\"version\":1", "\"version\":1,\"version\":1")
                .into_bytes(),
        ),
    ];
    for (key, value) in [
        ("state", json!("empty")),
        ("version", json!(2)),
        ("revision", json!(3)),
        ("style", json!("mac")),
        ("service", json!("Other")),
        ("heading", json!("Other")),
        ("age", json!("x\n")),
        ("message", json!("x".repeat(4097))),
        ("url", json!("hidden")),
        ("entries", json!([["Report", "", false]])),
        ("entries", json!(vec![page["entries"][1].clone(); 11])),
        ("entries", json!([{"title":" ","detail":"","join":false}])),
        (
            "entries",
            json!([{"title":"Report","detail":"","join":true}]),
        ),
        (
            "entries",
            json!([{"title":"Report","detail":"","join":false,"url":"hidden"}]),
        ),
    ] {
        let mut invalid = page.clone();
        invalid[key] = value;
        cases.push(Some(serde_json::to_vec(&invalid).unwrap()));
    }
    for bytes in cases {
        let (mut ui, mut view, log) = mount();
        assert!(apply(&mut view, &frame("windows", 1)));
        let old = buttons(&ui, ITEM)[0];
        batch(|| {
            assert!(!view.apply(2, bytes.as_deref()));
            click(&mut ui, old);
        });
        assert!(buttons(&ui, ITEM).is_empty());
        assert!(log.borrow().is_empty());
        assert!(!apply(&mut view, &frame("windows", 3)));
    }
}

#[test]
fn long_previews_keep_header_and_footer_outside_bounded_scroll() {
    unsafe extern "C" fn measure(
        _: *mut std::ffi::c_void,
        _: u32,
        _: f32,
        _: f32,
    ) -> eidos::UiSize {
        eidos::UiSize {
            width: 96.,
            height: 16.,
        }
    }
    for style in ["mac", "windows"] {
        let (mut ui, mut view, _log) = mount();
        let mut page = frame(style, 1);
        page["entries"] = json!(vec![page["entries"][0].clone(); 10]);
        assert!(apply(&mut view, &page));
        let scroll = ui.inspect().into_iter().find(|n| n.kind == 6).unwrap().id;
        let mut frames = eidos::Frames::default();
        // SAFETY: copy each frame before mutating the test-owned UI again.
        let layout = unsafe {
            assert_eq!(
                eidos::eidos_ui_updates(&mut ui, &mut eidos::Commands::default()),
                1
            );
            assert_eq!(
                eidos::eidos_ui_layout(
                    &mut ui,
                    340.,
                    420.,
                    Some(measure),
                    std::ptr::null_mut(),
                    &mut frames
                ),
                1
            );
            (0..frames.len)
                .map(|i| *frames.data.add(i))
                .collect::<Vec<_>>()
        };
        let rect = |id| layout.iter().find(|f| f.id == id).unwrap();
        let list = rect(scroll);
        let refresh = rect(buttons(&ui, REFRESH)[0]);
        let open = rect(buttons(&ui, "Open Calendar")[0]);
        assert!(refresh.y + refresh.height <= list.y);
        assert!(
            list.height > 0. && list.height <= if style == "mac" { 290. } else { 270. },
            "{list:?}"
        );
        assert!(list.y + list.height <= open.y);
        assert!(open.y + open.height <= 420.);
        let rows = buttons(&ui, ITEM);
        assert_eq!(rows.len(), 10);
        assert!(rect(rows[9]).y - rect(rows[0]).y > list.height);
    }
}
