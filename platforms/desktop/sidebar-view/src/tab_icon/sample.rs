//! Exercise the production tab control in isolation, without a browser owner.
use super::*;
use crate::{button, counts, Snapshot};
use serde_json::json;

/// Mount one settled row using the same projection, artwork and button as the sidebar.
pub fn mount_regular_tab_sample(ui: &mut Ui, platform: Platform, active: bool, selected: bool) {
    let window = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
    let space = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
    let token = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
    let tab = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
    let snapshot: Snapshot = serde_json::from_value(json!({
        "version":1, "window":window, "space":space, "pinsCollapsed":false,
        "rows":[{"regular":{"tab":{"id":tab,"title":"Example","active":active,"selected":selected}}}]
    })).expect("static row");
    let item = Item::from_row(&snapshot, &snapshot.rows[0], 1, token);
    let decorations = counts::Binding::new(ui);
    let frame: Frame = serde_json::from_value(json!({
        "version":1, "window":window, "space":space, "presentation":token,
        "style":if platform == Platform::Mac {"mac"} else {"windows"},
        "revision":1, "tab":tab, "role":"regular", "kind":"globe", "icon":""
    }))
    .expect("static artwork");
    let role = Role::Regular;
    let face = frame.face(platform, role, 1, &[]).expect("ordinary globe");
    decorations.faces.update(|slots| {
        slots.insert(
            tab.into(),
            Slot {
                role,
                revision: 1,
                face: Some(face),
            },
        );
    });
    let intents = ui.host_intents();
    button(
        ui,
        signal(item.controls.into_iter().next().expect("one tab")),
        1,
        Rc::new(move |_, _, _, _| {
            intents.send(b"unexpected regular tab activation");
        }),
        None,
        &decorations,
    );
}
