use aven_library_view::board::*;
use eidos::{eidos_ui_event, Bytes, Ui};
use std::{cell::RefCell, rc::Rc};

const SESSION: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const WORK: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const OTHER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000003";
const TAB: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000004";
const FOLDER: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000005";

fn frame(revision: u64) -> BoardFrame {
    let work = Card {
        id: WORK.into(),
        active: true,
        left: false,
        right: true,
        menu: true,
        edit: true,
        content: CardContent::Open {
            name: "Work".into(),
            profile: "Office".into(),
            symbol: "W".into(),
            tint: None,
            rows: vec![
                BoardRow::Folder {
                    id: FOLDER.into(),
                    title: "Design".into(),
                    expanded: false,
                    enabled: true,
                },
                BoardRow::Divider,
                BoardRow::Tab {
                    id: TAB.into(),
                    title: "Draft".into(),
                    selected: true,
                    enabled: true,
                },
            ],
        },
    };
    let other = Card {
        id: OTHER.into(),
        active: false,
        left: true,
        right: false,
        menu: true,
        edit: true,
        content: CardContent::Open {
            name: "Other".into(),
            profile: "Personal".into(),
            symbol: "O".into(),
            tint: None,
            rows: vec![],
        },
    };
    BoardFrame {
        session: SESSION.into(),
        revision,
        cards: vec![work, other],
        can_create: true,
    }
}

fn mount() -> (Ui, SpacesBoard, Rc<RefCell<Vec<BoardIntent>>>) {
    let mut ui = Ui::new("Spaces", "space.aven.component", 960., 440.);
    ui.on_snapshot(|_| Ok(()));
    let log = Rc::new(RefCell::new(Vec::new()));
    let sink = log.clone();
    let board =
        SpacesBoard::mount(&mut ui, SESSION, move |event| sink.borrow_mut().push(event)).unwrap();
    (ui, board, log)
}

fn id(ui: &Ui, label: &str) -> u32 {
    ui.inspect()
        .iter()
        .find(|n| n.label == label)
        .unwrap_or_else(|| panic!("missing {label}"))
        .id
}

fn column(ui: &Ui, label: &str) -> u32 {
    let nodes = ui.inspect();
    let mut target = id(ui, label);
    for _ in 0..4 {
        target = nodes
            .iter()
            .find(|n| n.id == target)
            .unwrap()
            .parent
            .unwrap();
    }
    target
}

fn click(ui: &mut Ui, id: u32) -> bool {
    // SAFETY: synchronous activation on our owned UI with no text payload.
    unsafe { eidos_ui_event(ui, id, 0, Bytes::default(), 0) == 1 }
}

#[test]
fn actions_use_the_identified_card_and_consume_the_whole_frame() {
    let (mut ui, mut board, log) = mount();
    for (index, (label, space, action)) in [
        ("Move Other Left", Some(OTHER), BoardAction::MoveLeft),
        ("Move Work Right", Some(WORK), BoardAction::MoveRight),
        (
            "Selected tab Draft in Work",
            Some(WORK),
            BoardAction::Tab(TAB.into()),
        ),
        (
            "Expand folder Design in Work",
            Some(WORK),
            BoardAction::Folder(FOLDER.into()),
        ),
        ("Edit Other", Some(OTHER), BoardAction::Edit),
        ("Space Settings for Other", Some(OTHER), BoardAction::Menu),
        ("New Space", None, BoardAction::Create),
    ]
    .into_iter()
    .enumerate()
    {
        let revision = index as u64 + 1;
        assert!(board.apply(frame(revision)));
        assert!(ui.inspect().iter().any(|n| n.text == "No Tabs"));
        assert!(ui.inspect().iter().any(|n| n.text == "Active · Office"));
        let edge = id(&ui, "Move Work Left");
        let target = id(&ui, label);
        let another = id(&ui, "Edit Work");
        assert!(!click(&mut ui, edge));
        assert!(click(&mut ui, target));
        assert!(!click(&mut ui, another));
        assert_eq!(
            log.take(),
            [BoardIntent {
                session: SESSION.into(),
                revision,
                space: space.map(String::from),
                action
            }]
        );
    }
}

#[test]
fn reorder_retains_column_but_retires_event_targets_and_lock_removes_private_labels() {
    let (mut ui, mut board, log) = mount();
    assert!(board.apply(frame(1)));
    let before = column(&ui, "Edit Work");
    let old = id(&ui, "Move Work Right");
    let mut reordered = frame(2);
    reordered.cards.reverse();
    reordered.cards[1].right = false;
    reordered.cards[1].left = true;
    assert!(board.apply(reordered));
    assert_eq!(before, column(&ui, "Edit Work"));
    assert!(!click(&mut ui, old));
    let old_tab = id(&ui, "Selected tab Draft in Work");
    for revision in 3..=4 {
        let mut locked = frame(revision);
        let work = &mut locked.cards[0];
        work.content = CardContent::Locked {
            name: "Vault".into(),
            unlock: true,
        };
        work.edit = false;
        work.right = revision == 4;
        assert!(board.apply(locked));
        for n in ui.inspect() {
            for private in ["Work", "Draft", "Office", "Design"] {
                assert!(!n.label.contains(private) && !n.text.contains(private));
            }
        }
        assert!(!click(&mut ui, old_tab));
        let right = id(&ui, "Move Vault Right");
        assert_eq!(click(&mut ui, right), revision == 4);
        if revision == 3 {
            let unlock = id(&ui, "Open to Unlock Vault");
            assert!(click(&mut ui, unlock));
        }
        let action = if revision == 4 {
            BoardAction::MoveRight
        } else {
            BoardAction::Unlock
        };
        assert_eq!(
            log.take(),
            [BoardIntent {
                session: SESSION.into(),
                revision,
                space: Some(WORK.into()),
                action
            }]
        );
    }
}

#[test]
fn malformed_foreign_stale_and_dismissed_presentations_cannot_dispatch() {
    let (mut ui, mut board, log) = mount();
    assert!(board.apply(frame(1)));
    let tab = id(&ui, "Selected tab Draft in Work");
    let mut duplicate = frame(2);
    duplicate.cards[1].id = WORK.into();
    assert!(!board.apply(duplicate));
    assert!(!ui.inspect().iter().any(|n| n.text == "Draft"));
    assert!(!board.apply(frame(2)));
    assert!(!click(&mut ui, tab));
    let mut foreign = frame(4);
    foreign.session = OTHER.into();
    assert!(!board.apply(foreign));
    assert!(board.apply(frame(3)));
    let create = id(&ui, "New Space");
    board.clear();
    assert!(!board.apply(frame(4)));
    assert!(!board.apply(frame(u64::MAX)));
    assert!(!ui.inspect().iter().any(|n| n.text == "Draft"));
    assert!(!click(&mut ui, create));
    assert!(log.borrow().is_empty());
}

#[test]
fn layout_gives_both_cards_equal_height_and_their_own_column() {
    let (mut ui, mut board, _) = mount();
    assert!(board.apply(frame(1)));
    let ids = [column(&ui, "Edit Work"), column(&ui, "Edit Other")];
    let mut frames = eidos::Frames::default();
    // SAFETY: inspect the owned UI's frames before any subsequent UI mutation.
    unsafe {
        assert_eq!(
            eidos::eidos_ui_layout(&mut ui, 960., 440., None, std::ptr::null_mut(), &mut frames),
            1
        );
        let layout = std::slice::from_raw_parts(frames.data, frames.len);
        let [a, b] = ids.map(|id| layout.iter().find(|f| f.id == id).unwrap());
        assert_eq!((a.width, b.width, b.x - a.x), (268., 268., 284.));
        assert_eq!(a.height, b.height);
        assert!(a.height >= 380., "{}", a.height);
    }
}

#[test]
fn stale_and_foreign_frames_preserve_live_buttons_and_single_use_gate() {
    let (mut ui, mut board, log) = mount();
    assert!(board.apply(frame(2)));
    let tab = id(&ui, "Selected tab Draft in Work");
    let mut foreign = frame(99);
    foreign.session = OTHER.into();
    assert!(!board.apply(foreign));
    assert!(!board.apply(frame(1)));
    assert!(!board.apply(frame(2)));
    assert!(click(&mut ui, tab));
    assert!(!board.apply(frame(2)));
    assert!(!click(&mut ui, tab));
    assert_eq!(
        log.take(),
        [BoardIntent {
            session: SESSION.into(),
            revision: 2,
            space: Some(WORK.into()),
            action: BoardAction::Tab(TAB.into()),
        }]
    );
    assert!(board.apply(frame(3)));
}

#[test]
fn simultaneous_locks_use_fresh_public_names_and_target_their_own_space() {
    let (mut ui, mut board, log) = mount();
    assert!(board.apply(frame(1)));
    let old = id(&ui, "Selected tab Draft in Work");
    let mut previous = None;
    for (revision, label, space, action) in [
        (2, "Open to Unlock North", WORK, BoardAction::Unlock),
        (3, "Open to Unlock South", OTHER, BoardAction::Unlock),
        (4, "Edit North", WORK, BoardAction::Edit),
        (5, "Space Settings for South", OTHER, BoardAction::Menu),
    ] {
        let mut locked = frame(revision);
        for (card, name) in locked.cards.iter_mut().zip(["North", "South"]) {
            card.content = CardContent::Locked {
                name: name.into(),
                unlock: true,
            };
        }
        assert!(board.apply(locked));
        let nodes = ui.inspect();
        assert_eq!(
            nodes
                .iter()
                .filter(|n| n.text == "Private Space Locked")
                .count(),
            2
        );
        for name in ["North", "South"] {
            assert!(nodes.iter().any(|n| n.text == name));
            for prefix in ["Open to Unlock", "Edit", "Space Settings for"] {
                id(&ui, &format!("{prefix} {name}"));
            }
        }
        for private in ["Work", "Other", "Draft", "Design", "Office", "Personal"] {
            assert!(!nodes
                .iter()
                .any(|n| n.text.contains(private) || n.label.contains(private)));
        }
        assert!(!click(&mut ui, old));
        let target = id(&ui, label);
        if let Some(stale) = previous.replace(target) {
            assert!(!click(&mut ui, stale));
        }
        assert!(click(&mut ui, target));
        assert_eq!(
            log.take(),
            [BoardIntent {
                session: SESSION.into(),
                revision,
                space: Some(space.into()),
                action
            }]
        );
    }
}

#[test]
fn absent_board_releases_layout_and_drop_releases_owner() {
    let (mut ui, mut board, log) = mount();
    let sentinel = Rc::downgrade(&log);
    drop(log);
    let visibility = |ui: &mut Ui| {
        let mut commands = eidos::Commands::default();
        // SAFETY: copy the visibility updates before another call to this UI.
        unsafe {
            assert_eq!(eidos::eidos_ui_updates(ui, &mut commands), 1);
            (0..commands.len)
                .filter_map(|i| {
                    let cmd = &*commands.data.add(i);
                    (cmd.op == 36).then_some((cmd.id, cmd.checked))
                })
                .collect::<Vec<_>>()
        }
    };
    let initial = visibility(&mut ui);
    let root = initial[0].0;
    assert_eq!(initial, [(root, 0)]);
    assert!(board.apply(frame(1)));
    assert_eq!(visibility(&mut ui), [(root, 1)]);
    let create = id(&ui, "New Space");
    assert!(click(&mut ui, create));
    assert!(visibility(&mut ui).is_empty());
    let mut malformed = frame(2);
    malformed.cards[1].id = WORK.into();
    assert!(!board.apply(malformed));
    assert_eq!(visibility(&mut ui), [(root, 0)]);
    assert!(board.apply(frame(3)));
    assert_eq!(visibility(&mut ui), [(root, 1)]);
    assert!(sentinel.upgrade().is_some());
    drop(board);
    assert!(sentinel.upgrade().is_none());
    assert_eq!(visibility(&mut ui), [(root, 0)]);
}
