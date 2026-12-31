use aven_about_view::{Architecture, CopyDelivery, CopyOutcome, Host, VersionView, COPYRIGHT};
use eidos::{batch, eidos_ui_event, eidos_ui_updates, Bytes, Commands, Ui};
use std::{cell::RefCell, rc::Rc};

const COPY: &str = "Copy version information";
const VERSIONS: &str = "Aven 1.2.3\nChromium 155.1\nWindows ARM64";
type Queue = Rc<RefCell<Vec<CopyDelivery>>>;

fn windows() -> Host<'static> {
    Host::Windows {
        version: "1.2.3",
        chromium: "155.1",
        architecture: Architecture::Arm64,
    }
}

fn mount() -> (Ui, VersionView, Queue) {
    let mut ui = Ui::new("About", "space.aven.component", 560., 500.);
    let pending = Queue::default();
    let output = pending.clone();
    let view = VersionView::mount(&mut ui, move |delivery| output.borrow_mut().push(delivery));
    ui.on_snapshot(|_| Ok(()));
    (ui, view, pending)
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
                9 => panic!("unexpected native service request"),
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
    let (mut ui, mut view, queue) = mount();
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
        assert!(queue.borrow().is_empty());
    }
}

#[test]
fn windows_waits_for_scoped_outcome_and_repeats_equal_notifications() {
    let (mut ui, mut view, queue) = mount();
    view.present(windows()).unwrap();
    let copy = node(&ui, COPY);
    let status = node(&ui, "");
    assert_eq!(
        drain(&mut ui).selectable,
        [node(&ui, VERSIONS), status, node(&ui, COPYRIGHT)]
    );
    for outcome in [
        CopyOutcome::Failed,
        CopyOutcome::Copied,
        CopyOutcome::Copied,
    ] {
        assert_eq!(click(&mut ui, copy), 1);
        click(&mut ui, copy);
        assert_eq!(queue.borrow().len(), 1);
        let pending = queue.borrow_mut().pop().unwrap();
        assert_eq!(pending.text().as_deref(), Some(VERSIONS));
        assert!(drain(&mut ui).announcements.is_empty());
        assert!(pending.complete(outcome));
        assert_eq!(pending.text(), None);
        assert!(!pending.complete(CopyOutcome::Failed));
        assert_eq!(node(&ui, outcome.status()), status);
        assert_eq!(node(&ui, COPY), copy);
        let updates = drain(&mut ui);
        if cfg!(target_os = "windows") {
            assert_eq!(updates.announcements, [(copy, outcome.status().into())]);
        } else {
            assert!(updates.announcements.is_empty());
        }
    }
}

#[test]
fn replacement_clear_and_disposal_revoke_queued_actions() {
    let (mut ui, mut view, queue) = mount();
    view.present(windows()).unwrap();
    let old = node(&ui, COPY);
    click(&mut ui, old);
    let prior = queue.borrow_mut().pop().unwrap();
    batch(|| {
        view.present(windows()).unwrap();
        click(&mut ui, old);
        assert!(!prior.complete(CopyOutcome::Copied));
    });
    assert!(queue.borrow().is_empty());
    assert_eq!(click(&mut ui, old), 0);
    let current = node(&ui, COPY);
    click(&mut ui, current);
    let live = queue.borrow_mut().pop().unwrap();
    assert!(!prior.complete(CopyOutcome::Copied));
    assert_eq!(live.text().as_deref(), Some(VERSIONS));
    view.clear();
    assert_eq!(live.text(), None);
    assert!(!live.complete(CopyOutcome::Failed));
    view.present(windows()).unwrap();
    let id = node(&ui, COPY);
    click(&mut ui, id);
    let last = queue.borrow_mut().pop().unwrap();
    drop(view);
    assert_eq!(click(&mut ui, id), 0);
    assert!(!last.complete(CopyOutcome::Copied));
    assert!(drain(&mut ui).announcements.is_empty());
}

#[test]
fn destroyed_root_does_not_leave_a_live_delivery() {
    let (mut ui, mut view, queue) = mount();
    view.present(windows()).unwrap();
    let id = node(&ui, COPY);
    click(&mut ui, id);
    let pending = queue.borrow_mut().pop().unwrap();
    drop(ui);
    assert_eq!(pending.text(), None);
    assert!(!pending.complete(CopyOutcome::Copied));
}

#[test]
fn delayed_reply_cannot_cross_a_batched_clear_and_identical_reopen() {
    let (mut ui, mut view, queue) = mount();
    view.present(windows()).unwrap();
    let old = node(&ui, COPY);
    click(&mut ui, old);
    let pending = queue.borrow_mut().pop().unwrap();
    let delayed = move || pending.complete(CopyOutcome::Copied);
    batch(|| {
        view.clear();
        view.present(windows()).unwrap();
    });
    let replacement = node(&ui, COPY);
    assert_ne!(replacement, old);
    click(&mut ui, replacement);
    let next = queue.borrow_mut().pop().unwrap();
    assert!(!delayed());
    assert!(drain(&mut ui).announcements.is_empty());
    assert!(next.complete(CopyOutcome::Failed));
    assert_eq!(node(&ui, COPY), replacement);
}
