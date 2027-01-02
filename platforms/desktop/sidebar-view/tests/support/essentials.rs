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
pub(super) fn layout(ui: &mut Ui, width: f32, frames: &mut HashMap<u32, Frame>) {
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

use aven_sidebar_view::footer::Platform;

fn counts(platform: Platform, revision: u64, count: u8) -> Value {
    let style = if platform == Platform::Mac {
        "mac"
    } else {
        "windows"
    };
    json!({"version":1,"window":W,"space":S,"presentation":TOKEN,"style":style,"revision":revision,
        "counts":[{"tab":id(2),"count":count}]})
}

#[test]
fn dynamic_count_uses_the_original_tile_with_no_extra_actions() {
    for platform in [Platform::Mac, Platform::Windows] {
        let (mut ui, view, events) = mount();
        let peers = |ui: &Ui| ["Essential Mail", "Pinned", "New Tab"].map(|name| node(ui, name));
        let old = peers(&ui);
        let mut frames = HashMap::new();
        layout(&mut ui, 320., &mut frames);
        let tile = frames[&old[0]];
        let mut prior = None;
        for (revision, count) in [(1, 2), (2, 10), (3, 0)] {
            let mut data = counts(platform, revision, count);
            if count == 0 {
                data["counts"] = json!([]);
            }
            assert!(view.apply_counts(
                platform,
                TOKEN,
                revision,
                Some(data.to_string().as_bytes())
            ));
            layout(&mut ui, 320., &mut frames);
            assert_eq!(peers(&ui), old);
            assert_eq!(frames[&old[0]], tile);
            if count == 0 {
                assert!(ui.inspect().iter().all(|n| Some(n.id) != prior));
                continue;
            }
            let label = guidance(&ui, &count.to_string()).unwrap();
            assert_eq!(label.kind, 2);
            assert!(label.label.is_empty());
            assert_eq!(*prior.get_or_insert(label.id), label.id);
            let pill = frames[&label.parent.unwrap()];
            let mut node_id = label.id;
            while node_id != tile.id {
                assert_eq!(click(&mut ui, node_id), 0);
                node_id = ui
                    .inspect()
                    .iter()
                    .find(|n| n.id == node_id)
                    .unwrap()
                    .parent
                    .unwrap();
            }
            assert!(events.borrow().is_empty());
            if platform == Platform::Mac {
                assert_eq!(pill.x + pill.width, tile.x + tile.width - 5.);
                assert_eq!(pill.y + pill.height, tile.y + tile.height - 5.);
            } else {
                assert_eq!((pill.x, pill.y), (tile.x + 3., tile.y + 3.));
            }
            assert_eq!(click(&mut ui, tile.id), 1);
            assert_eq!(
                events.borrow_mut().pop().unwrap().wire(),
                format!("1|{W}|{S}|{TOKEN}|tab|{}", id(2)).as_bytes()
            );
        }
    }
}

#[test]
fn count_delivery_is_scoped_monotonic_and_never_renews_an_action() {
    let (mut ui, view, events) = mount();
    let platform = Platform::Windows;
    let first = counts(platform, 1, 2);
    let apply = |token: &str, revision, frame: &Value| {
        view.apply_counts(
            platform,
            token,
            revision,
            Some(frame.to_string().as_bytes()),
        )
    };
    assert!(apply(TOKEN, 1, &first));
    let badge = guidance(&ui, "2").unwrap().id;
    let tile = node(&ui, "Essential Mail");
    assert!(view.apply(W, S, Some((TOKEN, DATA))));
    assert!(!apply(TOKEN, 1, &first));
    assert!(!view.apply_counts(Platform::Mac, TOKEN, 2, None));
    for key in ["window", "space", "presentation"] {
        let mut foreign = counts(platform, 2, 3);
        foreign[key] = json!(id(101));
        assert!(!apply(TOKEN, 2, &foreign));
    }
    assert_eq!(guidance(&ui, "2").unwrap().id, badge);
    assert!(!view.apply_counts(platform, TOKEN, 2, None));
    assert!(guidance(&ui, "2").is_none());
    assert!(!apply(TOKEN, 2, &counts(platform, 2, 3)));
    assert!(apply(TOKEN, 3, &counts(platform, 3, 4)));
    let next = id(43);
    assert!(view.apply(W, S, Some((&next, DATA))));
    assert!(guidance(&ui, "4").is_none());
    let mut frame = first.clone();
    frame["presentation"] = json!(next);
    assert!(apply(&next, 1, &frame));
    assert!(!view.apply_counts(platform, TOKEN, 4, None));
    assert_eq!(node(&ui, "Essential Mail"), tile);
    assert!(guidance(&ui, "2").is_some());
    click(&mut ui, tile);
    assert_eq!(
        events.borrow_mut().pop().unwrap().wire(),
        format!("1|{W}|{S}|{next}|tab|{}", id(2)).as_bytes()
    );
    batch(|| {
        assert!(!view.apply(W, S, None));
        assert!(!apply(&next, 2, &frame));
        assert!(view.apply(W, S, Some((&next, DATA))));
        assert!(!apply(&next, 1, &frame));
    });
    assert!(guidance(&ui, "2").is_none());
    assert_eq!(click(&mut ui, tile), 0);
    assert!(events.borrow().is_empty());
}

#[test]
fn invalid_counts_withdraw_only_the_badges_and_reject_partial_sets() {
    let platform = Platform::Mac;
    let frame = counts(platform, 2, 2);
    let item = frame["counts"][0].clone();
    let mut invalid = vec![vec![b' '; 4097], b"[]".to_vec(), b"{}".to_vec()];
    for (key, value) in [
        ("counts", json!([item, item])),
        ("counts", json!([item,{"tab":id(3),"count":1}])),
        ("counts", json!([{"tab":id(2),"count":11}])),
        ("counts", json!([{"tab":id(2),"count":0}])),
        ("counts", json!([{"tab":id(2),"count":1,"url":"hidden"}])),
        ("counts", json!([[id(2), 2]])),
        ("counts", json!(vec![item.clone(); 13])),
        ("style", json!("windows")),
        ("version", json!(2)),
        ("revision", json!(3)),
        ("other", json!(true)),
    ] {
        let mut data = frame.clone();
        data[key] = value;
        invalid.push(serde_json::to_vec(&data).unwrap());
    }
    for bytes in invalid {
        let (ui, view, _) = mount();
        let tile = node(&ui, "Essential Mail");
        assert!(view.apply_counts(
            platform,
            TOKEN,
            1,
            Some(counts(platform, 1, 2).to_string().as_bytes())
        ));
        assert!(!view.apply_counts(platform, TOKEN, 2, Some(&bytes)));
        assert!(!view.apply_counts(platform, TOKEN, 2, Some(frame.to_string().as_bytes())));
        assert!(guidance(&ui, "2").is_none());
        assert_eq!(node(&ui, "Essential Mail"), tile);
    }
}

#[test]
fn counting_two_tiles_follows_owner_identity_and_removal_drops_old_counts() {
    let (ui, view, _) = mount();
    let platform = Platform::Windows;
    let apply = |order: &[usize]| {
        assert!(view.apply(
            W,
            S,
            Some((TOKEN, &serde_json::to_vec(&data(order)).unwrap()))
        ));
    };
    apply(&[0, 1]);
    let mut frame = counts(platform, 1, 2);
    frame["counts"] = json!([{"tab":id(102),"count":4},{"tab":id(101),"count":3}]);
    assert!(view.apply_counts(platform, TOKEN, 1, Some(frame.to_string().as_bytes())));
    let check = |name: &str, value: &str| {
        let nodes = ui.inspect();
        let mut label = nodes.iter().find(|n| n.text == value).unwrap();
        while label.kind != 15 {
            let parent = label.parent.unwrap();
            label = nodes.iter().find(|n| n.id == parent).unwrap();
        }
        assert_eq!(label.label, name);
    };
    apply(&[1, 0]);
    check("Essential Site 0", "3");
    check("Essential Site 1", "4");
    batch(|| {
        apply(&[0]);
        apply(&[1, 0]);
    });
    assert!(guidance(&ui, "4").is_none());
    check("Essential Site 0", "3");
}

#[test]
fn narrow_active_selected_tiles_reserve_the_measured_two_digit_count() {
    unsafe extern "C" fn measure(
        context: *mut std::ffi::c_void,
        id: u32,
        _: f32,
        _: f32,
    ) -> UiSize {
        // SAFETY: the label ID is borrowed only for synchronous layout.
        let count = unsafe { *context.cast::<u32>() };
        UiSize {
            width: if id == count { 16. } else { 180. },
            height: 16.,
        }
    }
    for platform in [Platform::Mac, Platform::Windows] {
        let (mut ui, view, events) = mount();
        let mut rows = data(&[0, 1, 2, 3]);
        let tab = &mut rows["rows"][0]["essential"]["tab"];
        tab["title"] = json!("Long unread messages");
        tab["active"] = json!(true);
        tab["selected"] = json!(true);
        rows["rows"][11]["split"]["panes"][1]["active"] = json!(false);
        assert!(view.apply(W, S, Some((TOKEN, &serde_json::to_vec(&rows).unwrap()))));
        let label = "Essential Long unread messages, Active, in tab selection";
        let tile = node(&ui, label);
        let title = guidance(&ui, "Long unread messages").unwrap().id;
        let status = guidance(&ui, "Active, in tab selection").unwrap().id;
        let mut frame = counts(platform, 1, 10);
        frame["counts"][0]["tab"] = json!(id(101));
        assert!(view.apply_counts(platform, TOKEN, 1, Some(frame.to_string().as_bytes())));
        assert_eq!(node(&ui, label), tile);
        let digits = guidance(&ui, "10").unwrap();
        let mut changed = Frames::default();
        // SAFETY: the UI owns these frames and the label ID lives through layout.
        let frames = unsafe {
            assert_eq!(eidos_ui_updates(&mut ui, &mut Commands::default()), 1);
            assert_eq!(
                eidos_ui_layout(
                    &mut ui,
                    244.,
                    720.,
                    Some(measure),
                    std::ptr::from_ref(&digits.id).cast_mut().cast(),
                    &mut changed
                ),
                1
            );
            (0..changed.len)
                .map(|i| {
                    let f = *changed.data.add(i);
                    (f.id, f)
                })
                .collect::<HashMap<_, _>>()
        };
        let bounds = frames[&tile];
        let pill = frames[&digits.parent.unwrap()];
        assert_eq!((bounds.width, bounds.height), (55., 52.));
        assert_eq!(pill.width, 26.);
        assert!(pill.x >= bounds.x && pill.x + pill.width <= bounds.x + bounds.width);
        for line in [frames[&title], frames[&status]] {
            assert!(
                line.width > 0.
                    && line.x >= bounds.x
                    && line.x + line.width <= bounds.x + bounds.width,
                "{line:?}"
            );
            if platform == Platform::Mac {
                assert!(line.x + line.width < pill.x, "{line:?} {pill:?}");
            } else {
                assert!(line.x > pill.x + pill.width, "{line:?} {pill:?}");
            }
        }
        assert_eq!(click(&mut ui, tile), 1);
        assert_eq!(events.borrow().len(), 1);
    }
}
