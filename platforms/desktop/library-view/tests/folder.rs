use aven_library_view::FolderPreview;
use eidos::{batch, eidos_ui_event, eidos_ui_focus, Bytes, Ui};
use serde_json::{json, Value};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const LABEL: &str = "Search Work";
const RESULT: &str = "Example, Research";
type Log = Rc<RefCell<Vec<String>>>;

fn mount() -> (Ui, FolderPreview, Log) {
    let mut ui = Ui::new("Folder", "space.aven.component", 240., 320.);
    let log = Log::default();
    let edits = log.clone();
    let actions = log.clone();
    let view = FolderPreview::mount(
        &mut ui,
        SESSION,
        move |session, generation, text| {
            assert_eq!(session, SESSION);
            edits.borrow_mut().push(format!("edit:{generation}"));
            text != "denied"
        },
        move |bytes| {
            actions
                .borrow_mut()
                .push(String::from_utf8(bytes.to_vec()).unwrap())
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, log)
}

fn page(style: &str, revision: u64, generation: u64) -> Value {
    let row = json!({"title":"Example","detail":"Research","selected":false,"enabled":true});
    let mut page = json!({"version":1,"session":SESSION,"revision":revision,"generation":generation,
        "style":style,"name":"Work","rows":[row,row]});
    page["rows"][0]["selected"] = json!(true);
    page
}

fn apply(view: &mut FolderPreview, value: &Value) -> bool {
    view.apply(
        value["revision"].as_u64().unwrap(),
        Some(value.to_string().as_bytes()),
    )
}

fn ids(ui: &Ui, label: &str) -> Vec<u32> {
    ui.inspect()
        .iter()
        .filter(|n| n.label == label)
        .map(|n| n.id)
        .collect()
}

fn focus(ui: &mut Ui, field: u32) {
    let bytes = [1u32.to_le_bytes(), field.to_le_bytes(), 0u32.to_le_bytes()].concat();
    // SAFETY: the UI and focus bytes stay live through synchronous dispatch.
    assert_eq!(
        unsafe {
            eidos_ui_focus(
                ui,
                Bytes {
                    data: bytes.as_ptr(),
                    len: bytes.len(),
                },
            )
        },
        1
    );
}

fn event(ui: &mut Ui, id: u32, kind: u32, text: &str, phase: u8) {
    // SAFETY: this test owns the UI and borrows text only during dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            kind,
            Bytes {
                data: text.as_ptr(),
                len: text.len(),
            },
            phase,
        );
    }
}

#[test]
fn duplicate_titles_are_addressed_by_revision_and_index() {
    for style in ["mac", "windows"] {
        let (mut ui, mut view, log) = mount();
        assert!(apply(&mut view, &page(style, 1, 0)));
        let rows = ids(&ui, RESULT);
        assert_eq!(rows.len(), 2);
        let field = ids(&ui, LABEL)[0];
        batch(|| {
            assert!(apply(&mut view, &page(style, 2, 0)));
            event(&mut ui, rows[1], 0, "", 0);
        });
        assert!(log.borrow().is_empty());
        assert_eq!(ids(&ui, LABEL), [field]);
        let fresh = ids(&ui, RESULT);
        batch(|| {
            event(&mut ui, fresh[1], 0, "", 0);
            event(&mut ui, fresh[0], 0, "", 0);
        });
        assert_eq!(log.take(), [format!("1|{SESSION}|2|open|1")]);
        assert!(ids(&ui, LABEL).is_empty());
        assert!(!apply(&mut view, &page(style, 3, 0)));
    }
}

#[test]
fn committed_generation_revokes_results_and_keeps_search_through_empty_states() {
    let (mut ui, mut view, log) = mount();
    let mut initial = page("windows", 1, 0);
    initial["rows"] = json!([]);
    assert!(apply(&mut view, &initial));
    let field = ids(&ui, LABEL)[0];
    focus(&mut ui, field);
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "This folder is empty"));
    event(&mut ui, field, 3, "", 0);
    event(&mut ui, field, 1, "a", 0);
    let mut empty = page("windows", 2, 1);
    empty["rows"] = json!([]);
    assert!(apply(&mut view, &empty));
    assert!(ui.inspect().iter().any(|n| n.text == "No matching tabs"));
    event(&mut ui, field, 1, "b", 0);
    event(&mut ui, field, 1, "a", 0);
    assert!(!apply(&mut view, &page("windows", 3, 1)));
    assert!(ids(&ui, RESULT).is_empty());
    assert_eq!(log.take(), ["edit:1", "edit:2", "edit:3"]);
    let mut current = page("windows", 4, 3);
    current["rows"][0]["enabled"] = json!(false);
    assert!(apply(&mut view, &current));
    assert_eq!(ids(&ui, LABEL), [field]);
    let disabled = ids(&ui, RESULT)[0];
    event(&mut ui, disabled, 0, "", 0);
    event(&mut ui, field, 3, "", 0);
    assert_eq!(log.take(), [format!("1|{SESSION}|4|submit")]);
}

#[test]
fn preedit_blocks_actions_and_refusal_or_withdrawal_is_terminal() {
    for refuse in [true, false] {
        let (mut ui, mut view, log) = mount();
        assert!(apply(&mut view, &page("mac", 1, 0)));
        let field = ids(&ui, LABEL)[0];
        let row = ids(&ui, RESULT)[0];
        focus(&mut ui, field);
        event(&mut ui, field, 14, "", 1);
        event(&mut ui, field, 3, "", 0);
        event(&mut ui, row, 0, "", 0);
        assert!(!view.cancel(1));
        event(&mut ui, field, 1, "marked", 1);
        assert!(log.borrow().is_empty());
        batch(|| {
            event(
                &mut ui,
                field,
                1,
                if refuse { "denied" } else { "query" },
                2,
            );
            event(&mut ui, row, 0, "", 0);
            if !refuse {
                assert!(!view.apply(2, None));
            }
            event(&mut ui, field, 1, "late", 0);
        });
        assert_eq!(log.take(), ["edit:1"]);
        assert!(ids(&ui, LABEL).is_empty() && ids(&ui, RESULT).is_empty());
        assert!(!apply(&mut view, &page("mac", 3, 1)));
    }
}

#[test]
fn invalid_current_deliveries_revoke_but_older_results_do_not_cancel() {
    for invalid in [
        json!(["Map", "Research", false, true]),
        json!({"title":"bad\n","detail":"Work","enabled":true,"selected":false}),
    ] {
        let (ui, mut view, _) = mount();
        assert!(apply(&mut view, &page("mac", 1, 0)));
        let mut next = page("mac", 2, 0);
        next["rows"][0] = invalid;
        assert!(!apply(&mut view, &next));
        assert!(ids(&ui, LABEL).is_empty());
    }
    let (_ui, mut view, log) = mount();
    assert!(apply(&mut view, &page("mac", 1, 0)));
    assert!(!apply(&mut view, &page("mac", 1, 0)));
    assert!(!view.cancel(2));
    assert!(view.cancel(1));
    assert!(!view.cancel(1));
    assert_eq!(log.take(), [format!("1|{SESSION}|1|cancel")]);
}
