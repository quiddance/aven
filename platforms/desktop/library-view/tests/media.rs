use aven_library_view::media::*;
use eidos::{eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

const OPENING: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
type Events = Rc<RefCell<Vec<(u64, MediaAction)>>>;

fn mount() -> (Ui, MediaList, Events) {
    let mut ui = Ui::new("Media", "space.aven.component", 360., 560.);
    ui.on_snapshot(|_| Ok(()));
    let log = Events::default();
    let sink = log.clone();
    let list =
        MediaList::mount(&mut ui, OPENING, move |r, a| sink.borrow_mut().push((r, a))).unwrap();
    (ui, list, log)
}

fn frame(revision: u64) -> MediaFrame<'static> {
    MediaFrame {
        opening: OPENING,
        revision,
        filtered: false,
        clipboard: Clipboard::History {
            paused: false,
            options: true,
            rows: vec![MediaRow {
                token: 10,
                title: "Hidden sample".into(),
                detail: "Hidden caption".into(),
                temporary: true,
                kind: MediaKind::Text,
                selected: false,
                enabled: true,
            }],
        },
        files: Files::Recent {
            loading: false,
            refresh: true,
            notice: None,
            rows: vec![MediaRow {
                token: 20,
                title: "Sample.mov".into(),
                detail: "Today".into(),
                temporary: false,
                kind: MediaKind::Video,
                selected: true,
                enabled: true,
            }],
        },
    }
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect().iter().find(|n| n.label == label).unwrap().id
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: synchronous activation with no text payload on an owned UI.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

const VIDEO: &str = "Selected, Recent Files, Sample.mov, Video · Today";
const TEXT: &str = "Clipboard, Temporary text, Temporary · Text";
const OPTIONS: &str = "Clipboard History Options";
const REFRESH: &str = "Refresh Media Folders";

#[test]
fn accessible_choices_emit_only_revision_and_opaque_target_once() {
    let (mut ui, mut list, log) = mount();
    for (i, (label, action)) in [
        (VIDEO, MediaAction::File(20)),
        (TEXT, MediaAction::Clipboard(10)),
        (OPTIONS, MediaAction::Options),
        (REFRESH, MediaAction::Refresh),
    ]
    .into_iter()
    .enumerate()
    {
        let revision = i as u64 + 1;
        assert!(list.apply(frame(revision)));
        assert!(ui
            .inspect()
            .iter()
            .all(|n| !n.text.contains("Hidden") && !n.label.contains("Hidden")));
        let target = id(&ui, label);
        let other = id(&ui, OPTIONS);
        assert!(click(&mut ui, target));
        assert!(!click(&mut ui, other));
        assert_eq!(log.take(), [(revision, action)]);
    }
}

#[test]
fn no_history_metadata_or_old_controls_after_revocation() {
    let (mut ui, mut list, log) = mount();
    assert!(list.apply(frame(1)));
    let old = id(&ui, TEXT);
    let mut hidden = frame(2);
    hidden.clipboard = Clipboard::Unavailable;
    hidden.files = Files::Unavailable;
    assert!(list.apply(hidden));
    assert!(!click(&mut ui, old));
    for label in [OPTIONS, REFRESH] {
        let disabled = id(&ui, label);
        assert!(!click(&mut ui, disabled));
    }
    for n in ui.inspect() {
        for hidden in ["Temporary", "Sample.mov", "paused", "Today"] {
            assert!(!n.label.contains(hidden) && !n.text.contains(hidden));
        }
    }
    assert!(list.apply(frame(3)));
    let live = id(&ui, VIDEO);
    let mut foreign = frame(100);
    foreign.opening = OTHER;
    assert!(!list.apply(foreign));
    assert!(!list.apply(frame(2)));
    assert!(click(&mut ui, live));
    assert_eq!(log.take(), [(3, MediaAction::File(20))]);
    assert!(list.apply(frame(4)));
    let old = id(&ui, VIDEO);
    let mut duplicate = frame(5);
    if let Files::Recent { rows, .. } = &mut duplicate.files {
        rows[0].token = 10;
    }
    assert!(!list.apply(duplicate));
    assert!(!click(&mut ui, old));
    assert!(!list.apply(frame(5)));
    assert!(list.apply(frame(6)));
    let sentinel = Rc::downgrade(&log);
    drop(log);
    let last = id(&ui, TEXT);
    drop(list);
    assert!(sentinel.upgrade().is_none());
    assert!(!click(&mut ui, last));
    assert!(!ui.inspect().iter().any(|n| n.text == "Sample.mov"));
}

#[test]
fn empty_filtered_paused_loading_and_partial_scans_are_distinct() {
    let (mut ui, mut list, _) = mount();
    for (i, (filtered, paused, loading, notice, clips, files)) in [
        (
            false,
            false,
            false,
            None,
            "Copy text, images or files",
            "No recent media",
        ),
        (
            false,
            true,
            true,
            None,
            "No clipboard items",
            "Loading media…",
        ),
        (
            true,
            false,
            false,
            None,
            "No clipboard matches",
            "No matching files",
        ),
        (
            true,
            true,
            false,
            Some("Partial scan"),
            "No clipboard matches",
            "No matches in available files",
        ),
        (
            false,
            false,
            false,
            Some("Partial scan"),
            "Copy text, images or files",
            "No available media",
        ),
    ]
    .into_iter()
    .enumerate()
    {
        assert!(list.apply(MediaFrame {
            opening: OPENING,
            revision: i as u64 + 1,
            filtered,
            clipboard: Clipboard::History {
                paused,
                options: true,
                rows: vec![]
            },
            files: Files::Recent {
                loading,
                refresh: true,
                notice: notice.map(String::from),
                rows: vec![]
            }
        }));
        let has = |text: &str| ui.inspect().iter().any(|n| n.text == text);
        assert!(has(clips) && has(files));
        assert_eq!(has("Clipboard history is paused."), paused);
        assert_eq!(has("Partial scan"), notice.is_some());
        let refresh = id(&ui, REFRESH);
        assert_eq!(click(&mut ui, refresh), !loading);
    }
}

#[test]
fn file_tiles_wrap_at_compact_width() {
    for width in [280., 480.] {
        let (mut ui, mut list, _) = mount();
        let mut data = frame(1);
        if let Files::Recent { rows, .. } = &mut data.files {
            for token in [21, 22] {
                rows.push(MediaRow {
                    token,
                    title: format!("Voice {token}"),
                    detail: String::new(),
                    kind: MediaKind::Audio,
                    temporary: false,
                    selected: false,
                    enabled: true,
                });
            }
        }
        assert!(list.apply(data));
        let targets = [id(&ui, VIDEO), id(&ui, "Recent Files, Voice 22, Audio")];
        // SAFETY: drain pending changes on this owned UI before layout.
        let mut updates = eidos::Commands::default();
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(&mut ui, &mut updates), 1);
        }
        let mut output = eidos::Frames::default();
        // SAFETY: inspect the layout before the next mutation of this owned UI.
        unsafe {
            assert_eq!(
                eidos::eidos_ui_layout(
                    &mut ui,
                    width,
                    560.,
                    None,
                    std::ptr::null_mut(),
                    &mut output
                ),
                1
            );
            let frames = std::slice::from_raw_parts(output.data, output.len);
            let [first, last] = targets.map(|id| frames.iter().find(|f| f.id == id).unwrap());
            assert_eq!(last.y > first.y, width == 280.);
            assert!(last.x + last.width <= width);
        }
    }
}

#[test]
fn revoked_opening_rejects_even_newer_results() {
    let (mut ui, mut list, log) = mount();
    assert!(list.apply(frame(1)));
    let old = id(&ui, VIDEO);
    list.clear();
    assert!(!list.apply(frame(2)));
    assert!(!list.apply(frame(u64::MAX)));
    assert!(!ui
        .inspect()
        .iter()
        .any(|node| node.text == "Sample.mov" || node.label == TEXT));
    assert!(!click(&mut ui, old));
    assert!(log.borrow().is_empty());
}
