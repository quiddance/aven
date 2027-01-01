use super::*;
use aven_library_view::{LibraryRail, RailAction::*, RailFrame, RailLayout::*, RailSection::*};

#[test]
fn retained_sections_switch_reselect_and_dismiss_once_across_layouts() {
    for layout in [Mac, MacCompact, Windows] {
        let mut ui = Ui::new("Library", "space.aven.component", 640., 600.);
        let events = Rc::new(RefCell::new(Vec::new()));
        let output = events.clone();
        let mut rail = LibraryRail::mount(&mut ui, SESSION, move |r, a| {
            output.borrow_mut().push((r, a))
        })
        .unwrap();
        ui.on_snapshot(|_| Ok(()));
        let frame = |revision, selected| RailFrame {
            opening: SESSION,
            revision,
            selected,
            layout,
            available: &[Archived, Folios, Spaces, Downloads, Media],
            back_help: "Return (Esc)",
        };
        assert!(rail.update(frame(1, Media)));
        let names = [
            "Media",
            "Downloads",
            "Spaces",
            "Folios",
            "Archived Tabs",
            "Back to Browser",
        ];
        let ids = names.map(|name| node(&ui, name));
        assert!(ids.windows(2).all(|pair| pair[0] < pair[1]));
        let [media, downloads, _, _, _, back] = ids;
        assert_eq!(updates(&mut ui, |c| (c.op == 33).then_some(c.id)), [back]);
        click(&mut ui, downloads);
        click(&mut ui, back);
        assert!(!rail.dismiss());
        assert!(rail.update(frame(2, Downloads)));
        assert_eq!(ids, names.map(|name| node(&ui, name)));
        let changes = updates(&mut ui, |c| (c.op == 35).then_some((c.id, c.checked)));
        assert!(changes.contains(&(media, 0)) && changes.contains(&(downloads, 1)));
        click(&mut ui, downloads);
        assert!(rail.update(frame(3, Downloads)));
        click(&mut ui, back);
        assert!(rail.update(frame(4, Media)));
        assert!(rail.dismiss());
        assert_eq!(
            *events.borrow(),
            [
                (1, Select(Downloads)),
                (2, Select(Downloads)),
                (3, Back),
                (4, Back)
            ]
        );
    }
}

#[test]
fn removed_controls_invalid_availability_and_retirement_revoke_input() {
    let mut ui = Ui::new("Library", "space.aven.component", 640., 600.);
    let mut rail = LibraryRail::mount(&mut ui, SESSION, |_, _| panic!("stale activation")).unwrap();
    ui.on_snapshot(|_| Ok(()));
    let frame = |revision, available| RailFrame {
        opening: SESSION,
        revision,
        selected: Media,
        layout: Mac,
        available,
        back_help: "Back",
    };
    assert!(rail.update(frame(1, &[Media, Folios])));
    let folios = node(&ui, "Folios");
    assert!(!rail.update(RailFrame {
        opening: "AAAAAAAA-BBBB-CCCC-DDDD-000000000002",
        ..frame(99, &[Media])
    }));
    assert_eq!(node(&ui, "Folios"), folios);
    batch(|| {
        assert!(rail.update(frame(2, &[Media])));
        click(&mut ui, folios);
    });
    assert!(!rail.update(frame(1, &[Media, Folios])));
    assert!(!ui.inspect().iter().any(|n| n.label == "Folios"));
    click(&mut ui, folios);
    assert!(!rail.update(frame(3, &[Media, Media])));
    assert!(!rail.dismiss());
    assert!(!rail.update(frame(4, &[Spaces])));
    assert!(rail.update(frame(5, &[Media])));
    let back = node(&ui, "Back to Browser");
    batch(|| {
        rail.retire();
        click(&mut ui, back);
    });
    assert!(!rail.update(frame(6, &[Media])));
    assert!(!rail.dismiss());
    assert!(!ui.inspect().iter().any(|n| n.label == "Back to Browser"));
}
