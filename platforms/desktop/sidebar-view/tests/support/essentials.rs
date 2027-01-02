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
            let bottom = (count.div_ceil(columns) * 60).saturating_sub(8);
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
