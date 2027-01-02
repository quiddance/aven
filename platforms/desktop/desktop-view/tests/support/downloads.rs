use super::*;
use aven_download_view::Host as DownloadHost;
#[path = "../../../settings-view/tests/support/native_menu.rs"]
mod menu;

const ACTIONS: &str = "Actions for Example.txt";
const BACK: &str = "Back to Browser";
const FILTER: &str = "Filter Downloads";

fn styles() -> impl Iterator<Item = Host> {
    [
        #[cfg(target_vendor = "apple")]
        Host::Mac,
        Host::Windows,
    ]
    .into_iter()
}

fn prompt(host: Host) -> &'static str {
    aven_library_view::LibraryField::header_label(
        aven_library_view::RailSection::Downloads,
        matches!(host, Host::Mac),
    )
    .unwrap()
}
fn host_ui(host: Host) -> Ui {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let host = match host {
        #[cfg(target_vendor = "apple")]
        Host::Mac => DownloadHost::Mac,
        #[cfg(not(target_vendor = "apple"))]
        Host::Mac => unreachable!(),
        Host::Windows => DownloadHost::Windows {
            animations_enabled: eidos::signal(false),
        },
    };
    aven_desktop_view::mount_window_with_downloads(
        &mut ui,
        WINDOW.into(),
        host,
        |root, opening, generation, text, clear| {
            assert_eq!(opening, OPEN);
            matches!(
                (root, generation, text, clear),
                (2, 1, "absent", false) | (3, 2, "", true)
            )
        },
        eidos::signal(false),
        |_| true,
    )
    .unwrap();
    ui
}

fn token(root: u64) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-0000000002{root:02}")
}

fn drawer(host: Host, root: u64, generation: u64, revision: u64) -> Value {
    let mut frame = combined(root);
    // The sixth toolbar fixture normally navigates away from the page.
    if root == 6 {
        let mut navigation = combined(5)["content"]["toolbar"]["navigation"].take();
        navigation["token"] = json!("AAAAAAAA-BBBB-CCCC-DDDD-000000000026");
        frame["content"]["toolbar"]["navigation"] = navigation;
    }
    frame["content"]["commands"] = Value::Null;
    let mut body = json!({"version":1,"window":WINDOW,"token":token(root),
        "filter":{"profiles":["Work"],"profile":0,"status":1,"kind":0},
        "rows":[{"id":OTHER,"day":"Today","title":"Example.txt","status":"Downloading",
        "running":true,"progress":0.25,"actions":[{"action":"pause","name":"Pause Example.txt","label":"Pause"}],
        "menu":[{"action":"pause","label":"Pause","enabled":true}]}]});
    if generation == 1 {
        body["rows"] = json!([]);
        body["empty"] = json!("matches");
    }
    frame["content"]["downloads"] = json!({"opening":OPEN,"style":if matches!(host,Host::Mac){"mac"}else{"windows"},
        "width":420,"generation":generation,"searching":generation==1,"revision":revision,
        "lifetime":generation+1,"body":body});
    frame
}

#[test]
fn retained_downloads_filter_search_and_back_revoke_siblings() {
    for host in styles() {
        let mut ui = host_ui(host);
        assert!(send(&mut ui, &decorations::decorated(host, 1)));
        let stable = |ui: &Ui| {
            (
                node(ui, "Find in page").id,
                back_button(ui),
                ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id,
            )
        };
        let before = stable(&ui);
        let tab = node(&ui, "Regular").id;
        eidos::batch(|| {
            assert!(send(&mut ui, &drawer(host, 2, 0, 1)));
            event(&mut ui, tab, 0, "");
        });
        assert!(drain(&mut ui).is_empty());
        let editor = node(&ui, prompt(host)).id;
        let old = node(&ui, ACTIONS).id;
        let back = node(&ui, BACK).id;
        eidos::batch(|| {
            event(&mut ui, editor, 1, "absent");
            event(&mut ui, back, 0, "");
        });
        assert!(drain(&mut ui).is_empty());
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != ACTIONS && n.label != FILTER));
        let mut next = drawer(host, 3, 1, 2);
        next["content"]["downloads"]["lifetime"] = json!(1);
        assert!(!send(&mut ui, &next));
        assert!(!send(&mut ui, &drawer(host, 3, 0, 2)));
        assert!(send(&mut ui, &drawer(host, 3, 1, 2)));
        assert!(ui.inspect().iter().any(|n| n.text == "No Matches"));
        let clear = node(&ui, "Clear Search").id;
        event(&mut ui, clear, 0, "");
        assert!(send(&mut ui, &drawer(host, 4, 2, 3)));
        assert_eq!(node(&ui, prompt(host)).id, editor);
        assert_ne!(node(&ui, ACTIONS).id, old);
        let filter = node(&ui, FILTER).id;
        let reset = menu::open_button(&mut ui, filter, 0);
        menu::invoke(&mut ui, &reset, 1);
        event(&mut ui, back, 0, "");
        let intents = drain(&mut ui);
        assert_eq!(intents.len(), 1);
        assert_eq!(intents[0]["kind"], "downloads");
        assert_eq!(
            intents[0]["payload"],
            format!("1|{OPEN}|2|action|1|{WINDOW}|{}|filter|reset", token(4))
        );
        assert!(send(&mut ui, &drawer(host, 5, 2, 4)));
        assert_eq!(stable(&ui), before);
        let actions = node(&ui, ACTIONS).id;
        let pause = menu::open_button(&mut ui, actions, 0);
        menu::invoke(&mut ui, &pause, 1);
        assert_eq!(
            drain(&mut ui)[0]["payload"],
            format!(
                "1|{OPEN}|2|action|1|{WINDOW}|{}|{OTHER}|menu.pause",
                token(5)
            )
        );
        assert!(send(&mut ui, &drawer(host, 6, 2, 5)));
        event(&mut ui, back, 0, "");
        event(&mut ui, editor, 1, "old");
        let intents = drain(&mut ui);
        assert_eq!(intents.len(), 1);
        assert_eq!(intents[0]["payload"], format!("1|{OPEN}|2|back"));
        assert!(ui.inspect().iter().all(|n| n.label != prompt(host)));
    }
}

#[test]
fn fresh_sidebar_does_not_reauthorize_retired_tokens_or_openings() {
    for host in styles() {
        let mut ui = host_ui(host);
        assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
        let old = node(&ui, BACK).id;
        let editor = node(&ui, prompt(host)).id;
        let replacement = |root, revision| {
            let mut f = drawer(host, root, 0, revision);
            f["content"]["downloads"]["opening"] = json!(TOKEN);
            f
        };
        assert!(!send(&mut ui, &replacement(2, 1)));
        eidos::batch(|| {
            assert!(send(&mut ui, &decorations::decorated(host, 2)));
            let mut stale = replacement(3, 1);
            stale["content"]["downloads"]["body"]["token"] = json!(token(1));
            assert!(!send(&mut ui, &stale));
            assert!(send(&mut ui, &replacement(3, 1)));
            event(&mut ui, old, 0, "");
            event(&mut ui, editor, 1, "late");
        });
        assert!(drain(&mut ui).is_empty());
        assert_ne!(node(&ui, prompt(host)).id, editor);
        assert!(send(&mut ui, &replacement(4, 2)));
        let mut stale = replacement(5, 3);
        stale["content"]["downloads"]["body"]["token"] = json!(token(3));
        assert!(!send(&mut ui, &stale));
        assert!(send(&mut ui, &decorations::decorated(host, 5)));
        assert!(!send(&mut ui, &drawer(host, 6, 0, 1)));
    }
}

#[test]
fn malformed_or_mixed_drawers_retire_current_controls() {
    for host in styles() {
        for (path, value) in [
            ("/body/window", json!(OTHER)),
            ("/body/filter", Value::Null),
            ("/revision", Value::Null),
            ("/lifetime", json!(0)),
            ("/style", json!("other")),
            ("/width", json!(481)),
            ("/body/rows", json!([])),
            ("/body/rows/0/running", json!(false)),
            ("", Value::Null),
        ] {
            let mut ui = host_ui(host);
            assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
            let old = node(&ui, BACK).id;
            let mut bad = drawer(host, 2, 0, 2);
            if path.is_empty() {
                bad["content"]["archive"] = json!({});
            } else {
                *bad["content"]["downloads"].pointer_mut(path).unwrap() = value;
            }
            assert!(!send(&mut ui, &bad));
            event(&mut ui, old, 0, "");
            assert!(drain(&mut ui).is_empty(), "{path}");
            assert!(!ui.inspect().iter().any(|n| n.label == ACTIONS), "{path}");
        }
    }
}

#[test]
fn footer_is_only_a_request_and_windows_still_targets_the_flyout() {
    for host in styles() {
        let mut ui = host_ui(host);
        assert!(send(&mut ui, &footer::footer(host, 1)));
        let downloads = node(&ui, "Downloads").id;
        event(&mut ui, downloads, 0, "");
        let intents = drain(&mut ui);
        let target = if matches!(host, Host::Mac) {
            "libraryDownloads"
        } else {
            "downloads"
        };
        assert_eq!(intents.len(), 1);
        assert_eq!(intents[0]["kind"], "footer");
        assert_eq!(
            intents[0]["payload"],
            format!("1|{WINDOW}|{SPACE}|{TOKEN}|{target}")
        );
        assert!(!ui.inspect().iter().any(|n| n.label == prompt(host)));
    }
}

#[test]
fn edit_during_progress_refresh_keeps_field_and_withdraws_old_projection() {
    for host in styles() {
        let mut ui = host_ui(host);
        assert!(send(&mut ui, &drawer(host, 1, 0, 1)));
        let editor = node(&ui, prompt(host)).id;
        let actions = node(&ui, ACTIONS).id;
        let pause = menu::open_button(&mut ui, actions, 0);
        eidos::batch(|| {
            assert!(send(&mut ui, &drawer(host, 2, 0, 2)));
            event(&mut ui, editor, 1, "absent");
            menu::invoke(&mut ui, &pause, 1);
        });
        assert!(drain(&mut ui).is_empty());
        assert!(ui
            .inspect()
            .iter()
            .all(|n| n.label != ACTIONS && n.label != FILTER));
        assert!(send(&mut ui, &drawer(host, 3, 1, 3)));
        assert_eq!(node(&ui, prompt(host)).id, editor);
        assert!(ui.inspect().iter().any(|n| n.text == "No Matches"));
    }
}

#[test]
fn scrolling_results_leave_the_header_and_page_in_place() {
    use super::{
        overlays::{layout, Geometry},
        sidebar_scroll::scroller,
    };
    for host in styles() {
        let mut ui = host_ui(host);
        let mut f = drawer(host, 1, 0, 1);
        let rows = f["content"]["downloads"]["body"]["rows"]
            .as_array_mut()
            .unwrap();
        for i in 1..16 {
            let mut row = rows[0].clone();
            row["id"] = json!(token(i + 20));
            row["title"] = json!(format!("Item {i}"));
            rows.push(row);
        }
        assert!(send(&mut ui, &f));
        let first = node(&ui, ACTIONS).id;
        let last = node(&ui, "Actions for Item 15").id;
        let list = scroller(&ui, first).unwrap();
        assert_eq!(scroller(&ui, last), Some(list));
        let header = node(&ui, prompt(host)).id;
        assert!(scroller(&ui, header).is_none());
        let mut bounds = Geometry::new();
        layout(&mut ui, (760., 410.), &mut bounds);
        let view = bounds[&list];
        assert!(view.y >= bounds[&header].y + bounds[&header].height);
        assert!(view.height > 0. && view.y + view.height <= 410., "{view:?}");
        assert!(bounds[&last].y - bounds[&first].y > view.height);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        assert_eq!(bounds[&page].x, 420.);
        assert!(bounds[&page].width >= 240.);
    }
}
