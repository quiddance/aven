use super::*;
use eidos::{eidos_ui_layout, eidos_ui_updates, Commands, Frame, Frames, UiSize};
use std::collections::HashMap;

fn data(order: &[usize]) -> Value {
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let rows = data["rows"].as_array_mut().unwrap();
    rows.splice(
        0..1,
        order.iter().map(|i| {
            json!({"essential":{"tab":{
                "id":id(101+i),"title":format!("Site {i}"),"active":false,"selected":false
            }}})
        }),
    );
    data
}

unsafe extern "C" fn measure(_: *mut std::ffi::c_void, _: u32, _: f32, _: f32) -> UiSize {
    UiSize {
        width: 120.,
        height: 16.,
    }
}

// Retain unchanged absolute frames across deliveries and viewport resizes.
fn layout(ui: &mut Ui, width: f32, frames: &mut HashMap<u32, Frame>) {
    let mut changed = Frames::default();
    // SAFETY: Copy the layout before any subsequent call on this owned root.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut Commands::default()), 1);
        assert_eq!(
            eidos_ui_layout(
                ui,
                width,
                720.,
                Some(measure),
                std::ptr::null_mut(),
                &mut changed
            ),
            1
        );
        for i in 0..changed.len {
            let frame = *changed.data.add(i);
            frames.insert(frame.id, frame);
        }
    }
}

#[test]
fn grid_reflows_in_owner_order_without_replacing_tiles_or_neighbors() {
    let (mut ui, view, events) = mount();
    let peers = |ui: &Ui| ["Pinned", "Regular", "New Tab"].map(|name| node(ui, name));
    let before = peers(&ui);
    let mut frames = HashMap::new();
    let mut retained = HashMap::new();
    let mut order = Vec::new();
    for count in (0..=12).chain([12, 3, 0]) {
        if count == 12 && order.len() == 12 {
            order.reverse();
        } else {
            order = (0..count).collect();
        }
        let bytes = serde_json::to_vec(&data(&order)).unwrap();
        assert!(view.apply(W, S, Some((TOKEN, &bytes))));
        assert_eq!(peers(&ui), before);
        assert_eq!(
            ui.inspect()
                .iter()
                .filter(|n| n.label.starts_with("Essential "))
                .count(),
            count
        );
        for width in [304., 244.] {
            layout(&mut ui, width, &mut frames);
            let columns = count.clamp(1, 4);
            let step = (width + 8.) / columns as f32;
            for (i, site) in order.iter().enumerate() {
                let tile = node(&ui, &format!("Essential Site {site}"));
                assert_eq!(*retained.entry(*site).or_insert(tile), tile);
                let frame = frames[&tile];
                assert_eq!(
                    (frame.x, frame.y),
                    ((i % columns) as f32 * step, (i / columns) as f32 * 60.)
                );
                assert_eq!((frame.width, frame.height), (step - 8., 52.));
            }
            let bottom = count.div_ceil(columns).max(1) * 60 - 8;
            assert_eq!(frames[&before[0]].y, bottom as f32);
        }
        if let Some(site) = order.first() {
            assert_eq!(click(&mut ui, retained[site]), 1);
            assert!(events.borrow_mut().pop().unwrap().action == Action::Activate(id(101 + site)));
        }
    }
    for &tile in retained.values() {
        assert_eq!(click(&mut ui, tile), 0);
    }
    assert!(events.borrow().is_empty());
}

#[test]
fn tile_refresh_updates_selection_and_rejects_stale_and_withdrawn_clicks() {
    let (mut ui, view, events) = mount();
    let mail = node(&ui, "Essential Mail");
    let mut next: Value = serde_json::from_slice(DATA).unwrap();
    next["rows"][8]["split"]["panes"][1]["active"] = json!(false);
    let tab = &mut next["rows"][0]["essential"]["tab"];
    tab["selected"] = json!(true);
    tab["active"] = json!(true);
    tab["title"] = json!("  ");
    let bytes = serde_json::to_vec(&next).unwrap();
    batch(|| {
        assert!(view.apply(W, S, Some((&id(43), &bytes))));
        click(&mut ui, mail);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(
        node(&ui, "Essential Untitled Tab, Active, in tab selection"),
        mail
    );
    assert_eq!(click(&mut ui, mail), 1);
    assert_eq!(
        events.borrow_mut().pop().unwrap().wire(),
        format!("1|{W}|{S}|{}|tab|{}", id(43), id(2)).as_bytes()
    );
    batch(|| {
        assert!(!view.apply(W, S, None));
        assert!(view.apply(W, S, Some((&id(43), &bytes))));
        click(&mut ui, mail);
    });
    assert_ne!(
        node(&ui, "Essential Untitled Tab, Active, in tab selection"),
        mail
    );
    assert_eq!(click(&mut ui, mail), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn old_placement_cannot_activate_the_same_tab_in_a_new_group() {
    let (mut ui, view, events) = mount();
    let mail = node(&ui, "Essential Mail");
    let pin = node(&ui, "Pinned");
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let rows = data["rows"].as_array_mut().unwrap();
    let mail_tab = rows[0]["essential"]["tab"].take();
    let pin_tab = rows[1]["pin"]["tab"].take();
    rows[0]["essential"]["tab"] = pin_tab;
    rows[1]["pin"]["tab"] = mail_tab;
    batch(|| {
        assert!(view.apply(W, S, Some((TOKEN, &serde_json::to_vec(&data).unwrap()))));
        click(&mut ui, mail);
        click(&mut ui, pin);
    });
    assert!(events.borrow().is_empty());
    assert_eq!(click(&mut ui, mail), 0);
    assert_eq!(click(&mut ui, pin), 0);
    let fresh = node(&ui, "Essential Pinned");
    assert_eq!(click(&mut ui, fresh), 1);
    assert!(events.borrow()[0].action == Action::Activate(id(3)));
}

const EMPTY_ESSENTIALS: &str = "Drag tabs here for Essentials";
const EMPTY_PINS: &str = "Drag tabs here to pin";

fn guidance(ui: &Ui, text: &str) -> Option<eidos::NodeSnapshot> {
    let mut matches = ui.inspect().into_iter().filter(|n| n.text == text);
    let label = matches.next();
    assert!(matches.next().is_none());
    label
}

#[test]
fn empty_sections_are_passive_and_keep_their_place_around_the_heading() {
    use aven_sidebar_view::{
        footer::{Platform, Space},
        heading::{Heading, HeadingView},
    };
    for (platform, pin_height) in [(Platform::Mac, 37.), (Platform::Windows, 40.)] {
        let mut ui = Ui::new("Sidebar", "space.aven.component", 300., 720.);
        let (view, heading) = SidebarView::mount_with_heading_slot(
            &mut ui,
            |_| panic!("passive label sent an intent"),
            None,
            |ui| HeadingView::mount(ui, |_| panic!("passive label toggled the heading")),
        );
        ui.on_snapshot(|_| Ok(()));
        let header = Heading {
            window: W.into(),
            presentation: TOKEN.into(),
            platform,
            space: Space {
                id: S.into(),
                label: "Work".into(),
                icon: "\u{F042}".into(),
            },
            collapsed: false,
            enabled: true,
        };
        let source: Value = serde_json::from_slice(DATA).unwrap();
        let apply = |placements: &[usize], collapsed| {
            let mut data = source.clone();
            data["rows"].as_array_mut().unwrap().splice(
                0..5,
                placements.iter().map(|index| source["rows"][index].clone()),
            );
            data["pinsCollapsed"] = json!(collapsed);
            assert!(view.apply_with_heading(
                &heading,
                W,
                S,
                Some((
                    Heading {
                        collapsed,
                        ..header.clone()
                    },
                    &serde_json::to_vec(&data).unwrap()
                ))
            ));
        };
        let absent = |ui: &Ui| {
            assert!(guidance(ui, EMPTY_ESSENTIALS).is_none());
            assert!(guidance(ui, EMPTY_PINS).is_none());
        };
        absent(&ui);
        apply(&[], false);
        let neighbors = |ui: &Ui| ["Work", "New Tab", "Regular"].map(|label| node(ui, label));
        let before = neighbors(&ui);
        let mut frames = HashMap::new();
        layout(&mut ui, 300., &mut frames);
        let title = frames[&before[0]];
        let pin_y = title.y + title.height;
        for (text, y, height) in [(EMPTY_ESSENTIALS, 0., 52.), (EMPTY_PINS, pin_y, pin_height)] {
            let label = guidance(&ui, text).unwrap();
            assert_eq!(label.kind, 2);
            let area = frames[&label.parent.unwrap()];
            assert_eq!(
                (area.x, area.y, area.width, area.height),
                (0., y, 300., height)
            );
            let caption = frames[&label.id];
            assert_eq!(caption.x * 2. + caption.width, area.width);
            assert!((caption.y * 2. + caption.height - (2. * y + height)).abs() <= 1.);
            assert_eq!(click(&mut ui, label.id), 0);
            assert_eq!(click(&mut ui, area.id), 0);
        }
        assert_eq!(frames[&before[0]].y, 52.);
        assert_eq!(frames[&before[1]].y, pin_y + pin_height + 3. + 8.);
        for (placements, collapsed, essentials, pins) in [
            (&[0][..], false, false, true),
            (&[1], false, true, false),
            (&[2], false, true, false),
            (&[0, 1], false, false, false),
            (&[], true, true, false),
            (&[0], true, false, false),
            (&[], false, true, true),
        ] {
            apply(placements, collapsed);
            assert_eq!(guidance(&ui, EMPTY_ESSENTIALS).is_some(), essentials);
            assert_eq!(guidance(&ui, EMPTY_PINS).is_some(), pins);
            assert_eq!(neighbors(&ui), before);
        }
        assert!(!view.apply_with_heading(&heading, W, S, None));
        absent(&ui);
        apply(&[], false);
        assert!(!view.apply_with_heading(&heading, W, S, Some((header.clone(), b"{}"))));
        absent(&ui);
    }
}

#[test]
fn unheaded_clear_grant_labels_the_empty_areas_and_invalid_grants_remove_both() {
    let (mut ui, view, events) = mount();
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    data["rows"].as_array_mut().unwrap().drain(..5);
    let bytes = serde_json::to_vec(&data).unwrap();
    let grant = json!({"version":1,"window":W,"space":S,"presentation":TOKEN,
        "style":"windows","name":"Work","enabled":false});
    assert!(view.apply_with_clear(W, S, Some((TOKEN, &bytes, grant.to_string().as_bytes()))));
    let names = [
        (
            guidance(&ui, EMPTY_ESSENTIALS).unwrap().id,
            "Essentials drop area",
        ),
        (guidance(&ui, EMPTY_PINS).unwrap().id, "Pins drop area"),
    ];
    let mut commands = Commands::default();
    // SAFETY: inspect the owned update buffer before the next UI mutation.
    unsafe {
        assert_eq!(eidos_ui_updates(&mut ui, &mut commands), 1);
        for (id, spoken) in names {
            let name = (0..commands.len)
                .map(|i| &*commands.data.add(i))
                .find(|c| c.id == id && c.op == 47)
                .unwrap();
            assert_eq!(name.text.len, spoken.len());
            assert_eq!(
                std::slice::from_raw_parts(name.text.data, name.text.len),
                spoken.as_bytes()
            );
        }
    }
    assert!(!view.apply_with_clear(W, S, Some((TOKEN, &bytes, b"{}"))));
    assert!(guidance(&ui, EMPTY_ESSENTIALS).is_none());
    assert!(guidance(&ui, EMPTY_PINS).is_none());
    assert!(events.borrow().is_empty());
}

#[test]
fn empty_areas_follow_the_grant_lifetime_across_space_changes_and_batched_locks() {
    let (ui, view, _) = mount();
    let apply = |space: &str, token: &str| {
        let mut data: Value = serde_json::from_slice(DATA).unwrap();
        data["space"] = json!(space);
        // A regular split remains visible without occupying either pinned section.
        data["rows"].as_array_mut().unwrap().drain(..5);
        assert!(view.apply(W, space, Some((token, &serde_json::to_vec(&data).unwrap()))));
    };
    let areas = || {
        [EMPTY_ESSENTIALS, EMPTY_PINS].map(|text| {
            let label = guidance(&ui, text).unwrap();
            [label.parent.unwrap(), label.id]
        })
    };
    let retired = |prior: [[u32; 2]; 2]| {
        let nodes = ui.inspect();
        for id in prior.into_iter().flatten() {
            assert!(!nodes.iter().any(|node| node.id == id));
        }
    };
    apply(S, TOKEN);
    let first = areas();
    apply(S, &id(43));
    assert_eq!(areas(), first);

    let space = id(99);
    apply(&space, &id(44));
    retired(first);
    let second = areas();
    batch(|| {
        assert!(!view.apply(W, &space, None));
        apply(&space, &id(45));
    });
    retired(second);
    let third = areas();
    apply(&space, &id(46));
    assert_eq!(areas(), third);
}
