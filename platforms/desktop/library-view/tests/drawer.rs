use aven_library_view::{LibraryDrawer, RailFrame, RailLayout, RailSection::*};
use eidos::{on_cleanup, Ui};
use std::{cell::Cell, rc::Rc};

const OPENING: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";

#[test]
fn drawer_reuses_current_body_and_retires_it_with_the_rail() {
    for layout in [RailLayout::Mac, RailLayout::MacCompact, RailLayout::Windows] {
        let mut ui = Ui::new("Library", "space.aven.drawer", 1000., 640.);
        let mounts = Rc::new(Cell::new(0));
        let retirements = Rc::new(Cell::new(0));
        let (created, retired) = (mounts.clone(), retirements.clone());
        let mut drawer = LibraryDrawer::mount(
            &mut ui,
            OPENING,
            |_, _| {},
            move |ui, entry| {
                created.set(created.get() + 1);
                ui.text(move || format!("{entry:?} pane"));
                let closed = retired.clone();
                on_cleanup(move || closed.set(closed.get() + 1));
            },
        )
        .unwrap();
        let frame = |revision, selected| RailFrame {
            opening: OPENING,
            revision,
            selected,
            available: &[Downloads, Spaces],
            layout,
            back_help: "Back",
        };
        let contains = |name: &str| ui.inspect().iter().any(|n| n.text == name);
        assert!(drawer.update(frame(1, Spaces)));
        assert!(drawer.update(frame(2, Spaces)));
        assert!(!drawer.update(frame(1, Downloads)));
        assert!(!drawer.update(RailFrame {
            opening: OTHER,
            ..frame(8, Downloads)
        }));
        assert!(contains("Spaces pane"));
        assert_eq!((mounts.get(), retirements.get()), (1, 0));
        assert!(drawer.update(frame(3, Downloads)));
        assert!(contains("Downloads pane"));
        assert!(!contains("Spaces pane"));
        assert_eq!((mounts.get(), retirements.get()), (2, 1));
        assert!(!drawer.update(frame(4, Folios)));
        assert!(!contains("Downloads pane"));
        assert!(!drawer.dismiss());
        assert_eq!(retirements.get(), 2);
        assert!(drawer.update(frame(5, Spaces)));
        drawer.retire();
        assert!(!drawer.update(frame(6, Downloads)));
        assert!(!contains("Spaces pane"));
        assert_eq!(retirements.get(), 3);
        drop(drawer);
        assert_eq!(Rc::strong_count(&mounts), 1);
        assert_eq!(Rc::strong_count(&retirements), 1);
    }
}

#[test]
fn removing_and_reinstating_a_destination_in_one_batch_revokes_old_buttons() {
    use eidos::{batch, eidos_ui_event, Bytes};
    for malformed in [false, true] {
        let mut ui = Ui::new("Library", "space.aven.drawer", 1000., 640.);
        let clicks = Rc::new(Cell::new(0));
        let routes = clicks.clone();
        let bodies = clicks.clone();
        let mut drawer = LibraryDrawer::mount(
            &mut ui,
            OPENING,
            move |_, _| routes.set(routes.get() + 1),
            move |ui, entry| {
                if entry == Spaces {
                    let count = bodies.clone();
                    ui.button("Open Tab", move || count.set(count.get() + 1));
                }
            },
        )
        .unwrap();
        let frame = |revision| RailFrame {
            opening: OPENING,
            revision,
            selected: Spaces,
            available: &[Downloads, Spaces],
            layout: RailLayout::Mac,
            back_help: "Back",
        };
        let controls = |ui: &Ui| {
            ["Spaces", "Open Tab"].map(|label| {
                ui.inspect()
                    .iter()
                    .find(|n| n.label == label || n.text == label)
                    .unwrap()
                    .id
            })
        };
        assert!(drawer.update(frame(1)));
        let old = controls(&ui);
        batch(|| {
            assert_eq!(
                drawer.update(RailFrame {
                    selected: if malformed { Spaces } else { Downloads },
                    available: &[Downloads],
                    ..frame(2)
                }),
                !malformed
            );
            assert!(drawer.update(frame(3)));
        });
        let fresh = controls(&ui);
        for (before, after) in old.into_iter().zip(fresh) {
            assert_ne!(before, after);
            // SAFETY: the fixture owns the live root and the input is empty.
            unsafe {
                eidos_ui_event(
                    &mut ui,
                    before,
                    0,
                    Bytes {
                        data: std::ptr::null(),
                        len: 0,
                    },
                    0,
                );
            }
        }
        assert_eq!(clicks.get(), 0);
        for id in fresh {
            unsafe {
                eidos_ui_event(
                    &mut ui,
                    id,
                    0,
                    Bytes {
                        data: std::ptr::null(),
                        len: 0,
                    },
                    0,
                );
            }
        }
        assert_eq!(clicks.get(), 2);
    }
}
