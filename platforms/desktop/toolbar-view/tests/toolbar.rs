mod common;
use aven_toolbar_view::Host;
use common::{click, mount};
use eidos::{batch, Ui};
use serde_json::{json, Value};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const DATA: &str = include_str!("fixtures/toolbar-v1.jsonl");

fn line(index: usize) -> &'static str {
    DATA.lines().nth(index).unwrap()
}
fn node(ui: &Ui, name: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.label == name || n.text == name)
        .unwrap()
        .id
}
fn empty(ui: &Ui) {
    assert!(ui
        .inspect()
        .iter()
        .all(|n| n.text.is_empty() && n.label.is_empty()));
}

#[test]
fn both_placements_share_one_activation_and_page_lifetime() {
    assert_eq!(DATA.lines().count(), 6);
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, mut view, events) = mount(host, WINDOW).unwrap();
        let mut stable = None;
        let mut mode = None;
        for (i, action) in ["edit-current", "back", "forward", "stop", "reload"]
            .iter()
            .enumerate()
        {
            assert!(view.apply(Some(line(i).as_bytes())));
            let address = ui
                .inspect()
                .into_iter()
                .find(|n| {
                    n.label
                        == match host {
                            Host::Mac => "Address bar",
                            Host::Windows => "example.test",
                        }
                })
                .unwrap()
                .id;
            let back = node(&ui, "Back");
            let forward = node(&ui, "Forward");
            let last = node(&ui, if i == 3 { "Stop" } else { "Reload" });
            let ids = [address, back, forward];
            assert_eq!(*stable.get_or_insert(ids), ids);
            if let Some(old) = mode {
                if i >= 3 {
                    assert_ne!(old, last);
                    click(&mut ui, old);
                } else {
                    assert_eq!(old, last);
                }
            }
            mode = Some(last);
            let first = [address, back, forward, last, last][i];
            click(&mut ui, first);
            for other in [address, back, forward, last] {
                click(&mut ui, other);
            }
            let frame: Value = serde_json::from_str(line(i)).unwrap();
            let token = frame[if i == 0 { "address" } else { "navigation" }]["token"]
                .as_str()
                .unwrap();
            assert_eq!(
                events.take(),
                [format!("1|{WINDOW}|{token}|{action}").as_bytes()]
            );
        }
    }
}

#[test]
fn empty_selection_replaces_both_slots_and_clear_revokes_pending_input() {
    let (mut ui, mut view, events) = mount(Host::Mac, WINDOW).unwrap();
    assert!(view.apply(Some(line(0).as_bytes())));
    let address = node(&ui, "Address bar");
    let back = node(&ui, "Back");
    batch(|| {
        assert!(view.apply(Some(line(5).as_bytes())));
        click(&mut ui, address);
        click(&mut ui, back);
    });
    assert!(ui
        .inspect()
        .iter()
        .all(|n| !matches!(n.text.as_str(), "Back" | "Forward" | "Stop" | "Reload")));
    assert!(ui
        .inspect()
        .iter()
        .any(|n| n.text == "Search or Enter URL…"));
    let blank = node(&ui, "Address bar");
    assert_ne!(blank, address);
    click(&mut ui, back);
    click(&mut ui, address);
    assert!(events.borrow().is_empty());
    click(&mut ui, blank);
    assert_eq!(
        events.take(),
        [format!("1|{WINDOW}|AAAAAAAA-BBBB-CCCC-DDDD-000000000016|edit-current").as_bytes()]
    );
    assert!(!view.apply(None));
    empty(&ui);
}

#[test]
fn new_document_and_remount_discard_old_clicks() {
    let (mut ui, mut view, events) = mount(Host::Mac, WINDOW).unwrap();
    assert!(view.apply(Some(line(0).as_bytes())));
    let original = node(&ui, "Address bar");
    let old = node(&ui, "Back");
    let second = line(1).replace("\"page\":1", "\"page\":2");
    assert!(view.apply(Some(second.as_bytes())));
    let current = node(&ui, "Back");
    assert_ne!(original, node(&ui, "Address bar"));
    assert_ne!(old, current);
    batch(|| {
        assert!(!view.apply(None));
        let third = line(2).replace("\"page\":1", "\"page\":2");
        assert!(view.apply(Some(third.as_bytes())));
        click(&mut ui, current);
    });
    assert_ne!(current, node(&ui, "Back"));
    let id = node(&ui, "Address bar");
    batch(|| {
        drop(view);
        click(&mut ui, id);
    });
    assert!(events.borrow().is_empty());
    empty(&ui);
}

#[test]
fn one_foreign_window_does_not_revoke_the_other() {
    let (mut one, mut a, events) = mount(Host::Mac, WINDOW).unwrap();
    let (mut two, mut b, other) = mount(Host::Mac, OTHER).unwrap();
    assert!(a.apply(Some(line(0).as_bytes())));
    assert!(b.apply(Some(line(0).replace(WINDOW, OTHER).as_bytes())));
    let id = node(&two, "Back");
    assert!(!b.apply(Some(line(1).as_bytes())));
    empty(&two);
    click(&mut two, id);
    let live = node(&one, "Back");
    click(&mut one, live);
    assert_eq!(events.borrow().len(), 1);
    assert!(other.borrow().is_empty());
}

#[test]
fn rejection_of_either_component_clears_both() {
    let start: Value = serde_json::from_str(line(0)).unwrap();
    let next: Value = serde_json::from_str(line(1)).unwrap();
    let mut bad = vec![
        line(0).as_bytes().to_vec(),
        vec![255],
        vec![b' '; (1 << 20) + 1],
        line(1)
            .replace("\"back\":true", "\"back\":true,\"back\":false")
            .into_bytes(),
        line(1)
            .replace("\"label\":", "\"label\":\"x\",\"label\":")
            .into_bytes(),
        line(1)
            .replace("\"navigation\":", "\"unknown\":")
            .into_bytes(),
    ];
    for (path, value) in [
        ("/window", json!(OTHER)),
        ("/page", json!(0)),
        ("/version", json!(2)),
        ("/address/window", json!(OTHER)),
        ("/navigation/window", json!(OTHER)),
        ("/navigation/token", next["address"]["token"].clone()),
        ("/address/token", start["navigation"]["token"].clone()),
        ("/navigation", Value::Null),
        ("/address", Value::Null),
        ("/navigation/enabled", json!(0)),
        ("/address/hint", json!("unknown")),
    ] {
        let mut frame = next.clone();
        *frame.pointer_mut(path).unwrap() = value;
        bad.push(serde_json::to_vec(&frame).unwrap());
    }
    for invalid in bad {
        let (mut ui, mut view, events) = mount(Host::Mac, WINDOW).unwrap();
        assert!(view.apply(Some(line(0).as_bytes())));
        let old = node(&ui, "Back");
        let address = node(&ui, "Address bar");
        batch(|| {
            assert!(!view.apply(Some(&invalid)));
            click(&mut ui, old);
            click(&mut ui, address);
        });
        empty(&ui);
        assert!(events.borrow().is_empty());
        assert!(view.apply(Some(line(2).as_bytes())));
        assert_ne!(old, node(&ui, "Back"));
        assert_ne!(address, node(&ui, "Address bar"));
    }
}

#[test]
fn invalid_first_frame_cannot_commit_a_new_pages_mode() {
    let (mut ui, mut view, events) = mount(Host::Mac, WINDOW).unwrap();
    assert!(view.apply(Some(line(0).as_bytes())));
    let old = node(&ui, "Back");
    let mut broken: Value = serde_json::from_str(line(1)).unwrap();
    broken["page"] = json!(2);
    broken["navigation"] = Value::Null;
    broken["address"]["hint"] = json!("invalid");
    assert!(!view.apply(Some(&serde_json::to_vec(&broken).unwrap())));
    empty(&ui);
    let mut corrected: Value = serde_json::from_str(line(2)).unwrap();
    corrected["page"] = json!(2);
    assert!(view.apply(Some(&serde_json::to_vec(&corrected).unwrap())));
    let new = node(&ui, "Back");
    assert_ne!(new, old);
    click(&mut ui, old);
    assert!(events.borrow().is_empty());
    click(&mut ui, new);
    assert_eq!(events.take().len(), 1);
    assert!(!view.apply(Some(line(5).as_bytes())));
    empty(&ui);
}

#[test]
fn rejection_advances_revision_and_page_floors() {
    let (_, mut view, _) = mount(Host::Windows, WINDOW).unwrap();
    let invalid = line(1)
        .replace("\"page\":1", "\"page\":2")
        .replace("\"enabled\":true", "\"enabled\":0");
    assert!(!view.apply(Some(invalid.as_bytes())));
    let retry = line(1).replace("\"page\":1", "\"page\":2");
    assert!(!view.apply(Some(retry.as_bytes())));
    assert!(!view.apply(Some(line(2).as_bytes())));
    assert!(view.apply(Some(line(5).as_bytes())));
}
