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
            step.set(next);
            Ok(())
        });
        ui
    })
}
