use super::*;
use aven_desktop_view::{
    mount_window_with_artwork, ArtworkHandle,
    ArtworkTarget::{Essential, Row},
};
fn decorated(host: Host, revision: u64) -> Value {
    let mut data = decorations::decorated(host, revision);
    data["content"]["artwork_style"] = json!(if matches!(host, Host::Mac) {
        "mac"
    } else {
        "windows"
    });
    data
}

const TILE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PIN: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const TAB: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000007";
const SPLIT: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000008";
const GLOBE: &str = "\u{F0F0}";

fn root(host: Host) -> (Ui, ArtworkHandle) {
    let mut ui = Ui::new("Window", "space.aven.synthetic", 900., 700.);
    let handle = mount_window_with_artwork(&mut ui, WINDOW.into(), host).unwrap();
    (ui, handle)
}

fn icon(host: Host, token: &str, tab: &str, revision: u64) -> Value {
    let mut meta = json!({"version":1,"window":WINDOW,"space":SPACE,"presentation":token,"tab":tab,"revision":revision,
        "style":if matches!(host,Host::Mac) {"mac"} else {"windows"},"kind":"globe","icon":""});
    if tab == TILE {
        meta["label"] = json!("Essential Mail");
        meta["help"] = json!("Mail");
    } else {
        meta["role"] = json!(if tab == PIN { "pin" } else { "regular" });
    }
    meta
}

fn show(handle: &ArtworkHandle, root: u64, meta: &Value) -> bool {
    let tab = meta["tab"].as_str().unwrap();
    handle.apply(
        root,
        meta["presentation"].as_str().unwrap(),
        if tab == TILE {
            Essential(tab)
        } else {
            Row(tab)
        },
        meta["revision"].as_u64().unwrap(),
        Some((meta.to_string().as_bytes(), &[])),
    )
}

fn globes(ui: &Ui) -> usize {
    ui.inspect().iter().filter(|n| n.text == GLOBE).count()
}

#[test]
fn retained_window_images_are_independent_and_preserve_neighbor_controls() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, handle) = root(host);
        let first = decorated(host, 1);
        assert!(send(&mut ui, &first));
        let controls = |ui: &Ui| {
            [
                "Essential Mail",
                "Pinned",
                "Regular",
                "New Tab",
                "Find in page",
            ]
            .map(|label| node(ui, label).id)
        };
        let ids = controls(&ui);
        let page = ui.inspect().into_iter().find(|n| n.kind == 9).unwrap().id;
        let mut image = icon(host, TOKEN, TILE, 1);
        image["kind"] = json!("favicon");
        assert!(handle.apply(
            1,
            TOKEN,
            Essential(TILE),
            1,
            Some((image.to_string().as_bytes(), b"\x89PNG\r\n\x1a\n"))
        ));
        let image_id = ui
            .inspect()
            .into_iter()
            .find(|n| n.kind == 9 && n.id != page)
            .unwrap()
            .id;
        for id in [PIN, TAB] {
            assert!(show(&handle, 1, &icon(host, TOKEN, id, 1)));
        }
        assert_eq!(controls(&ui), ids);
        assert_eq!(globes(&ui), 3);
        assert!(ui.inspect().iter().any(|n| n.kind == 2 && n.text == "2"));
        assert!(!show(&handle, 1, &icon(host, TOKEN, SPLIT, 1)));
        assert!(!handle.apply(1, TOKEN, Row(TILE), 2, None));
        assert!(!handle.apply(1, TOKEN, Row(TAB), 2, None));
        assert!(!show(&handle, 1, &icon(host, TOKEN, TAB, 2)));
        assert_eq!(globes(&ui), 2);
        assert_eq!(event(&mut ui, ids[4], 1, "edit"), 1);
        assert_eq!(drain(&mut ui)[0]["kind"], "find");
        assert_eq!(globes(&ui), 2);
        assert_eq!(event(&mut ui, ids[1], 0, ""), 1);
        assert_eq!(
            drain(&mut ui)[0]["payload"],
            format!("1|{WINDOW}|{SPACE}|{TOKEN}|tab|{PIN}")
        );
        assert_eq!(globes(&ui), 0);
        assert!(ui.inspect().iter().all(|n| n.id != image_id));
        assert!(!show(&handle, 1, &icon(host, TOKEN, PIN, 3)));
        assert_eq!(controls(&ui), ids);
    }
}

#[test]
fn revoked_and_replaced_presentations_reject_late_images_and_late_revocations() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, handle) = root(host);
        let meta = icon(host, TOKEN, TAB, 1);
        assert!(!show(&handle, 1, &meta));
        assert!(send(&mut ui, &decorated(host, 1)));
        assert!(show(&handle, 1, &meta));
        assert!(send(&mut ui, &decorated(host, 2)));
        assert_eq!(globes(&ui), 0);
        assert!(!show(&handle, 2, &meta));
        let newer = icon(host, TOKEN, TAB, 2);
        assert!(!show(&handle, 1, &newer));
        assert!(show(&handle, 2, &newer));
        assert!(!handle.revoke(1, TOKEN));
        assert!(!handle.revoke(2, OTHER));
        assert!(!show(&handle, 2, &icon(host, OTHER, TAB, 3)));
        assert_eq!(globes(&ui), 1);
        assert!(handle.revoke(2, TOKEN));
        assert_eq!(globes(&ui), 0);
        assert!(!handle.revoke(2, TOKEN));
        assert!(!show(&handle, 2, &icon(host, TOKEN, TAB, 3)));
        let mut fresh = decorated(host, 3);
        fresh["content"]["sidebar_token"] = json!(OTHER);
        decorations::decorate(&mut fresh, host);
        assert!(send(&mut ui, &fresh));
        assert!(show(&handle, 3, &icon(host, OTHER, TAB, 1)));
        assert!(!handle.revoke(2, TOKEN));
        assert_eq!(globes(&ui), 1);
        assert!(send(&mut ui, &clear(4)));
        assert!(!show(&handle, 4, &icon(host, OTHER, TAB, 2)));
        assert_eq!(globes(&ui), 0);
        drop(ui);
        assert!(!show(&handle, 4, &meta));
    }
}

#[test]
fn wrong_scope_layout_and_malformed_image_never_replace_other_rows() {
    let (mut ui, handle) = root(Host::Mac);
    assert!(send(&mut ui, &decorated(Host::Mac, 1)));
    assert!(show(&handle, 1, &icon(Host::Mac, TOKEN, PIN, 1)));
    let mut foreign = icon(Host::Mac, TOKEN, PIN, 2);
    foreign["space"] = json!(OTHER);
    assert!(!show(&handle, 1, &foreign));
    assert!(!show(&handle, 1, &icon(Host::Windows, TOKEN, TAB, 1)));
    assert!(!handle.apply(1, TOKEN, Row(TAB), 2, Some((b"[]", &[]))));
    assert!(!show(&handle, 1, &icon(Host::Mac, TOKEN, TAB, 2)));
    assert_eq!(globes(&ui), 1);
    let mut malformed = decorated(Host::Mac, 2);
    malformed["content"]["counts"] = Value::Null;
    assert!(!send(&mut ui, &malformed));
    assert_eq!(globes(&ui), 0);
    assert!(!show(&handle, 2, &icon(Host::Mac, TOKEN, PIN, 3)));
}

#[test]
fn only_explicit_compatible_grants_authorize_side_delivery() {
    for host in [Host::Mac, Host::Windows] {
        let (mut ui, handle) = root(host);
        assert!(send(&mut ui, &decorations::decorated(host, 1)));
        let meta = icon(host, TOKEN, TAB, 1);
        assert!(!show(&handle, 1, &meta));
        assert!(send(&mut ui, &decorated(host, 2)));
        assert!(show(&handle, 2, &meta));
        assert!(send(&mut ui, &decorations::decorated(host, 3)));
        assert_eq!(globes(&ui), 0);
        assert!(!show(&handle, 3, &icon(host, TOKEN, TAB, 2)));

        for case in [
            "null",
            "array",
            "foreign",
            "heading",
            "commands",
            "focus_page",
            "empty",
        ] {
            let (mut ui, handle) = root(host);
            let mut data = decorated(host, 1);
            let content = &mut data["content"];
            match case {
                "null" => content["artwork_style"] = Value::Null,
                "array" => content["artwork_style"] = json!(["mac"]),
                "foreign" => {
                    content["artwork_style"] = json!(if matches!(host, Host::Mac) {
                        "windows"
                    } else {
                        "mac"
                    })
                }
                "heading" => {
                    content.as_object_mut().unwrap().remove("heading");
                }
                "commands" => content["commands"] = combined(1)["content"]["commands"].take(),
                "focus_page" => content["focus_page"] = json!(7),
                _ => content["empty"] = json!({"title":"Search","width":500}),
            }
            assert!(!send(&mut ui, &data), "{case}");
            assert!(!show(&handle, 1, &meta));
        }
    }
}

pub(super) fn check_menu(handle: &ArtworkHandle, host: Host, menu: &Value, active: bool) {
    let token = menu["content"]["sidebar_token"].as_str().unwrap();
    let meta = icon(host, token, PIN, if active { 1 } else { 2 });
    assert_eq!(show(handle, 1, &meta), active);
}
