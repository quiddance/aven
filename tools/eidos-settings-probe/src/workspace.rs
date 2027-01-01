//! Disposable host for the real shared sidebar and Library controls. No browser effects.
use aven_download_view::{DownloadView, Host};
use aven_library_view::{
    board::{BoardAction, BoardFrame, BoardRow, Card, CardContent, SpacesBoard},
    ArchiveView, LibraryDrawer, RailAction, RailFrame, RailLayout, RailSection,
};
use aven_sidebar_view::{
    footer::{Action, Footer, FooterView, Platform, Space},
    SidebarView,
};
use eidos::{effect, on_cleanup, signal, style, Align, HostIntents, Signal, Ui};
use RailSection::{Archived, Downloads, Spaces};

const WINDOW: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000000";
const SPACE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001";
const TAB: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000002";
const PRIVATE: &str = "AAAAAAAA-BBBB-CCCC-DDDD-000000000010";
const ROWS: &[u8] =
    include_bytes!("../../../platforms/desktop/sidebar-ui/tests/fixtures/sidebar-v1.json");
const ARCHIVE: &str = include_str!("../tests/fixtures/archive-v1.jsonl");
const TRANSFERS: &str =
    include_str!("../../../platforms/desktop/download-view/tests/fixtures/download-v1.jsonl");

#[derive(Clone, Copy, PartialEq, Eq)]
struct Route {
    revision: u64,
    section: Option<RailSection>,
    flyout: bool,
}

#[derive(Clone)]
struct Fixture {
    platform: Platform,
    route: Signal<Route>,
    sink: HostIntents,
}

impl Fixture {
    fn go(&self, marker: &str, section: Option<RailSection>) {
        let revision = self.route.get().revision + 1;
        if self.sink.send(marker) {
            self.route.set(Route {
                revision,
                section,
                flyout: false,
            });
        }
    }

    fn browser(&self, ui: &mut Ui, opening: &str) {
        ui.column(style! {width:300,height:670,align:Align::Stretch}, |ui| {
            let mut sidebar = None;
            ui.column(style! {grow:1,min_height:0}, |ui| {
                sidebar = Some(SidebarView::mount(ui, |_| {}));
            });
            let sidebar = sidebar.unwrap();
            assert!(sidebar.apply(WINDOW, SPACE, Some((opening, ROWS))));
            let owner = self.clone();
            let footer = FooterView::mount(ui, move |event| {
                let mut route = owner.route.get();
                if route.section.is_some() || route.flyout {
                    return;
                }
                match event.action {
                    Action::LibraryDownloads => owner.go("downloads", Some(Downloads)),
                    Action::Downloads if owner.sink.send("flyout") => {
                        route.flyout = true;
                        owner.route.set(route);
                    }
                    _ => {}
                }
            });
            assert!(footer.apply(Some(Footer {
                window: WINDOW.into(),
                presentation: opening.into(),
                platform: self.platform,
                right: false,
                selected: SPACE.into(),
                downloads_label: "Downloads".into(),
                spaces: vec![Space {
                    id: SPACE.into(),
                    label: "Space Work".into(),
                    icon: "\u{F04D}".into()
                }],
                new_tab_only: false,
            })));
            on_cleanup(move || drop((sidebar, footer)));
        });
    }

    fn library(&self, ui: &mut Ui, opening: String) {
        let owner = self.clone();
        let body = self.clone();
        let mut drawer = LibraryDrawer::mount(
            ui,
            &opening,
            move |revision, action| {
                if owner.route.get().revision != revision {
                    return;
                }
                match action {
                    RailAction::Back => owner.go("back", None),
                    RailAction::Select(Spaces) => owner.go("spaces", Some(Spaces)),
                    RailAction::Select(Archived) => owner.go("archive", Some(Archived)),
                    RailAction::Select(Downloads) => owner.go("downloads", Some(Downloads)),
                    _ => unreachable!("only the three available destinations are mounted"),
                }
            },
            move |ui, section| body.content(ui, section),
        )
        .unwrap();
        let route = self.route.clone();
        let layout = match self.platform {
            Platform::Mac => RailLayout::Mac,
            Platform::Windows => RailLayout::Windows,
        };
        effect(move || {
            let state = route.get();
            if let Some(selected) = state.section {
                assert!(drawer.update(RailFrame {
                    opening: &opening,
                    revision: state.revision,
                    available: &[Downloads, Spaces, Archived],
                    selected,
                    back_help: "Back to Browser",
                    layout
                }));
            }
        });
    }

    fn content(&self, ui: &mut Ui, section: RailSection) {
        let session = format!("BBBBBBBB-BBBB-CCCC-DDDD-{:012X}", self.route.get().revision);
        match section {
            Downloads => {
                let (host, index) = match self.platform {
                    #[cfg(target_vendor = "apple")]
                    Platform::Mac => (Host::Mac, 1),
                    #[cfg(not(target_vendor = "apple"))]
                    Platform::Mac => unreachable!("Apple transfer templates require AppKit"),
                    Platform::Windows => (
                        Host::Windows {
                            animations_enabled: signal(false),
                        },
                        0,
                    ),
                };
                let mut view =
                    DownloadView::mount(ui, host, WINDOW, |_| true, |_, _, _| {}).unwrap();
                let mut data: serde_json::Value =
                    serde_json::from_str(TRANSFERS.lines().nth(index).unwrap()).unwrap();
                data["window"] = WINDOW.into();
                data["token"] = session.into();
                assert!(view.apply(1, 1, &serde_json::to_vec(&data).unwrap()));
                on_cleanup(move || drop(view));
            }
            Archived => {
                let mut view = ArchiveView::mount(ui, &session, |_| {}).unwrap();
                let mut data: serde_json::Value =
                    serde_json::from_str(ARCHIVE.lines().next().unwrap()).unwrap();
                data["session"] = session.into();
                assert!(view.apply(
                    1,
                    Some(&serde_json::to_vec(&data).unwrap()),
                    "No Archived Tabs",
                    |_| "recent".into()
                ));
                on_cleanup(move || drop(view));
            }
            Spaces => {
                let owner = self.clone();
                let expected = session.clone();
                let mut view = SpacesBoard::mount(ui, &session, move |intent| {
                    if owner.route.get().section == Some(Spaces)
                        && intent.session == expected
                        && intent.revision == 1
                        && intent.space.as_deref() == Some(SPACE)
                        && matches!(intent.action, BoardAction::Tab(ref id) if id == TAB)
                    {
                        owner.go("tab", None);
                    }
                })
                .unwrap();
                assert!(view.apply(board(session)));
                on_cleanup(move || drop(view));
            }
            _ => unreachable!("unavailable destination"),
        }
    }
}

fn board(session: String) -> BoardFrame {
    BoardFrame {
        session,
        revision: 1,
        can_create: false,
        cards: vec![
            Card {
                id: SPACE.into(),
                active: true,
                left: false,
                right: false,
                edit: false,
                menu: false,
                content: CardContent::Open {
                    name: "Work".into(),
                    symbol: "💼".into(),
                    profile: "Default".into(),
                    tint: None,
                    rows: vec![BoardRow::Tab {
                        id: TAB.into(),
                        title: "Draft".into(),
                        selected: false,
                        enabled: true,
                    }],
                },
            },
            Card {
                id: PRIVATE.into(),
                active: false,
                left: false,
                right: false,
                edit: false,
                menu: false,
                content: CardContent::Locked {
                    name: "Vault".into(),
                    unlock: false,
                },
            },
        ],
    }
}

/// Fixed synthetic window. Transfer or destroy the returned root once on this thread.
#[no_mangle]
pub extern "C" fn aven_workspace_probe_create(platform: u32) -> *mut Ui {
    let platform = match platform {
        #[cfg(target_vendor = "apple")]
        1 => Platform::Mac,
        2 => Platform::Windows,
        _ => return std::ptr::null_mut(),
    };
    eidos::create_app(move || {
        let mut ui = Ui::new("Workspace", "space.aven.workspaceprobe", 1080., 670.);
        let owner = Fixture {
            platform,
            route: signal(Route {
                revision: 1,
                section: None,
                flyout: false,
            }),
            sink: ui.host_intents(),
        };
        let route = owner.route.clone();
        let content = owner.clone();
        ui.for_each_keyed(
            move || vec![route.get()],
            |r| r.section.is_some(),
            move |ui, item| {
                let state = item.get();
                let opening = format!("AAAAAAAA-BBBB-CCCC-DDDD-{:012X}", state.revision);
                ui.column(style! {width:1080,height:670,align:Align::Stretch}, |ui| {
                    if state.section.is_some() {
                        content.library(ui, opening);
                    } else {
                        content.browser(ui, &opening);
                    }
                });
            },
        );
        ui.on_snapshot(move |input| {
            if input != b"open-downloads-library" || !owner.route.get().flyout {
                return Err("Expected Windows Downloads flyout selection".into());
            }
            owner.go("downloads", Some(Downloads));
            Ok(())
        });
        ui
    })
}
