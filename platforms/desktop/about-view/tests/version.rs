use aven_about_view::{Architecture, CopyOutcome, Host, VersionView, COPYRIGHT};
use eidos::{
    batch, eidos_ui_event, eidos_ui_service_result, eidos_ui_updates, Bytes, Commands, Ui,
};

const COPY: &str = "Copy version information";
const VERSIONS: &str = "Aven 1.2.3\nChromium 155.1\nWindows ARM64";

fn windows() -> Host<'static> {
    Host::Windows {
        version: "1.2.3",
        chromium: "155.1",
        architecture: Architecture::Arm64,
    }
}

fn mount() -> (Ui, VersionView) {
    let mut ui = Ui::new("About", "space.aven.component", 560., 500.);
    let view = VersionView::mount(&mut ui);
    ui.on_snapshot(|_| Ok(()));
    (ui, view)
}

fn node(ui: &Ui, text: &str) -> u32 {
    ui.inspect()
        .into_iter()
        .find(|n| n.text == text && (n.kind == 2 || n.kind == 3))
        .unwrap()
        .id
}
fn click(ui: &mut Ui, id: u32) -> i32 {
    // SAFETY: this synthetic root and empty input live through synchronous dispatch.
    unsafe {
        eidos_ui_event(
            ui,
            id,
            0,
            Bytes {
                data: b"".as_ptr(),
                len: 0,
            },
            0,
        )
    }
}

#[derive(Default)]
struct Updates {
    selectable: Vec<u32>,
    centered: Vec<u32>,
    requests: Vec<(u32, u32)>,
    cancelled: Vec<u32>,
    secondary: Vec<u32>,
    announcements: Vec<(u32, String)>,
}

fn drain(ui: &mut Ui) -> Updates {
    let mut commands = Commands::default();
    let mut result = Updates::default();
    // SAFETY: read the borrowed command batch before another call, copying all retained data.
    unsafe {
        assert_eq!(eidos_ui_updates(ui, &mut commands), 1);
        for index in 0..commands.len {
            let cmd = &*commands.data.add(index);
            match cmd.op {
                0 if cmd.kind == 2 && cmd.checked == 1 => result.selectable.push(cmd.id),
                5 if cmd.appearance.mask & (1 << 22) != 0 => result.secondary.push(cmd.id),
                9 => {
                    assert_eq!(cmd.kind, 11);
                    assert_eq!(cmd.text.len, 4);
                    assert_eq!(cmd.label.len, 0);
                    let target = std::slice::from_raw_parts(cmd.text.data, 4);
                    result
                        .requests
                        .push((cmd.id, u32::from_le_bytes(target.try_into().unwrap())));
                }
                10 => result.cancelled.push(cmd.id),
                61 => result.centered.push(cmd.id),
                59 => {
                    assert!(cmd.text.len > 0);
                    let data = std::slice::from_raw_parts(cmd.text.data, cmd.text.len);
                    result
                        .announcements
                        .push((cmd.id, String::from_utf8(data.to_vec()).unwrap()));
                }
                _ => {}
            }
        }
    }
    result
}

#[test]
fn mac_selectable_secondary_engine_and_copyright_without_copy() {
    let (mut ui, mut view) = mount();
    for (engine, label) in [
        (None, "Chromium Engine Not Running · Interface Preview"),
        (Some("155.1"), "Chromium Engine Version 155.1"),
    ] {
        view.present(Host::Mac {
            display_name: "Aven Nightly",
            version: None,
            chromium: engine,
            feedback: false,
        })
        .unwrap();
        let updates = drain(&mut ui);
        let secondary = node(&ui, label);
        assert_eq!(
            updates.selectable,
            [
                node(&ui, "Version Development"),
                secondary,
                node(&ui, COPYRIGHT)
            ]
        );
        assert_eq!(updates.secondary, [secondary]);
        assert!(!ui.inspect().iter().any(|n| n.kind == 3));
        assert!(updates.requests.is_empty());
        assert_eq!(updates.centered, updates.selectable);
    }
}

fn reply(ui: &mut Ui, id: u32, status: u32) {
    // SAFETY: the command borrow has ended. No native backend consumes this request.
    unsafe {
        assert_eq!(
            eidos_ui_service_result(
                ui,
                id,
                status,
                Bytes {
                    data: b"".as_ptr(),
                    len: 0
                }
            ),
            1
        );
    }
}

fn dispatch(ui: &mut Ui) -> u32 {
    let id = node(ui, COPY);
    assert_eq!(click(ui, id), 1);
    assert_eq!(click(ui, id), 1);
    let updates = drain(ui);
    assert!(updates.announcements.is_empty());
    assert_eq!(updates.requests.len(), 1);
    let (request, target) = updates.requests[0];
    assert_eq!(target, node(ui, VERSIONS));
    request
}

#[test]
fn windows_selects_only_versions_and_waits_for_real_outcome() {
    let (mut ui, mut view) = mount();
    view.present(windows()).unwrap();
    let copy = node(&ui, COPY);
    let status = node(&ui, "");
    let initial = drain(&mut ui);
    assert_eq!(
        initial.selectable,
        [node(&ui, VERSIONS), status, node(&ui, COPYRIGHT)]
    );
    assert_eq!(initial.centered, [node(&ui, VERSIONS)]);
    assert!(initial.requests.is_empty());
    if !cfg!(windows) {
        for _ in 0..2 {
            assert_eq!(click(&mut ui, copy), 1);
            assert_eq!(node(&ui, CopyOutcome::Failed.status()), status);
            let updates = drain(&mut ui);
            assert!(updates.requests.is_empty() && updates.announcements.is_empty());
        }
        return;
    }
    let mut previous = None;
    for (code, outcome) in [
        (4, CopyOutcome::Failed),
        (0, CopyOutcome::Copied),
        (0, CopyOutcome::Copied),
    ] {
        let id = dispatch(&mut ui);
        if let Some(old) = previous {
            assert_ne!(id, old);
            reply(&mut ui, old, 4);
            assert!(drain(&mut ui).announcements.is_empty());
        }
        reply(&mut ui, id, code);
        reply(&mut ui, id, 4);
        assert_eq!(node(&ui, outcome.status()), status);
        assert_eq!(node(&ui, COPY), copy);
        assert_eq!(
            drain(&mut ui).announcements,
            [(copy, outcome.status().into())]
        );
        previous = Some(id);
    }
}

#[test]
fn queued_copy_never_leaves_retired_scope_even_before_batch_flush() {
    let (mut ui, mut view) = mount();
    view.present(windows()).unwrap();
    drain(&mut ui);
    let old = node(&ui, COPY);
    batch(|| {
        assert_eq!(click(&mut ui, old), 1);
        view.present(windows()).unwrap();
        click(&mut ui, old);
        assert!(drain(&mut ui).requests.is_empty());
    });
    assert_eq!(click(&mut ui, old), 0);
    assert_ne!(node(&ui, COPY), old);
    assert!(drain(&mut ui).requests.is_empty());
    let id = node(&ui, COPY);
    click(&mut ui, id);
    drop(view);
    assert_eq!(click(&mut ui, id), 0);
    assert!(drain(&mut ui).requests.is_empty());
}

#[test]
fn delayed_reply_cannot_cross_a_batched_clear_and_identical_reopen() {
    let (mut ui, mut view) = mount();
    view.present(windows()).unwrap();
    let old = node(&ui, COPY);
    let request = cfg!(windows).then(|| dispatch(&mut ui));
    batch(|| {
        view.clear();
        view.present(windows()).unwrap();
    });
    let replacement = node(&ui, COPY);
    assert_ne!(replacement, old);
    if let Some(request) = request {
        assert_eq!(drain(&mut ui).cancelled, [request]);
        let next = dispatch(&mut ui);
        reply(&mut ui, request, 0);
        assert!(drain(&mut ui).announcements.is_empty());
        reply(&mut ui, next, 4);
        assert_eq!(
            drain(&mut ui).announcements,
            [(replacement, CopyOutcome::Failed.status().into())]
        );
        let last = dispatch(&mut ui);
        drop(view);
        reply(&mut ui, last, 0);
        let retired = drain(&mut ui);
        assert_eq!(retired.cancelled, [last]);
        assert!(retired.announcements.is_empty());
    }
}

#[test]
fn destroyed_root_releases_pending_request() {
    let (mut ui, mut view) = mount();
    view.present(windows()).unwrap();
    let id = node(&ui, COPY);
    click(&mut ui, id);
    drop(ui);
    view.clear();
}
