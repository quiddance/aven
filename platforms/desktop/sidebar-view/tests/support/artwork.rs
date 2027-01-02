use super::*;
use aven_sidebar_view::footer::Platform;
use eidos::{eidos_ui_extension_event, eidos_ui_updates, Commands, Frames};

const PNG: &[u8] = b"\x89PNG\r\n\x1a\n";
const GLOBE: &str = "\u{F0F0}";

fn frame(platform: Platform, revision: u64, kind: &str, icon: &str) -> Value {
    let (style, help) = if platform == Platform::Mac {
        ("mac", "Mail")
    } else {
        ("windows", "")
    };
    json!({"version":1,"window":W,"space":S,"presentation":TOKEN,"tab":id(2),"revision":revision,
        "style":style,"kind":kind,"icon":icon,"label":"Essential Mail","help":help})
}

fn apply(view: &SidebarView, platform: Platform, frame: Value, bytes: &[u8]) -> bool {
    view.apply_essential_icon(
        platform,
        TOKEN,
        &id(2),
        frame["revision"].as_u64().unwrap(),
        Some((frame.to_string().as_bytes(), bytes)),
    )
}

fn text(ui: &Ui, s: &str) -> bool {
    ui.inspect().iter().any(|n| n.text == s)
}

fn request(ui: &mut Ui) -> (u32, u32) {
    let mut batch = Commands::default();
    // SAFETY: copy native image metadata before the next call on the live UI.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut batch), 1);
        let image = (0..batch.len)
            .map(|i| &*batch.data.add(i))
            .find(|c| c.op == 0 && c.kind == 9)
            .unwrap();
        let data = image.native_extension.properties;
        assert_eq!(data.len, 24);
        let words: Vec<_> = std::slice::from_raw_parts(data.data, data.len)
            .chunks_exact(4)
            .map(|w| u32::from_le_bytes(w.try_into().unwrap()))
            .collect();
        // New resource binding, Contain, decorative, no description.
        assert_eq!(&words[1..], &[1, 0, 0, 1, 0]);
        (image.id, words[0])
    }
}

fn status(ui: &mut Ui, (image, resource): (u32, u32), result: [u32; 4]) -> i32 {
    let mut payload = resource.to_le_bytes().to_vec();
    payload.extend(1u64.to_le_bytes());
    for n in result {
        payload.extend(n.to_le_bytes());
    }
    // SAFETY: synchronous synthetic decoder response, borrowed for this call.
    unsafe {
        eidos_ui_extension_event(
            ui,
            image,
            Bytes {
                data: payload.as_ptr(),
                len: payload.len(),
            },
        )
    }
}

#[test]
fn image_is_decorative_and_centered_under_the_corner_count() {
    for platform in [Platform::Windows, Platform::Mac] {
        let (mut ui, view, events) = mount();
        let tile = node(&ui, "Essential Mail");
        let style = if platform == Platform::Mac {
            "mac"
        } else {
            "windows"
        };
        let counts = json!({"version":1,"window":W,"space":S,"presentation":TOKEN,
            "style":style,"revision":1,"counts":[{"tab":id(2),"count":10}]});
        assert!(view.apply_counts(platform, TOKEN, 1, Some(counts.to_string().as_bytes())));
        assert!(apply(
            &view,
            platform,
            frame(platform, 1, "favicon", ""),
            PNG
        ));
        let current = request(&mut ui);
        assert!(text(&ui, GLOBE));
        assert_eq!(status(&mut ui, current, [0, 0, 0, 0]), 1);
        assert!(text(&ui, GLOBE));
        assert_eq!(status(&mut ui, current, [1, 16, 16, 0]), 1);
        assert!(!text(&ui, GLOBE));
        let (image, _) = current;
        // The host applies the fallback removal before the next layout.
        let mut updates = Commands::default();
        // SAFETY: synchronous update on this live UI, without retaining pointers.
        assert_eq!(unsafe { eidos_ui_updates(&mut ui, &mut updates) }, 1);
        let badge = ui
            .inspect()
            .into_iter()
            .find(|n| n.text == "10")
            .unwrap()
            .parent
            .unwrap();
        assert!(!text(&ui, "Mail"));
        let mut frames = Frames::default();
        // SAFETY: geometry copied before the next UI mutation.
        let layout = unsafe {
            assert_eq!(
                eidos::eidos_ui_layout(
                    &mut ui,
                    300.,
                    720.,
                    None,
                    std::ptr::null_mut(),
                    &mut frames
                ),
                1
            );
            (0..frames.len)
                .map(|i| *frames.data.add(i))
                .collect::<Vec<_>>()
        };
        let rect = |id| layout.iter().find(|f| f.id == id).unwrap();
        let bounds = rect(tile);
        let icon = rect(image);
        assert_eq!((icon.width, icon.height), (24., 24.));
        assert_eq!(icon.x + 12., bounds.x + bounds.width / 2.);
        assert_eq!(icon.y + 12., bounds.y + bounds.height / 2.);
        let count = rect(badge);
        if platform == Platform::Mac {
            assert_eq!(
                (count.x + count.width, count.y + count.height),
                (bounds.width - 5., 47.)
            );
        } else {
            assert_eq!((count.x, count.y), (3., 3.));
        }
        assert_eq!(click(&mut ui, image), 0);
        assert_eq!(click(&mut ui, tile), 1);
        assert_eq!(events.borrow().len(), 1);
        assert!(events.borrow()[0].action == Action::Activate(id(2)));
    }
}

#[test]
fn stale_decoder_status_and_old_grants_cannot_replace_another_face() {
    let p = Platform::Mac;
    let (mut ui, view, _) = mount();
    let tile = node(&ui, "Essential Mail");
    assert!(apply(&view, p, frame(p, 1, "favicon", ""), PNG));
    let old = request(&mut ui);
    batch(|| {
        assert!(apply(&view, p, frame(p, 2, "favicon", ""), PNG));
        status(&mut ui, old, [1, 16, 16, 0]);
    });
    let current = request(&mut ui);
    assert_ne!(current, old);
    status(&mut ui, old, [1, 16, 16, 0]);
    assert!(text(&ui, GLOBE));
    assert_eq!(status(&mut ui, current, [2, 0, 0, 1]), 1);
    assert!(text(&ui, GLOBE));
    assert!(apply(&view, p, frame(p, 3, "preset", "house.fill"), &[]));
    assert!(text(&ui, "\u{F10A}"));
    assert!(!text(&ui, GLOBE));
    assert!(!apply(&view, p, frame(p, 2, "globe", ""), &[]));
    assert!(!view.apply_essential_icon(p, &id(45), &id(2), 4, None));
    assert!(text(&ui, "\u{F10A}"));
    assert!(apply(&view, p, frame(p, 4, "emoji", "👩‍💻"), &[]));
    assert!(text(&ui, "👩‍💻"));
    assert!(apply(&view, p, frame(p, 5, "folio", ""), &[]));
    assert!(text(&ui, "\u{F0C0}"));
    assert!(apply(&view, p, frame(p, 6, "favicon", ""), b"GIF89a"));
    assert!(text(&ui, GLOBE));
    assert!(!view.apply_essential_icon(p, TOKEN, &id(2), 7, None));
    assert!(text(&ui, "Mail"));
    assert!(!text(&ui, GLOBE));
    assert_eq!(node(&ui, "Essential Mail"), tile);
}

#[test]
fn invalid_current_deliveries_revoke_art_and_consume_the_revision() {
    let p = Platform::Windows;
    let (ui, view, _) = mount();
    assert!(apply(&view, p, frame(p, 1, "globe", ""), &[]));
    let mut foreign = frame(p, 2, "folio", "");
    foreign["tab"] = json!(id(3));
    assert!(!apply(&view, p, foreign, &[]));
    assert!(text(&ui, GLOBE));
    assert!(!apply(&view, p, frame(p, 2, "favicon", ""), &[]));
    assert!(text(&ui, "Mail"));
    assert!(!apply(&view, p, frame(p, 2, "folio", ""), &[]));
    assert!(!apply(&view, p, frame(p, 3, "emoji", "a\nb"), &[]));
    assert!(!apply(
        &view,
        p,
        frame(p, 4, "favicon", ""),
        &vec![0; (1 << 20) + 1]
    ));
    assert!(!apply(&view, p, frame(p, 5, "preset", "unknown"), &[]));
    assert!(!apply(&view, p, frame(p, 6, "globe", ""), PNG));
    let mut extra = frame(p, 7, "favicon", "");
    extra["url"] = json!("https://example.invalid/");
    assert!(!apply(&view, p, extra, PNG));
    assert!(text(&ui, "Mail"));
    assert!(!ui.inspect().iter().any(|n| n.kind == 9));
}

#[test]
fn tile_revisions_are_independent_and_expire_together_on_replacement() {
    let p = Platform::Mac;
    let (ui, view, _) = mount();
    let tile = node(&ui, "Essential Mail");
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let pin = data["rows"][1]["pin"].take();
    data["rows"][1] = json!({"essential":pin});
    data["rows"][0]["essential"]["tab"]["selected"] = json!(true);
    let data = serde_json::to_vec(&data).unwrap();
    assert!(view.apply(W, S, Some((TOKEN, &data))));
    let mut grant = frame(p, 5, "emoji", "📧");
    grant["label"] = json!("Shared Essential Mail");
    grant["help"] = json!("Mail · Shared across Spaces");
    assert!(apply(&view, p, grant, &[]));
    assert_eq!(node(&ui, "Shared Essential Mail, In tab selection"), tile);
    let mut other = frame(p, 1, "globe", "");
    other["tab"] = json!(id(3));
    other["label"] = json!("Essential Pinned");
    other["help"] = json!("Pinned");
    assert!(view.apply_essential_icon(
        p,
        TOKEN,
        &id(3),
        1,
        Some((other.to_string().as_bytes(), &[]))
    ));
    assert!(text(&ui, GLOBE) && text(&ui, "📧"));
    assert!(!view.apply_essential_icon(p, TOKEN, &id(3), 2, None));
    assert!(!text(&ui, GLOBE) && text(&ui, "📧"));
    assert!(view.apply(W, S, Some((&id(45), &data))));
    assert!(!text(&ui, "📧"));
    assert_eq!(node(&ui, "Essential Mail, In tab selection"), tile);
    assert!(!apply(&view, p, frame(p, 6, "globe", ""), &[]));
    let mut fresh = frame(p, 1, "globe", "");
    fresh["presentation"] = json!(id(45));
    assert!(view.apply_essential_icon(
        p,
        &id(45),
        &id(2),
        1,
        Some((fresh.to_string().as_bytes(), &[]))
    ));
    assert!(text(&ui, GLOBE));
}

fn row(p: Platform, tab: usize, role: &str, revision: u64, kind: &str) -> Value {
    let mut f = frame(p, revision, kind, "");
    let fields = f.as_object_mut().unwrap();
    fields.remove("label");
    fields.remove("help");
    f["tab"] = json!(id(tab));
    f["role"] = json!(role);
    f
}

fn deliver(view: &SidebarView, p: Platform, frame: Value, bytes: &[u8]) -> bool {
    view.apply_row_icon(
        p,
        TOKEN,
        frame["tab"].as_str().unwrap(),
        frame["revision"].as_u64().unwrap(),
        Some((frame.to_string().as_bytes(), bytes)),
    )
}

#[test]
fn ordinary_icons_keep_labels_actions_and_native_leading_slots() {
    for p in [Platform::Mac, Platform::Windows] {
        let (mut ui, view, events) = mount();
        let pin = node(&ui, "Pinned");
        let regular = node(&ui, "Regular");
        let pane = node(&ui, "Split View, Right, Active");
        assert!(deliver(&view, p, row(p, 3, "pin", 1, "favicon"), PNG));
        let image = request(&mut ui);
        assert_eq!(status(&mut ui, image, [1, 32, 32, 0]), 1);
        assert!(deliver(&view, p, row(p, 7, "regular", 1, "globe"), &[]));
        assert!(deliver(&view, p, row(p, 6, "pin", 1, "folio"), &[]));
        assert!(!deliver(&view, p, row(p, 8, "regular", 1, "globe"), &[]));
        assert!(!deliver(&view, p, row(p, 2, "pin", 1, "globe"), &[]));
        assert_eq!(pin, node(&ui, "Pinned"));
        assert_eq!(regular, node(&ui, "Regular"));
        assert_eq!(pane, node(&ui, "Split View, Right, Active"));
        let folder_pin = node(&ui, "📂 \"Notes\", In tab selection");
        let title = ui
            .inspect()
            .into_iter()
            .find(|n| n.text == "Pinned")
            .unwrap()
            .id;
        let mut frames = std::collections::HashMap::new();
        super::essentials::layout(&mut ui, 244., &mut frames);
        let icon = frames[&image.0];
        let button = frames[&pin];
        assert_eq!((icon.width, icon.height), (16., 16.));
        assert_eq!(icon.y + 8., (button.y + button.height / 2.).round());
        if p == Platform::Mac {
            assert_eq!(frames[&title].x - button.x, 37.);
        } else {
            assert_eq!(frames[&title].x - icon.x, 27.);
        }
        assert_eq!(click(&mut ui, image.0), 0);
        for (button, tab) in [(pin, 3), (regular, 7), (folder_pin, 6)] {
            assert_eq!(click(&mut ui, button), 1);
            assert!(events.borrow_mut().pop().unwrap().action == Action::Activate(id(tab)));
        }
    }
}

#[test]
fn icon_authority_is_limited_to_current_placement_and_cannot_rename_a_row() {
    let p = Platform::Mac;
    let (mut ui, view, events) = mount();
    let pin = node(&ui, "Pinned");
    let mut injected = row(p, 3, "pin", 1, "globe");
    injected["label"] = json!("Spoofed");
    assert!(!deliver(&view, p, injected, &[]));
    assert!(!deliver(&view, p, row(p, 3, "regular", 2, "globe"), &[]));
    assert!(deliver(&view, p, row(p, 3, "pin", 3, "favicon"), PNG));
    let old = request(&mut ui);
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let rows = data["rows"].as_array_mut().unwrap();
    let item = rows.remove(1);
    rows.push(json!({"regular":item["pin"]}));
    assert!(view.apply(W, S, Some((TOKEN, data.to_string().as_bytes()))));
    assert!(!text(&ui, GLOBE));
    assert!(!deliver(&view, p, row(p, 3, "pin", 3, "favicon"), PNG));
    assert!(deliver(&view, p, row(p, 3, "regular", 4, "folio"), &[]));
    status(&mut ui, old, [2, 0, 0, 1]);
    assert!(text(&ui, "\u{F0C0}"));
    assert_eq!(node(&ui, "Pinned"), pin);
    batch(|| {
        assert!(!view.apply(W, S, None));
        click(&mut ui, pin);
    });
    assert!(events.borrow().is_empty());
    assert!(!deliver(&view, p, row(p, 3, "regular", 5, "folio"), &[]));
}

#[test]
fn ordinary_image_budget_releases_superseded_bytes_and_reserves_tile_capacity() {
    let p = Platform::Windows;
    let (_ui, view, _events) = mount();
    let mut data: Value = serde_json::from_slice(DATA).unwrap();
    let rows = data["rows"].as_array_mut().unwrap();
    for n in 120..129 {
        rows.push(
            json!({"regular":{"tab":{"id":id(n),"title":"Web","active":false,"selected":false}}}),
        );
    }
    assert!(view.apply(W, S, Some((TOKEN, data.to_string().as_bytes()))));
    let mut encoded = PNG.to_vec();
    encoded.resize(1 << 20, 0);
    for n in 120..128 {
        assert!(deliver(
            &view,
            p,
            row(p, n, "regular", 1, "favicon"),
            &encoded
        ));
    }
    assert!(!deliver(
        &view,
        p,
        row(p, 128, "regular", 1, "favicon"),
        PNG
    ));
    assert!(apply(&view, p, frame(p, 1, "favicon", ""), PNG));
    assert!(deliver(&view, p, row(p, 120, "regular", 2, "globe"), &[]));
    assert!(!deliver(
        &view,
        p,
        row(p, 128, "regular", 1, "favicon"),
        PNG
    ));
    assert!(deliver(
        &view,
        p,
        row(p, 128, "regular", 2, "favicon"),
        &encoded
    ));
}
