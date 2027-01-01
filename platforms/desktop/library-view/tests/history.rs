use aven_library_view::HistoryView;
use eidos::{batch, eidos_ui_event, eidos_ui_shortcut, eidos_ui_updates, Bytes, Commands, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const ROW: &str = "Map, https://example.org/path, Yesterday";
const CLEAR: &str = "Clear Recent History…";
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, HistoryView, Log) {
    let mut ui = Ui::new("History", "space.aven.component", 660., 520.);
    let log = Log::default();
    let output = log.clone();
    let view = HistoryView::mount(&mut ui, SESSION, move |b| {
        output
            .borrow_mut()
            .push(String::from_utf8(b.to_vec()).unwrap())
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, log)
}

fn row() -> Value {
    json!({"title":"Map","address":"https://example.org/path","visited":"Yesterday"})
}
fn frame(revision: u64) -> Value {
    json!({"version":1,"session":SESSION,"revision":revision,"profile":"Work","state":"ready","rows":[row()],"earlier":false,"clear":false,"newer":false,"older":false})
}
fn apply(view: &mut HistoryView, frame: &Value) -> bool {
    view.apply(
        frame["revision"].as_u64().unwrap(),
        Some(frame.to_string().as_bytes()),
    )
}
fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == label)
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}
fn click(ui: &mut Ui, id: u32) {
    // SAFETY: Synchronous activation with no borrowed payload.
    unsafe {
        eidos_ui_event(ui, id, 0, Bytes::default(), 0);
    }
}

#[test]
fn rows_and_footer_consume_the_same_page_once() {
    let (mut ui, mut view, events) = mount();
    for (i, (label, action)) in [
        ("Earlier History", "earlier"),
        (CLEAR, "clear"),
        ("Newer", "newer"),
        ("Older", "older"),
        (ROW, "open|0"),
        ("Done", "done"),
    ]
    .into_iter()
    .enumerate()
    {
        let rev = i as u64 + 1;
        let mut page = frame(rev);
        for key in ["earlier", "clear", "newer", "older"] {
            page[key] = json!(true);
        }
        page["rows"] = json!(vec![row(); 100]);
        assert!(apply(&mut view, &page));
        let nodes = ui.inspect();
        for text in [
            "History · Work",
            "Map",
            "https://example.org/path",
            "Yesterday",
        ] {
            assert!(nodes.iter().any(|n| n.text == text));
        }
        let target = id(&ui, label);
        let done = id(&ui, "Done");
        click(&mut ui, target);
        click(&mut ui, done);
        assert_eq!(events.take(), [format!("1|{SESSION}|{rev}|{action}")]);
    }
    let mut page = frame(7);
    page["rows"] = json!(vec![row(); 100]);
    assert!(apply(&mut view, &page));
    let rows = ui
        .inspect()
        .into_iter()
        .filter(|n| n.label == ROW)
        .map(|n| n.id)
        .collect::<Vec<_>>();
    assert_eq!(rows.len(), 100);
    click(&mut ui, rows[99]);
    assert_eq!(events.take(), [format!("1|{SESSION}|7|open|99")]);
}

#[test]
fn statuses_and_capabilities_do_not_disclose_old_rows() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, &frame(1)));
    let old = id(&ui, ROW);
    for (revision, state, message) in [
        (2, "loading", "Loading History"),
        (3, "failed", "Couldn’t open browsing history."),
        (4, "ready", "No matching visits in the past 90 days."),
        (5, "unavailable", "Profile unavailable"),
    ] {
        let mut page = frame(revision);
        page["state"] = json!(state);
        page["rows"] = json!([]);
        if state == "unavailable" {
            page["profile"] = json!("");
        }
        assert!(apply(&mut view, &page));
        let nodes = ui.inspect();
        assert!(nodes.iter().any(|n| n.text == message));
        assert!(!nodes.iter().any(|n| n.label == ROW
            || n.label == CLEAR
            || n.label == "Earlier History"
            || n.text.contains("example.org")));
        click(&mut ui, old);
        if state == "unavailable" {
            assert!(nodes.iter().any(|n| n.text == "History"));
            assert!(!nodes
                .iter()
                .any(|n| n.text.contains("Work") || n.label == "Newer" || n.label == "Older"));
        } else {
            for label in ["Newer", "Older"] {
                let disabled = id(&ui, label);
                click(&mut ui, disabled);
            }
        }
        let done = id(&ui, "Done");
        click(&mut ui, done);
        assert_eq!(events.take(), [format!("1|{SESSION}|{revision}|done")]);
    }
}

fn escape_invocation(ui: &mut Ui) -> Vec<u8> {
    let mut commands = Commands::default();
    // SAFETY: Read this UI's command bytes before dispatching anything else.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        assert!(commands.len > 0 && !commands.data.is_null());
        let cmd = std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .find(|c| c.op == 15 && c.index == 1)
            .unwrap();
        assert_eq!(cmd.text.len, 28);
        assert!(!cmd.text.data.is_null());
        let payload = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
        assert_eq!(payload[8..12], 1u32.to_le_bytes());
        let mut invocation = 1u32.to_le_bytes().to_vec();
        invocation.extend(cmd.id.to_le_bytes());
        invocation.extend_from_slice(&payload[..8]);
        invocation
    }
}

fn escape(ui: &mut Ui, invocation: &[u8]) {
    // SAFETY: Invocation bytes live through synchronous shortcut dispatch.
    unsafe {
        eidos_ui_shortcut(
            ui,
            Bytes {
                data: invocation.as_ptr(),
                len: invocation.len(),
            },
        );
    }
}

#[test]
fn refresh_replay_clear_and_drop_revoke_queued_input() {
    let (mut ui, mut view, events) = mount();
    assert!(apply(&mut view, &frame(1)));
    let key = escape_invocation(&mut ui);
    let old = id(&ui, ROW);
    batch(|| {
        assert!(apply(&mut view, &frame(2)));
        click(&mut ui, old);
        escape(&mut ui, &key);
    });
    assert!(events.borrow().is_empty());
    let fresh = escape_invocation(&mut ui);
    escape(&mut ui, &fresh);
    assert_eq!(events.take(), [format!("1|{SESSION}|2|done")]);
    assert!(apply(&mut view, &frame(3)));
    let stale = id(&ui, ROW);
    assert!(!apply(&mut view, &frame(3)));
    click(&mut ui, stale);
    assert!(apply(&mut view, &frame(4)));
    let stale = id(&ui, ROW);
    assert!(!view.apply(5, None));
    click(&mut ui, stale);
    assert!(apply(&mut view, &frame(6)));
    let last = id(&ui, ROW);
    drop(view);
    click(&mut ui, last);
    assert!(events.borrow().is_empty());
    assert_eq!(Rc::strong_count(&events), 1);
}

#[test]
fn invalid_history_retires_the_entire_page() {
    let (mut ui, mut view, events) = mount();
    assert!(HistoryView::mount(&mut ui, &SESSION.to_lowercase(), |_| {}).is_none());
    let mut revision = 0;
    for patch in [
        json!({"session":SESSION.to_lowercase()}),
        json!({"session":"AAAAAAAA-BBBB-CCCC-DDDD-000000000002"}),
        json!({"version":2}),
        json!({"query":"secret"}),
        json!({"state":"pending"}),
        json!({"profile":" "}),
        json!({"profile":"é".repeat(128)}),
        json!({"earlier":null}),
        json!({"clear":1}),
        json!({"older":true}),
        json!({"rows":vec![row();101]}),
        json!({"rows":[["Map","address","Yesterday"]]}),
        json!({"rows":[{"title":"Map","address":"address","visited":"Yesterday","id":"raw"}]}),
        json!({"rows":[{"title":"Map","address":"address","visited":"bad\nvalue"}]}),
        json!({"rows":[{"title":"Map","address":" ","visited":"Yesterday"}]}),
        json!({"rows":[{"title":"x".repeat(4097),"address":"address","visited":"Yesterday"}]}),
        json!({"rows":[{"title":"Map","address":"x".repeat(16385),"visited":"Yesterday"}]}),
        json!({"rows":[{"title":"Map","address":"address","visited":"é".repeat(128)}]}),
        json!({"state":"loading"}),
        json!({"state":"failed"}),
        json!({"state":"unavailable","rows":[]}),
        json!({"state":"unavailable","profile":"","rows":[],"clear":true}),
        json!({"state":"unavailable","profile":""}),
    ] {
        revision += 1;
        assert!(apply(&mut view, &frame(revision)));
        let old = id(&ui, ROW);
        revision += 1;
        let mut bad = frame(revision);
        bad.as_object_mut()
            .unwrap()
            .extend(patch.as_object().unwrap().clone());
        assert!(!apply(&mut view, &bad));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Done" || n.text.contains("Work")));
        click(&mut ui, old);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn byte_cap_and_revision_are_enforced_before_mounting() {
    let (_ui, mut view, _events) = mount();
    let mut page = frame(1);
    page["profile"] = json!("a".repeat(255));
    page["rows"][0] =
        json!({"title":"x".repeat(4096),"address":"x".repeat(16384),"visited":"d".repeat(255)});
    let mut bytes = serde_json::to_vec(&page).unwrap();
    bytes.resize(2 * 1024 * 1024, b' ');
    assert!(view.apply(1, Some(&bytes)));
    let mut bytes = serde_json::to_vec(&frame(2)).unwrap();
    bytes.resize(2 * 1024 * 1024 + 1, b' ');
    assert!(!view.apply(2, Some(&bytes)));
    assert!(!view.apply(3, Some(frame(4).to_string().as_bytes())));
    assert!(!view.apply(4, Some(b"[]")));
}

const SEARCH: &str = "Search history";
fn searchable() -> (Ui, HistoryView, Log, Log) {
    let mut ui = Ui::new("History", "space.aven.component", 660., 520.);
    let edits = Log::default();
    let log = edits.clone();
    let actions = Log::default();
    let output = actions.clone();
    let view = HistoryView::mount_with_search(
        &mut ui,
        SESSION,
        move |session, generation, text| {
            assert_eq!(session, SESSION);
            log.borrow_mut().push(format!("{generation}|{text}"));
            text != "deny"
        },
        move |bytes| {
            output
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, edits, actions)
}

fn search_frame(revision: u64, generation: u64) -> Value {
    let mut page = frame(revision);
    page["generation"] = json!(generation);
    page
}

fn edit(ui: &mut Ui, field: u32, text: &str, phase: u8) {
    // SAFETY: the synthetic input and text live throughout this dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            field,
            1,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}

fn focus_requests(ui: &mut Ui) -> Vec<u32> {
    let mut commands = Commands::default();
    // SAFETY: inspect updates only until the next UI operation.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        if commands.len == 0 {
            return Vec::new();
        }
        assert!(!commands.data.is_null());
        std::slice::from_raw_parts(commands.data, commands.len)
            .iter()
            .filter(|c| c.op == 13)
            .map(|c| c.id)
            .collect()
    }
}

#[test]
fn committed_edits_keep_focus_and_expire_every_old_action() {
    let (mut ui, mut view, edits, actions) = searchable();
    assert!(!ui.inspect().iter().any(|n| n.label == SEARCH));
    assert!(apply(&mut view, &search_frame(1, 0)));
    let field = id(&ui, SEARCH);
    let row = id(&ui, ROW);
    let done = id(&ui, "Done");
    assert_eq!(focus_requests(&mut ui), [field]);
    assert!(edits.borrow().is_empty());
    edit(&mut ui, field, "東", 1);
    assert!(edits.borrow().is_empty());
    assert_eq!(id(&ui, ROW), row);
    batch(|| {
        edit(&mut ui, field, "東京", 2);
        click(&mut ui, row);
        click(&mut ui, done);
    });
    assert_eq!(edits.take(), ["1|東京"]);
    assert!(actions.borrow().is_empty());
    assert!(!ui
        .inspect()
        .iter()
        .any(|n| n.label == ROW || n.text == "Clear Search" || n.label == "Clear Search"));
    edit(&mut ui, field, "東京", 0);
    edit(&mut ui, field, "東京駅", 0);
    assert_eq!(edits.take(), ["2|東京駅"]);
    assert!(!apply(&mut view, &search_frame(2, 1)));
    assert!(!ui.inspect().iter().any(|n| n.label == ROW));
    let mut loading = search_frame(3, 2);
    loading["state"] = json!("loading");
    loading["rows"] = json!([]);
    assert!(apply(&mut view, &loading));
    assert_eq!(id(&ui, SEARCH), field);
    assert!(apply(&mut view, &search_frame(4, 2)));
    let fresh = id(&ui, ROW);
    assert_ne!(fresh, row);
    assert!(!apply(&mut view, &search_frame(5, 1)));
    assert!(!apply(&mut view, &search_frame(3, 2)));
    assert_eq!(id(&ui, ROW), fresh);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.id == field && n.text == "東京駅"));
    assert!(focus_requests(&mut ui).is_empty());
    edit(&mut ui, field, "", 0);
    assert_eq!(edits.take(), ["3|"]);
    click(&mut ui, fresh);
    assert!(actions.borrow().is_empty());
    assert!(apply(&mut view, &search_frame(6, 3)));
    assert_eq!(id(&ui, SEARCH), field);
    assert!(focus_requests(&mut ui).is_empty());
    let result = id(&ui, ROW);
    click(&mut ui, result);
    assert_eq!(actions.take(), [format!("1|{SESSION}|6|open|0")]);
}

#[test]
fn search_retirement_never_revives_or_carries_the_query_into_unavailable() {
    for case in [
        "deny",
        "missing",
        "null",
        "future",
        "clear",
        "malformed",
        "unavailable",
    ] {
        let (mut ui, mut view, edits, actions) = searchable();
        assert!(apply(&mut view, &search_frame(1, 0)));
        let field = id(&ui, SEARCH);
        let old = id(&ui, ROW);
        edit(&mut ui, field, "old", 0);
        assert!(apply(&mut view, &search_frame(2, 1)));
        match case {
            "deny" => edit(&mut ui, field, "deny", 0),
            "clear" => assert!(!view.apply(3, None)),
            "future" => assert!(!apply(&mut view, &search_frame(3, 2))),
            "missing" => assert!(!apply(&mut view, &frame(3))),
            "null" => {
                let mut page = search_frame(3, 1);
                page["generation"] = Value::Null;
                assert!(!apply(&mut view, &page));
            }
            "malformed" => assert!(!view.apply(3, Some(b"{}"))),
            "unavailable" => {
                assert!(apply(&mut view, &unavailable(3, 1)));
                assert!(ui.inspect().iter().any(|n| n.text == "Profile unavailable"));
            }
            _ => unreachable!(),
        }
        edits.take();
        click(&mut ui, old);
        edit(&mut ui, field, "late", 0);
        assert!(!apply(&mut view, &search_frame(4, 1)));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == SEARCH || n.text == "old" || n.label == ROW));
        assert!(
            actions.borrow().is_empty() && edits.borrow().is_empty(),
            "{case}"
        );
        if case == "unavailable" {
            let done = id(&ui, "Done");
            click(&mut ui, done);
            assert_eq!(actions.take(), [format!("1|{SESSION}|3|done")]);
        }
    }
}

#[test]
fn generation_requires_an_opted_in_sheet_and_first_access() {
    let (ui, mut plain, _) = mount();
    assert!(!apply(&mut plain, &search_frame(1, 0)));
    assert!(!ui.inspect().iter().any(|n| n.label == SEARCH));
    let (mut ui, mut view, _, _) = searchable();
    assert!(apply(&mut view, &unavailable(1, 0)));
    assert!(focus_requests(&mut ui).is_empty());
    assert!(!ui.inspect().iter().any(|n| n.label == SEARCH));
}

fn unavailable(revision: u64, generation: u64) -> Value {
    let mut page = search_frame(revision, generation);
    page["state"] = json!("unavailable");
    page["profile"] = json!("");
    page["rows"] = json!([]);
    page
}

#[test]
fn unavailable_refreshes_done_and_escape_after_initial_denial_or_refused_edit() {
    for refused in [false, true] {
        let (mut ui, mut view, edits, actions) = searchable();
        let generation = if refused {
            assert!(apply(&mut view, &search_frame(1, 0)));
            let field = id(&ui, SEARCH);
            edit(&mut ui, field, "first", 0);
            edit(&mut ui, field, "second", 0);
            edit(&mut ui, field, "deny", 0);
            assert_eq!(edits.take(), ["1|first", "2|second", "3|deny"]);
            assert!(!apply(&mut view, &unavailable(2, 1)));
            2
        } else {
            0
        };
        assert!(apply(&mut view, &unavailable(3, generation)));
        let done = id(&ui, "Done");
        let key = escape_invocation(&mut ui);
        batch(|| {
            assert!(apply(&mut view, &unavailable(4, generation)));
            click(&mut ui, done);
            escape(&mut ui, &key);
        });
        assert!(actions.borrow().is_empty());
        assert!(!apply(&mut view, &unavailable(4, generation)));
        assert!(!apply(&mut view, &unavailable(3, generation)));
        assert!(!apply(&mut view, &search_frame(5, generation)));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == SEARCH || n.label == ROW || n.text.contains("Work")));
        let fresh = id(&ui, "Done");
        assert_ne!(fresh, done);
        click(&mut ui, fresh);
        click(&mut ui, fresh);
        assert_eq!(actions.take(), [format!("1|{SESSION}|4|done")]);
        assert!(apply(&mut view, &unavailable(6, generation)));
        let key = escape_invocation(&mut ui);
        escape(&mut ui, &key);
        assert_eq!(actions.take(), [format!("1|{SESSION}|6|done")]);
    }
}

#[test]
fn dismissal_or_invalid_delivery_prevents_even_unavailable_refreshes() {
    for end in ["clear", "invalid", "future", "payload"] {
        let (mut ui, mut view, _, actions) = searchable();
        assert!(apply(&mut view, &unavailable(1, 0)));
        let old = id(&ui, "Done");
        match end {
            "clear" => assert!(!view.apply(2, None)),
            "invalid" => assert!(!view.apply(2, Some(b"{}"))),
            "future" => assert!(!apply(&mut view, &unavailable(2, 1))),
            "payload" => {
                let mut bad = unavailable(2, 0);
                bad["rows"] = json!([row()]);
                assert!(!apply(&mut view, &bad));
            }
            _ => unreachable!(),
        }
        assert!(!apply(&mut view, &unavailable(3, 0)));
        click(&mut ui, old);
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| n.label == "Done" || n.label == SEARCH));
        assert!(actions.borrow().is_empty());
    }
}
