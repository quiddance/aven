//! Synthetic Essentials journey. Both hosts exercise the real sidebar and Space disclosure.
use aven_sidebar_view::{
    footer::{Platform, Space},
    heading::{Heading, HeadingView},
    SidebarView,
};
use eidos::Ui;
use serde_json::json;
use std::{cell::Cell, rc::Rc};

fn id(n: usize) -> String {
    format!("AAAAAAAA-BBBB-CCCC-DDDD-{n:012}")
}

fn page(count: usize) -> Vec<u8> {
    let mut rows = (1..=count)
        .map(|n| {
            json!({"essential":{"tab":{
                "id":id(10+n),"title":format!("Site {n}"),"active":false,"selected":false
            }}})
        })
        .collect::<Vec<_>>();
    rows.extend([
        json!({"pin":{"tab":{"id":id(3),"title":"Pinned","active":false,"selected":false}}}),
        json!({"divider":{}}),
        json!({"newTab":{}}),
    ]);
    serde_json::to_vec(&json!({"version":1,"window":id(0),"space":id(1),
        "pinsCollapsed":false,"rows":rows}))
    .expect("fixed sidebar frame")
}

// The synthetic one-pixel RGBA PNG from eidos-sidebar-check's checkCounts.
const PIXEL: &[u8] = &[
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0,
    0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 208, 204, 125, 249, 31, 0,
    4, 193, 2, 127, 218, 177, 143, 168, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

fn decorate(sidebar: &SidebarView, platform: Platform, count: usize) -> bool {
    let presentation = id(count);
    let mac = platform == Platform::Mac;
    let style = if mac { "mac" } else { "windows" };
    let (site, badge) = if count == 5 { (5, 10) } else { (1, 3) };
    let artwork = |n: usize, kind: &str, bytes: &[u8]| {
        let tab = id(10 + n);
        let frame = json!({
            "version":1,"window":id(0),"space":id(1),"presentation":presentation,
            "revision":1,"tab":tab,"style":style,"kind":kind,"icon":"",
            "label":format!("Essential Site {n}"),
            "help":if mac { format!("Site {n}") } else { String::new() }
        });
        sidebar.apply_essential_icon(
            platform,
            &presentation,
            &tab,
            1,
            Some((frame.to_string().as_bytes(), bytes)),
        )
    };
    let counts = json!({
        "version":1,"window":id(0),"space":id(1),"presentation":presentation,
        "revision":1,"style":style,"counts":[{"tab":id(10 + site),"count":badge}]
    });
    (site == 1 || artwork(1, "globe", &[]))
        && artwork(site, "favicon", PIXEL)
        && sidebar.apply_counts(
            platform,
            &presentation,
            1,
            Some(counts.to_string().as_bytes()),
        )
}

#[derive(Clone, Copy, PartialEq)]
enum Step {
    Initial,
    Activate,
    Shrink,
    Close,
    Retired,
}

/// Transfer or destroy the returned root once on the creating thread.
#[no_mangle]
pub extern "C" fn aven_essentials_probe_create(platform: u32) -> *mut Ui {
    let platform = match platform {
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(|| {
        let mut ui = Ui::new("Essentials", "space.aven.essentialsprobe", 304., 320.);
        let step = Rc::new(Cell::new(Step::Initial));
        let actions = step.clone();
        let toggle = step.clone();
        let markers = ui.host_intents();
        let (sidebar, heading) = SidebarView::mount_with_heading_slot(
            &mut ui,
            move |intent| {
                if actions.replace(Step::Retired) == Step::Activate
                    && intent.wire()
                        == format!("1|{}|{}|{}|tab|{}", id(0), id(1), id(5), id(15)).as_bytes()
                    && markers.send("activate:5")
                {
                    actions.set(Step::Shrink);
                }
            },
            None,
            |ui| HeadingView::mount(ui, move |_| toggle.set(Step::Retired)),
        );
        ui.on_snapshot(move |bytes| {
            let (count, next) = match (step.replace(Step::Retired), bytes) {
                (Step::Initial, b"initial") => (5, Step::Activate),
                (Step::Shrink, b"shrink") => (2, Step::Close),
                (Step::Close, b"close") => {
                    sidebar.apply_with_heading(&heading, &id(0), &id(1), None);
                    return Ok(());
                }
                _ => return Err("Unexpected Essentials step".into()),
            };
            let header = Heading {
                window: id(0),
                presentation: id(count),
                platform,
                space: Space {
                    id: id(1),
                    label: "Work".into(),
                    icon: "\u{F042}".into(),
                },
                collapsed: false,
                enabled: true,
            };
            if !sidebar.apply_with_heading(&heading, &id(0), &id(1), Some((header, &page(count)))) {
                return Err("Rejected Essentials frame".into());
            }
            if !decorate(&sidebar, platform, count) {
                return Err("Rejected Essentials artwork or counts".into());
            }
            step.set(next);
            Ok(())
        });
        ui
    })
}
