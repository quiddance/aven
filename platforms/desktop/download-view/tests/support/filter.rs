use super::*;
use aven_library_view::LibraryField;
use serde_json::{json, Value};

const NAME: &str = "Filter Downloads";

fn hosts() -> impl Iterator<Item = Host> {
    [
        windows(),
        #[cfg(target_vendor = "apple")]
        Host::Mac,
    ]
    .into_iter()
}

fn header(host: Host, narrow: eidos::Signal<bool>) -> (Ui, DownloadView, LibraryField, Events) {
    let mut ui = Ui::new("Downloads", "space.aven.component", 360., 500.);
    let events = Events::default();
    let output = events.clone();
    let mut field = None;
    let label = LibraryField::header_label(
        aven_library_view::RailSection::Downloads,
        !matches!(host, Host::Windows { .. }),
    )
    .unwrap();
    let view = DownloadView::mount_with_filter(
        &mut ui,
        host,
        WINDOW,
        |_| true,
        narrow,
        |ui| {
            field = LibraryField::mount(ui, &id(90), label, "", false, |_, _, _| true);
        },
        move |revision, life, bytes| {
            output
                .borrow_mut()
                .push((revision, life, String::from_utf8(bytes.to_vec()).unwrap()))
        },
    )
    .unwrap();
    ui.on_snapshot(|_| Ok(()));
    (ui, view, field.unwrap(), events)
}

fn frame_with_filter(token: u64) -> Value {
    json!({"version":1,"window":WINDOW,"token":id(token),"rows":[],
        "filter":{"profiles":["Same","Same"],"profile":2,"status":2,"kind":4}})
}

#[test]
fn checked_submenus_and_narrow_header_preserve_the_field() {
    for host in hosts() {
        let mac = !matches!(host, Host::Windows { .. });
        let narrow = signal(false);
        let (mut ui, mut view, field, events) = header(host, narrow.clone());
        assert!(view.apply(1, 1, frame_with_filter(11).to_string().as_bytes()));
        let mut expected = vec![(0, 1, 0, 1, "All Downloads")];
        if mac {
            expected.push((1, 0, 0, 0, ""));
        }
        expected.extend([
            (2, 0, 0, 1, "Profile"),
            (0, 2, 1, 3, "All Profiles"),
            (0, 3, 1, 3, "Same"),
            (0, 4, 1, 7, "Same"),
            (2, 0, 0, 1, "Status"),
            (0, 5, 1, 3, "All States"),
            (0, 6, 1, 3, "In Progress"),
            (0, 7, 1, 7, "Completed"),
            (0, 8, 1, 3, "Cancelled"),
            (0, 9, 1, 3, "Interrupted"),
            (2, 0, 0, 1, "File Type"),
            (0, 10, 1, 3, "All Types"),
            (0, 11, 1, 3, if mac { "Image" } else { "Images" }),
            (0, 12, 1, 3, "Video"),
            (0, 13, 1, 3, "Audio"),
            (0, 14, 1, 7, if mac { "Document" } else { "Documents" }),
            (0, 15, 1, 3, if mac { "Archive" } else { "Archives" }),
            (0, 16, 1, 3, "Other"),
        ]);
        menu_model::assert_tree(&mut ui, &expected);
        let filter = button(&ui, NAME);
        let label = if mac {
            "Search Downloads…"
        } else {
            "Search Downloads"
        };
        let search = button(&ui, label);
        assert_eq!(ui.inspect().iter().any(|n| n.text == "Filter"), mac);
        narrow.set(true);
        assert!(!ui.inspect().iter().any(|n| n.text == "Filter"));
        assert!(ui.inspect().iter().any(|n| n.text
            == if mac {
                "required:line.3.horizontal.decrease.circle"
            } else {
                "\u{F0DB}"
            }));
        let old = native_menu::open_button(&mut ui, filter, 0);
        assert!(view.apply(2, 1, frame_with_filter(12).to_string().as_bytes()));
        native_menu::invoke(&mut ui, &old, 1);
        assert!(events.borrow().is_empty());
        narrow.set(false);
        assert_eq!(button(&ui, NAME), filter);
        assert_eq!(button(&ui, label), search);
        let menu = native_menu::open_button(&mut ui, filter, 0);
        native_menu::invoke(&mut ui, &menu, 3);
        native_menu::invoke(&mut ui, &menu, 4);
        assert_eq!(
            *events.borrow(),
            [(2, 1, format!("1|{WINDOW}|{}|filter|profile.1", id(12)))]
        );
        let mut plain = frame_with_filter(13);
        plain.as_object_mut().unwrap().remove("filter");
        assert!(view.apply(3, 1, plain.to_string().as_bytes()));
        assert!(!ui.inspect().iter().any(|n| n.label == NAME));
        assert_eq!(field.generation(), Some(0));
    }
}

#[test]
fn empty_profile_options_and_selected_toggle_follow_host() {
    for host in hosts() {
        let mac = !matches!(host, Host::Windows { .. });
        let (mut ui, mut view, _field, events) = header(host, signal(true));
        for (rev, index, verb) in [
            (1, 1, "reset"),
            (2, 2, if mac { "" } else { "profile.0" }),
            (3, 4, "status.1"),
            (4, 14, "kind.6"),
        ] {
            let mut frame = frame_with_filter(10 + rev);
            frame["filter"]["profiles"] = json!([]);
            frame["filter"]["profile"] = json!(0);
            assert!(view.apply(rev, 1, frame.to_string().as_bytes()));
            let filter = button(&ui, NAME);
            let menu = native_menu::open_button(&mut ui, filter, 0);
            native_menu::invoke(&mut ui, &menu, index);
            if verb.is_empty() {
                assert!(events.borrow().is_empty());
            } else {
                assert_eq!(
                    events.take(),
                    [(rev, 1, format!("1|{WINDOW}|{}|filter|{verb}", id(10 + rev)))]
                );
            }
        }
    }
}

#[test]
fn playback_and_filters_share_the_same_grant() {
    let (mut ui, mut view, _field, events) = header(windows(), signal(false));
    for revision in 1..=2 {
        let mut data: Value = serde_json::from_str(frame()).unwrap();
        data["token"] = json!(id(10 + revision));
        data["filter"] = frame_with_filter(11)["filter"].clone();
        assert!(view.apply(revision, 1, data.to_string().as_bytes()));
        let filter = button(&ui, NAME);
        let pause = button(&ui, "Pause Example.txt");
        let menu = native_menu::open_button(&mut ui, filter, 0);
        if revision == 1 {
            click(&mut ui, pause);
        }
        native_menu::invoke(&mut ui, &menu, 1);
        click(&mut ui, pause);
        let output = events.take();
        assert_eq!(output.len(), 1);
        assert!(output[0].2.ends_with(if revision == 1 {
            "|pause"
        } else {
            "|filter|reset"
        }));
    }
}

#[test]
fn invalid_or_unavailable_filter_retires_pending_menu() {
    let first = frame_with_filter(11).to_string();
    for recent in [true, false] {
        let (_ui, mut view, _) = mount_rows(windows(), recent);
        assert!(!view.apply(1, 1, first.as_bytes()));
    }
    for (key, value) in [
        ("profile", json!(3)),
        ("status", json!(5)),
        ("kind", json!(7)),
        ("extra", json!(1)),
        ("profiles", json!(vec!["Same"; 129])),
        ("profiles", json!(["Same", " "])),
        ("profiles", json!(["Same", "a\u{2028}b"])),
        ("profiles", json!(["Same", "x".repeat(257)])),
        ("", Value::Null),
        ("", json!([[], 0, 0, 0])),
    ] {
        let (mut ui, mut view, _field, events) = header(windows(), signal(false));
        assert!(view.apply(1, 1, first.as_bytes()));
        let filter = button(&ui, NAME);
        let menu = native_menu::open_button(&mut ui, filter, 0);
        let mut bad = frame_with_filter(12);
        if key.is_empty() {
            bad["filter"] = value;
        } else {
            bad["filter"][key] = value;
        }
        assert!(!view.apply(2, 1, bad.to_string().as_bytes()));
        native_menu::invoke(&mut ui, &menu, 1);
        assert!(events.borrow().is_empty());
        assert!(!ui.inspect().iter().any(|n| n.label == NAME));
    }
}

fn grouped(token: u64) -> Value {
    let mut frame = frame_with_filter(token);
    frame["rows"] =
        serde_json::from_slice::<Value>(&recent_payload(token, 3)).unwrap()["rows"].take();
    frame["rows"][0]["day"] = json!("Today");
    frame["rows"][2]["day"] = json!("Yesterday");
    frame
}

#[test]
fn days_move_without_replacing_rows_and_empty_results_keep_filters() {
    for host in hosts() {
        let mac = !matches!(host, Host::Windows { .. });
        let (ui, mut view, field, events) = header(host, signal(false));
        assert!(view.apply(1, 1, grouped(11).to_string().as_bytes()));
        let filter = button(&ui, NAME);
        let text_id = |value: &str| {
            ui.inspect()
                .into_iter()
                .find(|n| n.text == value)
                .unwrap()
                .id
        };
        assert!(text_id("Today") < text_id("Row 0"));
        assert!(text_id("Row 1") < text_id("Yesterday") && text_id("Yesterday") < text_id("Row 2"));
        let second = text_id("Row 1");
        let mut next = grouped(12);
        next["rows"][1]["day"] = json!("Last Friday");
        next["rows"][2].as_object_mut().unwrap().remove("day");
        assert!(view.apply(2, 1, next.to_string().as_bytes()));
        assert_eq!(second, text_id("Row 1"));
        assert!(!ui.inspect().iter().any(|n| n.text == "Yesterday"));
        assert!(ui.inspect().iter().any(|n| n.text == "Last Friday"));
        for (revision, reason, title, detail) in [
            (
                3,
                "matches",
                "No Matches",
                "Try another name, source, or filter.",
            ),
            (
                4,
                "downloads",
                "No Downloads Yet",
                "Your downloaded files will appear here.",
            ),
        ] {
            let mut frame = frame_with_filter(10 + revision);
            frame["empty"] = json!(reason);
            assert!(view.apply(revision, 1, frame.to_string().as_bytes()));
            assert_eq!(filter, button(&ui, NAME));
            let nodes = ui.inspect();
            for text in [
                title,
                detail,
                if mac {
                    "required:arrow.down.circle"
                } else {
                    "\u{F009}"
                },
            ] {
                assert!(nodes.iter().any(|n| n.text == text));
            }
            assert!(!nodes
                .iter()
                .any(|n| matches!(n.text.as_str(), "Today" | "Last Friday" | "Row 0")));
        }
        assert_eq!(field.generation(), Some(0));
        assert!(view.apply(5, 1, grouped(15).to_string().as_bytes()));
        assert!(!ui
            .inspect()
            .iter()
            .any(|n| matches!(n.text.as_str(), "No Downloads Yet" | "No Matches")));
        assert!(view.apply(6, 1, b""));
        assert!(!ui.inspect().iter().any(|n| n.text == "Today"));
        assert!(events.borrow().is_empty());
    }
}

#[test]
fn results_only_accept_scoped_day_and_empty_labels() {
    for value in [
        Value::Null,
        json!("\n"),
        json!("x".repeat(257)),
        json!("a\u{2029}b"),
        json!(42),
    ] {
        let mut frame = grouped(11);
        frame["rows"][0]["day"] = value;
        let (_ui, mut view, _field, _) = header(windows(), signal(false));
        assert!(!view.apply(1, 1, frame.to_string().as_bytes()));
    }
    let mut missing = grouped(11);
    missing["rows"][0].as_object_mut().unwrap().remove("day");
    let mut legacy = grouped(11);
    legacy.as_object_mut().unwrap().remove("filter");
    let mut populated = grouped(11);
    populated["empty"] = json!("matches");
    for invalid in [missing, legacy, populated] {
        let (_ui, mut view, _field, _) = header(windows(), signal(false));
        assert!(!view.apply(1, 1, invalid.to_string().as_bytes()));
    }
    for reason in [
        Value::Null,
        json!("media"),
        json!(["downloads"]),
        json!({"matches":null}),
    ] {
        let mut frame = frame_with_filter(11);
        frame["empty"] = reason;
        let (_ui, mut view, _field, _) = header(windows(), signal(false));
        assert!(!view.apply(1, 1, frame.to_string().as_bytes()));
    }
}

#[test]
fn filtered_header_insets_search_and_leaves_a_gap_before_results() {
    for host in hosts() {
        let mac = !matches!(host, Host::Windows { .. });
        let mut empty = frame_with_filter(11);
        empty["empty"] = json!("downloads");
        let icon = if mac {
            "required:arrow.down.circle"
        } else {
            "\u{F009}"
        };
        // The unavailable message and Windows day heading have their own top insets.
        for (data, first, inset) in [
            (empty, icon, 80.),
            (grouped(11), "Today", if mac { 0. } else { 14. }),
        ] {
            let (mut ui, mut view, _field, _events) = header(host.clone(), signal(false));
            assert!(view.apply(1, 1, data.to_string().as_bytes()));
            let nodes = ui.inspect();
            let search = nodes
                .iter()
                .find(|n| n.label.starts_with("Search Downloads"))
                .and_then(|n| n.parent)
                .unwrap();
            let result = nodes.iter().find(|n| n.text == first).unwrap().id;
            let mut frames = eidos::Frames::default();
            // SAFETY: Inspect the first layout of this owned root before another UI call.
            let layout = unsafe {
                assert_eq!(eidos_ui_updates(&mut ui, &mut Commands::default()), 1);
                assert_eq!(
                    eidos::eidos_ui_layout(
                        &mut ui,
                        420.,
                        400.,
                        None,
                        std::ptr::null_mut(),
                        &mut frames
                    ),
                    1
                );
                assert!(frames.len > 0 && !frames.data.is_null());
                std::slice::from_raw_parts(frames.data, frames.len)
            };
            let bounds = |id| layout.iter().find(|f| f.id == id).unwrap();
            let field = bounds(search);
            assert_eq!((field.x, field.y, field.height), (12., 12., 42.));
            assert_eq!(bounds(result).y - inset, field.y + field.height + 12.);
        }
    }
}

#[test]
fn windows_palette_updates_the_empty_library_without_replacing_the_editor() {
    owned::with_app(
        || {
            let (ui, view, field, events) = header(windows(), signal(false));
            (ui, (view, field, events))
        },
        |ui, (mut view, field, events)| check_palette(ui, &mut view, field, events),
    );
}

fn check_palette(ui: &mut Ui, view: &mut DownloadView, field: LibraryField, events: Events) {
    let mut frame = frame_with_filter(11);
    frame["empty"] = json!("downloads");
    assert!(view.apply(1, 1, frame.to_string().as_bytes()));
    let search = button(ui, "Search Downloads");
    let filter = button(ui, NAME);
    let nodes = ui.inspect();
    let frame = nodes
        .iter()
        .find(|n| n.id == search)
        .unwrap()
        .parent
        .unwrap();
    let text = |value: &str| nodes.iter().find(|n| n.text == value).unwrap().id;
    let title = text("No Downloads Yet");
    let secondary = [
        text("\u{F132}"),
        text("\u{F0DB}"),
        text("\u{F009}"),
        text("Your downloaded files will appear here."),
    ];
    updates(ui);
    for (scheme, contrast, ink, muted) in [
        (1, 0, 0x1a202bff, 0x1a202bb8),
        (2, 0, 0xf5f7faff, 0xf5f7fab8),
        (2, 1, 0xfada22ff, 0xfada22ff),
        (2, 0, 0xf5f7faff, 0xf5f7fab8),
    ] {
        let raw: Vec<_> = [2u32, scheme, 1, contrast, 0xfada22ff, 0x102030ff]
            .into_iter()
            .flat_map(u32::to_le_bytes)
            .collect();
        let mut batch = Commands::default();
        // SAFETY: the UI and environment are live throughout both calls.
        // Consume the borrowed batch before invoking the UI again.
        unsafe {
            assert_eq!(
                eidos::eidos_ui_environment(
                    ui,
                    Bytes {
                        data: raw.as_ptr(),
                        len: raw.len()
                    }
                ),
                1
            );
            assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
            assert!(batch.len > 0);
            let changes = std::slice::from_raw_parts(batch.data, batch.len);
            let appearance = |id| {
                &changes
                    .iter()
                    .find(|c| c.op == 5 && c.id == id)
                    .unwrap()
                    .appearance
            };
            assert_eq!(appearance(frame).background_rgba, (ink & 0xffffff00) | 19);
            for id in [search, title] {
                assert_eq!(appearance(id).foreground_rgba, ink);
            }
            for id in secondary {
                assert_eq!(appearance(id).foreground_rgba, muted);
            }
            assert!(changes
                .iter()
                .any(|c| c.op == 49 && c.id == search && c.checked != 0 && c.index == muted));
        }
        assert_eq!(button(ui, "Search Downloads"), search);
        assert_eq!(button(ui, NAME), filter);
        assert_eq!(field.generation(), Some(0));
        assert!(events.borrow().is_empty());
    }
}
