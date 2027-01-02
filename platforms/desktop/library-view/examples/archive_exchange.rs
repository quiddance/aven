//! In-memory exchange with the Swift Library owner. No native window or restore.
use aven_library_view::{ArchiveSearch, ArchiveView, SearchFrame, SearchIssue};
use eidos::{eidos_ui_event, Bytes, Ui};
use std::cell::RefCell;
use std::io::{self, BufRead, Read, Write};
use std::rc::Rc;

fn line() -> String {
    let mut data = String::new();
    io::stdin().lock().take(4097).read_line(&mut data).unwrap();
    assert_eq!(data.pop(), Some('\n'));
    data
}

fn click(ui: &mut Ui, id: u32) {
    // SAFETY: the local root and empty payload live throughout synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        );
    }
}

fn search(label: &str, focus: bool, empty: &str) {
    let mut ui = Ui::new("Archive", "space.aven.component", 480., 600.);
    let opening = line();
    let mut search = ArchiveSearch::mount(
        &mut ui,
        &opening,
        label,
        focus,
        |generation, text, clear| {
            let long = long_query();
            let (expected, kind) = match generation {
                1 => ("other-private", "edit"),
                2 => ("no-such-row", "edit"),
                3 => (long.as_str(), "edit"),
                4 => ("", "clear"),
                _ => panic!("unexpected edit"),
            };
            assert!(text == expected, "unexpected committed edit");
            assert_eq!(clear, kind == "clear");
            println!("{generation}|{kind}");
            io::stdout().flush().unwrap();
            line() == "accepted"
        },
        move |generation, intent| {
            assert!(generation == 4 || (focus && generation == 1));
            let mut out = io::stdout().lock();
            out.write_all(&intent.wire()).unwrap();
            out.write_all(b"\n").unwrap();
            out.flush().unwrap();
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut field = None;
    let long = long_query();
    let edits = ["other-private", "no-such-row", long.as_str(), ""];
    for (generation, row_count) in [2, 1, 0, 0, 2].into_iter().enumerate() {
        let header = line();
        let parts: Vec<_> = header.split('|').collect();
        assert_eq!(parts.len(), 5);
        let issue = match parts[4] {
            "ok" => None,
            "too-long" => Some(SearchIssue::QueryTooLong),
            _ => panic!("invalid status"),
        };
        let too_long = issue.is_some();
        assert_eq!(parts[1], generation.to_string());
        assert_eq!(parts[3], "1");
        let frame = line();
        assert!(search.apply_with_issue(
            SearchFrame {
                opening: parts[0],
                generation: generation as u64,
                session: parts[2],
                revision: 1,
                body: Some(frame.as_bytes()),
            },
            empty,
            |s| {
                if s == 1700000000. {
                    "earlier"
                } else {
                    "recent"
                }
                .into()
            },
            issue
        ));
        let nodes = ui.inspect();
        let editor = nodes.iter().find(|n| n.label == label).unwrap();
        assert_eq!(*field.get_or_insert(editor.id), editor.id);
        let rows: Vec<_> = nodes
            .iter()
            .filter(|n| n.label.starts_with("Restore Report,"))
            .collect();
        assert_eq!(rows.len(), row_count);
        assert_eq!(
            nodes.iter().any(|n| n.text == empty),
            row_count == 0 && !too_long
        );
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.text == "Search Archived Tabs is too long."),
            too_long
        );
        if row_count > 0 {
            assert!(rows[0].label.ends_with("earlier"));
        }
        if focus && generation == 1 {
            let target = rows[0].id;
            click(&mut ui, target);
            let busy = line();
            assert!(search.apply(
                SearchFrame {
                    opening: parts[0],
                    generation: 1,
                    session: parts[2],
                    revision: 2,
                    body: Some(busy.as_bytes()),
                },
                empty,
                |_| "earlier".into()
            ));
            assert!(ui
                .inspect()
                .iter()
                .any(|n| n.id == target && n.label == rows[0].label));
            // The next message must be the edit. An actionable busy row would send a second selection.
            click(&mut ui, target);
        }
        match generation {
            0..=2 => {
                let query = edits[generation];
                let bytes = Bytes {
                    data: query.as_ptr(),
                    len: query.len(),
                };
                // SAFETY: this peer owns the live UI and the input outlives dispatch.
                assert_eq!(
                    unsafe { eidos_ui_event(&mut ui, editor.id, 1, bytes, 0) },
                    1
                );
                if let Some(row) = rows.first() {
                    click(&mut ui, row.id);
                }
                assert!(!ui.inspect().iter().any(|n| n.label.starts_with("Restore ")));
            }
            3 => click(
                &mut ui,
                nodes.iter().find(|n| n.text == "Clear Search").unwrap().id,
            ),
            _ => {
                assert!(editor.text.is_empty());
                click(&mut ui, rows[0].id);
            }
        }
        if generation < 4 {
            let applied = ui
                .inspect()
                .into_iter()
                .find(|n| n.id == editor.id)
                .unwrap();
            assert!(applied.text == edits[generation]);
            println!("{}|applied", generation + 1);
            io::stdout().flush().unwrap();
        }
    }
}

fn long_query() -> String {
    "é".repeat(256) + "x"
}

fn history(earlier: bool) {
    let mut ui = Ui::new("History", "space.aven.component", 660., 520.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = aven_library_view::HistoryView::mount(&mut ui, &line(), move |bytes| {
        output.borrow_mut().push(bytes.to_vec());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut stale = None;
    for (step, target) in [
        "Older",
        "Newer",
        "Visit 99, https://visits.invalid/99, Today",
        "Clear Recent History…",
        if earlier { "Earlier History" } else { "Done" },
        "Done",
    ]
    .into_iter()
    .enumerate()
    {
        let mut frame = String::new();
        io::stdin()
            .lock()
            .take(32_769)
            .read_line(&mut frame)
            .unwrap();
        assert_eq!(frame.pop(), Some('\n'));
        assert!(view.apply(step as u64 + 1, Some(frame.as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().any(|n| n.label == "Earlier History"), earlier);
        let count = nodes
            .iter()
            .filter(|n| n.label.starts_with("Visit "))
            .count();
        assert_eq!(count, [100, 1, 100, 0, 0, 0][step]);
        if let Some(previous) = stale {
            click(&mut ui, previous);
            assert!(events.borrow().is_empty());
        }
        let id = nodes.iter().find(|n| n.label == target).unwrap().id;
        stale = Some(id);
        click(&mut ui, id);
        click(&mut ui, id);
        let sent = events.take();
        let [event] = sent.as_slice() else {
            panic!("Expected one history action")
        };
        let mut out = io::stdout().lock();
        out.write_all(event).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
    }
}

fn history_search(earlier: bool) {
    let mut ui = Ui::new("History", "space.aven.component", 660., 520.);
    let session = line();
    let expected = session.clone();
    let mut view = aven_library_view::HistoryView::mount_with_search(
        &mut ui,
        &session,
        move |id, generation, text| {
            assert_eq!(id, expected);
            assert!(matches!(
                (generation, text.as_str()),
                (1, "missing") | (2, "") | (3, "gone")
            ));
            println!("edit|{generation}");
            io::stdout().flush().unwrap();
            line() == "accepted"
        },
        |event| {
            let mut out = io::stdout().lock();
            out.write_all(event).unwrap();
            out.write_all(b"\n").unwrap();
            out.flush().unwrap();
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut field = None;
    for revision in 1..=5 {
        let frame = line();
        assert!(view.apply(revision, Some(frame.as_bytes())));
        let nodes = ui.inspect();
        assert_eq!(nodes.iter().any(|n| n.label == "Earlier History"), earlier);
        let editor = nodes.iter().find(|n| n.label == "Search history").unwrap();
        assert_eq!(*field.get_or_insert(editor.id), editor.id);
        assert_eq!(
            editor.text,
            if matches!(revision, 2 | 3) {
                "missing"
            } else {
                ""
            }
        );
        let visit = nodes.iter().find(|n| n.label.starts_with("First,"));
        assert_eq!(visit.is_some(), matches!(revision, 1 | 5));
        assert_eq!(
            nodes.iter().any(|n| n.text == "Loading History"),
            matches!(revision, 2 | 4)
        );
        assert_eq!(
            nodes
                .iter()
                .any(|n| n.text == "No matching visits in the past 90 days."),
            revision == 3
        );
        if revision == 5 && earlier {
            click(&mut ui, visit.unwrap().id);
        } else if matches!(revision, 1 | 3 | 5) {
            let text = match revision {
                1 => "missing",
                3 => "",
                _ => "gone",
            };
            let bytes = Bytes {
                data: text.as_ptr(),
                len: text.len(),
            };
            // SAFETY: this peer owns the local synthetic UI and text throughout dispatch.
            assert_eq!(
                unsafe { eidos_ui_event(&mut ui, editor.id, 1, bytes, 0) },
                1
            );
            if let Some(visit) = visit {
                click(&mut ui, visit.id);
            }
        }
    }
    if !earlier {
        for revision in [6, 7] {
            let frame = line();
            assert!(view.apply(revision, Some(frame.as_bytes())));
            let nodes = ui.inspect();
            assert!(nodes.iter().any(|n| n.text == "Profile unavailable"));
            assert!(!nodes
                .iter()
                .any(|n| n.label == "Search history" || n.label.starts_with("First,")));
            if revision == 7 {
                click(
                    &mut ui,
                    nodes.iter().find(|n| n.label == "Done").unwrap().id,
                );
            }
        }
    }
}

fn folder_preview() {
    use aven_library_view::FolderPreview;
    for submit in [false, true] {
        let mut ui = Ui::new("Folder", "space.aven.component", 240., 380.);
        let session = line();
        let opening = session.clone();
        let queries = ["unmatched", "/two"];
        let mut view = FolderPreview::mount(
            &mut ui,
            &session,
            move |id, generation, query| {
                assert_eq!(id, opening);
                assert_eq!(query, queries[generation as usize - 1]);
                println!("edit|{generation}");
                io::stdout().flush().unwrap();
                true
            },
            |bytes| {
                let mut out = io::stdout().lock();
                out.write_all(bytes).unwrap();
                out.write_all(b"\n").unwrap();
                out.flush().unwrap();
            },
        )
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let apply = |view: &mut FolderPreview, revision| {
            let frame = line();
            assert!(!frame.contains("https://folder.invalid"));
            assert!(view.apply(revision, Some(frame.as_bytes())));
        };
        apply(&mut view, 1);
        let field = |ui: &Ui| {
            ui.inspect()
                .into_iter()
                .find(|n| n.label == "Search Work")
                .unwrap()
                .id
        };
        let rows = |ui: &Ui| {
            ui.inspect()
                .into_iter()
                .filter(|n| n.kind == 15 && n.label.contains("Report"))
                .map(|n| n.id)
                .collect::<Vec<_>>()
        };
        let ids = rows(&ui);
        assert_eq!(ids.len(), 2);
        if !submit {
            click(&mut ui, ids[1]);
            continue;
        }
        let input = field(&ui);
        let focus = [1u32.to_le_bytes(), input.to_le_bytes(), 0u32.to_le_bytes()].concat();
        let bytes = |data: &[u8]| Bytes {
            data: data.as_ptr(),
            len: data.len(),
        };
        // SAFETY: the field and each borrowed input stay live through synchronous dispatch.
        unsafe {
            assert_eq!(eidos::eidos_ui_focus(&mut ui, bytes(&focus)), 1);
            for (index, query) in queries.iter().enumerate() {
                assert_eq!(
                    eidos_ui_event(&mut ui, input, 1, bytes(query.as_bytes()), 0),
                    1
                );
                apply(&mut view, index as u64 + 2);
                assert_eq!(field(&ui), input);
                assert_eq!(rows(&ui).len(), index);
                if index == 0 {
                    assert!(ui.inspect().iter().any(|n| n.text == "No matching tabs"));
                }
            }
            assert_eq!(eidos_ui_event(&mut ui, input, 3, Bytes::default(), 0), 1);
        }
    }
}

fn main() {
    let session = line();
    let mut ui = Ui::new("Archive", "space.aven.component", 480., 600.);
    let events = Rc::new(RefCell::new(Vec::new()));
    let output = events.clone();
    let mut view = ArchiveView::mount(&mut ui, &session, move |intent| {
        output.borrow_mut().push(intent.wire());
    })
    .unwrap();
    ui.on_snapshot(|_| Ok(()));

    let mut previous = None;
    for revision in 1..=3 {
        let frame = line();
        assert!(view.apply(
            revision,
            Some(frame.as_bytes()),
            "No Archived Tabs",
            |seconds| {
                if seconds == 1700000000. {
                    "earlier"
                } else {
                    assert_eq!(seconds, 1700000002.);
                    "recent"
                }
                .into()
            }
        ));
        let nodes = ui.inspect();
        let row = |age: &str| {
            let label = format!("Restore Report, archive.invalid · {age}");
            nodes.iter().find(|node| node.label == label).unwrap().id
        };
        let ids = [row("earlier"), row("recent")];
        assert_ne!(ids[0], ids[1]);
        if let Some(old) = previous.replace(ids) {
            assert_eq!(ids, old);
        }
        let selected = usize::from(revision == 3);
        for index in [selected, selected, 1 - selected] {
            click(&mut ui, ids[index]);
        }
        let sent = events.take();
        if revision == 2 {
            assert!(sent.is_empty());
            continue;
        }
        let [event] = sent.as_slice() else {
            panic!("Expected one selection")
        };
        let mut out = io::stdout().lock();
        out.write_all(event).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
    }
    search("Search Archived Tabs…", false, "No Archived Tabs");
    search("Search Archived Tabs", true, "No Matches");
    history(true);
    history(false);
    history_search(true);
    history_search(false);
    folder_preview();
    folder_preview();
    dynamic_preview("mac");
    dynamic_preview("windows");
}

fn dynamic_preview(style: &str) {
    let mut ui = Ui::new("Preview", "space.aven.component", 340., 480.);
    let session = line();
    let log = Rc::new(RefCell::new(Vec::new()));
    let sink = log.clone();
    let mut view =
        aven_library_view::DynamicEssentialPreview::mount(&mut ui, &session, move |bytes| {
            sink.borrow_mut().push(bytes.to_owned());
        })
        .unwrap();
    ui.on_snapshot(|_| Ok(()));
    let mut previous = None;
    for revision in 1..=4 {
        let frame = line();
        assert!(!frame.contains("http"));
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&frame).unwrap()["style"],
            style
        );
        assert!(view.apply(revision, Some(frame.as_bytes())));
        let nodes = ui.inspect();
        for text in ["Gmail", "Unread mail"] {
            assert!(nodes.iter().any(|n| n.text == text));
        }
        let reports: Vec<_> = nodes
            .iter()
            .filter(|n| n.label == "Open Report")
            .map(|n| n.id)
            .collect();
        if revision == 1 {
            assert!(reports.is_empty());
        } else {
            assert_eq!(reports.len(), 2);
            for text in ["First", "Second"] {
                assert!(nodes.iter().any(|n| n.text == text));
            }
        }
        if let Some(old) = previous {
            click(&mut ui, old);
        }
        previous = reports.last().copied();
        let refresh = nodes
            .iter()
            .find(|n| n.label == "Refresh Preview")
            .unwrap()
            .id;
        click(&mut ui, if revision == 4 { reports[1] } else { refresh });
        if revision == 1 || revision == 3 {
            assert!(log.borrow().is_empty());
        } else {
            assert_eq!(log.borrow().len(), 1);
            let mut out = io::stdout().lock();
            out.write_all(&log.borrow_mut().pop().unwrap()).unwrap();
            out.write_all(b"\n").unwrap();
            out.flush().unwrap();
        }
    }
}
